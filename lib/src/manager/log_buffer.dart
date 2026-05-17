import 'dart:async';
import 'dart:collection';

class LogBuffer {
  final int capacity;
  final _queue = Queue<String>();
  final _controller = StreamController<String>.broadcast();

  LogBuffer({required this.capacity});

  void add(String line) {
    if (_queue.length >= capacity) _queue.removeFirst();
    _queue.addLast(line);
    _controller.add(line);
  }

  List<String> lines() => List.unmodifiable(_queue);

  List<String> tail(int n) {
    final all = _queue.toList();
    return all.length <= n ? all : all.sublist(all.length - n);
  }

  Stream<String> get stream => _controller.stream;

  void clear() => _queue.clear();

  void dispose() => _controller.close();
}
