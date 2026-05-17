import 'package:test/test.dart';
import 'package:flutterctl/src/manager/daemon_client.dart';

void main() {
  group('DaemonMessage parsing', () {
    test('parses app.debugPort event', () {
      const raw = '[{"event":"app.debugPort","params":{"appId":"test_app","wsUri":"ws://127.0.0.1:1234/abc=/ws"}}]';
      final msg = DaemonMessage.parse(raw);
      expect(msg, isA<DaemonEvent>());
      final event = msg as DaemonEvent;
      expect(event.type, 'app.debugPort');
      expect(event.params['wsUri'], 'ws://127.0.0.1:1234/abc=/ws');
    });

    test('parses app.started event', () {
      const raw = '[{"event":"app.started","params":{"appId":"test_app","deviceId":"emulator-1234"}}]';
      final msg = DaemonMessage.parse(raw);
      expect(msg, isA<DaemonEvent>());
    });

    test('parses success response', () {
      const raw = '[{"id":1,"result":{"code":0,"reloadTime":342}}]';
      final msg = DaemonMessage.parse(raw);
      expect(msg, isA<DaemonResponse>());
      final resp = msg as DaemonResponse;
      expect(resp.id, 1);
      expect(resp.result['reloadTime'], 342);
    });

    test('parses error response', () {
      const raw = '[{"id":2,"error":{"code":100,"message":"compile error"}}]';
      final msg = DaemonMessage.parse(raw);
      expect(msg, isA<DaemonResponse>());
      final resp = msg as DaemonResponse;
      expect(resp.error, isNotNull);
      expect(resp.error!['message'], contains('compile error'));
    });

    test('ignores non-JSON lines', () {
      expect(() => DaemonMessage.parse('Observatory listening on...'), throwsA(isA<FormatException>()));
    });

    test('builds restart command JSON', () {
      final cmd = DaemonClient.buildCommand(
        id: 1,
        method: 'app.restart',
        params: {'appId': 'test_app', 'fullRestart': false},
      );
      expect(cmd, contains('"method":"app.restart"'));
      expect(cmd, contains('"fullRestart":false'));
    });
  });
}
