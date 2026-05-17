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
