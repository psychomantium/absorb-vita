import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'abs_api.dart';
import 'boot_log.dart';
import 'models.dart';
import 'prefs.dart';

/// Streaming, resumable download queue plus an on-disk cover cache.
///
/// Audio files are written in 64 KiB chunks straight to the memory card, so a
/// multi-hour book never sits in the Vita's 256 MB of RAM. An interrupted
/// download keeps its `.part` file and resumes with an HTTP Range request.
class DownloadManager extends ChangeNotifier {
  static const String defaultDownloadRoot = 'ux0:music/Audiobooks';
  static const String downloadRootPref = 'abs_vita.download_root';

  final AbsApi api;
  final PrefsStore? prefs;
  late final String dataRoot;
  late final String coverDir;
  late final String _manifestPath;

  String _downloadRoot = defaultDownloadRoot;
  String get downloadRoot => _downloadRoot;

  /// Backwards-compatible name used by older code/tests; this is the folder
  /// where new book subfolders are created.
  String get downloadDir => _downloadRoot;

  final List<DownloadEntry> entries = [];
  final List<DownloadEntry> _queue = [];
  DownloadEntry? active;
  String? statusMessage;
  bool paused = false;
  bool moving = false;

  /// False until [prepare] has created the folders and read the manifest.
  /// Nothing is written to the card before that, so a console that cannot
  /// create the directory still starts and can say why.
  bool ready = false;
  String? initError;

  bool _running = false;
  bool _cancelCurrent = false;
  final Map<String, Future<String?>> _coverInFlight = {};
  Future<void> _coverChain = Future<void>.value();
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  /// Artwork cache state. Paths cached in memory let tiles resolve covers
  /// without touching the memory card on every scroll; misses are remembered
  /// briefly so a book without a cover is not requested again on every
  /// rebuild.
  final Map<String, String> _imagePaths = {};
  final Map<String, DateTime> _imageMisses = {};
  static const Duration _imageMissCooldown = Duration(minutes: 3);
  HttpClient? _imageHttp;

  HttpClient get _imageClient {
    var client = _imageHttp;
    if (client == null) {
      client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 10);
      // Keep the connection alive between covers: a fresh TLS handshake per
      // image is the slowest part of scrolling a shelf on the Vita.
      client.idleTimeout = const Duration(seconds: 45);
      client.maxConnectionsPerHost = 1;
      _imageHttp = client;
    }
    return client;
  }

  DownloadManager(
    this.api, {
    String? dataRootOverride,
    this.prefs,
    String? downloadRootOverride,
  }) {
    var root = dataRootOverride;
    if (root == null) {
      try {
        final temp = Directory.systemTemp.path; // ux0:data/<TITLEID>/tmp
        final slash = temp.lastIndexOf('/');
        root = slash > 0 ? temp.substring(0, slash) : 'ux0:data/ABSOR0001';
      } catch (e) {
        BootLog.error('downloads: systemTemp', e);
        root = 'ux0:data/ABSOR0001';
      }
    }
    dataRoot = root;
    coverDir = '$dataRoot/cache/covers';
    // Keep the manifest at its original app-data location so upgrading from
    // the old default (downloads directly under dataRoot) preserves entries.
    _manifestPath = '$dataRoot/downloads/manifest.json';
    final savedRoot =
        downloadRootOverride ?? prefs?.getString(downloadRootPref);
    if (savedRoot != null && savedRoot.trim().isNotEmpty) {
      _downloadRoot = normalizeDownloadRoot(savedRoot);
    }
  }

  /// Normalize a user-entered Vita folder path, e.g. `ux0:music/Audiobooks`.
  /// Invalid input returns [defaultDownloadRoot].
  static String normalizeDownloadRoot(String raw) {
    var p = raw.trim().replaceAll('\\', '/');
    if (p.isEmpty) return defaultDownloadRoot;
    // Absolute host paths are useful for tests/development; Vita device paths
    // look like `ux0:music/Audiobooks`.
    if (p.startsWith('/')) {
      var rest = p.replaceAll(RegExp(r'/+'), '/');
      while (rest.length > 1 && rest.endsWith('/')) {
        rest = rest.substring(0, rest.length - 1);
      }
      if (rest.isEmpty || rest == '/') return defaultDownloadRoot;
      if (rest.contains('..')) return defaultDownloadRoot;
      return rest;
    }
    final colon = p.indexOf(':');
    if (colon <= 0) return defaultDownloadRoot;
    final dev = p.substring(0, colon).trim().toLowerCase();
    if (!RegExp(r'^[a-z0-9_]+$').hasMatch(dev)) return defaultDownloadRoot;
    var rest = p.substring(colon + 1).replaceAll(RegExp(r'/+'), '/');
    rest = rest.replaceFirst(RegExp(r'^/+'), '');
    while (rest.length > 1 && rest.endsWith('/')) {
      rest = rest.substring(0, rest.length - 1);
    }
    if (rest.isEmpty || rest == '.') return defaultDownloadRoot;
    return '$dev:$rest';
  }

  /// Returns a human-readable error for an invalid download folder, or null.
  static String? validateDownloadRoot(String raw) {
    final p = raw.trim();
    if (p.isEmpty) return 'Enter a folder path';
    if (p.startsWith('/') || p.startsWith('\\')) {
      final norm = p.replaceAll('\\', '/');
      if (norm.replaceAll('/', '').trim().isEmpty) {
        return 'Choose a folder path';
      }
      if (norm.contains('..')) return 'Path cannot contain ..';
      return null;
    }
    final colon = p.indexOf(':');
    if (colon <= 0) return 'Path must start with a Vita device, e.g. ux0:';
    final dev = p.substring(0, colon).trim();
    if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(dev)) {
      return 'Invalid device name (use e.g. ux0:)';
    }
    var rest = p.substring(colon + 1).replaceAll('\\', '/').trim();
    if (rest.isEmpty || rest.replaceAll('/', '').isEmpty) {
      return 'Choose a subfolder inside $dev:';
    }
    if (rest.contains('..')) return 'Path cannot contain ..';
    return null;
  }

  /// Create the folders and read the manifest. Safe to call more than once,
  /// and never throws: a failure is reported through [initError].
  void prepare() {
    if (ready) return;
    try {
      // The manifest always lives under app data, even when books are saved
      // to a user-chosen folder such as ux0:music/Audiobooks.
      Directory('$dataRoot/downloads').createSync(recursive: true);
      Directory(coverDir).createSync(recursive: true);
      try {
        Directory(_downloadRoot).createSync(recursive: true);
      } catch (e) {
        final fallback = '$dataRoot/downloads';
        if (_downloadRoot == fallback) rethrow;
        BootLog.error(
          'downloads: cannot create $_downloadRoot; using $fallback',
          e,
        );
        _downloadRoot = fallback;
        final store = prefs;
        if (store != null) {
          unawaited(store.setString(downloadRootPref, fallback));
        }
        Directory(fallback).createSync(recursive: true);
      }
      _loadManifest();
      ready = true;
      initError = null;
      BootLog.write(
        'downloads: ready at $_downloadRoot (${entries.length} entries)',
      );
    } catch (e) {
      initError = '$e';
      BootLog.error('downloads: prepare', e);
    }
  }

  /// Change the folder new downloads are saved to. Existing files keep their
  /// current paths until [moveDownloads] is called.
  bool setDownloadRoot(String raw) {
    final err = validateDownloadRoot(raw);
    if (err != null) {
      statusMessage = err;
      _emit(force: true);
      return false;
    }
    final normalized = normalizeDownloadRoot(raw);
    if (normalized == _downloadRoot) {
      statusMessage = 'Downloads already save to $normalized';
      _emit(force: true);
      return true;
    }
    try {
      Directory(normalized).createSync(recursive: true);
    } catch (e) {
      statusMessage = 'Cannot create $normalized: $e';
      _emit(force: true);
      return false;
    }
    _downloadRoot = normalized;
    final store = prefs;
    if (store != null) {
      unawaited(store.setString(downloadRootPref, normalized));
    }
    statusMessage = 'New downloads will save to $normalized';
    BootLog.write('downloads: download folder set to $normalized');
    _emit(force: true);
    return true;
  }

  String get caPath => '$dataRoot/ca.pem';

  int get totalDownloadedBytes => entries
      .where((e) => e.completed)
      .fold<int>(0, (sum, e) => sum + e.downloadedBytes);

  int completedCount(AbsBook book) =>
      entries.where((e) => e.itemId == book.id && e.completed).length;

  bool isDownloaded(AbsBook book) {
    if (book.tracks.isNotEmpty) {
      return completedCount(book) == book.tracks.length;
    }
    // A library listing that omits track details: trust recorded entries.
    final forBook = entries.where((e) => e.itemId == book.id).toList();
    return forBook.isNotEmpty && forBook.every((e) => e.completed);
  }

  DownloadEntry? entryForTrack(String itemId, int trackIndex) {
    for (final e in entries) {
      if (e.itemId == itemId && e.trackIndex == trackIndex) return e;
    }
    return null;
  }

  DownloadEntry? activeForBook(String itemId) {
    if (active != null && active!.itemId == itemId && !active!.completed) {
      return active;
    }
    for (final e in _queue) {
      if (e.itemId == itemId) return e;
    }
    return null;
  }

  /// Completed tracks for [itemId], ordered for playback.
  List<DownloadEntry> downloadedTracks(String itemId) {
    final list = entries
        .where((e) =>
            e.itemId == itemId && e.completed && File(e.path).existsSync())
        .toList()
      ..sort((a, b) => a.trackIndex.compareTo(b.trackIndex));
    return list;
  }

  /// Every known track of [itemId] (complete, partial, queued or paused).
  List<DownloadEntry> entriesForBook(String itemId) {
    return entries.where((e) => e.itemId == itemId).toList()
      ..sort((a, b) => a.trackIndex.compareTo(b.trackIndex));
  }

  void _loadManifest() {
    final file = File(_manifestPath);
    if (!file.existsSync()) return;
    try {
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is List) {
        for (final raw in decoded) {
          if (raw is Map<String, dynamic>) {
            final e = DownloadEntry.fromJson(raw);
            // Verify the file is still there; a partially written .part is fine.
            if (e.completed && !File(e.path).existsSync()) continue;
            entries.add(e);
          }
        }
      }
    } catch (e) {
      print('[download] could not read manifest: $e');
    }
  }

  void _saveManifest() {
    try {
      File(_manifestPath).writeAsStringSync(
        jsonEncode(entries.map((e) => e.toJson()).toList()),
      );
    } catch (e) {
      print('[download] could not save manifest: $e');
    }
  }

  void _emit({bool force = false}) {
    final now = DateTime.now();
    if (force ||
        now.difference(_lastNotify) > const Duration(milliseconds: 250)) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  String _safe(String s) {
    var out = s.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (out.isEmpty) out = 'file';
    return out.length > 80 ? out.substring(0, 80) : out;
  }

  /// Human-readable per-book subfolder: sanitized title plus a short item id
  /// suffix so two books with the same title cannot collide.
  String _folderNameFor(String title, String itemId) {
    var base = title
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')
        .replaceAll(RegExp(r'[\x00-\x1F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    base = base.replaceAll(RegExp(r'[. ]+$'), '');
    if (base.isEmpty) base = 'Book';
    if (base.length > 64) base = base.substring(0, 64).trim();
    final idPart = _safe(itemId);
    final suffix = idPart.length > 8 ? idPart.substring(0, 8) : idPart;
    return suffix.isEmpty ? base : '$base [$suffix]';
  }

  void _deleteEmptyDir(String path) {
    if (path == _downloadRoot ||
        path == '$dataRoot/downloads' ||
        path == dataRoot) {
      return;
    }
    try {
      final dir = Directory(path);
      if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
    } catch (_) {}
  }

  /// Queue every track of [book] that isn't already downloaded.
  void enqueueBook(AbsBook book, {bool allowUnsupported = false}) {
    if (book.tracks.isEmpty) {
      statusMessage = 'This book has no audio tracks';
      _emit(force: true);
      return;
    }
    if (!ready) prepare();
    if (!ready) {
      statusMessage = 'Storage unavailable: ${initError ?? "unknown"}';
      _emit(force: true);
      return;
    }
    final folderName = _folderNameFor(book.title, book.id);
    var added = 0;
    for (final track in book.tracks) {
      if (!allowUnsupported && !track.isPlayableOnVita) {
        statusMessage = 'Unsupported audio format: ${track.fileExtension}';
        _emit(force: true);
        continue;
      }
      final existing = entryForTrack(book.id, track.index);
      if (existing != null) {
        if (existing.folderName.isEmpty) existing.folderName = folderName;
        if (existing.completed ||
            _queue.contains(existing) ||
            active == existing) {
          continue;
        }
        // Reuse a persisted, unfinished entry so its `.part` file and byte
        // offset survive and the download can resume with an HTTP Range.
        final part = File('${existing.path}.part');
        if (part.existsSync()) {
          existing.downloadedBytes = part.lengthSync();
          if (existing.totalBytes > 0 &&
              existing.downloadedBytes > existing.totalBytes) {
            existing.downloadedBytes = 0;
            part.deleteSync();
          }
        } else {
          existing.downloadedBytes = 0;
        }
        existing.totalBytes = track.size > 0 ? track.size : existing.totalBytes;
        existing.duration = track.duration;
        existing.title = track.title;
        existing.mimeType = track.mimeType;
        existing.ino = track.ino;
        existing.error = null;
        existing.paused = false;
        _queue.add(existing);
        added++;
        continue;
      }
      final folder = '$_downloadRoot/$folderName';
      try {
        Directory(folder).createSync(recursive: true);
      } catch (e) {
        statusMessage = 'Cannot create folder: $e';
        _emit(force: true);
        continue;
      }
      final ext = track.fileExtension;
      var stem = _safe(track.ino);
      if (stem.toLowerCase().endsWith('.$ext')) {
        stem = stem.substring(0, stem.length - ext.length - 1);
      }
      final filename = '${track.index.toString().padLeft(3, '0')}_$stem.$ext';
      final entry = DownloadEntry(
        itemId: book.id,
        trackIndex: track.index,
        title: track.title,
        filename: filename,
        path: '$folder/$filename',
        folderName: folderName,
        ino: track.ino,
        totalBytes: track.size,
        duration: track.duration,
        mimeType: track.mimeType,
      );
      entries.add(entry);
      _queue.add(entry);
      added++;
    }
    if (added > 0) {
      paused = false;
      statusMessage = 'Queued $added file${added == 1 ? '' : 's'}';
      _saveManifest();
      _emit(force: true);
      _pump();
    }
  }

  void pause() {
    paused = true;
    statusMessage = 'Pausing…';
    _emit(force: true);
  }

  void resume() {
    paused = false;
    _cancelCurrent = false;
    for (final e in entries) {
      if (!e.completed) e.paused = false;
    }
    for (final e in _queue) {
      if (!entries.contains(e)) entries.add(e);
    }
    _saveManifest();
    _emit(force: true);
    _pump();
  }

  void cancel(DownloadEntry entry) {
    _cancelCurrent = true;
    _queue.remove(entry);
    entries.remove(entry);
    try {
      final part = File('${entry.path}.part');
      if (part.existsSync()) part.deleteSync();
      final done = File(entry.path);
      if (done.existsSync()) done.deleteSync();
      final sidecar = File('${entry.path}.part.size');
      if (sidecar.existsSync()) sidecar.deleteSync();
    } catch (_) {}
    _deleteEmptyDir(File(entry.path).parent.path);
    if (active == entry) active = null;
    statusMessage = 'Removed ${entry.title}';
    _saveManifest();
    _emit(force: true);
    if (active == null) _pump();
  }

  void deleteBook(String itemId) {
    final list = entries.where((e) => e.itemId == itemId).toList();
    final dirs = <String>{};
    for (final e in list) {
      _queue.remove(e);
      entries.remove(e);
      dirs.add(File(e.path).parent.path);
      try {
        final f = File(e.path);
        if (f.existsSync()) f.deleteSync();
        final p = File('${e.path}.part');
        if (p.existsSync()) p.deleteSync();
        final sidecar = File('${e.path}.part.size');
        if (sidecar.existsSync()) sidecar.deleteSync();
      } catch (_) {}
    }
    for (final d in dirs) {
      _deleteEmptyDir(d);
    }
    _saveManifest();
    _emit(force: true);
  }

  /// Move all tracked files (completed, partial and queued entries) below the
  /// current [downloadRoot]. Files already in place are left alone. Existing
  /// files at a destination are never overwritten.
  Future<String> moveDownloads() async {
    if (!ready) prepare();
    if (!ready) return 'Storage unavailable: ${initError ?? 'unknown'}';
    if (moving) return 'Already moving downloads…';
    if (entries.isEmpty) {
      statusMessage = 'No downloads to move';
      _emit(force: true);
      return statusMessage!;
    }

    moving = true;
    final wasPaused = paused;
    final hadActive = active != null || _running;
    if (hadActive) {
      paused = true;
      statusMessage = 'Pausing downloads before moving…';
      _emit(force: true);
      var waited = 0;
      while ((active != null || _running) && waited < 150) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        waited++;
      }
      if (active != null || _running) {
        paused = wasPaused;
        moving = false;
        statusMessage = 'Could not pause the active download; try again';
        _emit(force: true);
        return statusMessage!;
      }
    }

    var moved = 0;
    var skipped = 0;
    var failed = 0;
    final errors = <String>[];
    try {
      for (final entry in List<DownloadEntry>.of(entries)) {
        try {
          final folder = entry.folderName.isNotEmpty
              ? entry.folderName
              : _safe(entry.itemId);
          final base = entry.filename.isNotEmpty
              ? entry.filename
              : entry.path.split('/').last;
          final targetPath = '$_downloadRoot/$folder/$base';
          if (targetPath == entry.path) {
            if (entry.folderName.isEmpty) entry.folderName = folder;
            skipped++;
            continue;
          }
          statusMessage = 'Moving ${entry.title}…';
          _emit(force: true);
          final movedAny = await _movePathSet(entry.path, targetPath);
          final targetExists = File(targetPath).existsSync() ||
              File('$targetPath.part').existsSync();
          if (!movedAny && !targetExists) {
            // A queued/paused entry that has not written to disk yet: just
            // point it at the new folder so its download starts there.
            entry.path = targetPath;
            entry.folderName = folder;
            moved++;
            _saveManifest();
            continue;
          }
          if (!targetExists) {
            // Nothing remained at the destination (e.g. only a .part.size
            // sidecar was present); keep the entry path updated.
            entry.path = targetPath;
            entry.folderName = folder;
            moved++;
            _saveManifest();
            continue;
          }
          entry.path = targetPath;
          entry.folderName = folder;
          moved++;
          _saveManifest();
        } catch (e) {
          failed++;
          errors.add('${entry.title}: $e');
        }
      }
    } finally {
      moving = false;
      _saveManifest();
      if (hadActive) {
        paused = wasPaused;
        if (!wasPaused) {
          resume();
        } else {
          _emit(force: true);
        }
      } else {
        _emit(force: true);
      }
    }
    if (errors.isNotEmpty) {
      BootLog.write('downloads: move errors: ${errors.join("; ")}');
    }
    final summary =
        'Move finished: $moved track${moved == 1 ? '' : 's'} now in '
        '$_downloadRoot${skipped > 0 ? ', $skipped already there' : ''}'
        '${failed > 0 ? ', $failed failed' : ''}';
    statusMessage = summary;
    _emit(force: true);
    return summary;
  }

  Future<bool> _movePathSet(String oldPath, String targetPath) async {
    var movedAny = false;
    for (final suffix in const ['', '.part', '.part.size']) {
      final src = File('$oldPath$suffix');
      final dst = File('$targetPath$suffix');
      if (!src.existsSync()) continue;
      if (src.path == dst.path) {
        movedAny = true;
        continue;
      }
      if (dst.existsSync()) {
        throw FileSystemException('Destination already exists', dst.path);
      }
      await _moveFile(src, dst);
      movedAny = true;
    }
    if (movedAny) _deleteEmptyDir(File(oldPath).parent.path);
    return movedAny;
  }

  Future<void> _moveFile(File src, File dst) async {
    await dst.parent.create(recursive: true);
    try {
      await src.rename(dst.path);
      return;
    } on FileSystemException {
      // Cross-device fallback (e.g. ux0: -> uma0:): copy in chunks to a temp
      // file, verify the size, rename, then remove the source.
    }
    final tmp = File('${dst.path}.moving');
    if (tmp.existsSync()) tmp.deleteSync();
    final out = await tmp.open(mode: FileMode.write);
    try {
      await for (final chunk in src.openRead()) {
        out.writeFromSync(chunk);
      }
      await out.flush();
    } finally {
      await out.close();
    }
    if (tmp.lengthSync() != src.lengthSync()) {
      try {
        tmp.deleteSync();
      } catch (_) {}
      throw FileSystemException('Copy size mismatch', src.path);
    }
    if (dst.existsSync()) {
      try {
        tmp.deleteSync();
      } catch (_) {}
      throw FileSystemException('Destination already exists', dst.path);
    }
    await tmp.rename(dst.path);
    await src.delete();
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (!paused && !moving && _queue.isNotEmpty) {
        final entry = _queue.first;
        if (entry.completed || !entries.contains(entry)) {
          _queue.removeAt(0);
          continue;
        }
        active = entry;
        _emit(force: true);
        await _download(entry);
        active = null;
        _queue.removeWhere((e) => identical(e, entry));
        _emit(force: true);
        if (_cancelCurrent) {
          _cancelCurrent = false;
          continue;
        }
      }
    } finally {
      _running = false;
      active = null;
      _saveManifest();
      _emit(force: true);
    }
  }

  Future<void> _download(DownloadEntry entry) async {
    final book = await api.getItem(entry.itemId);
    AbsTrack? track;
    for (final t in book.tracks) {
      if (t.index == entry.trackIndex) {
        track = t;
        break;
      }
    }
    if (track == null) {
      entry.error = 'Track no longer on server';
      _saveManifest();
      return;
    }

    final done = File(entry.path);
    final part = File('${entry.path}.part');
    if (done.existsSync() && done.lengthSync() > 0) {
      entry.downloadedBytes = done.lengthSync();
      entry.totalBytes = entry.downloadedBytes;
      entry.completed = true;
      entry.error = null;
      _saveManifest();
      _emit(force: true);
      return;
    }

    entry.error = null;
    var attempt = 0;
    while (attempt < 4 && !paused && !_cancelCurrent) {
      attempt++;
      try {
        var start = 0;
        if (part.existsSync()) {
          start = part.lengthSync();
          if (entry.totalBytes > 0 && start >= entry.totalBytes) {
            // A previous run finished writing but crashed before renaming.
            part.renameSync(entry.path);
            entry.downloadedBytes = start;
            entry.completed = true;
            _saveManifest();
            _emit(force: true);
            return;
          }
        } else {
          start = 0;
        }

        final resp = await api.openFileStream(
          entry.itemId,
          track,
          rangeStart: start > 0 ? start : null,
        );

        // If the server ignored Range (200 instead of 206), restart cleanly.
        if (start > 0 && resp.statusCode != 206 && resp.statusCode != 200) {
          resp.drain<void>().catchError((_) {});
          throw AbsApiException('HTTP ${resp.statusCode} on resume');
        }
        var append = start > 0 && resp.statusCode == 206;
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          resp.drain<void>().catchError((_) {});
          throw AbsApiException('HTTP ${resp.statusCode}');
        }
        if (start > 0 && !append) {
          start = 0;
          if (part.existsSync()) part.deleteSync();
        }

        // Determine total size from Content-Range, Content-Length, or the
        // metadata from the item.
        final contentRange = resp.headers.value('content-range');
        if (contentRange != null && contentRange.contains('/')) {
          final totalPart = contentRange.split('/').last;
          final parsed = int.tryParse(totalPart);
          if (parsed != null && parsed > 0) entry.totalBytes = parsed;
        } else if (resp.contentLength > 0) {
          entry.totalBytes = start + resp.contentLength;
        }
        if (entry.totalBytes <= 0 && track.size > 0) {
          entry.totalBytes = track.size;
        }
        entry.downloadedBytes = start;
        _emit(force: true);

        final raf = part.openSync(
          mode: append ? FileMode.append : FileMode.write,
        );
        try {
          await for (final chunk in resp) {
            if (paused || _cancelCurrent) {
              await resp.detachSocket().then((s) => s.destroy());
              break;
            }
            raf.writeFromSync(chunk);
            entry.downloadedBytes += chunk.length;
            _emit();
          }
        } finally {
          raf.closeSync();
        }

        if (_cancelCurrent) {
          if (part.existsSync()) part.deleteSync();
          return;
        }
        if (paused) {
          entry.paused = true;
          statusMessage = 'Download paused';
          _saveManifest();
          _emit(force: true);
          return;
        }

        final finalSize = part.lengthSync();
        if (entry.totalBytes > 0 && finalSize < entry.totalBytes) {
          throw const AbsApiException('Connection ended early; will resume');
        }
        part.renameSync(entry.path);
        try {
          final staleSidecar = File('${entry.path}.part.size');
          if (staleSidecar.existsSync()) staleSidecar.deleteSync();
        } catch (_) {}
        entry.downloadedBytes = finalSize;
        entry.totalBytes = finalSize;
        entry.completed = true;
        entry.error = null;
        entry.paused = false;
        statusMessage = 'Downloaded ${entry.title}';
        _saveManifest();
        _emit(force: true);
        return;
      } on AbsApiException catch (e) {
        entry.error = e.message;
        statusMessage = e.message;
        _emit(force: true);
      } on SocketException catch (e) {
        entry.error = 'Network: ${e.message}';
        statusMessage = entry.error;
        _emit(force: true);
      } catch (e) {
        entry.error = '$e';
        statusMessage = 'Download error: $e';
        _emit(force: true);
      }
      if (attempt < 4 && !paused && !_cancelCurrent) {
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }
    if (!entry.completed && !paused && !_cancelCurrent) {
      entry.paused = true;
      statusMessage =
          '${entry.title}: ${entry.error ?? "failed"} — press Resume';
      _saveManifest();
      _emit(force: true);
    }
  }

  /// Name of a book's cached cover file (shared by every screen size).
  String coverCacheName(AbsBook book, {int width = 200}) =>
      '${_safe(book.id)}_${book.updatedAt}_$width.jpg';

  /// Cached cover file path, or null when no cover could be fetched.
  Future<String?> coverPath(AbsBook book, {int width = 200}) async {
    if (book.id.isEmpty) return null;
    final name = coverCacheName(book, width: width);
    final url = api.coverUrl(book.id, width: width, updatedAt: book.updatedAt);
    return imagePath(name, url);
  }

  /// Synchronous cache hit for UI tiles: memory first, then one stat. Returns
  /// null on a miss or a remembered failure so the caller can fetch async.
  String? cachedImagePath(String name) {
    final cached = _imagePaths[name];
    if (cached != null) return cached;
    final miss = _imageMisses[name];
    if (miss != null && DateTime.now().difference(miss) < _imageMissCooldown) {
      return null;
    }
    final file = File('$coverDir/$name');
    if (file.existsSync() && file.lengthSync() > 0) {
      _imagePaths[name] = file.path;
      return file.path;
    }
    return null;
  }

  /// Synchronous cover hit for a book tile (same width as [coverPath]).
  String? coverPathSync(AbsBook book, {int width = 200}) {
    if (book.id.isEmpty) return null;
    return cachedImagePath(coverCacheName(book, width: width));
  }

  /// Cached image (cover, series thumbnail, author photo) fetched once and
  /// stored under the app's cache folder.
  Future<String?> imagePath(String name, String url) async {
    if (!ready) return null;
    final hit = cachedImagePath(name);
    if (hit != null) return hit;
    final existing = _coverInFlight[name];
    if (existing != null) return existing;
    final miss = _imageMisses[name];
    if (miss != null && DateTime.now().difference(miss) < _imageMissCooldown) {
      return null;
    }

    // One image request at a time: many simultaneous TLS handshakes are the
    // quickest way to exhaust the Vita's memory and network stack. The shared
    // client keeps the connection alive, so the next image skips the
    // handshake.
    final turn = _coverChain;
    final completer = Completer<void>();
    _coverChain = completer.future;
    await turn;
    final future = _fetchImage(url, name, '$coverDir/$name');
    _coverInFlight[name] = future;
    try {
      return await future;
    } finally {
      _coverInFlight.remove(name);
      completer.complete();
    }
  }

  Future<String?> _fetchImage(String url, String name, String dest) async {
    try {
      final req = await _imageClient.openUrl('GET', Uri.parse(url));
      req.headers.set('Accept', 'image/*');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        await resp.drain<void>().catchError((_) {});
        _imageMisses[name] = DateTime.now();
        return null;
      }
      final out = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in resp) {
        total += chunk.length;
        if (total > 2 * 1024 * 1024) break;
        out.add(chunk);
      }
      final bytes = out.takeBytes();
      if (bytes.isEmpty) {
        _imageMisses[name] = DateTime.now();
        return null;
      }
      File(dest).writeAsBytesSync(bytes);
      _imageMisses.remove(name);
      _imagePaths[name] = dest;
      _pruneCovers();
      return dest;
    } catch (_) {
      _imageMisses[name] = DateTime.now();
      return null;
    }
  }

  /// Drop remembered failures so covers can be tried again (library refresh).
  void retryFailedImages() {
    _imageMisses.clear();
  }

  /// Called when the custom CA changes: the pooled client must reconnect.
  void resetImageClient() {
    _imageHttp?.close(force: true);
    _imageHttp = null;
  }

  /// Fetch covers for the loaded shelf in the background, in page order, so
  /// scrolling through books shows artwork already on the card.
  Future<void> prefetchBookCovers(Iterable<AbsBook> books,
      {int width = 200}) async {
    for (final book in books) {
      if (book.id.isEmpty) continue;
      final name = coverCacheName(book, width: width);
      if (cachedImagePath(name) != null) continue;
      await coverPath(book, width: width);
      // Let visible tiles and interactions slip in between requests.
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
  }

  void _pruneCovers() {
    final dir = Directory(coverDir);
    if (!dir.existsSync()) return;
    final files = dir.listSync().whereType<File>().toList()
      ..sort((a, b) => a.lastModifiedSync().compareTo(b.lastModifiedSync()));
    while (files.length > 200) {
      try {
        final f = files.removeAt(0);
        final name =
            f.uri.pathSegments.isNotEmpty ? f.uri.pathSegments.last : '';
        f.deleteSync();
        if (name.isNotEmpty && _imagePaths[name] == f.path) {
          _imagePaths.remove(name);
        }
      } catch (_) {
        break;
      }
    }
  }
}

/// Persists playback positions to retry later when offline.
class PendingProgress {
  static const _key = 'abs_vita.pending_progress';
  final PrefsStore prefs;

  PendingProgress(this.prefs);

  List<Map<String, dynamic>> load() {
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw);
      return list is List
          ? list.whereType<Map<String, dynamic>>().toList()
          : [];
    } catch (_) {
      return [];
    }
  }

  Future<void> add(String itemId, double currentTime, double duration) async {
    final list = load()
      ..removeWhere((p) => p['itemId'] == itemId)
      ..add({
        'itemId': itemId,
        'currentTime': currentTime,
        'duration': duration,
        'at': DateTime.now().millisecondsSinceEpoch,
      });
    // Keep the queue small so we don't hammer the server on reconnect.
    while (list.length > 40) list.removeAt(0);
    await prefs.setString(_key, jsonEncode(list));
  }

  Future<int> flush(AbsApi api) async {
    if (!api.isSignedIn) return 0;
    var sent = 0;
    final remaining = <Map<String, dynamic>>[];
    for (final p in load()) {
      try {
        await api.updateProgress(
          itemId: p['itemId'] as String,
          currentTime: (p['currentTime'] as num).toDouble(),
          duration: (p['duration'] as num).toDouble(),
        );
        sent++;
      } catch (_) {
        remaining.add(p);
      }
    }
    await prefs.setString(_key, jsonEncode(remaining));
    return sent;
  }
}
