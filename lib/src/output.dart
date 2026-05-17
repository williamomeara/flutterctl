import 'dart:convert';
import 'dart:io';

class Output {
  final bool json;

  const Output({required this.json});

  void success(String message, {dynamic data}) {
    if (json) {
      stdout.writeln(jsonEncode({'success': true, 'message': message, if (data != null) 'data': data}));
    } else {
      stdout.writeln(message);
    }
  }

  void error(String message, {int exitCode = 1}) {
    if (json) {
      stderr.writeln(jsonEncode({'success': false, 'error': message, 'exitCode': exitCode}));
    } else {
      stderr.writeln('Error: $message');
    }
    exit(exitCode);
  }

  void data(dynamic value) {
    if (json) {
      stdout.writeln(jsonEncode(value));
    } else {
      stdout.writeln(value is String ? value : const JsonEncoder.withIndent('  ').convert(value));
    }
  }
}
