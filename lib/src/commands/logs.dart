import 'package:args/command_runner.dart';

class LogsCommand extends Command<void> {
  @override
  String get name => 'logs';
  @override
  String get description => 'Stream logs from the running Flutter app.';
  @override
  Future<void> run() async {}
}
