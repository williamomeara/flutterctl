import 'package:args/command_runner.dart';

class StartCommand extends Command<void> {
  @override
  String get name => 'start';
  @override
  String get description => 'Start Flutter in daemon mode.';
  @override
  Future<void> run() async {}
}
