import 'package:args/command_runner.dart';

class ScreenshotCommand extends Command<void> {
  @override
  String get name => 'screenshot';
  @override
  String get description => 'Take a screenshot of the running Flutter app.';
  @override
  Future<void> run() async {}
}
