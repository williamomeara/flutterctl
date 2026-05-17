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
    if (!resp.success) out.error(resp.error ?? 'status failed');
    out.data(resp.data);
  }
}
