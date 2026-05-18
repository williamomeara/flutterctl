@Tags(['integration'])
library;

import 'dart:convert';
import 'dart:io';
import 'package:test/test.dart';

// Smoke test for the actual stdio MCP server `run()` loop.
// Regression for: `stdin.listen(...)` + `stdin.drain()` raised
// `Bad state: Stream has already been listened to.` on first request.
void main() {
  test('mcp-server initialize round-trip via stdio', () async {
    final proc = await Process.start(
      Platform.executable,
      ['run', 'bin/flutterctl.dart', 'mcp-server'],
    );

    final stdoutLines = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .asBroadcastStream();
    final firstLine = stdoutLines.first;

    proc.stdin.writeln(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': {
          'protocolVersion': '2024-11-05',
          'capabilities': {},
          'clientInfo': {'name': 'smoke', 'version': '0'},
        },
      }),
    );
    await proc.stdin.flush();

    final line = await firstLine.timeout(const Duration(seconds: 30));
    final resp = jsonDecode(line) as Map<String, dynamic>;
    expect(resp['jsonrpc'], '2.0');
    expect(resp['id'], 1);
    expect((resp['result'] as Map)['serverInfo']['name'], 'flutterctl');

    await proc.stdin.close();
    final code = await proc.exitCode.timeout(const Duration(seconds: 10));
    expect(
      code,
      0,
      reason: 'mcp-server should exit cleanly on stdin close',
    );
  }, timeout: const Timeout(Duration(seconds: 60)),);
}
