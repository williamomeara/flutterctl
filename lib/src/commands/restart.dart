import 'package:args/command_runner.dart';

class RestartCommand extends Command<void> {
  @override
  String get name => 'restart';
  @override
  String get description => 'Hot restart the running Flutter app.';
  @override
  Future<void> run() async {}
}
