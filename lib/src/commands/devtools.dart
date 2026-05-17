import 'dart:io';
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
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
      out.error('flutterctl is not running.', exitCode: ExitCode.managerNotRunning);
    }
    final client = SocketClient(socketPath: ManagerPaths.socketPath);
    final resp = await client.send(CommandType.devtools);
    if (!resp.success) out.error(resp.error ?? 'devtools failed');
    final uri = (resp.data as Map)['uri'] as String;
    out.success('DevTools: $uri', data: resp.data);
    if (!(argResults!['no-open'] as bool)) {
      // Try to open in browser (macOS: open, Linux: xdg-open)
      final opener = Platform.isMacOS ? 'open' : 'xdg-open';
      await Process.run(opener, [uri]);
    }
  }
}
