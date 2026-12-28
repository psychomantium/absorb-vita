import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'boot_log.dart';
import 'prefs.dart';
import 'version.dart';

/// One GitHub release.
class UpdateInfo {
  final String tagName;
  final String name;
  final String notes;
  final String htmlUrl;
  final String vpkUrl;
  final String publishedAt;

  const UpdateInfo({
    required this.tagName,
    required this.name,
    required this.notes,
    required this.htmlUrl,
    required this.vpkUrl,
    required this.publishedAt,
  });

  factory UpdateInfo.fromJson(Map<String, dynamic> json) {
    final tag = (json['tag_name'] as String?) ?? '';
    var vpk = '';
    final assets = json['assets'];
    if (assets is List) {
      for (final raw in assets) {
        if (raw is Map && raw['name'] == 'absorb_vita.vpk') {
          final url = raw['browser_download_url'];
          if (url is String && url.isNotEmpty) vpk = url;
          break;
        }
      }
    }
    if (vpk.isEmpty) {
      vpk =
          'https://github.com/psychomantium/absorb-vita/releases/latest/download/absorb_vita.vpk';
    }
    return UpdateInfo(
      tagName: tag,
      name: (json['name'] as String?) ?? tag,
      notes: (json['body'] as String?) ?? '',
      htmlUrl: (json['html_url'] as String?) ?? '',
      vpkUrl: vpk,
      publishedAt: (json['published_at'] as String?) ?? '',
    );
  }
}

/// Checks GitHub Releases for a newer Absorb Vita version and optionally
/// downloads the new VPK to `ux0:data/ABSOR0001/updates/`.
class UpdateChecker extends ChangeNotifier {
  static const String latestReleaseUrl =
      'https://api.github.com/repos/psychomantium/absorb-vita/releases/latest';
  static const String _kLastCheck = 'abs_vita.update_last_check';
  static const String _kAutoCheck = 'abs_vita.update_auto';
  static const String _kSkipped = 'abs_vita.update_skipped';
  static const Duration _checkInterval = Duration(hours: 24);

  final PrefsStore prefs;
  final String dataRoot;
  final String apiUrl;
  final String currentVersion;

  UpdateInfo? available;
  bool checking = false;
  bool downloading = false;
  String? message;
  String? downloadError;
  String? downloadedPath;
  int downloadedBytes = 0;
  int totalBytes = 0;
  String? skippedVersion;
  DateTime? lastChecked;

  UpdateChecker({
    required this.prefs,
    required this.dataRoot,
    this.apiUrl = latestReleaseUrl,
    this.currentVersion = kAbsorbVitaVersion,
  }) {
    skippedVersion = prefs.getString(_kSkipped);
  }

  bool get autoCheckEnabled => prefs.getString(_kAutoCheck) != '0';

  bool get hasUpdate => available != null;

  bool get showBanner =>
      available != null &&
      skippedVersion != available!.tagName &&
      downloadedPath == null;

  Future<void> setAutoCheck(bool enabled) async {
    await prefs.setString(_kAutoCheck, enabled ? '1' : '0');
    notifyListeners();
  }

  void skipVersion(String tag) {
    skippedVersion = tag;
    unawaited(prefs.setString(_kSkipped, tag));
    notifyListeners();
  }

  /// Called on app start. Checks at most once every 24 hours and remembers
  /// the result so restarting the app does not hammer the GitHub API.
  Future<void> autoCheck() async {
    if (!autoCheckEnabled || checking) return;
    final last = DateTime.tryParse(prefs.getString(_kLastCheck) ?? '');
    if (last != null &&
        DateTime.now().toUtc().difference(last) < _checkInterval) {
      final saved = prefs.getString('abs_vita.update_available_tag');
      if (saved != null &&
          saved.isNotEmpty &&
          compareVersions(saved, currentVersion) > 0) {
        final notes = prefs.getString('abs_vita.update_available_notes') ?? '';
        final url = prefs.getString('abs_vita.update_available_url') ?? '';
        available = UpdateInfo(
          tagName: saved,
          name: saved,
          notes: notes,
          htmlUrl: '',
          vpkUrl: url.isNotEmpty
              ? url
              : 'https://github.com/psychomantium/absorb-vita/releases/latest/download/absorb_vita.vpk',
          publishedAt: '',
        );
        skippedVersion = prefs.getString(_kSkipped);
        _refreshDownloadedState();
        notifyListeners();
      }
      return;
    }
    await check(manual: false);
  }

  Future<void> checkNow() => check(manual: true);

  Future<void> check({bool manual = false}) async {
    if (checking) return;
    checking = true;
    if (manual) message = 'Checking GitHub Releases…';
    downloadError = null;
    notifyListeners();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(apiUrl));
      req.headers.set('User-Agent', 'Absorb-Vita/$currentVersion');
      req.headers.set('Accept', 'application/vnd.github+json');
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) {
        await resp.drain<void>().catchError((_) {});
        throw Exception('GitHub returned HTTP ${resp.statusCode}');
      }
      final builder = BytesBuilder(copy: false);
      var bytes = 0;
      await for (final chunk in resp.timeout(const Duration(seconds: 12))) {
        bytes += chunk.length;
        if (bytes > 512 * 1024) break;
        builder.add(chunk);
      }
      final decoded = jsonDecode(utf8.decode(builder.takeBytes()));
      if (decoded is! Map<String, dynamic>) {
        throw Exception('Invalid release data');
      }
      final info = UpdateInfo.fromJson(decoded);
      if (info.tagName.isEmpty) throw Exception('Release has no tag name');
      final newer = compareVersions(info.tagName, currentVersion) > 0;
      final oldTag = available?.tagName;
      available = newer ? info : null;
      skippedVersion = prefs.getString(_kSkipped);
      if (!newer) {
        message = 'Up to date (v$currentVersion)';
        await prefs.remove('abs_vita.update_available_tag');
        await prefs.remove('abs_vita.update_available_notes');
        await prefs.remove('abs_vita.update_available_url');
      } else {
        message =
            'Update available: v${info.tagName.replaceFirst(RegExp(r'^v'), '')}';
        await prefs.setString('abs_vita.update_available_tag', info.tagName);
        await prefs.setString('abs_vita.update_available_notes', info.notes);
        await prefs.setString('abs_vita.update_available_url', info.vpkUrl);
        if (oldTag != info.tagName) {
          downloadedPath = null;
          downloadedBytes = 0;
          totalBytes = 0;
        }
      }
      lastChecked = DateTime.now().toUtc();
      await prefs.setString(_kLastCheck, lastChecked!.toIso8601String());
      _refreshDownloadedState();
      BootLog.write('update: $message');
    } catch (e) {
      if (manual) message = 'Update check failed: $e';
      BootLog.write('update check: $e');
    } finally {
      checking = false;
      client.close(force: true);
      notifyListeners();
    }
  }

  static int compareVersions(String a, String b) {
    List<int> parse(String value) {
      final match = RegExp(r'\d+(?:\.\d+)*').firstMatch(value.trim());
      if (match == null) return const [0];
      return match
          .group(0)!
          .split('.')
          .map((p) => int.tryParse(p) ?? 0)
          .toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final n = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < n; i++) {
      final x = i < pa.length ? pa[i] : 0;
      final y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }

  String _safeTag(String tag) =>
      tag.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  String pathFor(UpdateInfo info) =>
      '$dataRoot/updates/absorb_vita-${_safeTag(info.tagName)}.vpk';

  void _refreshDownloadedState() {
    final info = available;
    if (info == null) return;
    final f = File(pathFor(info));
    if (f.existsSync() && f.lengthSync() > 0) {
      downloadedPath = f.path;
      downloadedBytes = f.lengthSync();
      totalBytes = downloadedBytes;
    }
  }

  /// Download the available release VPK to `ux0:data/ABSOR0001/updates/`.
  /// Supports resuming a partial `.part` file. Returns the local path or null
  /// on failure (see [downloadError]).
  Future<String?> downloadUpdate() async {
    final info = available;
    if (info == null) return null;
    if (downloading) return downloadedPath;
    downloading = true;
    downloadError = null;
    notifyListeners();
    final dir = Directory('$dataRoot/updates');
    final path = pathFor(info);
    final done = File(path);
    if (done.existsSync() && done.lengthSync() > 0) {
      downloading = false;
      downloadedPath = path;
      downloadedBytes = totalBytes = done.lengthSync();
      message = 'Update downloaded: ${info.tagName}';
      notifyListeners();
      return path;
    }
    final part = File('$path.part');
    var start = part.existsSync() ? part.lengthSync() : 0;
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      dir.createSync(recursive: true);
      Future<HttpClientResponse> open(int rangeStart) async {
        final req = await client.getUrl(Uri.parse(info.vpkUrl));
        req.headers.set('User-Agent', 'Absorb-Vita/$currentVersion');
        req.headers.set('Accept', 'application/octet-stream');
        if (rangeStart > 0) req.headers.set('Range', 'bytes=$rangeStart-');
        return req.close().timeout(const Duration(seconds: 30));
      }

      var resp = await open(start);
      if (start > 0 && resp.statusCode == 200) {
        await resp.drain<void>().catchError((_) {});
        if (part.existsSync()) part.deleteSync();
        start = 0;
        resp = await open(0);
      }
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.drain<void>().catchError((_) {});
        throw Exception('Download returned HTTP ${resp.statusCode}');
      }
      final append = start > 0 && resp.statusCode == 206;
      if (!append) start = 0;
      final cr = resp.headers.value('content-range');
      if (cr != null && cr.contains('/')) {
        final n = int.tryParse(cr.split('/').last);
        if (n != null && n > 0) totalBytes = n;
      }
      if (totalBytes == 0 && resp.contentLength > 0) {
        totalBytes = start + resp.contentLength;
      }
      final raf =
          part.openSync(mode: append ? FileMode.append : FileMode.write);
      var got = start;
      downloadedBytes = got;
      notifyListeners();
      var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
      try {
        await for (final chunk in resp) {
          raf.writeFromSync(chunk);
          got += chunk.length;
          downloadedBytes = got;
          final now = DateTime.now();
          if (now.difference(lastNotify) > const Duration(milliseconds: 150)) {
            lastNotify = now;
            notifyListeners();
          }
        }
      } finally {
        raf.closeSync();
      }
      if (totalBytes > 0 && got < totalBytes) {
        throw Exception('Download ended early; press Download to resume');
      }
      part.renameSync(path);
      downloadedPath = path;
      downloadedBytes = got;
      totalBytes = got;
      message = 'Update downloaded: ${info.tagName}';
      BootLog.write('update: saved $path');
      return path;
    } catch (e) {
      downloadError = '$e';
      message = 'Update download failed: $e';
      BootLog.write('update download: $e');
      return null;
    } finally {
      downloading = false;
      client.close(force: true);
      notifyListeners();
    }
  }
}
