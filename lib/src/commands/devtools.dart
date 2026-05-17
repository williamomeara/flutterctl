import 'package:args/command_runner.dart';

class DevtoolsCommand extends Command<void> {
  @override
  String get name => 'devtools';
  @override
  String get description => 'Open Flutter DevTools.';
  @override
  Future<void> run() async {}
}
