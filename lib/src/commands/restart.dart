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
