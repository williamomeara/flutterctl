import 'dart:io';
import 'package:test/test.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';
import 'package:flutterctl/src/socket/server.dart';
import 'package:path/path.dart' as p;

void main() {
  late SocketServer server;
  late SocketClient client;
  late String testSocketPath;

  setUp(() async {
    testSocketPath = p.join(
      Directory.systemTemp.path,
      'flutterctl_test_${DateTime.now().millisecondsSinceEpoch}.sock',
    );
    server = SocketServer(
      socketPath: testSocketPath,
      handler: (req) async => SocketResponse(
        id: req.id,
        success: true,
        data: {'echo': req.command.name},
        exitCode: ExitCode.success,
      ),
    );
    await server.start();
    client = SocketClient(socketPath: testSocketPath);
  });

  tearDown(() async => server.stop());

  test('client sends request and receives response', () async {
    final response = await client.send(CommandType.reload);
    expect(response.success, true);
    expect((response.data as Map)['echo'], 'reload');
  });

  test('multiple concurrent clients work', () async {
    final futures = List.generate(
      5,
      (_) => client.send(CommandType.status),
    );
    final results = await Future.wait(futures);
    expect(results.every((r) => r.success), true);
  });
}
