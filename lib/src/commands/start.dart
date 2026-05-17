import 'dart:io';
import 'package:args/command_runner.dart';
import 'package:flutterctl/src/exit_codes.dart';
import 'package:flutterctl/src/output.dart';
import 'package:flutterctl/src/paths.dart';
import 'package:flutterctl/src/socket/client.dart';

class StartCommand extends Command<void> {
  @override String get name => 'start';
  @override String get description => 'Launch Flutter in daemon mode and start the flutterctl manager.';

  StartCommand() {
    argParser
      ..addFlag('json', abbr: 'j', help: 'Output JSON', negatable: false)
      ..addOption('device', abbr: 'd', help: 'Target device ID')
      ..addOption('flavor', help: 'Build flavor')
      ..addMultiOption('dart-define', help: 'Dart defines (repeatable)');
  }

  @override
  Future<void> run() async {
    final out = Output(json: argResults!['json'] as bool);

    if (SocketClient.isManagerRunning(ManagerPaths.socketPath)) {
      out.error('flutterctl is already running. Stop it first with: flutterctl stop', exitCode: ExitCode.flutterError);
    }

    ManagerPaths.ensureDir();

    final flutterArgs = <String>[];
    final device = argResults!['device'] as String?;
    if (device != null) flutterArgs.addAll(['-d', device]);
    final flavor = argResults!['flavor'] as String?;
    if (flavor != null) flutterArgs.addAll(['--flavor', flavor]);
    for (final d in argResults!['dart-define'] as List<String>) {
      flutterArgs.addAll(['--dart-define', d]);
    }
    flutterArgs.addAll(argResults!.rest);

    final exe = Platform.resolvedExecutable;
    await Process.start(
      exe,
      ['_manager', ...flutterArgs.map((a) => '--flutter-args=$a')],
      mode: ProcessStartMode.detached,
    );

    final socketPath = ManagerPaths.socketPath;
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (!SocketClient.isManagerRunning(socketPath)) {
      if (DateTime.now().isAfter(deadline)) {
        out.error('Timeout waiting for flutterctl manager to start', exitCode: ExitCode.timeout);
      }
      await Future.delayed(const Duration(milliseconds: 200));
    }

    out.success('flutterctl started. Run `flutterctl status` to check progress.');
  }
}
