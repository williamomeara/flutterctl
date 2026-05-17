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
    final resp = await SocketClient(socketPath: ManagerPaths.socketPath)
        .send(CommandType.logs, params: {'lines': n});

    if (!resp.success) out.error(resp.error ?? 'logs failed');

    final lines = ((resp.data as Map)['lines'] as List).cast<String>();

    if (argResults!['json'] as bool) {
      out.data({'lines': lines});
    } else {
      for (final line in lines) { stdout.writeln(line); }
    }

    if (argResults!['follow'] as bool) {
      var lastCount = lines.length;
      while (true) {
        await Future.delayed(const Duration(milliseconds: 500));
        if (!SocketClient.isManagerRunning(ManagerPaths.socketPath)) break;
        final r = await SocketClient(socketPath: ManagerPaths.socketPath)
            .send(CommandType.logs, params: {'lines': 10000});
        if (!r.success) break;
        final newLines = ((r.data as Map)['lines'] as List).cast<String>();
        if (newLines.length > lastCount) {
          for (final l in newLines.sublist(lastCount)) { stdout.writeln(l); }
          lastCount = newLines.length;
        }
      }
    }
  }
}
