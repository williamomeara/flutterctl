import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/manager/daemon_client.dart';
import 'package:flutterctl/src/manager/log_buffer.dart';
import 'package:flutterctl/src/manager/vm_client.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/protocol.dart';
import 'package:flutterctl/src/socket/server.dart';

enum ManagerState { starting, running, crashed, stopping, stopped }

class Manager {
  /// Extra arguments forwarded to `flutter run --machine`.
  /// Do NOT include `run` or `--machine` — DaemonClient.start adds those.
  final List<String> flutterArgs;

  ManagerState _state = ManagerState.starting;
  DaemonClient? _daemon;
  VmClient? _vm;
  String? _appId;
  String? _deviceId;
  String? _devToolsUri;
  final DateTime _startedAt = DateTime.now();
  final _logBuffer = LogBuffer(capacity: 10000);
  SocketServer? _socketServer;

  // Completer used to break out of run() when a shutdown is triggered from
  // within (e.g. a `stop` command from the socket).
  final _shutdownCompleter = Completer<void>();

  Manager({required this.flutterArgs});

  Future<void> run() async {
    ManagerPaths.ensureDir();
    File(ManagerPaths.pidFile).writeAsStringSync(pid.toString());

    _socketServer = SocketServer(
      socketPath: ManagerPaths.socketPath,
      handler: _handleRequest,
    );
    await _socketServer!.start();
    _logBuffer.add('[flutterctl] socket server listening at ${ManagerPaths.socketPath}');

    final flutterExe = _findFlutter();
    _logBuffer.add('[flutterctl] starting flutter daemon: $flutterExe run --machine ${flutterArgs.join(' ')}');

    _daemon = await DaemonClient.start(flutterExe, flutterArgs);

    _daemon!.stderrStream
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => _logBuffer.add('[flutter:stderr] $line'));

    _daemon!.events.listen(
      _handleDaemonEvent,
      onDone: () {
        if (_state != ManagerState.stopping && _state != ManagerState.stopped) {
          _state = ManagerState.crashed;
          _logBuffer.add('[flutterctl] flutter daemon exited unexpectedly — state=crashed');
          // We do NOT shut down: the manager stays alive so the client can
          // query the crashed state and decide what to do next.
        }
      },
      onError: (Object e) {
        _logBuffer.add('[flutterctl] daemon stream error: $e');
      },
    );

    // Wait for either a signal or an internal shutdown request.
    await Future.any([
      ProcessSignal.sigterm.watch().first,
      ProcessSignal.sigint.watch().first,
      _shutdownCompleter.future,
    ]);

    await _shutdown();
  }

  // ---------------------------------------------------------------------------
  // Daemon event handling
  // ---------------------------------------------------------------------------

  void _handleDaemonEvent(DaemonEvent event) {
    switch (event.type) {
      case 'app.start':
        // app.start fires during install/launch and carries the deviceId.
        // app.started fires later (sometimes without deviceId), so we capture
        // both and keep the first non-null deviceId we see.
        _appId ??= event.params['appId'] as String?;
        _deviceId ??= event.params['deviceId'] as String?;

      case 'app.started':
        _appId = event.params['appId'] as String? ?? _appId;
        _deviceId = event.params['deviceId'] as String? ?? _deviceId;
        _logBuffer.add('[flutterctl] app started: appId=$_appId deviceId=$_deviceId');

      case 'app.debugPort':
        final wsUri = event.params['wsUri'] as String?;
        if (wsUri != null) {
          _logBuffer.add('[flutterctl] debug port received, connecting VM service: $wsUri');
          unawaited(_connectVm(wsUri));
        }

      case 'daemon.logMessage':
        final message = event.params['message'] as String? ?? '';
        final level = event.params['level'] as String? ?? 'info';
        _logBuffer.add('[$level] $message');

      case 'app.log':
        final log = event.params['log'] as String?
            ?? event.params['message'] as String?
            ?? '';
        _logBuffer.add(log);

      case 'app.stop':
        _logBuffer.add('[flutterctl] app.stop received — state=crashed');
        _state = ManagerState.crashed;

      case 'devtools.serve':
        final host = event.params['host'] as String?;
        final port = event.params['port'];
        if (host != null && port != null) {
          _devToolsUri = 'http://$host:$port';
          _logBuffer.add('[flutterctl] DevTools available at $_devToolsUri');
        }

      default:
        // Forward any other events to the log buffer for diagnostics.
        _logBuffer.add('[daemon/${event.type}] ${jsonEncode(event.params)}');
    }
  }

  Future<void> _connectVm(String wsUri) async {
    try {
      _vm = await VmClient.connect(wsUri);
      _state = ManagerState.running;
      _logBuffer.add('[flutterctl] VM service connected — manager state=running');
    } catch (e, st) {
      _logBuffer.add('[flutterctl] VM service connection failed: $e\n$st');
      // App is still running even without the VM inspector features.
      _state = ManagerState.running;
    }
  }

  // ---------------------------------------------------------------------------
  // Socket request dispatch
  // ---------------------------------------------------------------------------

  Future<SocketResponse> _handleRequest(SocketRequest req) async {
    if (_state == ManagerState.stopped || _state == ManagerState.stopping) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: 'Manager is stopped',
        exitCode: ExitCode.managerNotRunning,
      );
    }

    try {
      return switch (req.command) {
        CommandType.status => _handleStatus(req),
        CommandType.stop => await _handleStop(req),
        CommandType.reload => await _handleReload(req),
        CommandType.restart => await _handleRestart(req),
        CommandType.logs => _handleLogs(req),
        CommandType.screenshot => await _handleScreenshot(req),
        CommandType.devtools => await _handleDevtools(req),
        CommandType.inspectWidgets => await _handleInspectWidgets(req),
        CommandType.inspectMemory => await _handleInspectMemory(req),
        CommandType.inspectCpu => await _handleInspectCpu(req),
        CommandType.inspectPerformance => await _handleInspectPerformance(req),
        CommandType.inspectErrors => _handleInspectErrors(req),
        CommandType.inspectEval => await _handleInspectEval(req),
      };
    } catch (e, st) {
      _logBuffer.add('[flutterctl] unhandled error in ${req.command.name}: $e\n$st');
      return SocketResponse(
        id: req.id,
        success: false,
        error: e.toString(),
        exitCode: ExitCode.flutterError,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Individual command handlers
  // ---------------------------------------------------------------------------

  SocketResponse _handleStatus(SocketRequest req) => SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: {
          'state': _state.name,
          'appId': _appId,
          'deviceId': _deviceId,
          'vmConnected': _vm != null,
          'uptimeSeconds': DateTime.now().difference(_startedAt).inSeconds,
          'devToolsUri': _devToolsUri,
        },
      );

  Future<SocketResponse> _handleStop(SocketRequest req) async {
    _state = ManagerState.stopping;
    if (_appId != null && _daemon != null) {
      try {
        await _daemon!.send(
          method: 'app.stop',
          params: {'appId': _appId!},
        );
      } catch (_) {
        // Ignore — daemon may already be gone.
      }
    }
    // Signal run() to proceed to _shutdown().
    if (!_shutdownCompleter.isCompleted) _shutdownCompleter.complete();
    return SocketResponse(
      id: req.id,
      success: true,
      exitCode: ExitCode.success,
      data: 'stopped',
    );
  }

  Future<SocketResponse> _handleReload(SocketRequest req) async {
    if (_appId == null || _daemon == null) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: 'App not running',
        exitCode: ExitCode.flutterError,
      );
    }
    final sw = Stopwatch()..start();
    final resp = await _daemon!.send(
      method: 'app.restart',
      params: {'appId': _appId!, 'fullRestart': false, 'reason': 'manual'},
    );
    sw.stop();
    if (resp.error != null) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: resp.error.toString(),
        exitCode: ExitCode.flutterError,
      );
    }
    _logBuffer.add('[flutterctl] hot-reload completed in ${sw.elapsedMilliseconds}ms');
    return SocketResponse(
      id: req.id,
      success: true,
      exitCode: ExitCode.success,
      data: {'reloadMs': sw.elapsedMilliseconds},
    );
  }

  Future<SocketResponse> _handleRestart(SocketRequest req) async {
    if (_appId == null || _daemon == null) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: 'App not running',
        exitCode: ExitCode.flutterError,
      );
    }
    final sw = Stopwatch()..start();
    final resp = await _daemon!.send(
      method: 'app.restart',
      params: {'appId': _appId!, 'fullRestart': true, 'reason': 'manual'},
    );
    sw.stop();
    if (resp.error != null) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: resp.error.toString(),
        exitCode: ExitCode.flutterError,
      );
    }
    _logBuffer.add('[flutterctl] full-restart completed in ${sw.elapsedMilliseconds}ms');
    return SocketResponse(
      id: req.id,
      success: true,
      exitCode: ExitCode.success,
      data: {'restartMs': sw.elapsedMilliseconds},
    );
  }

  SocketResponse _handleLogs(SocketRequest req) {
    final n = req.params['lines'] as int? ?? 100;
    return SocketResponse(
      id: req.id,
      success: true,
      exitCode: ExitCode.success,
      data: {'lines': _logBuffer.tail(n)},
    );
  }

  Future<SocketResponse> _handleScreenshot(SocketRequest req) async {
    if (_vm == null) return _vmNotConnected(req);
    // Try the Flutter-engine screenshot first. Falls back to platform-native
    // OS screenshot when the VM extension is unsupported on the current
    // device (iOS reports `screenshot: false` in daemon caps; Android
    // emulators reject with -32000 on SurfaceTexture rendering).
    //
    // **Hard timeout on the VM call**: the VM-service WebSocket can wedge
    // silently when the iPhone's lockdown tunnel hiccups (observed iter 3
    // on 2026-05-18). Without this timeout, the bare `_vm!.screenshot()`
    // hangs forever and we never reach the OS fallback. 10s is plenty —
    // a real Flutter-engine screenshot returns in <1s.
    try {
      final bytes = await _vm!.screenshot().timeout(
        const Duration(seconds: 10),
      );
      return SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: {'base64': base64Encode(bytes), 'source': 'vm_service'},
      );
    } catch (vmErr) {
      final vmMsg = vmErr.toString();
      // Fall back to OS-native screenshot per platform.
      final fallback = await _osScreenshot();
      if (fallback != null) {
        return SocketResponse(
          id: req.id,
          success: true,
          exitCode: ExitCode.success,
          data: {
            'base64': base64Encode(fallback),
            'source': 'os_native',
            'vmError': vmMsg,
          },
        );
      }
      return SocketResponse(
        id: req.id,
        success: false,
        error:
            '$vmMsg\nOS-native fallback also failed. On iOS, ensure '
            '`go-ios` is installed (`npm install -g go-ios`) and the '
            'tunnel is running (`sudo ios tunnel start`). On Android, '
            'ensure `adb` is on PATH.',
        exitCode: ExitCode.flutterError,
      );
    }
  }

  /// OS-native screenshot fallback. Returns PNG bytes or null on failure.
  /// Used when the Flutter VM-service screenshot extension is unavailable
  /// (iOS daemon reports unsupported; Android emulator SurfaceTexture).
  Future<List<int>?> _osScreenshot() async {
    final devId = _deviceId;
    if (devId == null) return null;
    // iOS physical device UDIDs are 40-char alphanumeric or have dashes.
    // Android device serials are typically shorter and emulator-XXXX.
    final isIos = devId.length > 20 && !devId.startsWith('emulator-');
    final tmp = File(
      '/tmp/flutterctl-shot-${DateTime.now().microsecondsSinceEpoch}.png',
    );
    try {
      if (isIos) {
        // `xcrun devicectl device screenshot` does NOT exist as of Xcode 26
        // — the `device` subcommand has copy/info/install/notification/
        // orientation only. Use go-ios `ios screenshot` instead (PNG
        // output, requires the go-ios tunnel to be running).
        // libimobiledevice's `idevicescreenshot` is a viable fallback but
        // produces TIFF, which would need conversion.
        final res = await Process.run('ios', [
          'screenshot',
          '--udid',
          devId,
          '--output',
          tmp.path,
        ]);
        if (res.exitCode != 0) return null;
      } else {
        // Android: pipe screencap output back into the host via adb exec-out.
        final res = await Process.run('adb', [
          '-s',
          devId,
          'exec-out',
          'screencap',
          '-p',
        ]);
        if (res.exitCode != 0) return null;
        await tmp.writeAsBytes(
          res.stdout is List<int>
              ? res.stdout as List<int>
              : (res.stdout as String).codeUnits,
        );
      }
      if (!tmp.existsSync()) return null;
      final bytes = await tmp.readAsBytes();
      try {
        await tmp.delete();
      } catch (_) {}
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<SocketResponse> _handleDevtools(SocketRequest req) async {
    if (_daemon == null) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: 'Daemon not connected',
        exitCode: ExitCode.flutterError,
      );
    }
    // Attempt to (re-)request DevTools from the daemon.
    try {
      final resp = await _daemon!.send(method: 'devtools.serve', params: {});
      final host = resp.result['host'] as String?;
      final port = resp.result['port'];
      if (host != null && port != null) {
        _devToolsUri = 'http://$host:$port';
      }
    } catch (_) {
      // May already be served; use cached URI if available.
    }
    final uri = _devToolsUri;
    if (uri == null) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: 'DevTools not yet available',
        exitCode: ExitCode.flutterError,
        data: {'uri': null},
      );
    }
    return SocketResponse(
      id: req.id,
      success: true,
      exitCode: ExitCode.success,
      data: {'uri': uri},
    );
  }

  // Per-call VM service timeout. The WebSocket can wedge silently when the
  // iOS lockdown tunnel hiccups; without this, the entire manager queue
  // backs up and `flutterctl stop` itself times out. 90s is more than
  // enough for the slowest legitimate call (`getAllocationProfile` walking
  // a ~200 MB heap takes ~30s); past that, the connection is dead.
  static const _vmCallTimeout = Duration(seconds: 90);

  Future<SocketResponse> _handleInspectWidgets(SocketRequest req) async {
    if (_vm == null) return _vmNotConnected(req);
    try {
      final tree = await _vm!.getWidgetTree().timeout(_vmCallTimeout);
      return SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: tree,
      );
    } on TimeoutException catch (e) {
      return _vmTimeoutResponse(req, 'getWidgetTree', e);
    }
  }

  Future<SocketResponse> _handleInspectMemory(SocketRequest req) async {
    if (_vm == null) return _vmNotConnected(req);
    try {
      final mem = await _vm!.getMemory().timeout(_vmCallTimeout);
      return SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: mem,
      );
    } on TimeoutException catch (e) {
      return _vmTimeoutResponse(req, 'getMemory + getAllocationProfile', e);
    }
  }

  Future<SocketResponse> _handleInspectCpu(SocketRequest req) async {
    if (_vm == null) return _vmNotConnected(req);
    try {
      final cpu = await _vm!.getCpuSamples().timeout(_vmCallTimeout);
      return SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: cpu,
      );
    } catch (e) {
      final msg = e.toString();
      // Debug builds disable the profiler by default. The user must launch
      // in profile mode to get CPU samples.
      final hint = msg.contains('Profiler is disabled')
          ? '$msg\nHint: the Dart profiler is disabled in debug builds. '
              'Restart with `flutterctl start -- --profile` to enable CPU '
              'sampling.'
          : msg;
      return SocketResponse(
        id: req.id,
        success: false,
        error: hint,
        exitCode: ExitCode.flutterError,
      );
    }
  }

  Future<SocketResponse> _handleInspectPerformance(SocketRequest req) async {
    if (_vm == null) return _vmNotConnected(req);
    try {
      final perf = await _vm!.getPerformance().timeout(_vmCallTimeout);
      return SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: perf,
      );
    } on TimeoutException catch (e) {
      return _vmTimeoutResponse(req, 'getVMTimeline', e);
    }
  }

  SocketResponse _vmTimeoutResponse(
    SocketRequest req,
    String operation,
    TimeoutException e,
  ) =>
      SocketResponse(
        id: req.id,
        success: false,
        error:
            'VM service call $operation timed out after '
            '${_vmCallTimeout.inSeconds}s — the underlying WebSocket is '
            'likely wedged (common when an iOS lockdown tunnel hiccups). '
            'Restart with `flutterctl stop && flutterctl start -d <id>`. '
            '($e)',
        exitCode: ExitCode.flutterError,
      );

  SocketResponse _handleInspectErrors(SocketRequest req) {
    final errors = _logBuffer
        .lines()
        .where((l) => l.contains('ERROR') || l.contains('Exception'))
        .toList();
    return SocketResponse(
      id: req.id,
      success: true,
      exitCode: ExitCode.success,
      data: {'errors': errors},
    );
  }

  Future<SocketResponse> _handleInspectEval(SocketRequest req) async {
    if (_vm == null) return _vmNotConnected(req);
    final expr = req.params['expression'] as String? ?? '';
    if (expr.isEmpty) {
      return SocketResponse(
        id: req.id,
        success: false,
        error: 'Missing required param: expression',
        exitCode: ExitCode.flutterError,
      );
    }
    try {
      final result = await _vm!.evaluate(expr).timeout(_vmCallTimeout);
      return SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: {'result': result.toString()},
      );
    } on TimeoutException catch (e) {
      return _vmTimeoutResponse(req, 'evaluate($expr)', e);
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  SocketResponse _vmNotConnected(SocketRequest req) => SocketResponse(
        id: req.id,
        success: false,
        error: 'VM not connected',
        exitCode: ExitCode.flutterError,
      );

  Future<void> _shutdown() async {
    if (_state == ManagerState.stopped) return;
    _state = ManagerState.stopping;
    _logBuffer.add('[flutterctl] shutting down…');

    // Dispose VM client first (graceful WebSocket close).
    try {
      await _vm?.dispose();
    } catch (_) {}
    _vm = null;

    // Kill the Flutter daemon process.
    try {
      await _daemon?.kill();
    } catch (_) {}
    _daemon = null;

    // Stop the Unix socket server.
    try {
      await _socketServer?.stop();
    } catch (_) {}
    _socketServer = null;

    // Remove the PID file.
    final pidFile = File(ManagerPaths.pidFile);
    if (pidFile.existsSync()) {
      try {
        pidFile.deleteSync();
      } catch (_) {}
    }

    _state = ManagerState.stopped;
    exit(0);
  }

  String _findFlutter() {
    // Honour an explicit FLUTTER_ROOT override (useful in CI).
    final envFlutter = Platform.environment['FLUTTER_ROOT'];
    if (envFlutter != null) {
      final candidate = '$envFlutter/bin/flutter';
      if (File(candidate).existsSync()) return candidate;
    }

    final which = Process.runSync('which', ['flutter']);
    if (which.exitCode != 0) {
      throw StateError(
        'flutter not found in PATH — install Flutter or set FLUTTER_ROOT',
      );
    }
    return (which.stdout as String).trim();
  }
}
