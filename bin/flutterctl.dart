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
import 'package:flutterctl/src/commands/mcp_server_command.dart';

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
    ..addCommand(ManagerCommand()) // internal, hidden
    ..addCommand(McpServerCommand());

  try {
    await runner.run(args);
  } on UsageException catch (e) {
    stderr.writeln(e.message);
    exit(64);
  }
}
