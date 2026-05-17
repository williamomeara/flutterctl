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
        socket.writeln(
          jsonEncode({
            'id': 'unknown',
            'success': false,
            'error': e.toString(),
            'exitCode': 4,
          }),
        );
      }
    }, onDone: socket.destroy,);
  }

  Future<void> stop() async {
    await _server?.close();
    final file = File(socketPath);
    if (file.existsSync()) file.deleteSync();
  }
}
