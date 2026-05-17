import 'package:args/command_runner.dart';
import 'package:flutterctl/src/manager/manager.dart';

/// Internal command that runs inside the manager process.
///
/// This command is hidden from the public help text and is spawned by the
/// `start` command via [Process.start].  All arguments that should be
/// forwarded to `flutter run --machine` are passed via `--flutter-args`.
class ManagerCommand extends Command<void> {
  @override
  String get name => '_manager';

  @override
  String get description => 'Internal: run the manager process.';

  @override
  bool get hidden => true;

  ManagerCommand() {
    argParser.addMultiOption(
      'flutter-args',
      help: 'Arguments forwarded verbatim to `flutter run --machine`.',
      defaultsTo: [],
    );
  }

  @override
  Future<void> run() async {
    final flutterArgs = argResults!['flutter-args'] as List<String>;
    final manager = Manager(flutterArgs: flutterArgs);
    await manager.run();
  }
}
