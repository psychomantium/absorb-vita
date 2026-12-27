import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// A tiny key/value store.
///
/// The app must start even when the `shared_preferences` plugin misbehaves on
/// the console, so it tries the plugin, then a plain JSON file written with
/// synchronous `dart:io` (no plugin, no async I/O), then memory.
abstract class PrefsStore {
  String? getString(String key);

  Future<void> setString(String key, String value);

  Future<void> remove(String key);

  static Future<PrefsStore> open(
    String dataRoot, {
    void Function(String message)? log,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance()
          .timeout(const Duration(seconds: 5));
      log?.call('prefs: shared_preferences plugin');
      return SharedPrefsStore(prefs);
    } catch (e) {
      log?.call('prefs: plugin unavailable ($e)');
    }
    try {
      final store = FilePrefsStore('$dataRoot/prefs.json');
      log?.call('prefs: file store at ${store.file.path}');
      return store;
    } catch (e) {
      log?.call('prefs: file store unavailable ($e)');
    }
    log?.call('prefs: memory only (nothing will persist)');
    return MemoryPrefsStore();
  }
}

class SharedPrefsStore implements PrefsStore {
  final SharedPreferences prefs;

  SharedPrefsStore(this.prefs);

  @override
  String? getString(String key) => prefs.getString(key);

  @override
  Future<void> setString(String key, String value) async {
    await prefs.setString(key, value);
  }

  @override
  Future<void> remove(String key) async {
    await prefs.remove(key);
  }
}

class FilePrefsStore implements PrefsStore {
  final File file;
  final Map<String, String> _map = <String, String>{};

  FilePrefsStore(String path) : file = File(path) {
    if (file.existsSync()) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is String) _map[k] = v;
          });
        }
      } catch (_) {
        // A corrupt store must not stop the app from starting.
      }
    }
  }

  void _flush() {
    try {
      final parent = file.parent;
      if (!parent.existsSync()) parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(_map));
    } catch (_) {}
  }

  @override
  String? getString(String key) => _map[key];

  @override
  Future<void> setString(String key, String value) async {
    _map[key] = value;
    _flush();
  }

  @override
  Future<void> remove(String key) async {
    _map.remove(key);
    _flush();
  }
}

class MemoryPrefsStore implements PrefsStore {
  final Map<String, String> _map = <String, String>{};

  @override
  String? getString(String key) => _map[key];

  @override
  Future<void> setString(String key, String value) async {
    _map[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    _map.remove(key);
  }
}
