import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import 'abs_api.dart';
import 'boot_log.dart';
import 'download_manager.dart';
import 'models.dart';
import 'prefs.dart';

/// Playback controller for downloaded and streaming audiobooks.
///
/// The Vita audio plugin plays local files only, so "streaming" is progressive
/// playback of the file the downloader is writing (`.part` for MP3, which the
/// bundled audioplayers_vita copy knows to wait on at EOF). Formats the native
/// player cannot open progressively (M4A/AAC, WAV) are downloaded first and
/// then played. Positions are polled from the plugin and synced back to
/// Audiobookshelf.
class VitaPlayer extends ChangeNotifier {
  final AbsApi api;
  final DownloadManager downloads;
  final PendingProgress pending;
  final PrefsStore prefs;

  AudioPlayer? _audio;
  bool _audioFailed = false;

  AbsBook? book;
  List<DownloadEntry> queue = const [];
  int trackPos = 0;
  bool playing = false;
  bool loading = false;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  String? error;

  /// Transient message while preparing/buffering a streamed track.
  String? buffering;
  double? localResumeSeconds;

  Timer? _pollTimer;
  Timer? _syncTimer;
  Duration? _pendingSeek;
  int _pollBusy = 0;
  double _lastSyncedSeconds = -1;
  int _playToken = 0;

  /// Called whenever playback progress is about to be saved (locally and to
  /// Audiobookshelf). Lets the app update library tiles and Continue shelf.
  void Function(
          String itemId, double currentTime, double duration, bool isFinished)?
      onProgressUpdate;

  // Sleep timer: either a wall-clock time or a book position (chapter end).
  DateTime? _sleepAt;
  int? _sleepMinutes;
  double? _sleepChapterEnd;
  Timer? _sleepTick;

  bool get sleepActive => _sleepAt != null || _sleepChapterEnd != null;
  int? get sleepRemainingMinutes => _sleepMinutes;
  bool get sleepAtChapterEnd => _sleepChapterEnd != null;

  String? get sleepLabel {
    final at = _sleepAt;
    if (at != null) {
      final left = at.difference(DateTime.now());
      return 'Sleep in ${formatTime(left.isNegative ? Duration.zero : left)}';
    }
    if (_sleepChapterEnd != null) return 'Sleep at chapter end';
    return null;
  }

  void setSleepTimer(Duration? duration) {
    _sleepAt = duration == null ? null : DateTime.now().add(duration);
    _sleepMinutes = duration?.inMinutes;
    _sleepChapterEnd = null;
    _syncSleepTicker();
    notifyListeners();
  }

  void setSleepAtChapterEnd() {
    final b = book;
    if (b == null) return;
    double? end;
    if (b.chapters.isNotEmpty) {
      final idx = currentChapterIndex.clamp(0, b.chapters.length - 1);
      final ch = b.chapters[idx];
      end = ch.end > ch.start
          ? ch.end
          : (idx + 1 < b.chapters.length
              ? b.chapters[idx + 1].start
              : (bookDuration > 0 ? bookDuration : null));
    } else if (bookDuration > 0) {
      end = bookDuration;
    }
    if (end == null) return;
    _sleepAt = null;
    _sleepMinutes = null;
    _sleepChapterEnd = end;
    _syncSleepTicker();
    notifyListeners();
  }

  void clearSleepTimer() {
    _sleepAt = null;
    _sleepMinutes = null;
    _sleepChapterEnd = null;
    _syncSleepTicker();
    notifyListeners();
  }

  void _syncSleepTicker() {
    if (_sleepAt == null && _sleepChapterEnd == null) {
      _sleepTick?.cancel();
      _sleepTick = null;
      return;
    }
    _sleepTick ??=
        Timer.periodic(const Duration(seconds: 1), (_) => _checkSleep());
  }

  Future<void> _checkSleep() async {
    if (!sleepActive) {
      _syncSleepTicker();
      return;
    }
    final at = _sleepAt;
    if (at != null && !DateTime.now().isBefore(at)) {
      _sleepAt = null;
      _sleepMinutes = null;
      _syncSleepTicker();
      await pause();
      notifyListeners();
      return;
    }
    final end = _sleepChapterEnd;
    if (end != null && playing && bookSeconds >= end) {
      _sleepChapterEnd = null;
      _syncSleepTicker();
      await pause();
      notifyListeners();
      return;
    }
    if (_sleepAt != null) notifyListeners();
  }

  VitaPlayer(this.api, this.downloads, this.pending, this.prefs);

  static String _posKey(String itemId) => 'abs_vita.pos.$itemId';

  /// The plugin player, created on demand. Null when it cannot be created.
  AudioPlayer? get _player {
    final existing = _audio;
    if (existing != null) return existing;
    if (_audioFailed) return null;
    try {
      final player = AudioPlayer();
      // ignore: invalid_use_of_visible_for_testing_member
      player.creatingCompleter.future.catchError((Object e) {
        BootLog.error('audio: create', e);
        _audioFailed = true;
        error = 'Audio player unavailable: $e';
        notifyListeners();
      });
      player.onPlayerComplete.listen(
        (_) {
          if (!playing) return;
          _nextTrack(auto: true);
        },
        onError: (Object e) => _audioError(e),
      );
      player.onDurationChanged.listen(
        (d) {
          if (d > Duration.zero) {
            duration = d;
            notifyListeners();
          }
        },
        onError: (Object e) => _audioError(e),
      );
      player.onPlayerStateChanged.listen(
        (state) {
          playing = state == PlayerState.playing;
          if (!playing) {
            _syncNow();
            _stopTimers();
          }
          notifyListeners();
        },
        onError: (Object e) => _audioError(e),
      );
      _audio = player;
      return player;
    } catch (e) {
      BootLog.error('audio: construct', e);
      _audioFailed = true;
      error = 'Audio player unavailable: $e';
      notifyListeners();
      return null;
    }
  }

  void _audioError(Object e) {
    BootLog.error('audio', e);
    error = 'Audio error: $e';
    notifyListeners();
  }

  bool get isStreamingCurrent {
    if (trackPos < 0 || trackPos >= queue.length) return false;
    final e = queue[trackPos];
    return !e.completed;
  }

  DownloadEntry? get currentEntry =>
      (trackPos >= 0 && trackPos < queue.length) ? queue[trackPos] : null;

  double get bookSeconds {
    var sec = 0.0;
    for (var i = 0; i < trackPos && i < queue.length; i++) {
      sec += queue[i].duration;
    }
    return sec + position.inMilliseconds / 1000.0;
  }

  double get bookDuration {
    if (book != null && book!.duration > 0) return book!.duration;
    return queue.fold<double>(0, (sum, e) => sum + e.duration);
  }

  int get currentChapterIndex {
    final b = book;
    if (b == null || b.chapters.isEmpty) return -1;
    final sec = bookSeconds;
    for (var i = b.chapters.length - 1; i >= 0; i--) {
      if (sec >= b.chapters[i].start) return i;
    }
    return 0;
  }

  String get currentChapterTitle {
    final i = currentChapterIndex;
    if (i >= 0 && book != null) return book!.chapters[i].title;
    return book?.title ?? '';
  }

  /// Open a book. With [streamIfNeeded], a book that is not fully downloaded
  /// starts downloading and plays as soon as the wanted track has enough data
  /// (MP3 progressively; other formats wait for the file to complete).
  Future<void> openBook(
    AbsBook b, {
    double? startSeconds,
    bool streamIfNeeded = false,
  }) async {
    final token = ++_playToken;
    _sleepAt = null;
    _sleepMinutes = null;
    _sleepChapterEnd = null;
    _syncSleepTicker();
    List<DownloadEntry> q;
    if (downloads.isDownloaded(b)) {
      q = downloads.downloadedTracks(b.id);
    } else if (streamIfNeeded) {
      if (downloads.activeForBook(b.id) == null) {
        downloads.enqueueBook(b);
      }
      q = downloads.entriesForBook(b.id);
    } else {
      q = downloads.downloadedTracks(b.id);
    }
    if (q.isEmpty) {
      error = streamIfNeeded && b.tracks.isNotEmpty
          ? 'This book has no playable audio format '
              '(MP3, M4A/AAC, WAV, FLAC or OGG Vorbis)'
          : 'Download this book first to play it offline';
      notifyListeners();
      return;
    }

    final audio = _player;
    if (audio == null) {
      notifyListeners();
      return;
    }
    // Stop whatever was playing before the new book state is published.
    unawaited(audio.stop().catchError((Object e) {
      BootLog.error('audio: stop', e);
    }));

    _stopTimers();
    book = b;
    queue = q;
    error = null;
    buffering = null;
    loading = true;
    playing = false;
    position = Duration.zero;
    duration = Duration.zero;
    _pendingSeek = null;
    _lastSyncedSeconds = -1;

    final resume = startSeconds ??
        b.progress?.currentTime ??
        double.tryParse(prefs.getString(_posKey(b.id)) ?? '');
    localResumeSeconds = resume;
    notifyListeners();

    final target = _locate(resume ?? 0);
    trackPos = target.$1;
    _pendingSeek = target.$2 > 1
        ? Duration(milliseconds: (target.$2 * 1000).round())
        : null;
    await _playCurrent();
    if (token != _playToken) return;
  }

  /// (track index, offset in seconds within that track)
  (int, double) _locate(double bookTime) {
    var start = 0.0;
    for (var i = 0; i < queue.length; i++) {
      final len = queue[i].duration;
      if (bookTime < start + len || i == queue.length - 1) {
        return (i, (bookTime - start).clamp(0.0, len > 0 ? len : bookTime));
      }
      start += len;
    }
    return (0, 0);
  }

  static bool _isMp3Entry(DownloadEntry entry) {
    final lower = '${entry.mimeType} ${entry.path}'.toLowerCase();
    return lower.contains('mpeg') ||
        lower.contains('mp3') ||
        lower.contains('audio/mp3');
  }

  static bool _isFlacEntry(DownloadEntry entry) {
    final lower = '${entry.mimeType} ${entry.path}'.toLowerCase();
    return lower.contains('flac');
  }

  static bool _isVorbisEntry(DownloadEntry entry) {
    final lower = '${entry.mimeType} ${entry.path}'.toLowerCase();
    if (lower.contains('opus')) return false;
    return lower.contains('vorbis') ||
        lower.contains('.ogg') ||
        lower.contains('.oga');
  }

  static bool _isM4aEntry(DownloadEntry entry) {
    final lower = '${entry.mimeType} ${entry.path}'.toLowerCase();
    return lower.contains('mp4') ||
        lower.contains('m4a') ||
        lower.contains('m4b') ||
        lower.contains('aac');
  }

  /// Walk top-level MP4 boxes to find whether the `moov` index comes before
  /// the audio `mdat`. Only then can sceAvPlayer start from a partial `.part`
  /// file; if `mdat` comes first the index is at the end and the whole file
  /// must be downloaded first.
  static ({bool faststart, bool needMore, int needBytes}) _probeM4a(
    File part,
    int totalBytes,
  ) {
    var faststart = false;
    var needMore = false;
    var needBytes = 0;
    try {
      final len = part.lengthSync();
      final raf = part.openSync();
      try {
        var pos = 0;
        for (var guard = 0; guard < 16; guard++) {
          if (pos + 8 > len) {
            needMore = true;
            break;
          }
          raf.setPositionSync(pos);
          final h = raf.readSync(8);
          if (h.length < 8) {
            needMore = true;
            break;
          }
          var size = (h[0] << 24) | (h[1] << 16) | (h[2] << 8) | h[3];
          final type = String.fromCharCodes(h.sublist(4, 8));
          var headerSize = 8;
          if (size == 1) {
            if (pos + 16 > len) {
              needMore = true;
              break;
            }
            final ext = raf.readSync(8);
            if (ext.length < 8) {
              needMore = true;
              break;
            }
            var big = 0;
            for (var i = 0; i < 8; i++) {
              big = (big << 8) | ext[i];
            }
            if (big <= 0) break;
            size = big;
            headerSize = 16;
          } else if (size == 0) {
            if (type == 'moov') {
              faststart = true;
              needBytes = len;
            }
            break;
          }
          if (size < headerSize) break;
          if (type == 'moov') {
            faststart = true;
            needBytes = pos + size + 256 * 1024;
            break;
          }
          if (type == 'mdat') {
            // moov is after the audio: cannot start progressively.
            break;
          }
          pos += size;
        }
      } finally {
        raf.closeSync();
      }
    } catch (_) {
      return (faststart: false, needMore: false, needBytes: 0);
    }
    if (faststart && totalBytes > 0 && needBytes > totalBytes) {
      needBytes = totalBytes;
    }
    return (faststart: faststart, needMore: needMore, needBytes: needBytes);
  }

  /// Bytes needed before an MP3 regardless of ID3 tag can be decoded from the
  /// start. Reads the ID3v2 header so a large cover tag is fully downloaded.
  static int _mp3Threshold(File part, int totalBytes) {
    var threshold = 256 * 1024;
    try {
      if (part.existsSync() && part.lengthSync() >= 10) {
        final raf = part.openSync();
        final head = raf.readSync(10);
        raf.closeSync();
        if (head.length >= 10 &&
            head[0] == 0x49 &&
            head[1] == 0x44 &&
            head[2] == 0x33) {
          final size = ((head[6] & 0x7f) << 21) |
              ((head[7] & 0x7f) << 14) |
              ((head[8] & 0x7f) << 7) |
              (head[9] & 0x7f);
          threshold = 10 + size + 64 * 1024;
          if ((head[5] & 0x10) != 0) threshold += 10;
        }
      }
    } catch (_) {}
    if (totalBytes > 0 && threshold > totalBytes) return totalBytes;
    return threshold;
  }

  /// Bytes needed for dr_flac to open the stream: the "fLaC" marker, every
  /// metadata block (Vorbis comments, cover picture) and a little audio.
  static int _flacThreshold(File part, int totalBytes) {
    var threshold = 128 * 1024;
    try {
      final len = part.existsSync() ? part.lengthSync() : 0;
      if (len >= 4) {
        final raf = part.openSync();
        try {
          final magic = raf.readSync(4);
          if (magic.length == 4 &&
              magic[0] == 0x66 &&
              magic[1] == 0x4c &&
              magic[2] == 0x61 &&
              magic[3] == 0x43) {
            var pos = 4;
            for (var guard = 0; guard < 32; guard++) {
              if (pos + 4 > len) {
                threshold = pos + 4 + 64 * 1024;
                break;
              }
              raf.setPositionSync(pos);
              final h = raf.readSync(4);
              if (h.length < 4) {
                threshold = pos + 4 + 64 * 1024;
                break;
              }
              final last = (h[0] & 0x80) != 0;
              final size = (h[1] << 16) | (h[2] << 8) | h[3];
              pos += 4 + size;
              if (last) {
                threshold = pos + 64 * 1024;
                break;
              }
            }
          }
        } finally {
          raf.closeSync();
        }
      }
    } catch (_) {}
    if (totalBytes > 0 && threshold > totalBytes) return totalBytes;
    return threshold;
  }

  Future<String?> _prepareEntry(
    DownloadEntry entry,
    int token, {
    int seekMs = 0,
  }) async {
    final done = File(entry.path);
    if (entry.completed && done.existsSync()) return entry.path;
    final isMp3 = _isMp3Entry(entry);
    final isFlac = _isFlacEntry(entry);
    final isM4a = _isM4aEntry(entry);
    final part = File('${entry.path}.part');
    String? lastNote;
    while (token == _playToken) {
      if (entry.completed && done.existsSync()) return entry.path;
      if (entry.paused && entry.error != null && !entry.completed) {
        error = 'Download error: ${entry.error}';
        buffering = null;
        notifyListeners();
        return null;
      }
      if ((isMp3 || isFlac || isM4a) && seekMs <= 2000 && part.existsSync()) {
        final len = part.lengthSync();
        if (isM4a) {
          if (len >= 256 * 1024 ||
              (entry.totalBytes > 0 && len >= entry.totalBytes)) {
            final probe = _probeM4a(part, entry.totalBytes);
            if (probe.faststart) {
              if (len >= probe.needBytes && len > 0) {
                if (entry.totalBytes > 0) {
                  try {
                    File('${part.path}.size')
                        .writeAsStringSync('${entry.totalBytes}');
                  } catch (_) {}
                }
                return part.path;
              }
              lastNote = downloads.paused
                  ? 'Download paused — resume from Downloads'
                  : 'Buffering ${formatBytes(len)} of '
                      '${entry.totalBytes > 0 ? formatBytes(entry.totalBytes) : "audio"}…';
            } else if (probe.needMore) {
              lastNote = downloads.paused
                  ? 'Download paused — resume from Downloads'
                  : 'Buffering ${formatBytes(len)} of '
                      '${entry.totalBytes > 0 ? formatBytes(entry.totalBytes) : "audio"}…';
            } else {
              lastNote = downloads.paused
                  ? 'Download paused — resume from Downloads'
                  : entry.totalBytes > 0
                      ? 'M4B index is at the end — downloading fully (${(entry.fraction * 100).toStringAsFixed(0)}%)…'
                      : 'M4B index is at the end — downloading fully before playing…';
            }
          } else {
            lastNote = downloads.paused
                ? 'Download paused — resume from Downloads'
                : 'Buffering ${formatBytes(len)} of '
                    '${entry.totalBytes > 0 ? formatBytes(entry.totalBytes) : "audio"}…';
          }
        } else {
          final threshold = isFlac
              ? _flacThreshold(part, entry.totalBytes)
              : _mp3Threshold(part, entry.totalBytes);
          if (len >= threshold && len > 0) {
            return part.path;
          }
          lastNote = downloads.paused
              ? 'Download paused — resume from Downloads'
              : 'Buffering ${formatBytes(len)} of '
                  '${entry.totalBytes > 0 ? formatBytes(entry.totalBytes) : "audio"}…';
        }
      } else {
        lastNote = downloads.paused
            ? 'Download paused — resume from Downloads'
            : entry.totalBytes > 0
                ? 'Downloading ${(entry.fraction * 100).toStringAsFixed(0)}% before playing…'
                : 'Preparing…';
      }
      if (buffering != lastNote) {
        buffering = lastNote;
        notifyListeners();
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return null;
  }

  Future<void> _playCurrent() async {
    final token = _playToken;
    if (trackPos < 0 || trackPos >= queue.length) {
      playing = false;
      loading = false;
      buffering = null;
      _stopTimers();
      _syncNow();
      notifyListeners();
      return;
    }
    final audio = _player;
    if (audio == null) {
      loading = false;
      playing = false;
      notifyListeners();
      return;
    }
    final entry = queue[trackPos];
    error = null;
    loading = true;
    buffering = entry.completed ? null : 'Preparing…';
    notifyListeners();
    try {
      final path = await _prepareEntry(
        entry,
        token,
        seekMs: _pendingSeek?.inMilliseconds ?? 0,
      );
      if (token != _playToken) return;
      if (path == null) {
        loading = false;
        playing = false;
        notifyListeners();
        return;
      }
      final isPart = path.endsWith('.part');
      final mime = entry.mimeType.isNotEmpty
          ? entry.mimeType
          : (isPart
              ? (_isFlacEntry(entry)
                  ? 'audio/flac'
                  : (_isM4aEntry(entry) ? 'audio/mp4' : 'audio/mpeg'))
              : (_isVorbisEntry(entry) ? 'audio/ogg' : null));
      await audio.play(DeviceFileSource(path, mimeType: mime));
      if (token != _playToken) return;
      loading = false;
      playing = true;
      buffering = null;
      position = Duration.zero;
      duration = Duration.zero;
      _startTimers();
      _applyPendingSeek();
      notifyListeners();
    } catch (e) {
      if (token != _playToken) return;
      loading = false;
      playing = false;
      buffering = null;
      error = 'Playback failed: $e';
      BootLog.error('audio: play', e);
      notifyListeners();
    }
  }

  void _applyPendingSeek() {
    final target = _pendingSeek;
    if (target == null) return;
    final audio = _audio;
    if (audio == null) return;
    _pendingSeek = null;
    var t = target;
    if (!isStreamingCurrent && duration > Duration.zero && t > duration) {
      t = duration;
    }
    unawaited(audio.seek(t).catchError((Object e) {
      BootLog.error('audio: seek', e);
    }));
  }

  Future<void> playPause() async {
    if (book == null || queue.isEmpty) return;
    final audio = _player;
    if (audio == null) return;
    if (playing) {
      await audio.pause();
    } else if (position > Duration.zero ||
        duration > Duration.zero ||
        trackPos > 0) {
      await audio.resume();
    } else {
      await _playCurrent();
    }
  }

  Future<void> pause() async {
    final audio = _audio;
    if (playing && audio != null) await audio.pause();
  }

  Future<void> stop() async {
    _playToken++;
    _sleepAt = null;
    _sleepMinutes = null;
    _sleepChapterEnd = null;
    _syncSleepTicker();
    _syncNow();
    final audio = _audio;
    if (audio != null) {
      try {
        await audio.stop();
      } catch (e) {
        BootLog.error('audio: stop', e);
      }
    }
    playing = false;
    loading = false;
    buffering = null;
    _stopTimers();
    notifyListeners();
  }

  Future<void> seekBy(int seconds) async {
    final target = (bookSeconds + seconds)
        .clamp(0.0, bookDuration > 0 ? bookDuration : bookSeconds);
    await seekBook(target);
  }

  Future<void> seekBook(double seconds) async {
    if (queue.isEmpty) return;
    final target = _locate(seconds);
    if (target.$1 != trackPos) {
      _pendingSeek = target.$2 > 1
          ? Duration(milliseconds: (target.$2 * 1000).round())
          : null;
      trackPos = target.$1;
      await _playCurrent();
    } else {
      final entry = currentEntry;
      if (entry != null && !entry.completed) {
        buffering = 'Seeking is available once this track finishes downloading';
        notifyListeners();
        return;
      }
      final audio = _audio;
      if (audio == null) return;
      final d = Duration(milliseconds: (target.$2 * 1000).round());
      position = d;
      await audio.seek(d);
      notifyListeners();
    }
    _syncNow();
  }

  Future<void> jumpToChapter(int index) async {
    final b = book;
    if (b == null || index < 0 || index >= b.chapters.length) return;
    await seekBook(b.chapters[index].start);
  }

  /// Jump to the previous/next chapter (Vita △/□ buttons in the player).
  Future<void> skipChapter(int delta) async {
    final b = book;
    if (b == null || b.chapters.isEmpty) return;
    final cur = currentChapterIndex;
    if (delta < 0 && cur <= 0) {
      await seekBook(0);
      return;
    }
    final next = (cur + delta).clamp(0, b.chapters.length - 1);
    if (next == cur) return;
    await jumpToChapter(next);
  }

  Future<void> _nextTrack({bool auto = false}) async {
    if (trackPos + 1 < queue.length) {
      _syncNow();
      trackPos++;
      _pendingSeek = null;
      await _playCurrent();
    } else {
      final audio = _audio;
      if (audio != null) {
        try {
          await audio.stop();
        } catch (e) {
          BootLog.error('audio: stop', e);
        }
      }
      playing = false;
      loading = false;
      buffering = null;
      _stopTimers();
      await _syncNow(isFinished: true);
      notifyListeners();
    }
  }

  void _startTimers() {
    _stopTimers();
    _pollTimer =
        Timer.periodic(const Duration(milliseconds: 700), (_) => _poll());
    _syncTimer = Timer.periodic(const Duration(seconds: 20), (_) => _syncNow());
  }

  void _stopTimers() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _syncTimer?.cancel();
    _syncTimer = null;
  }

  Future<void> _poll() async {
    if (_pollBusy > 0 || !playing) return;
    final audio = _audio;
    if (audio == null) return;
    _pollBusy++;
    try {
      final pos = await audio.getCurrentPosition();
      if (pos != null && pos != position) {
        position = pos;
        notifyListeners();
        final end = _sleepChapterEnd;
        if (end != null && playing && bookSeconds >= end) {
          unawaited(_checkSleep());
        }
      }
    } catch (e) {
      BootLog.error('audio: position', e);
    } finally {
      _pollBusy--;
    }
  }

  /// Force a progress sync (used by the "Sync now" button).
  Future<void> syncNow() async {
    _lastSyncedSeconds = -1;
    await _syncNow();
  }

  Future<void> _syncNow({bool isFinished = false}) async {
    final b = book;
    if (b == null) return;
    final sec = bookSeconds;
    final dur = bookDuration;
    if (!isFinished && sec < 1) return;
    if (!isFinished && (sec - _lastSyncedSeconds).abs() < 5) return;
    _lastSyncedSeconds = sec;
    onProgressUpdate?.call(b.id, sec, dur, isFinished);
    try {
      await prefs.setString(_posKey(b.id), sec.toStringAsFixed(1));
    } catch (e) {
      BootLog.error('player: save position', e);
    }
    try {
      await api.updateProgress(
        itemId: b.id,
        currentTime: sec,
        duration: dur,
        isFinished: isFinished,
      );
      if (pending.load().isNotEmpty) {
        unawaited(pending.flush(api));
      }
    } catch (_) {
      try {
        await pending.add(b.id, sec, dur);
      } catch (e) {
        BootLog.error('player: queue progress', e);
      }
    }
  }

  @override
  void dispose() {
    _playToken++;
    _sleepTick?.cancel();
    _stopTimers();
    _audio?.dispose();
    super.dispose();
  }
}

String formatTime(Duration d) {
  final total = d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String formatSeconds(double sec) => formatTime(
      Duration(milliseconds: (sec * 1000).round()),
    );

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}
