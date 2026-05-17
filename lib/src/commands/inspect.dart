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
