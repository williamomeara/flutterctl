import 'package:args/command_runner.dart';

class ManagerCommand extends Command<void> {
  @override
  String get name => 'manager';
  @override
  String get description => 'Internal manager process command.';
  @override
  bool get hidden => true;
  @override
  Future<void> run() async {}
}
