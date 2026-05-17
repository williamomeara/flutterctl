import 'dart:io';
import 'package:path/path.dart' as p;

abstract final class ManagerPaths {
  static String get home {
    final home = Platform.environment['HOME'];
    if (home == null) throw StateError('HOME environment variable not set');
    return home;
  }

  static String get dir => p.join(home, '.flutterctl');
  static String get socketPath => p.join(dir, 'daemon.sock');
  static String get pidFile => p.join(dir, 'manager.pid');
  static String get logDir => p.join(dir, 'logs');

  static void ensureDir() => Directory(dir).createSync(recursive: true);
}
