import 'package:test/test.dart';
import 'package:flutterctl/src/socket/protocol.dart';

void main() {
  group('SocketRequest', () {
    test('serialises to JSON', () {
      final req = SocketRequest(
        id: 'abc-123',
        command: CommandType.reload,
        params: {},
      );
      final json = req.toJson();
      expect(json['id'], 'abc-123');
      expect(json['command'], 'reload');
      expect(json['params'], isEmpty);
    });

    test('deserialises from JSON', () {
      final req = SocketRequest.fromJson({
        'id': 'xyz',
        'command': 'restart',
        'params': {'fullRestart': true},
      });
      expect(req.command, CommandType.restart);
      expect(req.params['fullRestart'], true);
    });
  });

  group('SocketResponse', () {
    test('success response round-trips', () {
      final res = SocketResponse(
        id: 'abc-123',
        success: true,
        data: {'reloadTime': 342},
        exitCode: 0,
      );
      final json = res.toJson();
      final decoded = SocketResponse.fromJson(json);
      expect(decoded.success, true);
      expect((decoded.data as Map)['reloadTime'], 342);
      expect(decoded.exitCode, 0);
    });

    test('error response round-trips', () {
      final res = SocketResponse(
        id: 'abc-123',
        success: false,
        error: 'compile error on line 42',
        exitCode: 1,
      );
      final decoded = SocketResponse.fromJson(res.toJson());
      expect(decoded.success, false);
      expect(decoded.error, contains('compile error'));
    });
  });
}
