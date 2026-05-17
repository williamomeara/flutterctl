import 'package:args/command_runner.dart';

class InspectCommand extends Command<void> {
  @override
  String get name => 'inspect';
  @override
  String get description => 'Inspect the running Flutter app.';
  @override
  Future<void> run() async {}
}
