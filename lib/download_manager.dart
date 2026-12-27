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
  final AbsApi api;
  late final String dataRoot;
  late final String downloadDir;
  late final String coverDir;
  late final String _manifestPath;

  final List<DownloadEntry> entries = [];
  final List<DownloadEntry> _queue = [];
  DownloadEntry? active;
  String? statusMessage;
  bool paused = false;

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

  DownloadManager(this.api, {String? dataRootOverride}) {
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
    downloadDir = '$dataRoot/downloads';
    coverDir = '$dataRoot/cache/covers';
    _manifestPath = '$downloadDir/manifest.json';
  }

  /// Create the folders and read the manifest. Safe to call more than once,
  /// and never throws: a failure is reported through [initError].
  void prepare() {
    if (ready) return;
    try {
      Directory(downloadDir).createSync(recursive: true);
      Directory(coverDir).createSync(recursive: true);
      _loadManifest();
      ready = true;
      initError = null;
      BootLog.write(
        'downloads: ready at $downloadDir (${entries.length} entries)',
      );
    } catch (e) {
      initError = '$e';
      BootLog.error('downloads: prepare', e);
    }
  }

  String get caPath => '$dataRoot/ca.pem';

  int get totalDownloadedBytes => entries
      .where((e) => e.completed)
      .fold<int>(0, (sum, e) => sum + e.downloadedBytes);

  int completedCount(AbsBook book) => entries
      .where((e) => e.itemId == book.id && e.completed)
      .length;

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
        .where((e) => e.itemId == itemId && e.completed && File(e.path).existsSync())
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
    if (force || now.difference(_lastNotify) > const Duration(milliseconds: 250)) {
      _lastNotify = now;
      notifyListeners();
    }
  }

  String _safe(String s) {
    var out = s.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (out.isEmpty) out = 'file';
    return out.length > 80 ? out.substring(0, 80) : out;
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
    var added = 0;
    for (final track in book.tracks) {
      if (!allowUnsupported && !track.isPlayableOnVita) {
        statusMessage = 'Unsupported audio format: ${track.fileExtension}';
        _emit(force: true);
        continue;
      }
      final existing = entryForTrack(book.id, track.index);
      if (existing != null) {
        if (existing.completed || _queue.contains(existing) || active == existing) {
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
      final folder = '$downloadDir/${_safe(book.id)}';
      try {
        Directory(folder).createSync(recursive: true);
      } catch (e) {
        statusMessage = 'Cannot create folder: $e';
        _emit(force: true);
        continue;
      }
      final filename =
          '${track.index.toString().padLeft(3, '0')}_${_safe(track.ino)}.${track.fileExtension}';
      final entry = DownloadEntry(
        itemId: book.id,
        trackIndex: track.index,
        title: track.title,
        filename: filename,
        path: '$folder/$filename',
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
    } catch (_) {}
    if (active == entry) active = null;
    statusMessage = 'Removed ${entry.title}';
    _saveManifest();
    _emit(force: true);
    if (active == null) _pump();
  }

  void deleteBook(String itemId) {
    final list = entries.where((e) => e.itemId == itemId).toList();
    for (final e in list) {
      _queue.remove(e);
      entries.remove(e);
      try {
        final f = File(e.path);
        if (f.existsSync()) f.deleteSync();
        final p = File('${e.path}.part');
        if (p.existsSync()) p.deleteSync();
      } catch (_) {}
    }
    final folder = Directory('$downloadDir/${_safe(itemId)}');
    if (folder.existsSync()) {
      try {
        folder.deleteSync(recursive: true);
      } catch (_) {}
    }
    _saveManifest();
    _emit(force: true);
  }

  Future<void> _pump() async {
    if (_running) return;
    _running = true;
    try {
      while (!paused && _queue.isNotEmpty) {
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
      statusMessage = '${entry.title}: ${entry.error ?? "failed"} — press Resume';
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
  Future<void> prefetchBookCovers(Iterable<AbsBook> books, {int width = 200}) async {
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
        final name = f.uri.pathSegments.isNotEmpty ? f.uri.pathSegments.last : '';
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
