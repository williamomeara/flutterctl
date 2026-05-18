# flutterctl Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `flutterctl` — a Dart CLI tool + MCP server that gives AI agents and CI pipelines full programmatic control over a running Flutter development session with zero app modification required.

**Architecture:** A background manager process spawns `flutter run --machine` (daemon JSON-RPC over stdin/stdout) and simultaneously connects to the DDS WebSocket (via `vm_service` package) for deep inspection. Client CLI commands and the MCP server communicate with the manager over a Unix domain socket at `~/.flutterctl/daemon.sock`. Two channels, one manager: daemon for lifecycle, VM service for everything else.

**Tech Stack:** Dart 3.4+, `vm_service` 15.x, `dds_service_extensions` 2.x, `args` 2.x, `path` 1.x, `uuid` 4.x, `test` 1.x

---

## File Map

```
flutterctl/
├── bin/
│   └── flutterctl.dart              # entry point — CommandRunner wiring
├── lib/
│   └── src/
│       ├── paths.dart               # ~/.flutterctl/* path constants
│       ├── exit_codes.dart          # exit code constants
│       ├── output.dart              # human vs --json output formatting
│       ├── socket/
│       │   ├── protocol.dart        # SocketRequest / SocketResponse types
│       │   ├── server.dart          # Unix socket server (manager side)
│       │   └── client.dart          # Unix socket client (command side)
│       ├── manager/
│       │   ├── manager.dart         # top-level orchestrator, state machine
│       │   ├── daemon_client.dart   # flutter run --machine JSON-RPC
│       │   ├── vm_client.dart       # DDS WebSocket via vm_service
│       │   └── log_buffer.dart      # circular 10k-line log buffer
│       ├── commands/
│       │   ├── start.dart
│       │   ├── stop.dart
│       │   ├── reload.dart
│       │   ├── restart.dart
│       │   ├── status.dart
│       │   ├── devtools.dart
│       │   ├── logs.dart
│       │   ├── screenshot.dart
│       │   ├── inspect.dart         # 'inspect' subcommand runner
│       │   └── manager_command.dart # internal '_manager' subcommand
│       └── mcp/
│           └── server.dart          # stdio MCP server
├── test/
│   ├── unit/
│   │   ├── protocol_test.dart
│   │   ├── log_buffer_test.dart
│   │   └── daemon_client_test.dart
│   ├── integration/
│   │   ├── fixtures/
│   │   │   └── test_app/
│   │   │       ├── lib/main.dart
│   │   │       └── pubspec.yaml
│   │   └── flutterctl_integration_test.dart
│   └── mcp/
│       └── mcp_conformance_test.dart
├── pubspec.yaml
├── analysis_options.yaml
├── README.md
└── CHANGELOG.md
```

---

## Task 1: Project Scaffold

**Files:**
- Create: `pubspec.yaml`
- Create: `analysis_options.yaml`
- Create: `bin/flutterctl.dart`
- Create: `lib/src/exit_codes.dart`
- Create: `lib/src/paths.dart`
- Create: `lib/src/output.dart`

- [ ] **Step 1: Initialise the Dart project**

```bash
cd /Users/williamomeara/Dev/Projects/flutter-cli
dart create --no-pub --template=console . --force
```

Expected: creates `bin/flutterctl.dart`, `pubspec.yaml`, `analysis_options.yaml`

- [ ] **Step 2: Replace `pubspec.yaml`**

```yaml
name: flutterctl
description: Programmatic Flutter development control for AI agents, CI, and automation.
version: 0.1.0
repository: https://github.com/williamomeara/flutterctl

environment:
  sdk: '>=3.4.0 <4.0.0'

executables:
  flutterctl:

dependencies:
  args: ^2.5.0
  vm_service: ^15.2.0
  dds_service_extensions: ^2.1.0
  path: ^1.9.0
  uuid: ^4.5.0

dev_dependencies:
  test: ^1.25.0
  lints: ^4.0.0
```

- [ ] **Step 3: Replace `analysis_options.yaml`**

```yaml
include: package:lints/recommended.yaml

linter:
  rules:
    - prefer_single_quotes
    - require_trailing_commas
    - avoid_print
```

- [ ] **Step 4: Create `lib/src/exit_codes.dart`**

```dart
abstract final class ExitCode {
  static const int success = 0;
  static const int flutterError = 1;
  static const int managerNotRunning = 2;
  static const int timeout = 3;
  static const int internalError = 4;
}
```

- [ ] **Step 5: Create `lib/src/paths.dart`**

```dart
import 'dart:io';
import 'package:path/path.dart' as p;

abstract final class ManagerPaths {
  static String get home {
    final home = Platform.environment['HOME'];
    if (home == null) throw StateError('HOME environment variable not set');
    return home;
  }

  static String get dir => p.join(home, '.flutterctl');
  static String get socketPath => p.join(dir, 'daemon.sock');
  static String get pidFile => p.join(dir, 'manager.pid');
  static String get logDir => p.join(dir, 'logs');

  static void ensureDir() => Directory(dir).createSync(recursive: true);
}
```

- [ ] **Step 6: Create `lib/src/output.dart`**

```dart
import 'dart:convert';
import 'dart:io';

class Output {
  final bool json;

  const Output({required this.json});

  void success(String message, {dynamic data}) {
    if (json) {
      stdout.writeln(jsonEncode({'success': true, 'message': message, if (data != null) 'data': data}));
    } else {
      stdout.writeln(message);
    }
  }

  void error(String message, {int exitCode = 1}) {
    if (json) {
      stderr.writeln(jsonEncode({'success': false, 'error': message, 'exitCode': exitCode}));
    } else {
      stderr.writeln('Error: $message');
    }
    exit(exitCode);
  }

  void data(dynamic value) {
    if (json) {
      stdout.writeln(jsonEncode(value));
    } else {
      stdout.writeln(value is String ? value : const JsonEncoder.withIndent('  ').convert(value));
    }
  }
}
```

- [ ] **Step 7: Replace `bin/flutterctl.dart`**

```dart
import 'dart:io';
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/commands/start.dart';
import 'package:flutterctl/src/commands/stop.dart';
import 'package:flutterctl/src/commands/reload.dart';
import 'package:flutterctl/src/commands/restart.dart';
import 'package:flutterctl/src/commands/status.dart';
import 'package:flutterctl/src/commands/devtools.dart';
import 'package:flutterctl/src/commands/logs.dart';
import 'package:flutterctl/src/commands/screenshot.dart';
import 'package:flutterctl/src/commands/inspect.dart';
import 'package:flutterctl/src/commands/manager_command.dart';

void main(List<String> args) async {
  final runner = CommandRunner<void>(
    'flutterctl',
    'Programmatic Flutter development control for AI agents and automation.',
  )
    ..addCommand(StartCommand())
    ..addCommand(StopCommand())
    ..addCommand(ReloadCommand())
    ..addCommand(RestartCommand())
    ..addCommand(StatusCommand())
    ..addCommand(DevtoolsCommand())
    ..addCommand(LogsCommand())
    ..addCommand(ScreenshotCommand())
    ..addCommand(InspectCommand())
    ..addCommand(ManagerCommand()); // internal, hidden

  try {
    await runner.run(args);
  } on UsageException catch (e) {
    stderr.writeln(e.message);
    exit(64);
  }
}
```

- [ ] **Step 8: Install dependencies**

```bash
cd /Users/williamomeara/Dev/Projects/flutter-cli
dart pub get
```

Expected: `Resolving dependencies... Got dependencies!`

- [ ] **Step 9: Verify project compiles**

Create stub files for every import in `bin/flutterctl.dart` so it compiles. Create each of these with an empty class:

`lib/src/commands/start.dart`:
```dart
import 'package:args/command_runner.dart';
class StartCommand extends Command<void> {
  @override String get name => 'start';
  @override String get description => 'Start Flutter in daemon mode.';
  @override Future<void> run() async {}
}
```

Repeat for `stop.dart`, `reload.dart`, `restart.dart`, `status.dart`, `devtools.dart`, `logs.dart`, `screenshot.dart`, `manager_command.dart`.

For `inspect.dart`:
```dart
import 'package:args/command_runner.dart';
class InspectCommand extends Command<void> {
  @override String get name => 'inspect';
  @override String get description => 'Inspect the running Flutter app.';
  @override Future<void> run() async {}
}
```

Then run:
```bash
dart compile exe bin/flutterctl.dart -o /tmp/flutterctl_test
```

Expected: `Generated: /tmp/flutterctl_test`

- [ ] **Step 10: Commit**

```bash
cd /Users/williamomeara/Dev/Projects/flutter-cli
git init
git add pubspec.yaml analysis_options.yaml bin/ lib/
git commit -m "feat: scaffold flutterctl Dart project"
```

---

## Task 2: Socket IPC Protocol

**Files:**
- Create: `lib/src/socket/protocol.dart`
- Create: `test/unit/protocol_test.dart`

- [ ] **Step 1: Write the failing tests**

Create `test/unit/protocol_test.dart`:

```dart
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
```

- [ ] **Step 2: Run test to verify it fails**

```bash
cd /Users/williamomeara/Dev/Projects/flutter-cli
dart test test/unit/protocol_test.dart
```

Expected: FAIL — `protocol.dart` does not exist

- [ ] **Step 3: Create `lib/src/socket/protocol.dart`**

```dart
enum CommandType {
  reload,
  restart,
  stop,
  status,
  logs,
  screenshot,
  devtools,
  inspectWidgets,
  inspectMemory,
  inspectCpu,
  inspectPerformance,
  inspectErrors,
  inspectEval,
}

class SocketRequest {
  final String id;
  final CommandType command;
  final Map<String, dynamic> params;

  const SocketRequest({
    required this.id,
    required this.command,
    this.params = const {},
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'command': command.name,
        'params': params,
      };

  factory SocketRequest.fromJson(Map<String, dynamic> json) => SocketRequest(
        id: json['id'] as String,
        command: CommandType.values.byName(json['command'] as String),
        params: (json['params'] as Map?)?.cast<String, dynamic>() ?? {},
      );
}

class SocketResponse {
  final String id;
  final bool success;
  final dynamic data;
  final String? error;
  final int exitCode;

  const SocketResponse({
    required this.id,
    required this.success,
    this.data,
    this.error,
    required this.exitCode,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'success': success,
        if (data != null) 'data': data,
        if (error != null) 'error': error,
        'exitCode': exitCode,
      };

  factory SocketResponse.fromJson(Map<String, dynamic> json) => SocketResponse(
        id: json['id'] as String,
        success: json['success'] as bool,
        data: json['data'],
        error: json['error'] as String?,
        exitCode: json['exitCode'] as int,
      );
}
```

- [ ] **Step 4: Run tests to verify they pass**

```bash
dart test test/unit/protocol_test.dart
```

Expected: All tests pass

- [ ] **Step 5: Commit**

```bash
git add lib/src/socket/protocol.dart test/unit/protocol_test.dart
git commit -m "feat: add socket IPC protocol types"
```

---

## Task 3: Unix Socket Server & Client

**Files:**
- Create: `lib/src/socket/server.dart`
- Create: `lib/src/socket/client.dart`

- [ ] **Step 1: Create `lib/src/socket/server.dart`**

```dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutterctl/src/socket/protocol.dart';

typedef RequestHandler = Future<SocketResponse> Function(SocketRequest request);

class SocketServer {
  final String socketPath;
  final RequestHandler handler;
  ServerSocket? _server;

  SocketServer({required this.socketPath, required this.handler});

  Future<void> start() async {
    final file = File(socketPath);
    if (file.existsSync()) file.deleteSync();
    _server = await ServerSocket.bind(
      InternetAddress(socketPath, type: InternetAddressType.unix),
      0,
    );
    _server!.listen(_handleConnection);
  }

  void _handleConnection(Socket socket) {
    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) async {
      try {
        final request = SocketRequest.fromJson(
          jsonDecode(line) as Map<String, dynamic>,
        );
        final response = await handler(request);
        socket.writeln(jsonEncode(response.toJson()));
      } catch (e) {
        socket.writeln(jsonEncode({
          'id': 'unknown',
          'success': false,
          'error': e.toString(),
          'exitCode': 4,
        }));
      }
    }, onDone: socket.destroy);
  }

  Future<void> stop() async {
    await _server?.close();
    final file = File(socketPath);
    if (file.existsSync()) file.deleteSync();
  }
}
```

- [ ] **Step 2: Create `lib/src/socket/client.dart`**

```dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/socket/protocol.dart';
import 'package:uuid/uuid.dart';

class SocketClient {
  final String socketPath;
  static const _timeout = Duration(seconds: 30);
  static const _uuid = Uuid();

  SocketClient({required this.socketPath});

  Future<SocketResponse> send(
    CommandType command, {
    Map<String, dynamic> params = const {},
  }) async {
    final socket = await Socket.connect(
      InternetAddress(socketPath, type: InternetAddressType.unix),
      0,
    ).timeout(
      _timeout,
      onTimeout: () => throw TimeoutException(
        'Timeout connecting to flutterctl manager',
        _timeout,
      ),
    );

    final request = SocketRequest(
      id: _uuid.v4(),
      command: command,
      params: params,
    );

    final completer = Completer<SocketResponse>();

    socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
      (line) {
        if (!completer.isCompleted) {
          try {
            completer.complete(
              SocketResponse.fromJson(jsonDecode(line) as Map<String, dynamic>),
            );
          } catch (e) {
            completer.completeError(e);
          }
        }
      },
      onError: completer.completeError,
    );

    socket.writeln(jsonEncode(request.toJson()));

    try {
      return await completer.future.timeout(_timeout, onTimeout: () {
        throw TimeoutException('Timeout waiting for manager response', _timeout);
      });
    } finally {
      await socket.close();
    }
  }

  static bool isManagerRunning(String socketPath) =>
      File(socketPath).existsSync();
}
```

- [ ] **Step 3: Write a round-trip smoke test**

Add to a new file `test/unit/socket_test.dart`:

```dart
import 'dart:async';
import 'package:test/test.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';
import 'package:flutterctl/src/socket/server.dart';
import 'package:path/path.dart' as p;
import 'dart:io';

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
```

- [ ] **Step 4: Run socket tests**

```bash
dart test test/unit/socket_test.dart
```

Expected: All tests pass

- [ ] **Step 5: Commit**

```bash
git add lib/src/socket/ test/unit/socket_test.dart
git commit -m "feat: add Unix socket server and client"
```

---

## Task 4: Log Buffer

**Files:**
- Create: `lib/src/manager/log_buffer.dart`
- Create: `test/unit/log_buffer_test.dart`

- [ ] **Step 1: Write failing tests**

```dart
// test/unit/log_buffer_test.dart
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
      for (var i = 0; i < 10; i++) buf.add('line $i');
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
```

- [ ] **Step 2: Run to verify failure**

```bash
dart test test/unit/log_buffer_test.dart
```

Expected: FAIL

- [ ] **Step 3: Create `lib/src/manager/log_buffer.dart`**

```dart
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
```

- [ ] **Step 4: Run tests**

```bash
dart test test/unit/log_buffer_test.dart
```

Expected: All pass

- [ ] **Step 5: Commit**

```bash
git add lib/src/manager/log_buffer.dart test/unit/log_buffer_test.dart
git commit -m "feat: add circular log buffer"
```

---

## Task 5: Flutter Daemon Client

**Files:**
- Create: `lib/src/manager/daemon_client.dart`
- Create: `test/unit/daemon_client_test.dart`

- [ ] **Step 1: Write failing tests**

```dart
// test/unit/daemon_client_test.dart
import 'dart:async';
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
```

- [ ] **Step 2: Run to verify failure**

```bash
dart test test/unit/daemon_client_test.dart
```

Expected: FAIL

- [ ] **Step 3: Create `lib/src/manager/daemon_client.dart`**

```dart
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
    });
  }

  Future<void> kill() async {
    _process.kill();
    await _process.exitCode;
  }
}
```

- [ ] **Step 4: Run tests**

```bash
dart test test/unit/daemon_client_test.dart
```

Expected: All pass

- [ ] **Step 5: Commit**

```bash
git add lib/src/manager/daemon_client.dart test/unit/daemon_client_test.dart
git commit -m "feat: add Flutter daemon client (flutter run --machine protocol)"
```

---

## Task 6: VM Service Client

**Files:**
- Create: `lib/src/manager/vm_client.dart`

- [ ] **Step 1: Create `lib/src/manager/vm_client.dart`**

```dart
import 'dart:async';
import 'dart:convert';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';
import 'package:dds_service_extensions/dds_service_extensions.dart';

class VmClient {
  final VmService _service;
  final String _isolateId;

  VmClient._(this._service, this._isolateId);

  static Future<VmClient> connect(String wsUri) async {
    final service = await vmServiceConnectUri(wsUri);
    // Enable structured errors and subscribe to log streams
    await service.streamListen(EventStreams.kLogging);
    await service.streamListen(EventStreams.kStderr);
    await service.streamListen(EventStreams.kExtension);
    await service.streamListen(EventStreams.kDebug);

    // Get main isolate ID
    final vm = await service.getVM();
    final isolateRef = vm.isolates?.first;
    if (isolateRef == null) throw StateError('No isolates found in VM');
    final isolateId = isolateRef.id!;

    // Enable structured errors
    await service.callServiceExtension(
      'ext.flutter.inspector.structuredErrors',
      isolateId: isolateId,
      args: {'enabled': 'true'},
    );

    // Set generous log history size
    await service.setLogHistorySize(100000);

    return VmClient._(service, isolateId);
  }

  Stream<Event> get logStream => _service.onLoggingEvent;
  Stream<Event> get stderrStream => _service.onStderrEvent;
  Stream<Event> get extensionStream => _service.onExtensionEvent;
  Stream<Event> get debugStream => _service.onDebugEvent;

  Future<Map<String, dynamic>> getWidgetTree() async {
    final result = await _service.callServiceExtension(
      'ext.flutter.inspector.getRootWidgetSummaryTree',
      isolateId: _isolateId,
      args: {'groupName': 'flutterctl'},
    );
    return result.json ?? {};
  }

  Future<Map<String, dynamic>> getMemory() async {
    final usage = await _service.getMemoryUsage(_isolateId);
    final profile = await _service.getAllocationProfile(_isolateId);
    return {
      'externalUsage': usage.externalUsage,
      'heapCapacity': usage.heapCapacity,
      'heapUsage': usage.heapUsage,
      'memberCount': profile.members?.length ?? 0,
    };
  }

  Future<Map<String, dynamic>> getCpuSamples() async {
    final vm = await _service.getVM();
    final now = vm.pid!; // use as rough timestamp proxy
    final samples = await _service.getCpuSamples(
      _isolateId,
      0,
      DateTime.now().microsecondsSinceEpoch,
    );
    return {
      'sampleCount': samples.sampleCount ?? 0,
      'samplePeriod': samples.samplePeriod ?? 0,
      'stackDepth': samples.stackDepth ?? 0,
    };
  }

  Future<Map<String, dynamic>> getPerformance() async {
    final flags = await _service.getVMTimelineFlags();
    final timeline = await _service.getVMTimeline();
    final frames = timeline.traceEvents
            ?.where((e) => e.json?['name'] == 'Frame')
            .map((e) => e.json)
            .toList() ??
        [];
    return {
      'recordedStreams': flags.recordedStreams,
      'frameCount': frames.length,
      'frames': frames.take(20).toList(),
    };
  }

  Future<Uint8List> screenshot() async {
    final result = await _service.callServiceExtension(
      '_flutter.screenshot',
      isolateId: _isolateId,
    );
    final base64Data = result.json?['screenshot'] as String?;
    if (base64Data == null) throw StateError('Screenshot returned no data');
    return base64Decode(base64Data);
  }

  Future<dynamic> evaluate(String expression) async {
    final result = await _service.evaluate(_isolateId, _isolateId, expression);
    if (result is ErrorRef) throw StateError('Eval error: ${result.message}');
    if (result is InstanceRef) return result.valueAsString ?? result.kind;
    return result.toString();
  }

  Future<void> dispose() async {
    await _service.dispose();
  }
}
```

- [ ] **Step 2: Verify it compiles**

```bash
dart analyze lib/src/manager/vm_client.dart
```

Expected: No errors. (Tests for this class require a live Flutter app — covered in Task 11 integration tests.)

- [ ] **Step 3: Fix the `getCpuSamples` timestamp (minor correction)**

The `now` variable in `getCpuSamples` is incorrectly using `vm.pid`. Replace the method body:

```dart
Future<Map<String, dynamic>> getCpuSamples() async {
  final nowMicros = DateTime.now().microsecondsSinceEpoch;
  final samples = await _service.getCpuSamples(
    _isolateId,
    0,
    nowMicros,
  );
  return {
    'sampleCount': samples.sampleCount ?? 0,
    'samplePeriod': samples.samplePeriod ?? 0,
    'stackDepth': samples.stackDepth ?? 0,
  };
}
```

- [ ] **Step 4: Add `dart:typed_data` import for `Uint8List`**

At the top of `vm_client.dart`, add:
```dart
import 'dart:typed_data';
```

- [ ] **Step 5: Re-verify**

```bash
dart analyze lib/src/manager/vm_client.dart
```

Expected: No errors

- [ ] **Step 6: Commit**

```bash
git add lib/src/manager/vm_client.dart
git commit -m "feat: add VM service client (DDS WebSocket)"
```

---

## Task 7: Manager Process

**Files:**
- Create: `lib/src/manager/manager.dart`
- Create: `lib/src/commands/manager_command.dart` (replaces stub)

- [ ] **Step 1: Create `lib/src/manager/manager.dart`**

```dart
import 'dart:async';
import 'dart:io';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/manager/daemon_client.dart';
import 'package:flutterctl/src/manager/log_buffer.dart';
import 'package:flutterctl/src/manager/vm_client.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/protocol.dart';
import 'package:flutterctl/src/socket/server.dart';

enum ManagerState { starting, running, crashed, stopping, stopped }

class Manager {
  final List<String> flutterArgs;
  ManagerState _state = ManagerState.starting;
  DaemonClient? _daemon;
  VmClient? _vm;
  String? _appId;
  String? _deviceId;
  String? _wsUri;
  String? _devToolsUri;
  final DateTime _startedAt = DateTime.now();
  final _logBuffer = LogBuffer(capacity: 10000);
  SocketServer? _socketServer;

  Manager({required this.flutterArgs});

  Future<void> run() async {
    ManagerPaths.ensureDir();

    // Write PID file
    File(ManagerPaths.pidFile).writeAsStringSync(pid.toString());

    // Start socket server
    _socketServer = SocketServer(
      socketPath: ManagerPaths.socketPath,
      handler: _handleRequest,
    );
    await _socketServer!.start();

    // Start Flutter daemon
    final flutterExe = _findFlutter();
    _daemon = await DaemonClient.start(flutterExe, flutterArgs);

    _daemon!.events.listen(_handleDaemonEvent, onDone: () {
      if (_state != ManagerState.stopping) {
        _state = ManagerState.crashed;
      }
    });

    // Wait forever (socket server keeps us alive)
    await Future.any([
      ProcessSignal.sigterm.watch().first,
      ProcessSignal.sigint.watch().first,
    ]);

    await _shutdown();
  }

  void _handleDaemonEvent(DaemonEvent event) {
    switch (event.type) {
      case 'app.started':
        _appId = event.params['appId'] as String?;
        _deviceId = event.params['deviceId'] as String?;
        _logBuffer.add('[flutterctl] app started: $_appId on $_deviceId');

      case 'app.debugPort':
        _wsUri = event.params['wsUri'] as String?;
        if (_wsUri != null) _connectVm(_wsUri!);

      case 'daemon.logMessage':
      case 'app.log':
        final msg = event.params['log'] as String? ??
            event.params['message'] as String? ?? '';
        _logBuffer.add(msg);

      case 'app.stop':
        _state = ManagerState.crashed;

      case 'devtools.serve':
        _devToolsUri = event.params['host'] != null
            ? 'http://${event.params['host']}:${event.params['port']}'
            : null;
    }
  }

  Future<void> _connectVm(String wsUri) async {
    try {
      _vm = await VmClient.connect(wsUri);
      _state = ManagerState.running;
      _logBuffer.add('[flutterctl] VM service connected');
    } catch (e) {
      _logBuffer.add('[flutterctl] VM service connection failed: $e');
    }
  }

  Future<SocketResponse> _handleRequest(SocketRequest req) async {
    if (_state == ManagerState.stopped) {
      return SocketResponse(id: req.id, success: false, error: 'Manager is stopped', exitCode: ExitCode.managerNotRunning);
    }

    try {
      return switch (req.command) {
        CommandType.status => _handleStatus(req),
        CommandType.stop => await _handleStop(req),
        CommandType.reload => await _handleReload(req),
        CommandType.restart => await _handleRestart(req),
        CommandType.logs => _handleLogs(req),
        CommandType.screenshot => await _handleScreenshot(req),
        CommandType.devtools => await _handleDevtools(req),
        CommandType.inspectWidgets => await _handleInspectWidgets(req),
        CommandType.inspectMemory => await _handleInspectMemory(req),
        CommandType.inspectCpu => await _handleInspectCpu(req),
        CommandType.inspectPerformance => await _handleInspectPerformance(req),
        CommandType.inspectErrors => _handleInspectErrors(req),
        CommandType.inspectEval => await _handleInspectEval(req),
      };
    } catch (e) {
      return SocketResponse(id: req.id, success: false, error: e.toString(), exitCode: ExitCode.flutterError);
    }
  }

  SocketResponse _handleStatus(SocketRequest req) => SocketResponse(
        id: req.id,
        success: true,
        exitCode: ExitCode.success,
        data: {
          'state': _state.name,
          'appId': _appId,
          'deviceId': _deviceId,
          'vmConnected': _vm != null,
          'uptimeSeconds': DateTime.now().difference(_startedAt).inSeconds,
          'devToolsUri': _devToolsUri,
        },
      );

  Future<SocketResponse> _handleStop(SocketRequest req) async {
    _state = ManagerState.stopping;
    if (_appId != null && _daemon != null) {
      await _daemon!.send(method: 'app.stop', params: {'appId': _appId!});
    }
    await _shutdown();
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: 'stopped');
  }

  Future<SocketResponse> _handleReload(SocketRequest req) async {
    if (_state != ManagerState.running || _appId == null) {
      return SocketResponse(id: req.id, success: false, error: 'App not running', exitCode: ExitCode.flutterError);
    }
    final sw = Stopwatch()..start();
    final resp = await _daemon!.send(
      method: 'app.restart',
      params: {'appId': _appId!, 'fullRestart': false, 'reason': 'manual'},
    );
    sw.stop();
    if (resp.error != null) {
      return SocketResponse(id: req.id, success: false, error: resp.error.toString(), exitCode: ExitCode.flutterError);
    }
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: {'reloadMs': sw.elapsedMilliseconds});
  }

  Future<SocketResponse> _handleRestart(SocketRequest req) async {
    if (_state != ManagerState.running || _appId == null) {
      return SocketResponse(id: req.id, success: false, error: 'App not running', exitCode: ExitCode.flutterError);
    }
    final sw = Stopwatch()..start();
    final resp = await _daemon!.send(
      method: 'app.restart',
      params: {'appId': _appId!, 'fullRestart': true, 'reason': 'manual'},
    );
    sw.stop();
    if (resp.error != null) {
      return SocketResponse(id: req.id, success: false, error: resp.error.toString(), exitCode: ExitCode.flutterError);
    }
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: {'restartMs': sw.elapsedMilliseconds});
  }

  SocketResponse _handleLogs(SocketRequest req) {
    final n = req.params['lines'] as int? ?? 100;
    return SocketResponse(
      id: req.id,
      success: true,
      exitCode: ExitCode.success,
      data: {'lines': _logBuffer.tail(n)},
    );
  }

  Future<SocketResponse> _handleScreenshot(SocketRequest req) async {
    if (_vm == null) return SocketResponse(id: req.id, success: false, error: 'VM not connected', exitCode: ExitCode.flutterError);
    final bytes = await _vm!.screenshot();
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: {'base64': base64Encode(bytes)});
  }

  Future<SocketResponse> _handleDevtools(SocketRequest req) async {
    if (_appId == null) return SocketResponse(id: req.id, success: false, error: 'App not running', exitCode: ExitCode.flutterError);
    final resp = await _daemon!.send(method: 'devtools.serve', params: {});
    final uri = _devToolsUri ?? 'http://${resp.result['host']}:${resp.result['port']}';
    _devToolsUri = uri;
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: {'uri': uri});
  }

  Future<SocketResponse> _handleInspectWidgets(SocketRequest req) async {
    if (_vm == null) return SocketResponse(id: req.id, success: false, error: 'VM not connected', exitCode: ExitCode.flutterError);
    final tree = await _vm!.getWidgetTree();
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: tree);
  }

  Future<SocketResponse> _handleInspectMemory(SocketRequest req) async {
    if (_vm == null) return SocketResponse(id: req.id, success: false, error: 'VM not connected', exitCode: ExitCode.flutterError);
    final mem = await _vm!.getMemory();
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: mem);
  }

  Future<SocketResponse> _handleInspectCpu(SocketRequest req) async {
    if (_vm == null) return SocketResponse(id: req.id, success: false, error: 'VM not connected', exitCode: ExitCode.flutterError);
    final cpu = await _vm!.getCpuSamples();
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: cpu);
  }

  Future<SocketResponse> _handleInspectPerformance(SocketRequest req) async {
    if (_vm == null) return SocketResponse(id: req.id, success: false, error: 'VM not connected', exitCode: ExitCode.flutterError);
    final perf = await _vm!.getPerformance();
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: perf);
  }

  SocketResponse _handleInspectErrors(SocketRequest req) {
    final errors = _logBuffer.lines().where((l) => l.contains('ERROR') || l.contains('Exception')).toList();
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: {'errors': errors});
  }

  Future<SocketResponse> _handleInspectEval(SocketRequest req) async {
    if (_vm == null) return SocketResponse(id: req.id, success: false, error: 'VM not connected', exitCode: ExitCode.flutterError);
    final expr = req.params['expression'] as String? ?? '';
    final result = await _vm!.evaluate(expr);
    return SocketResponse(id: req.id, success: true, exitCode: ExitCode.success, data: {'result': result.toString()});
  }

  Future<void> _shutdown() async {
    _state = ManagerState.stopping;
    await _vm?.dispose();
    await _daemon?.kill();
    await _socketServer?.stop();
    final pidFile = File(ManagerPaths.pidFile);
    if (pidFile.existsSync()) pidFile.deleteSync();
    _state = ManagerState.stopped;
    exit(0);
  }

  String _findFlutter() {
    final which = Process.runSync('which', ['flutter']);
    if (which.exitCode != 0) throw StateError('flutter not found in PATH');
    return (which.stdout as String).trim();
  }
}

// needed for screenshot base64 encoding
import 'dart:convert';
```

**Note:** Move the `import 'dart:convert'` to the top of the file with other imports.

- [ ] **Step 2: Replace `lib/src/commands/manager_command.dart` stub**

```dart
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/manager/manager.dart';

class ManagerCommand extends Command<void> {
  @override
  String get name => '_manager';

  @override
  String get description => 'Internal: run the manager process.';

  @override
  bool get hidden => true;

  ManagerCommand() {
    argParser.addMultiOption('flutter-args', defaultsTo: []);
  }

  @override
  Future<void> run() async {
    final flutterArgs = argResults!['flutter-args'] as List<String>;
    final manager = Manager(flutterArgs: flutterArgs);
    await manager.run();
  }
}
```

- [ ] **Step 3: Verify compile**

```bash
dart analyze lib/src/manager/ lib/src/commands/manager_command.dart
```

Expected: No errors (warnings about unused vars are acceptable)

- [ ] **Step 4: Commit**

```bash
git add lib/src/manager/manager.dart lib/src/commands/manager_command.dart
git commit -m "feat: add manager process (daemon + VM service orchestrator)"
```

---

## Task 8: CLI Commands — Lifecycle

**Files:** Replace all stub files in `lib/src/commands/`

- [ ] **Step 1: Replace `lib/src/commands/start.dart`**

```dart
import 'dart:io';
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';

class StartCommand extends Command<void> {
  @override String get name => 'start';
  @override String get description => 'Launch Flutter in daemon mode and start the flutterctl manager.';

  StartCommand() {
    argParser
      ..addFlag('json', abbr: 'j', help: 'Output JSON', negatable: false)
      ..addOption('device', abbr: 'd', help: 'Target device ID')
      ..addOption('flavor', help: 'Build flavor')
      ..addMultiOption('dart-define', help: 'Dart defines (repeatable)');
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);

    if (SocketClient_isRunning()) {
      out.error('flutterctl is already running. Stop it first with: flutterctl stop', exitCode: ExitCode.flutterError);
    }

    ManagerPaths.ensureDir();

    // Build flutter args to pass to manager
    final flutterArgs = <String>[];
    final device = argResults!['device'] as String?;
    if (device != null) flutterArgs.addAll(['-d', device]);
    final flavor = argResults!['flavor'] as String?;
    if (flavor != null) flutterArgs.addAll(['--flavor', flavor]);
    for (final d in argResults!['dart-define'] as List<String>) {
      flutterArgs.addAll(['--dart-define', d]);
    }
    flutterArgs.addAll(argResults!.rest);

    // Spawn detached manager process
    final exe = Platform.resolvedExecutable;
    await Process.start(
      exe,
      ['_manager', '--flutter-args=${flutterArgs.join(' ')}'],
      mode: ProcessStartMode.detached,
    );

    // Wait for socket to appear (manager is ready)
    final socketPath = ManagerPaths.socketPath;
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (!File(socketPath).existsSync()) {
      if (DateTime.now().isAfter(deadline)) {
        out.error('Timeout waiting for flutterctl manager to start', exitCode: ExitCode.timeout);
      }
      await Future.delayed(const Duration(milliseconds: 200));
    }

    out.success('flutterctl started. Run `flutterctl status` to check progress.');
  }
}

bool SocketClient_isRunning() => File(ManagerPaths.socketPath).existsSync();
```

- [ ] **Step 2: Replace `lib/src/commands/stop.dart`**

```dart
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class StopCommand extends Command<void> {
  @override String get name => 'stop';
  @override String get description => 'Stop the Flutter app and shut down the manager.';

  StopCommand() {
    argParser.addFlag('json', abbr: 'j', negatable: false);
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running.', exitCode: ExitCode.managerNotRunning);
    }
    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.stop);
    if (resp.success) {
      out.success('flutterctl stopped.');
    } else {
      out.error(resp.error ?? 'unknown error');
    }
  }
}
```

- [ ] **Step 3: Replace `lib/src/commands/reload.dart`**

```dart
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class ReloadCommand extends Command<void> {
  @override String get name => 'reload';
  @override String get description => 'Hot reload the running Flutter app.';

  ReloadCommand() {
    argParser.addFlag('json', abbr: 'j', negatable: false);
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running. Start it with: flutterctl start', exitCode: ExitCode.managerNotRunning);
    }
    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.reload);
    if (resp.success) {
      final ms = (resp.data as Map?)?['reloadMs'];
      out.success('Hot reload complete${ms != null ? ' (${ms}ms)' : ''}.', data: resp.data);
    } else {
      out.error(resp.error ?? 'reload failed');
    }
  }
}
```

- [ ] **Step 4: Replace `lib/src/commands/restart.dart`**

```dart
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class RestartCommand extends Command<void> {
  @override String get name => 'restart';
  @override String get description => 'Full hot restart — resets app state.';

  RestartCommand() {
    argParser.addFlag('json', abbr: 'j', negatable: false);
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running. Start it with: flutterctl start', exitCode: ExitCode.managerNotRunning);
    }
    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.restart);
    if (resp.success) {
      final ms = (resp.data as Map?)?['restartMs'];
      out.success('Hot restart complete${ms != null ? ' (${ms}ms)' : ''}.', data: resp.data);
    } else {
      out.error(resp.error ?? 'restart failed');
    }
  }
}
```

- [ ] **Step 5: Replace `lib/src/commands/status.dart`**

```dart
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class StatusCommand extends Command<void> {
  @override String get name => 'status';
  @override String get description => 'Show flutterctl manager status.';

  StatusCommand() {
    argParser.addFlag('json', abbr: 'j', negatable: false);
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running.', exitCode: ExitCode.managerNotRunning);
    }
    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.status);
    out.data(resp.data);
  }
}
```

- [ ] **Step 6: Replace `lib/src/commands/devtools.dart`**

```dart
import 'dart:io';
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class DevtoolsCommand extends Command<void> {
  @override String get name => 'devtools';
  @override String get description => 'Launch Flutter DevTools in the browser.';

  DevtoolsCommand() {
    argParser
      ..addFlag('json', abbr: 'j', negatable: false)
      ..addFlag('no-open', help: "Print URL only, don't open browser", negatable: false);
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running.', exitCode: 2);
    }
    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.devtools);
    if (!resp.success) {
      out.error(resp.error ?? 'devtools failed');
    }
    final uri = (resp.data as Map)['uri'] as String;
    out.success('DevTools: $uri', data: resp.data);
    if (!(argResults!['no-open'] as bool)) {
      await Process.run('open', [uri]); // macOS; falls back silently on Linux
    }
  }
}
```

- [ ] **Step 7: Verify all commands compile**

```bash
dart analyze lib/src/commands/
```

Expected: No errors (may have info-level hints, that's fine)

- [ ] **Step 8: Commit**

```bash
git add lib/src/commands/
git commit -m "feat: add lifecycle CLI commands (start, stop, reload, restart, status, devtools)"
```

---

## Task 9: Logs & Screenshot Commands

- [ ] **Step 1: Replace `lib/src/commands/logs.dart`**

```dart
import 'dart:async';
import 'dart:io';
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class LogsCommand extends Command<void> {
  @override String get name => 'logs';
  @override String get description => 'Print buffered Flutter app logs.';

  LogsCommand() {
    argParser
      ..addFlag('json', abbr: 'j', negatable: false)
      ..addFlag('follow', abbr: 'f', help: 'Stream new log lines', negatable: false)
      ..addOption('lines', abbr: 'n', help: 'Number of lines to show', defaultsTo: '100');
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running.', exitCode: ExitCode.managerNotRunning);
    }

    final n = int.parse(argResults!['lines'] as String);
    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.logs, params: {'lines': n});

    if (!resp.success) out.error(resp.error ?? 'logs failed');

    final lines = ((resp.data as Map)['lines'] as List).cast<String>();

    if (argResults!['json'] as bool) {
      out.data({'lines': lines});
    } else {
      for (final line in lines) stdout.writeln(line);
    }

    if (argResults!['follow'] as bool) {
      // Poll every 500ms for new lines (simple approach; full streaming is a v2 enhancement)
      var lastCount = lines.length;
      while (true) {
        await Future.delayed(const Duration(milliseconds: 500));
        if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) break;
        final r = await SocketClient(socketPath: ManagerPaths.socketPath)
            .send(CommandType.logs, params: {'lines': 1000});
        if (!r.success) break;
        final newLines = ((r.data as Map)['lines'] as List).cast<String>();
        if (newLines.length > lastCount) {
          for (final l in newLines.sublist(lastCount)) stdout.writeln(l);
          lastCount = newLines.length;
        }
      }
    }
  }
}
```

- [ ] **Step 2: Replace `lib/src/commands/screenshot.dart`**

```dart
import 'dart:convert';
import 'dart:io';
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class ScreenshotCommand extends Command<void> {
  @override String get name => 'screenshot';
  @override String get description => 'Capture a screenshot of the running Flutter app.';

  ScreenshotCommand() {
    argParser
      ..addFlag('json', abbr: 'j', negatable: false)
      ..addOption('out', abbr: 'o', help: 'Output file path', defaultsTo: 'flutter_screenshot.png');
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running.', exitCode: ExitCode.managerNotRunning);
    }

    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.screenshot);

    if (!resp.success) out.error(resp.error ?? 'screenshot failed');

    final base64Data = (resp.data as Map)['base64'] as String;
    final bytes = base64Decode(base64Data);
    final outPath = argResults!['out'] as String;
    File(outPath).writeAsBytesSync(bytes);

    out.success('Screenshot saved to $outPath', data: {'path': outPath, 'bytes': bytes.length});
  }
}
```

- [ ] **Step 3: Verify**

```bash
dart analyze lib/src/commands/logs.dart lib/src/commands/screenshot.dart
```

Expected: No errors

- [ ] **Step 4: Commit**

```bash
git add lib/src/commands/logs.dart lib/src/commands/screenshot.dart
git commit -m "feat: add logs and screenshot commands"
```

---

## Task 10: Inspect Commands

**Files:** Replace `lib/src/commands/inspect.dart`

- [ ] **Step 1: Replace `lib/src/commands/inspect.dart`**

```dart
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';
import 'package:flutterctl/src/socket/protocol.dart';

class InspectCommand extends Command<void> {
  @override String get name => 'inspect';
  @override String get description => 'Inspect the running Flutter app (widgets, memory, cpu, performance, errors, eval).';

  InspectCommand() {
    addSubcommand(_InspectSubcommand('widgets', CommandType.inspectWidgets, 'Get the widget tree.'));
    addSubcommand(_InspectSubcommand('memory', CommandType.inspectMemory, 'Get memory usage and allocation profile.'));
    addSubcommand(_InspectSubcommand('cpu', CommandType.inspectCpu, 'Get CPU sample profile.'));
    addSubcommand(_InspectSubcommand('performance', CommandType.inspectPerformance, 'Get frame timing and performance timeline.'));
    addSubcommand(_InspectSubcommand('errors', CommandType.inspectErrors, 'Get recent errors and exceptions.'));
    addSubcommand(_EvalSubcommand());
  }

  @override
  Future<void> run() async => printUsage();
}

class _InspectSubcommand extends Command<void> {
  @override final String name;
  @override final String description;
  final CommandType _command;

  _InspectSubcommand(this.name, this._command, this.description) {
    argParser.addFlag('json', abbr: 'j', negatable: false);
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running.', exitCode: ExitCode.managerNotRunning);
    }
    final resp = await SocketClient(socketPath: ManagerPaths.socketPath).send(_command);
    if (!resp.success) out.error(resp.error ?? '$name failed');
    out.data(resp.data);
  }
}

class _EvalSubcommand extends Command<void> {
  @override String get name => 'eval';
  @override String get description => 'Evaluate a Dart expression in the running isolate.';

  _EvalSubcommand() {
    argParser.addFlag('json', abbr: 'j', negatable: false);
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);
    final expr = argResults!.rest.join(' ');
    if (expr.isEmpty) {
      out.error('Usage: flutterctl inspect eval "<expression>"');
    }
    if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is not running.', exitCode: ExitCode.managerNotRunning);
    }
    final resp = await SocketClient(socketPath: ManagerPaths.socketPath)
        .send(CommandType.inspectEval, params: {'expression': expr});
    if (!resp.success) out.error(resp.error ?? 'eval failed');
    out.data(resp.data);
  }
}
```

- [ ] **Step 2: Verify full project compiles**

```bash
dart analyze lib/ bin/
```

Expected: No errors

- [ ] **Step 3: Build binary and smoke test**

```bash
dart compile exe bin/flutterctl.dart -o flutterctl
./flutterctl --help
./flutterctl inspect --help
```

Expected: Help text with all subcommands listed

- [ ] **Step 4: Commit**

```bash
git add lib/src/commands/inspect.dart
git commit -m "feat: add inspect subcommands (widgets, memory, cpu, performance, errors, eval)"
```

---

## Task 11: Integration Test Fixture & Tests

**Files:**
- Create: `test/integration/fixtures/test_app/pubspec.yaml`
- Create: `test/integration/fixtures/test_app/lib/main.dart`
- Create: `test/integration/flutterctl_integration_test.dart`

- [ ] **Step 1: Create the fixture Flutter app**

`test/integration/fixtures/test_app/pubspec.yaml`:
```yaml
name: test_app
description: Minimal Flutter app for flutterctl integration tests.
version: 1.0.0+1

environment:
  sdk: '>=3.4.0 <4.0.0'
  flutter: '>=3.22.0'

dependencies:
  flutter:
    sdk: flutter
```

`test/integration/fixtures/test_app/lib/main.dart`:
```dart
import 'package:flutter/material.dart';

void main() => runApp(const TestApp());

class TestApp extends StatelessWidget {
  const TestApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'flutterctl test',
      home: Scaffold(
        appBar: AppBar(title: const Text('flutterctl test app')),
        body: const Center(child: Text('Hello from flutterctl test')),
      ),
    );
  }
}
```

Run `flutter pub get` in the fixture:
```bash
cd test/integration/fixtures/test_app && flutter pub get && cd -
```

- [ ] **Step 2: Create integration test**

`test/integration/flutterctl_integration_test.dart`:

```dart
@Tags(['integration'])
import 'dart:io';
import 'package:test/test.dart';

// These tests require a connected Flutter device or simulator.
// Run with: dart test test/integration/ --tags integration
// Skip in CI unless FLUTTER_DEVICE is set.

void main() {
  final deviceId = Platform.environment['FLUTTER_DEVICE'];
  final appDir = 'test/integration/fixtures/test_app';

  group('flutterctl integration', () {
    setUpAll(() {
      if (deviceId == null) {
        print('FLUTTER_DEVICE not set — integration tests require a device');
      }
    });

    test('start, status, reload, restart, stop lifecycle', () async {
      if (deviceId == null) return; // skip

      // Ensure clean state
      await _run(['stop'], expectSuccess: false);
      await Future.delayed(const Duration(seconds: 1));

      // Start
      final start = await _run([
        'start', '-d', deviceId, '--',
        '--project-dir=$appDir',
      ]);
      expect(start.exitCode, 0);

      // Wait for running state
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      while (true) {
        await Future.delayed(const Duration(seconds: 2));
        final status = await _run(['status', '--json']);
        if (status.stdout.contains('"running"')) break;
        if (DateTime.now().isAfter(deadline)) fail('App never reached running state');
      }

      // Hot reload
      final reload = await _run(['reload', '--json']);
      expect(reload.exitCode, 0);
      expect(reload.stdout, contains('"success":true'));

      // Hot restart
      final restart = await _run(['restart', '--json']);
      expect(restart.exitCode, 0);
      expect(restart.stdout, contains('"success":true'));

      // Logs
      final logs = await _run(['logs', '--json', '--lines', '10']);
      expect(logs.exitCode, 0);

      // Widget tree
      final widgets = await _run(['inspect', 'widgets', '--json']);
      expect(widgets.exitCode, 0);
      expect(widgets.stdout, isNotEmpty);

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
      expect(stop.exitCode, 0);
    });

    test('commands fail gracefully when manager not running', () async {
      await _run(['stop'], expectSuccess: false);
      await Future.delayed(const Duration(milliseconds: 500));

      final reload = await _run(['reload']);
      expect(reload.exitCode, 2);
      expect(reload.stderr, contains('not running'));
    });
  });
}

Future<ProcessResult> _run(List<String> args, {bool expectSuccess = true}) async {
  final result = await Process.run('./flutterctl', args);
  return result;
}
```

- [ ] **Step 3: Run unit tests to confirm nothing is broken**

```bash
dart test test/unit/
```

Expected: All unit tests pass

- [ ] **Step 4: Commit**

```bash
git add test/
git commit -m "test: add integration test fixture and lifecycle integration tests"
```

---

## Task 12: MCP Server

**Files:**
- Create: `lib/src/mcp/server.dart`
- Create: `lib/src/commands/mcp_server_command.dart`
- Create: `test/mcp/mcp_conformance_test.dart`
- Modify: `bin/flutterctl.dart`

- [ ] **Step 1: Research MCP Dart package**

Run:
```bash
dart pub add dart_mcp 2>/dev/null || echo "package not found"
```

If `dart_mcp` is not available on pub.dev, implement the MCP stdio protocol manually (the rest of this task uses the manual implementation). If it is available, adapt the `McpServer` class to use it.

- [ ] **Step 2: Create `lib/src/mcp/server.dart`**

This implements the MCP JSON-RPC 2.0 stdio protocol manually (compatible with any MCP client):

```dart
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
    _tool('flutter_start', 'Launch Flutter in daemon mode. Args: device (string, optional), flavor (string, optional), dart_define (list, optional).', {
      'device': {'type': 'string', 'description': 'Target device ID'},
      'flavor': {'type': 'string', 'description': 'Build flavor'},
      'dart_define': {'type': 'array', 'items': {'type': 'string'}, 'description': 'Dart defines'},
    }),
    _tool('flutter_stop', 'Stop the Flutter app and manager.', {}),
    _tool('flutter_reload', 'Hot reload — preserves app state.', {}),
    _tool('flutter_restart', 'Full hot restart — resets app state.', {}),
    _tool('flutter_status', 'Get manager status (state, device, uptime, VM connected).', {}),
    _tool('flutter_logs', 'Get recent log lines. Args: lines (int, default 100).', {
      'lines': {'type': 'integer', 'description': 'Number of lines', 'default': 100},
    }),
    _tool('flutter_screenshot', 'Capture a screenshot. Returns base64 PNG.', {}),
    _tool('flutter_devtools', 'Launch Flutter DevTools, returns URL.', {}),
    _tool('flutter_inspect_widgets', 'Get the widget tree as JSON.', {}),
    _tool('flutter_inspect_memory', 'Get memory usage and heap stats.', {}),
    _tool('flutter_inspect_cpu', 'Get CPU sample profile.', {}),
    _tool('flutter_inspect_performance', 'Get frame timing and jank data.', {}),
    _tool('flutter_inspect_errors', 'Get recent errors and exceptions from logs.', {}),
    _tool('flutter_inspect_eval', 'Evaluate a Dart expression in the running isolate. Args: expression (string).', {
      'expression': {'type': 'string', 'description': 'Dart expression to evaluate'},
    }),
  ];

  static Map<String, dynamic> _tool(String name, String description, Map<String, dynamic> properties) => {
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

    // Keep alive
    await Completer<void>().future;
  }

  void _handleLine(String line) async {
    if (line.trim().isEmpty) return;
    try {
      final request = jsonDecode(line) as Map<String, dynamic>;
      final response = await _dispatch(request);
      if (response != null) {
        stdout.writeln(jsonEncode(response));
      }
    } catch (e) {
      stdout.writeln(jsonEncode({
        'jsonrpc': '2.0',
        'id': null,
        'error': {'code': -32700, 'message': 'Parse error: $e'},
      }));
    }
  }

  Future<Map<String, dynamic>?> _dispatch(Map<String, dynamic> req) async {
    final id = req['id'];
    final method = req['method'] as String?;

    if (method == null) return null; // notification

    Map<String, dynamic> result;
    try {
      result = switch (method) {
        'initialize' => _handleInitialize(req['params'] as Map<String, dynamic>? ?? {}),
        'initialized' => <String, dynamic>{}, // notification, but handle gracefully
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

  Future<Map<String, dynamic>> _handleToolCall(Map<String, dynamic> params) async {
    final toolName = params['name'] as String?;
    final args = (params['arguments'] as Map?)?.cast<String, dynamic>() ?? {};

    if (toolName == null) throw McpError(-32602, 'Missing tool name');

    // Ensure manager is running for all tools except flutter_start
    if (toolName != 'flutter_start' && !SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      return _textResult('flutterctl is not running. Call flutter_start first.');
    }

    final client = SocketClient(socketPath: ManagerPaths.socketPath);

    final response = switch (toolName) {
      'flutter_start' => await _startViaProcess(args),
      'flutter_stop' => await client.send(CommandType.stop),
      'flutter_reload' => await client.send(CommandType.reload),
      'flutter_restart' => await client.send(CommandType.restart),
      'flutter_status' => await client.send(CommandType.status),
      'flutter_logs' => await client.send(CommandType.logs, params: {'lines': args['lines'] ?? 100}),
      'flutter_screenshot' => await client.send(CommandType.screenshot),
      'flutter_devtools' => await client.send(CommandType.devtools),
      'flutter_inspect_widgets' => await client.send(CommandType.inspectWidgets),
      'flutter_inspect_memory' => await client.send(CommandType.inspectMemory),
      'flutter_inspect_cpu' => await client.send(CommandType.inspectCpu),
      'flutter_inspect_performance' => await client.send(CommandType.inspectPerformance),
      'flutter_inspect_errors' => await client.send(CommandType.inspectErrors),
      'flutter_inspect_eval' => await client.send(CommandType.inspectEval, params: {'expression': args['expression'] ?? ''}),
      _ => throw McpError(-32602, 'Unknown tool: $toolName'),
    };

    if (response is SocketResponse) {
      if (!response.success) {
        return _textResult('Error: ${response.error}');
      }
      return _textResult(jsonEncode(response.data));
    }
    return response as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> _startViaProcess(Map<String, dynamic> args) async {
    if (SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      return _textResult('flutterctl is already running.');
    }
    final exe = Platform.resolvedExecutable;
    final flutterArgs = <String>[];
    if (args['device'] != null) flutterArgs.addAll(['-d', args['device'] as String]);
    if (args['flavor'] != null) flutterArgs.addAll(['--flavor', args['flavor'] as String]);
    for (final d in (args['dart_define'] as List? ?? [])) {
      flutterArgs.addAll(['--dart-define', d as String]);
    }
    await Process.start(exe, ['_manager', '--flutter-args=${flutterArgs.join(' ')}'], mode: ProcessStartMode.detached);
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      if (DateTime.now().isAfter(deadline)) return _textResult('Timeout starting manager');
      await Future.delayed(const Duration(milliseconds: 200));
    }
    return _textResult('flutterctl started. Call flutter_status to check progress.');
  }

  Map<String, dynamic> _textResult(String text) => {
        'content': [{'type': 'text', 'text': text}],
      };
}

class McpError implements Exception {
  final int code;
  final String message;
  McpError(this.code, this.message);
}
```

- [ ] **Step 3: Create `lib/src/commands/mcp_server_command.dart`**

```dart
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/mcp/server.dart';

class McpServerCommand extends Command<void> {
  @override String get name => 'mcp-server';
  @override String get description => 'Start a stdio MCP server (for Claude Desktop, Cursor, etc.).';

  @override
  Future<void> run() async {
    await McpServer().run();
  }
}
```

- [ ] **Step 4: Register `McpServerCommand` in `bin/flutterctl.dart`**

Add import:
```dart
import 'package:flutterctl/src/commands/mcp_server_command.dart';
```

Add to the runner:
```dart
..addCommand(McpServerCommand())
```

- [ ] **Step 5: Write MCP conformance test**

`test/mcp/mcp_conformance_test.dart`:

```dart
import 'dart:convert';
import 'package:test/test.dart';
import 'package:flutterctl/src/mcp/server.dart';

// Tests MCP protocol conformance without a live Flutter app.
// The server's initialize and tools/list responses must match the MCP spec.

void main() {
  late McpServer server;
  final responses = <Map<String, dynamic>>[];

  setUp(() {
    server = McpServer();
    responses.clear();
  });

  Map<String, dynamic> request(String method, [Map<String, dynamic>? params, int id = 1]) =>
      {'jsonrpc': '2.0', 'id': id, 'method': method, if (params != null) 'params': params};

  Future<Map<String, dynamic>> dispatch(Map<String, dynamic> req) async {
    // Access internal dispatch via a test seam
    final result = await (server as dynamic)._dispatch(req) as Map<String, dynamic>?;
    return result ?? {};
  }

  test('initialize returns correct protocol version', () async {
    final resp = await dispatch(request('initialize', {'protocolVersion': '2024-11-05'}));
    expect(resp['result']['protocolVersion'], '2024-11-05');
    expect(resp['result']['serverInfo']['name'], 'flutterctl');
    expect(resp['result']['capabilities'], containsPair('tools', anything));
  });

  test('tools/list returns all expected tools', () async {
    final resp = await dispatch(request('tools/list'));
    final tools = (resp['result']['tools'] as List).map((t) => t['name']).toSet();
    expect(tools, containsAll([
      'flutter_start', 'flutter_stop', 'flutter_reload', 'flutter_restart',
      'flutter_status', 'flutter_logs', 'flutter_screenshot', 'flutter_devtools',
      'flutter_inspect_widgets', 'flutter_inspect_memory', 'flutter_inspect_cpu',
      'flutter_inspect_performance', 'flutter_inspect_errors', 'flutter_inspect_eval',
    ]));
  });

  test('each tool has name, description, and inputSchema', () async {
    final resp = await dispatch(request('tools/list'));
    final tools = resp['result']['tools'] as List;
    for (final tool in tools) {
      expect(tool['name'], isA<String>(), reason: 'tool missing name');
      expect(tool['description'], isA<String>(), reason: '${tool['name']} missing description');
      expect(tool['inputSchema'], isA<Map>(), reason: '${tool['name']} missing inputSchema');
    }
  });

  test('unknown method returns -32601', () async {
    final resp = await dispatch(request('unknown/method'));
    expect(resp['error']['code'], -32601);
  });

  test('tools/call with no manager returns helpful message not exception', () async {
    final resp = await dispatch(request('tools/call', {'name': 'flutter_reload'}));
    // Should return content with error text, not throw
    expect(resp['result']['content'], isA<List>());
    expect(resp['result']['content'].first['text'], contains('not running'));
  });
}
```

- [ ] **Step 6: Run MCP conformance tests**

```bash
dart test test/mcp/
```

Expected: All pass (note: the `_dispatch` access via `dynamic` may need the method to be made package-visible — if it fails, rename `_dispatch` to `dispatch` in `server.dart`)

- [ ] **Step 7: Fix visibility if needed**

If the test fails due to private method access, change `_dispatch` to `dispatch` in `server.dart` and update all internal call sites.

- [ ] **Step 8: Verify binary includes mcp-server**

```bash
dart compile exe bin/flutterctl.dart -o flutterctl
./flutterctl --help
```

Expected: `mcp-server` appears in the commands list

- [ ] **Step 9: Commit**

```bash
git add lib/src/mcp/ lib/src/commands/mcp_server_command.dart bin/flutterctl.dart test/mcp/
git commit -m "feat: add MCP stdio server with all 14 tools"
```

---

## Task 13: README, CHANGELOG & Distribution

**Files:**
- Create: `README.md`
- Create: `CHANGELOG.md`
- Create: `.github/workflows/ci.yml`
- Create: `.github/workflows/release.yml`

- [ ] **Step 1: Create `CHANGELOG.md`**

```markdown
# Changelog

## 0.1.0 (2026-05-18)

Initial release.

- `flutterctl start/stop/reload/restart/status/devtools` — Flutter lifecycle control
- `flutterctl logs` — buffered log streaming
- `flutterctl screenshot` — screenshot via Flutter engine extension
- `flutterctl inspect widgets/memory/cpu/performance/errors/eval` — VM service inspection
- `flutterctl mcp-server` — stdio MCP server for Claude Desktop, Cursor, and other MCP clients
- Zero app modification required — works on any Flutter project
- macOS and Linux support
```

- [ ] **Step 2: Create `README.md`**

```markdown
# flutterctl

Programmatic Flutter development control for AI agents, CI pipelines, and automation. Zero app modification required.

```bash
dart pub global activate flutterctl
```

## Why

When working with AI coding assistants (Claude Code, Cursor, Copilot), the AI cannot interact with `flutter run`'s interactive terminal. `flutterctl` wraps Flutter's daemon protocol and VM service to expose everything as simple CLI commands — and as an MCP server for direct AI agent integration.

## Usage

```bash
# Start Flutter (pass any flutter run flags)
flutterctl start -d emulator-5554

# Check status
flutterctl status

# Hot reload / restart
flutterctl reload
flutterctl restart

# View logs
flutterctl logs --follow

# Take a screenshot
flutterctl screenshot --out screen.png

# Inspect the running app
flutterctl inspect widgets
flutterctl inspect memory
flutterctl inspect cpu
flutterctl inspect performance
flutterctl inspect errors
flutterctl inspect eval "MyWidget.debugLabel"

# Launch DevTools
flutterctl devtools

# Stop
flutterctl stop
```

## MCP Server (Claude Desktop / Cursor)

Add to your MCP client config:

```json
{
  "mcpServers": {
    "flutterctl": {
      "command": "flutterctl",
      "args": ["mcp-server"]
    }
  }
}
```

Tools exposed: `flutter_start`, `flutter_stop`, `flutter_reload`, `flutter_restart`, `flutter_status`, `flutter_logs`, `flutter_screenshot`, `flutter_devtools`, `flutter_inspect_widgets`, `flutter_inspect_memory`, `flutter_inspect_cpu`, `flutter_inspect_performance`, `flutter_inspect_errors`, `flutter_inspect_eval`.

## vs marionette_mcp / mcp_flutter

Both require modifying your Flutter app. `flutterctl` does not — it works on any project immediately. The trade-off: those tools support UI interaction (tap, type, scroll) which `flutterctl` plans for v2.

## Installation

**pub.dev (recommended):**
```bash
dart pub global activate flutterctl
```

**Homebrew:**
```bash
brew install flutterctl/tap/flutterctl
```

**Direct binary (GitHub Releases):**
Download from [Releases](https://github.com/williamomeara/flutterctl/releases).

## Requirements

- Dart SDK 3.4+
- Flutter SDK in PATH
- macOS or Linux (Windows planned)
```

- [ ] **Step 3: Create `.github/workflows/ci.yml`**

```yaml
name: CI

on:
  push:
    branches: [main]
  pull_request:

jobs:
  test:
    name: Test (${{ matrix.os }}, Flutter ${{ matrix.flutter }})
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        os: [ubuntu-latest, macos-latest]
        flutter: [stable, beta]

    steps:
      - uses: actions/checkout@v4

      - uses: subosito/flutter-action@v2
        with:
          flutter-version: ${{ matrix.flutter }}
          cache: true

      - name: Install dependencies
        run: dart pub get

      - name: Analyze
        run: dart analyze

      - name: Run unit tests
        run: dart test test/unit/ test/mcp/

      - name: Build binary
        run: dart compile exe bin/flutterctl.dart -o flutterctl

      - name: Smoke test binary
        run: ./flutterctl --help
```

- [ ] **Step 4: Create `.github/workflows/release.yml`**

```yaml
name: Release

on:
  push:
    tags:
      - 'v*'

jobs:
  build:
    name: Build (${{ matrix.os }})
    runs-on: ${{ matrix.os }}
    strategy:
      matrix:
        include:
          - os: ubuntu-latest
            artifact: flutterctl-linux-x64
          - os: macos-latest
            artifact: flutterctl-macos-arm64

    steps:
      - uses: actions/checkout@v4

      - uses: subosito/flutter-action@v2
        with:
          flutter-version: stable
          cache: true

      - name: Build binary
        run: dart compile exe bin/flutterctl.dart -o ${{ matrix.artifact }}

      - uses: actions/upload-artifact@v4
        with:
          name: ${{ matrix.artifact }}
          path: ${{ matrix.artifact }}

  release:
    needs: build
    runs-on: ubuntu-latest
    permissions:
      contents: write
    steps:
      - uses: actions/download-artifact@v4

      - uses: softprops/action-gh-release@v2
        with:
          files: |
            flutterctl-linux-x64/flutterctl-linux-x64
            flutterctl-macos-arm64/flutterctl-macos-arm64
```

- [ ] **Step 5: Run full test suite**

```bash
dart test test/unit/ test/mcp/
```

Expected: All pass

- [ ] **Step 6: Final build check**

```bash
dart compile exe bin/flutterctl.dart -o flutterctl
./flutterctl --help
./flutterctl inspect --help
./flutterctl mcp-server --help
```

Expected: All show correct help text

- [ ] **Step 7: Final commit**

```bash
git add README.md CHANGELOG.md .github/
git commit -m "feat: add README, CHANGELOG, CI/CD workflows"
```

---

## Self-Review Checklist

- [x] **Spec coverage:** All commands from spec covered (start, stop, reload, restart, status, devtools, logs, screenshot, inspect widgets/memory/cpu/performance/errors/eval, mcp-server)
- [x] **MCP tools:** All 14 tools from spec covered
- [x] **Exit codes:** All 4 exit codes from spec implemented
- [x] **--json flag:** On all commands
- [x] **Manager survives app crash:** Handled in `_handleDaemonEvent` for `app.stop`
- [x] **Distribution:** pub.dev via `executables`, GitHub Actions CI/release, README install instructions
- [x] **Integration test fixture:** Minimal Flutter app in `test/integration/fixtures/`
- [x] **No placeholders:** All steps have real code
- [x] **Type consistency:** `SocketRequest`, `SocketResponse`, `CommandType` used consistently across all tasks
