import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class McpServer {
  static const _protocolVersion = '2024-11-05';
  static const _serverName = 'flutterctl';
  static const _serverVersion = '0.1.0';

  final _tools = <Map<String, dynamic>>[
    _tool('flutter_start', 'Launch Flutter in daemon mode. Accepts optional: device (string), flavor (string), dart_define (list of strings).', {
      'device': {'type': 'string', 'description': 'Target device ID'},
      'flavor': {'type': 'string', 'description': 'Build flavor'},
      'dart_define': {'type': 'array', 'items': {'type': 'string'}, 'description': 'Dart defines'},
    }),
    _tool('flutter_stop', 'Stop the Flutter app and flutterctl manager.', {}),
    _tool('flutter_reload', 'Hot reload — applies code changes while preserving app state.', {}),
    _tool('flutter_restart', 'Full hot restart — resets app state completely.', {}),
    _tool('flutter_status', 'Get manager status: running state, device, uptime, VM connection.', {}),
    _tool('flutter_logs', 'Get recent log lines from the running Flutter app.', {
      'lines': {'type': 'integer', 'description': 'Number of lines to return (default: 100)'},
    }),
    _tool('flutter_screenshot', 'Capture a screenshot of the running Flutter app. Returns base64-encoded PNG.', {}),
    _tool('flutter_devtools', 'Launch Flutter DevTools and return the URL.', {}),
    _tool('flutter_inspect_widgets', 'Get the full widget tree as structured JSON.', {}),
    _tool('flutter_inspect_memory', 'Get heap memory usage and allocation profile.', {}),
    _tool('flutter_inspect_cpu', 'Get CPU sample profile data.', {}),
    _tool('flutter_inspect_performance', 'Get frame timing and performance timeline data.', {}),
    _tool('flutter_inspect_errors', 'Get recent errors and exceptions from the app logs.', {}),
    _tool('flutter_inspect_eval', 'Evaluate a Dart expression in the running isolate.', {
      'expression': {'type': 'string', 'description': 'Dart expression to evaluate'},
    }),
  ];

  static Map<String, dynamic> _tool(
    String name,
    String description,
    Map<String, dynamic> properties,
  ) =>
      {
        'name': name,
        'description': description,
        'inputSchema': {
          'type': 'object',
          'properties': properties,
          'required': <String>[],
        },
      };

  Future<void> run() async {
    stdin
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_handleLine);

    // Keep alive until stdin closes
    await stdin.drain<void>();
  }

  void _handleLine(String line) async {
    if (line.trim().isEmpty) return;
    try {
      final request = jsonDecode(line) as Map<String, dynamic>;
      final response = await dispatch(request);
      if (response != null) {
        stdout.writeln(jsonEncode(response));
      }
    } catch (e) {
      stdout.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': null,
          'error': {'code': -32700, 'message': 'Parse error: $e'},
        }),
      );
    }
  }

  Future<Map<String, dynamic>?> dispatch(Map<String, dynamic> req) async {
    final id = req['id'];
    final method = req['method'] as String?;

    if (method == null) return null; // notification

    Map<String, dynamic> result;
    try {
      result = switch (method) {
        'initialize' => _handleInitialize(req['params'] as Map<String, dynamic>? ?? {}),
        'initialized' => <String, dynamic>{},
        'tools/list' => {'tools': _tools},
        'tools/call' => await _handleToolCall(req['params'] as Map<String, dynamic>? ?? {}),
        _ => throw McpError(-32601, 'Method not found: $method'),
      };
    } on McpError catch (e) {
      return {'jsonrpc': '2.0', 'id': id, 'error': {'code': e.code, 'message': e.message}};
    } catch (e) {
      return {'jsonrpc': '2.0', 'id': id, 'error': {'code': -32603, 'message': e.toString()}};
    }

    if (method == 'initialized') return null;
    return {'jsonrpc': '2.0', 'id': id, 'result': result};
  }

  Map<String, dynamic> _handleInitialize(Map<String, dynamic> params) => {
        'protocolVersion': _protocolVersion,
        'capabilities': {'tools': {}},
        'serverInfo': {'name': _serverName, 'version': _serverVersion},
      };

  static const _knownTools = {
    'flutter_start',
    'flutter_stop',
    'flutter_reload',
    'flutter_restart',
    'flutter_status',
    'flutter_logs',
    'flutter_screenshot',
    'flutter_devtools',
    'flutter_inspect_widgets',
    'flutter_inspect_memory',
    'flutter_inspect_cpu',
    'flutter_inspect_performance',
    'flutter_inspect_errors',
    'flutter_inspect_eval',
  };

  Future<Map<String, dynamic>> _handleToolCall(Map<String, dynamic> params) async {
    final toolName = params['name'] as String?;
    final args = (params['arguments'] as Map?)?.cast<String, dynamic>() ?? {};

    if (toolName == null) throw McpError(-32602, 'Missing tool name');
    if (!_knownTools.contains(toolName)) throw McpError(-32602, 'Unknown tool: $toolName');

    if (toolName != 'flutter_start' && !SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      return _textResult('flutterctl is not running. Call flutter_start first.');
    }

    final client = SocketClient(socketPath: ManagerPaths.socketPath);

    switch (toolName) {
      case 'flutter_start':
        return await _startViaProcess(args);
      case 'flutter_stop':
        return _socketResult(await client.send(CommandType.stop));
      case 'flutter_reload':
        return _socketResult(await client.send(CommandType.reload));
      case 'flutter_restart':
        return _socketResult(await client.send(CommandType.restart));
      case 'flutter_status':
        return _socketResult(await client.send(CommandType.status));
      case 'flutter_logs':
        return _socketResult(await client.send(CommandType.logs, params: {'lines': args['lines'] ?? 100}));
      case 'flutter_screenshot':
        return _socketResult(await client.send(CommandType.screenshot));
      case 'flutter_devtools':
        return _socketResult(await client.send(CommandType.devtools));
      case 'flutter_inspect_widgets':
        return _socketResult(await client.send(CommandType.inspectWidgets));
      case 'flutter_inspect_memory':
        return _socketResult(await client.send(CommandType.inspectMemory));
      case 'flutter_inspect_cpu':
        return _socketResult(await client.send(CommandType.inspectCpu));
      case 'flutter_inspect_performance':
        return _socketResult(await client.send(CommandType.inspectPerformance));
      case 'flutter_inspect_errors':
        return _socketResult(await client.send(CommandType.inspectErrors));
      case 'flutter_inspect_eval':
        final expr = args['expression'] as String? ?? '';
        return _socketResult(await client.send(CommandType.inspectEval, params: {'expression': expr}));
      default:
        throw McpError(-32602, 'Unknown tool: $toolName');
    }
  }

  Future<Map<String, dynamic>> _startViaProcess(Map<String, dynamic> args) async {
    if (SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      return _textResult('flutterctl is already running.');
    }
    ManagerPaths.ensureDir();
    final exe = Platform.resolvedExecutable;
    final flutterArgs = <String>[];
    if (args['device'] != null) flutterArgs.addAll(['-d', args['device'] as String]);
    if (args['flavor'] != null) flutterArgs.addAll(['--flavor', args['flavor'] as String]);
    for (final d in (args['dart_define'] as List? ?? [])) {
      flutterArgs.addAll(['--dart-define', d as String]);
    }
    await Process.start(
      exe,
      ['_manager', ...flutterArgs.map((a) => '--flutter-args=$a')],
      mode: ProcessStartMode.detached,
    );
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      if (DateTime.now().isAfter(deadline)) {
        return _textResult('Timeout waiting for flutterctl manager to start');
      }
      await Future.delayed(const Duration(milliseconds: 200));
    }
    return _textResult('flutterctl started. Call flutter_status to check progress.');
  }

  Map<String, dynamic> _socketResult(SocketResponse resp) {
    if (!resp.success) {
      return _textResult('Error: ${resp.error}');
    }
    return _textResult(
      resp.data is String ? resp.data as String : jsonEncode(resp.data),
    );
  }

  Map<String, dynamic> _textResult(String text) => {
        'content': [
          {'type': 'text', 'text': text},
        ],
      };
}

class McpError implements Exception {
  final int code;
  final String message;
  McpError(this.code, this.message);
}
