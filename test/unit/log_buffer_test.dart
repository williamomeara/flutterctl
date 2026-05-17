import 'package:test/test.dart';
import 'package:flutterctl/src/manager/log_buffer.dart';

void main() {
  group('LogBuffer', () {
    test('stores and retrieves lines', () {
      final buf = LogBuffer(capacity: 100);
      buf.add('line 1');
      buf.add('line 2');
      expect(buf.lines(), ['line 1', 'line 2']);
    });

    test('evicts oldest when capacity exceeded', () {
      final buf = LogBuffer(capacity: 3);
      buf.add('a');
      buf.add('b');
      buf.add('c');
      buf.add('d');
      expect(buf.lines(), ['b', 'c', 'd']);
    });

    test('tail returns last N lines', () {
      final buf = LogBuffer(capacity: 100);
      for (var i = 0; i < 10; i++) {
        buf.add('line $i');
      }
      expect(buf.tail(3), ['line 7', 'line 8', 'line 9']);
    });

    test('stream emits new lines', () async {
      final buf = LogBuffer(capacity: 100);
      final received = <String>[];
      final sub = buf.stream.listen(received.add);
      buf.add('hello');
      buf.add('world');
      await Future.delayed(Duration.zero);
      await sub.cancel();
      expect(received, ['hello', 'world']);
    });

    test('clear empties buffer', () {
      final buf = LogBuffer(capacity: 100);
      buf.add('x');
      buf.clear();
      expect(buf.lines(), isEmpty);
    });
  });
}
