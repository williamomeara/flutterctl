import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutterctl/src/socket/protocol.dart';
import 'package:uuid/uuid.dart';

class SocketClient {
  final String socketPath;

  /// Connecting to the local Unix socket should be near-instant. If it's not,
  /// the manager is wedged — fail fast.
  static const _connectTimeout = Duration(seconds: 5);

  /// Request-response timeout. Tuned for the slowest commands we issue:
  ///   - `getAllocationProfile` on a physical iPhone over USB lockdown tunnel
  ///     walks every isolate's heap and can take >60s on a large debug app
  ///     (observed on Eist 2026-05-18 — heap >135 MB / 12k+ members).
  ///   - `getCpuSamples` over the same tunnel is similarly slow.
  /// Set via FLUTTERCTL_REQUEST_TIMEOUT (seconds) to override.
  static final Duration _requestTimeout = Duration(
    seconds: int.tryParse(
          Platform.environment['FLUTTERCTL_REQUEST_TIMEOUT'] ?? '',
        ) ??
        180,
  );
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
      _connectTimeout,
      onTimeout: () => throw TimeoutException(
        'Timeout connecting to flutterctl manager',
        _connectTimeout,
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
      return await completer.future.timeout(
        _requestTimeout,
        onTimeout: () => throw TimeoutException(
          'Timeout waiting for manager response after '
          '${_requestTimeout.inSeconds}s. Override via '
          'FLUTTERCTL_REQUEST_TIMEOUT=<seconds>.',
          _requestTimeout,
        ),
      );
    } finally {
      await socket.close();
    }
  }

  static bool isManagerRunning(String socketPath) =>
      File(socketPath).existsSync();
}
