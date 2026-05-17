@Tags(['integration'])
library;

import 'dart:io';
import 'package:test/test.dart';

// These tests require a connected Flutter device or simulator.
// Run with: dart test test/integration/ --tags integration
// Skip automatically if FLUTTER_DEVICE is not set.

void main() {
  final deviceId = Platform.environment['FLUTTER_DEVICE'];
  final appDir = 'test/integration/fixtures/test_app';

  group('flutterctl integration', () {
    setUp(() async {
      // Ensure clean state before each test
      await _run(['stop'], expectFailure: true);
      await Future.delayed(const Duration(seconds: 1));
      // Remove stale socket if any
      final sock = File('${Platform.environment['HOME']}/.flutterctl/daemon.sock');
      if (sock.existsSync()) sock.deleteSync();
    });

    tearDown(() async {
      await _run(['stop'], expectFailure: true);
    });

    test('full lifecycle: start, status, reload, restart, logs, inspect, screenshot, stop', () async {
      if (deviceId == null) {
        markTestSkipped('FLUTTER_DEVICE not set');
        return;
      }

      // Start
      final start = await _run([
        'start', '-d', deviceId, '--',
        '--project-dir=$appDir',
      ]);
      expect(start.exitCode, 0, reason: 'start failed: ${start.stderr}');

      // Wait for running state (up to 120 seconds)
      final deadline = DateTime.now().add(const Duration(seconds: 120));
      while (true) {
        await Future.delayed(const Duration(seconds: 2));
        final status = await _run(['status', '--json']);
        if (status.stdout.contains('"running"')) break;
        if (DateTime.now().isAfter(deadline)) {
          fail('App never reached running state. Last status: ${status.stdout}');
        }
      }

      // Hot reload
      final reload = await _run(['reload', '--json']);
      expect(reload.exitCode, 0, reason: 'reload failed: ${reload.stderr}');
      expect(reload.stdout, contains('"success":true'));

      // Hot restart
      final restart = await _run(['restart', '--json']);
      expect(restart.exitCode, 0, reason: 'restart failed: ${restart.stderr}');
      expect(restart.stdout, contains('"success":true'));

      // Logs
      final logs = await _run(['logs', '--json', '--lines', '10']);
      expect(logs.exitCode, 0);
      expect(logs.stdout, contains('"lines"'));

      // Widget tree
      final widgets = await _run(['inspect', 'widgets', '--json']);
      expect(widgets.exitCode, 0, reason: 'inspect widgets failed: ${widgets.stderr}');

      // Memory
      final memory = await _run(['inspect', 'memory', '--json']);
      expect(memory.exitCode, 0);
      expect(memory.stdout, contains('heapUsage'));

      // Screenshot
      final screenshot = await _run(['screenshot', '--out', '/tmp/flutterctl_test.png']);
      expect(screenshot.exitCode, 0);
      expect(File('/tmp/flutterctl_test.png').existsSync(), true);

      // Stop
      final stop = await _run(['stop']);
      expect(stop.exitCode, 0, reason: 'stop failed: ${stop.stderr}');
    });

    test('commands return exit code 2 when manager not running', () async {
      final reload = await _run(['reload']);
      expect(reload.exitCode, 2, reason: 'Expected exit code 2, got ${reload.exitCode}: ${reload.stderr}');
      expect(reload.stderr, contains('not running'));

      final status = await _run(['status']);
      expect(status.exitCode, 2);
    });
  });
}

Future<ProcessResult> _run(
  List<String> args, {
  bool expectFailure = false,
}) async {
  // Use the compiled binary from the project root
  final binary = '${Directory.current.path}/flutterctl';
  if (!File(binary).existsSync()) {
    throw StateError('flutterctl binary not found at $binary. Run: dart compile exe bin/flutterctl.dart -o flutterctl');
  }
  return Process.run(binary, args);
}
