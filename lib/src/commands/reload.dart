import 'package:args/command_runner.dart';

class ReloadCommand extends Command<void> {
  @override
  String get name => 'reload';
  @override
  String get description => 'Hot reload the running Flutter app.';
  @override
  Future<void> run() async {}
}
