import 'package:args/command_runner.dart';

class StopCommand extends Command<void> {
  @override
  String get name => 'stop';
  @override
  String get description => 'Stop the running Flutter app.';
  @override
  Future<void> run() async {}
}
