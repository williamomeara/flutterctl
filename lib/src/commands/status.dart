import 'package:args/command_runner.dart';

class StatusCommand extends Command<void> {
  @override
  String get name => 'status';
  @override
  String get description => 'Show the status of the Flutter app.';
  @override
  Future<void> run() async {}
}
