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
