import 'dart:io';

/// Startup diagnostics.
///
/// Every step of the boot sequence is written here, both to the engine log
/// (`print`) and to `ux0:data/<TITLEID>/boot.log`, so a console that never gets
/// past the splash can still say why. Writes are synchronous and never throw.
class BootLog {
  static final List<String> lines = <String>[];
  static File? _file;

  static void attach(String dataRoot) {
    try {
      final dir = Directory(dataRoot);
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _file = File('$dataRoot/boot.log');
    } catch (_) {
      _file = null;
    }
  }

  static String? get path => _file?.path;

  static void write(String message) {
    final line = '${DateTime.now().toIso8601String()}  $message';
    lines.add(line);
    if (lines.length > 200) lines.removeAt(0);
    print('absorb-vita: $message');
    final file = _file;
    if (file == null) return;
    try {
      file.writeAsStringSync('$line\n', mode: FileMode.append);
    } catch (_) {}
  }

  static void error(String where, Object error, [StackTrace? stack]) {
    write('$where: $error');
    if (stack != null) {
      final text = stack.toString();
      write(
          '$where stack: ${text.length > 600 ? text.substring(0, 600) : text}');
    }
  }
}
