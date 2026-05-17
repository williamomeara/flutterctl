import 'package:test/test.dart';
import 'package:flutterctl/src/mcp/server.dart';

void main() {
  late McpServer server;

  setUp(() {
    server = McpServer();
  });

  Future<Map<String, dynamic>> dispatch(String method, [Map<String, dynamic>? params, int id = 1]) async {
    final req = {'jsonrpc': '2.0', 'id': id, 'method': method, if (params != null) 'params': params};
    final result = await server.dispatch(req);
    return result ?? {};
  }

  test('initialize returns correct protocol version and server info', () async {
    final resp = await dispatch('initialize', {'protocolVersion': '2024-11-05'});
    expect(resp['result']['protocolVersion'], '2024-11-05');
    expect(resp['result']['serverInfo']['name'], 'flutterctl');
    expect(resp['result']['serverInfo']['version'], isA<String>());
    expect(resp['result']['capabilities'], containsPair('tools', anything));
  });

  test('tools/list returns all 14 expected tools', () async {
    final resp = await dispatch('tools/list');
    final tools = (resp['result']['tools'] as List).map((t) => t['name'] as String).toSet();
    expect(
      tools,
      containsAll([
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
      ]),
    );
    expect(tools.length, 14);
  });

  test('each tool has name, description, and inputSchema', () async {
    final resp = await dispatch('tools/list');
    final tools = resp['result']['tools'] as List;
    for (final tool in tools) {
      expect(tool['name'], isA<String>(), reason: 'tool missing name');
      expect(tool['description'], isA<String>(), reason: '${tool['name']} missing description');
      expect(tool['inputSchema'], isA<Map>(), reason: '${tool['name']} missing inputSchema');
      expect((tool['inputSchema'] as Map)['type'], 'object');
    }
  });

  test('unknown method returns JSON-RPC error -32601', () async {
    final resp = await dispatch('unknown/method');
    expect(resp['error']['code'], -32601);
  });

  test('tools/call flutter_reload when manager not running returns helpful text', () async {
    // Manager is not running in test environment — should return graceful text, not throw
    final resp = await dispatch('tools/call', {'name': 'flutter_reload'});
    expect(resp['result']['content'], isA<List>());
    expect((resp['result']['content'] as List).first['text'], contains('not running'));
  });

  test('tools/call with missing name returns error -32602', () async {
    final resp = await dispatch('tools/call', {});
    expect(resp['error']['code'], -32602);
  });

  test('initialized notification returns null (no response)', () async {
    final req = {'jsonrpc': '2.0', 'method': 'initialized'};
    final result = await server.dispatch(req);
    expect(result, isNull);
  });

  group('JSON-RPC envelope', () {
    test('response includes jsonrpc 2.0 field', () async {
      final resp = await dispatch('tools/list');
      expect(resp['jsonrpc'], '2.0');
    });

    test('response echoes request id', () async {
      final resp = await dispatch('tools/list', null, 42);
      expect(resp['id'], 42);
    });

    test('error response includes jsonrpc 2.0 field', () async {
      final resp = await dispatch('unknown/method');
      expect(resp['jsonrpc'], '2.0');
    });

    test('error response echoes request id', () async {
      final resp = await dispatch('unknown/method', null, 99);
      expect(resp['id'], 99);
    });
  });

  group('tool input schemas', () {
    test('flutter_logs has lines integer property', () async {
      final resp = await dispatch('tools/list');
      final tools = resp['result']['tools'] as List;
      final logsTool = tools.firstWhere((t) => t['name'] == 'flutter_logs');
      final props = (logsTool['inputSchema'] as Map)['properties'] as Map;
      expect(props['lines']['type'], 'integer');
    });

    test('flutter_start has device, flavor, dart_define properties', () async {
      final resp = await dispatch('tools/list');
      final tools = resp['result']['tools'] as List;
      final startTool = tools.firstWhere((t) => t['name'] == 'flutter_start');
      final props = (startTool['inputSchema'] as Map)['properties'] as Map;
      expect(props['device']['type'], 'string');
      expect(props['flavor']['type'], 'string');
      expect(props['dart_define']['type'], 'array');
    });

    test('flutter_inspect_eval has expression string property', () async {
      final resp = await dispatch('tools/list');
      final tools = resp['result']['tools'] as List;
      final evalTool = tools.firstWhere((t) => t['name'] == 'flutter_inspect_eval');
      final props = (evalTool['inputSchema'] as Map)['properties'] as Map;
      expect(props['expression']['type'], 'string');
    });

    test('all tools have required field as empty list', () async {
      final resp = await dispatch('tools/list');
      final tools = resp['result']['tools'] as List;
      for (final tool in tools) {
        final schema = tool['inputSchema'] as Map;
        expect(schema['required'], isEmpty, reason: '${tool['name']} required should be empty');
      }
    });
  });

  group('tools/call graceful handling', () {
    test('flutter_stop when manager not running returns helpful text', () async {
      final resp = await dispatch('tools/call', {'name': 'flutter_stop'});
      expect(resp['result']['content'], isA<List>());
      expect((resp['result']['content'] as List).first['text'], contains('not running'));
    });

    test('flutter_status when manager not running returns helpful text', () async {
      final resp = await dispatch('tools/call', {'name': 'flutter_status'});
      expect(resp['result']['content'], isA<List>());
      expect((resp['result']['content'] as List).first['text'], contains('not running'));
    });

    test('flutter_screenshot when manager not running returns helpful text', () async {
      final resp = await dispatch('tools/call', {'name': 'flutter_screenshot'});
      expect(resp['result']['content'], isA<List>());
      expect((resp['result']['content'] as List).first['text'], contains('not running'));
    });

    test('unknown tool name returns error -32602', () async {
      final resp = await dispatch('tools/call', {'name': 'flutter_nonexistent'});
      expect(resp['error']['code'], -32602);
    });

    test('tool result content is list with type text', () async {
      final resp = await dispatch('tools/call', {'name': 'flutter_reload'});
      final content = resp['result']['content'] as List;
      expect(content, isNotEmpty);
      expect(content.first['type'], 'text');
      expect(content.first['text'], isA<String>());
    });
  });
}
