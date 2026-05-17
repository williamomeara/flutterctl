import 'dart:async';
import 'dart:convert';
import 'dart:io';

sealed class DaemonMessage {
  static DaemonMessage parse(String line) {
    final trimmed = line.trim();
    if (!trimmed.startsWith('[')) throw FormatException('Not a daemon message: $line');
    final list = jsonDecode(trimmed) as List<dynamic>;
    final map = list.first as Map<String, dynamic>;
    if (map.containsKey('event')) {
      return DaemonEvent(
        type: map['event'] as String,
        params: (map['params'] as Map?)?.cast<String, dynamic>() ?? {},
      );
    }
    if (map.containsKey('id')) {
      return DaemonResponse(
        id: map['id'] as int,
        result: (map['result'] as Map?)?.cast<String, dynamic>() ?? {},
        error: (map['error'] as Map?)?.cast<String, dynamic>(),
      );
    }
    throw FormatException('Unknown daemon message: $line');
  }
}

class DaemonEvent extends DaemonMessage {
  final String type;
  final Map<String, dynamic> params;
  DaemonEvent({required this.type, required this.params});
}

class DaemonResponse extends DaemonMessage {
  final int id;
  final Map<String, dynamic> result;
  final Map<String, dynamic>? error;
  DaemonResponse({required this.id, required this.result, this.error});
}

class DaemonClient {
  final Process _process;
  final _events = StreamController<DaemonEvent>.broadcast();
  final _pendingRequests = <int, Completer<DaemonResponse>>{};
  int _nextId = 1;

  DaemonClient._(this._process) {
    _process.stdout
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_handleLine, onDone: _events.close);
  }

  static Future<DaemonClient> start(String flutterPath, List<String> args) async {
    final process = await Process.start(
      flutterPath,
      ['run', '--machine', ...args],
      environment: {...Platform.environment, 'TERM': 'dumb'},
    );
    return DaemonClient._(process);
  }

  static String buildCommand({
    required int id,
    required String method,
    required Map<String, dynamic> params,
  }) =>
      jsonEncode([{'id': id, 'method': method, 'params': params}]);

  void _handleLine(String line) {
    try {
      final msg = DaemonMessage.parse(line);
      if (msg is DaemonEvent) {
        _events.add(msg);
      } else if (msg is DaemonResponse) {
        _pendingRequests.remove(msg.id)?.complete(msg);
      }
    } on FormatException {
      // non-daemon stdout lines (e.g. compiler output) — ignore
    }
  }

  Stream<DaemonEvent> get events => _events.stream;

  Stream<List<int>> get stderrStream => _process.stderr;

  Future<DaemonResponse> send({
    required String method,
    required Map<String, dynamic> params,
    Duration timeout = const Duration(seconds: 30),
  }) {
    final id = _nextId++;
    final completer = Completer<DaemonResponse>();
    _pendingRequests[id] = completer;
    _process.stdin.writeln(buildCommand(id: id, method: method, params: params));
    return completer.future.timeout(timeout, onTimeout: () {
      _pendingRequests.remove(id);
      throw TimeoutException('Daemon command timed out: $method');
    },);
  }

  Future<void> kill() async {
    _process.kill();
    await _process.exitCode;
  }
}
