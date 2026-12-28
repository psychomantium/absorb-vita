/// Data models for Audiobookshelf's REST API.
///
/// Times are seconds (double) everywhere, matching the server. The Vita audio
/// player reports milliseconds, so conversion happens at the playback layer.

class AbsLibrary {
  final String id;
  final String name;
  final String mediaType;

  const AbsLibrary({
    required this.id,
    required this.name,
    required this.mediaType,
  });

  factory AbsLibrary.fromJson(Map<String, dynamic> json) => AbsLibrary(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? 'Library',
        mediaType: (json['mediaType'] as String?) ?? 'book',
      );
}

class AbsTrack {
  /// 1-based index of the track in the book.
  final int index;
  final String title;

  /// Path such as `/api/items/<itemId>/file/<ino>`.
  final String contentUrl;
  final String mimeType;
  final String codec;
  final double duration;
  final int size;

  /// Optional offset in seconds from the start of the book.
  final double? startOffset;

  const AbsTrack({
    required this.index,
    required this.title,
    required this.contentUrl,
    required this.mimeType,
    required this.codec,
    required this.duration,
    required this.size,
    this.startOffset,
  });

  factory AbsTrack.fromJson(Map<String, dynamic> json, int fallbackIndex) =>
      AbsTrack(
        index: (json['index'] as num?)?.toInt() ?? fallbackIndex,
        title: (json['title'] as String?) ?? 'Track $fallbackIndex',
        contentUrl: (json['contentUrl'] as String?) ?? '',
        mimeType: (json['mimeType'] as String?) ?? '',
        codec: (json['codec'] as String?) ?? '',
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        size: (json['size'] as num?)?.toInt() ?? 0,
        startOffset: (json['startOffset'] as num?)?.toDouble(),
      );

  /// The `ino` segment of `/api/items/<itemId>/file/<ino>`.
  String get ino {
    final parts = Uri.parse(contentUrl).pathSegments;
    for (var i = 0; i + 4 < parts.length; i++) {
      if (parts[i] == 'api' &&
          parts[i + 1] == 'items' &&
          parts[i + 3] == 'file') {
        return parts[i + 4];
      }
    }
    return contentUrl.split('/').last;
  }

  String get fileExtension {
    final lower = '$mimeType $codec'.toLowerCase();
    if (lower.contains('mpeg') || lower.contains('mp3')) return 'mp3';
    if (lower.contains('mp4') ||
        lower.contains('m4a') ||
        lower.contains('aac')) {
      return 'm4a';
    }
    if (lower.contains('wav')) return 'wav';
    if (lower.contains('flac')) return 'flac';
    if (lower.contains('opus')) return 'opus';
    if (lower.contains('vorbis')) return 'ogg';
    if (lower.contains('ogg')) return 'ogg';
    final fromPath = contentUrl.split('.').last.toLowerCase();
    if (fromPath.length <= 5 && fromPath.isNotEmpty) return fromPath;
    return 'mp3';
  }

  /// Whether the Vita's audio stacks (plus the bundled FLAC decoder) can
  /// decode this track.
  ///
  /// `audioplayers_vita` plays MP3 (sceAudiodec), WAV (main audio port),
  /// AAC inside an MP4/M4A box (sceAvPlayer), FLAC (software dr_flac
  /// decoder) and OGG Vorbis (software stb_vorbis decoder). Everything else
  /// is shown as unsupported so the user gets a clear error instead of
  /// silence.
  bool get isPlayableOnVita {
    final ext = fileExtension.toLowerCase();
    return ext == 'mp3' ||
        ext == 'm4a' ||
        ext == 'mp4' ||
        ext == 'wav' ||
        ext == 'flac' ||
        ext == 'ogg';
  }
}

class AbsChapter {
  final double start;
  final double end;
  final String title;

  const AbsChapter({
    required this.start,
    required this.end,
    required this.title,
  });

  factory AbsChapter.fromJson(Map<String, dynamic> json) => AbsChapter(
        start: (json['start'] as num?)?.toDouble() ?? 0,
        end: (json['end'] as num?)?.toDouble() ?? 0,
        title: (json['title'] as String?) ?? 'Chapter',
      );
}

class AbsProgress {
  final String id;
  final double currentTime;
  final double duration;
  final double progress;
  final bool isFinished;
  final int lastUpdate;

  const AbsProgress({
    required this.id,
    required this.currentTime,
    required this.duration,
    required this.progress,
    required this.isFinished,
    this.lastUpdate = 0,
  });

  factory AbsProgress.fromJson(Map<String, dynamic> json) => AbsProgress(
        id: (json['id'] as String?) ?? '',
        currentTime: (json['currentTime'] as num?)?.toDouble() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        progress: (json['progress'] as num?)?.toDouble() ?? 0,
        isFinished: (json['isFinished'] as bool?) ?? false,
        lastUpdate: (json['lastUpdate'] as num?)?.toInt() ?? 0,
      );
}

class AbsBook {
  final String id;
  final String libraryId;
  final String title;
  final String subtitle;
  final String author;
  final String series;
  final String description;
  final String mediaType;
  final double duration;
  final int addedAt;
  final int updatedAt;
  final List<AbsTrack> tracks;
  final List<AbsChapter> chapters;
  final AbsProgress? progress;
  final List<String> narrators;
  final String publisher;
  final String publishedYear;
  final List<String> genres;
  final List<String> tags;

  /// Ebook/comic attachment (Audiobookshelf `libraryFiles` entry with
  /// `fileType: "ebook"`), when the item has one: `cbz`, `epub`, `pdf`, ...
  final String ebookFormat;
  final String ebookIno;
  final String ebookFilename;

  bool get hasEbook =>
      ebookFormat.isNotEmpty || ebookIno.isNotEmpty || ebookFilename.isNotEmpty;

  const AbsBook({
    required this.id,
    required this.libraryId,
    required this.title,
    this.subtitle = '',
    required this.author,
    required this.series,
    required this.description,
    required this.mediaType,
    required this.duration,
    required this.addedAt,
    required this.updatedAt,
    required this.tracks,
    required this.chapters,
    required this.progress,
    this.narrators = const [],
    this.publisher = '',
    this.publishedYear = '',
    this.genres = const [],
    this.tags = const [],
    this.ebookFormat = '',
    this.ebookIno = '',
    this.ebookFilename = '',
  });

  static List<String> _names(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    for (final e in raw) {
      if (e is String) {
        if (e.trim().isNotEmpty) out.add(e.trim());
      } else if (e is Map) {
        final name = e['name'] ?? e['title'] ?? e['authorName'];
        if (name is String && name.trim().isNotEmpty) out.add(name.trim());
      }
    }
    return out;
  }

  factory AbsBook.fromJson(Map<String, dynamic> json) {
    final media =
        (json['media'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    final metadata =
        (media['metadata'] as Map<String, dynamic>?) ?? <String, dynamic>{};
    final rawTracks = (media['tracks'] as List<dynamic>?) ?? const [];
    final tracks = <AbsTrack>[];
    for (var i = 0; i < rawTracks.length; i++) {
      final t = rawTracks[i];
      if (t is Map<String, dynamic>) {
        tracks.add(AbsTrack.fromJson(t, i + 1));
      }
    }
    final rawChapters = (media['chapters'] as List<dynamic>?) ?? const [];
    final chapters = rawChapters
        .whereType<Map<String, dynamic>>()
        .map(AbsChapter.fromJson)
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final rawProgress = json['userMediaProgress'] as Map<String, dynamic>?;
    final authors = _names(metadata['authors']);
    final seriesNames = _names(metadata['series']);
    final author = (metadata['authorName'] as String?) ??
        (metadata['author'] as String?) ??
        authors.join(', ');
    final series =
        (metadata['seriesName'] as String?) ?? seriesNames.join(', ');
    final published = metadata['publishedYear'];
    final publisher = metadata['publisher'];

    var ebookFormat = (media['ebookFormat'] as String?) ?? '';
    var ebookIno = '';
    var ebookFilename = '';
    void takeEbookFile(Object? raw) {
      if (raw is! Map) return;
      final ino = raw['ino'];
      final meta = raw['metadata'];
      if (ino is String && ino.isNotEmpty) ebookIno = ino;
      if (meta is Map) {
        final fn = meta['filename'] ?? meta['relPath'];
        if (fn is String && fn.isNotEmpty) ebookFilename = fn;
        final ext = meta['ext'];
        if (ebookFormat.isEmpty && ext is String && ext.isNotEmpty) {
          ebookFormat = ext.startsWith('.') ? ext.substring(1) : ext;
        }
      }
    }

    final rawLibraryFiles =
        (json['libraryFiles'] as List<dynamic>?) ?? const <dynamic>[];
    for (final raw in rawLibraryFiles) {
      if (raw is Map && raw['fileType'] == 'ebook') {
        takeEbookFile(raw);
        break;
      }
    }
    if (ebookIno.isEmpty) takeEbookFile(media['ebookFile']);
    if (ebookFormat.isEmpty && ebookFilename.contains('.')) {
      ebookFormat = ebookFilename.split('.').last.toLowerCase();
    }

    return AbsBook(
      id: (json['id'] as String?) ?? '',
      libraryId: (json['libraryId'] as String?) ?? '',
      title: (metadata['title'] as String?) ??
          (json['name'] as String?) ??
          'Untitled',
      subtitle: (metadata['subtitle'] as String?) ?? '',
      author: author,
      series: series,
      description: (metadata['description'] as String?) ?? '',
      mediaType: (json['mediaType'] as String?) ??
          (media['type'] as String?) ??
          'book',
      duration: (media['duration'] as num?)?.toDouble() ??
          (json['duration'] as num?)?.toDouble() ??
          0,
      addedAt: (json['addedAt'] as num?)?.toInt() ??
          (json['updatedAt'] as num?)?.toInt() ??
          0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      tracks: tracks,
      chapters: chapters,
      progress: rawProgress == null ? null : AbsProgress.fromJson(rawProgress),
      narrators: _names(metadata['narrators']),
      publisher: publisher is String ? publisher : '',
      publishedYear: published == null ? '' : '$published',
      genres: _names(metadata['genres']),
      tags: _names(metadata['tags']),
      ebookFormat: ebookFormat,
      ebookIno: ebookIno,
      ebookFilename: ebookFilename,
    );
  }

  AbsChapter? chapterAt(double seconds) {
    for (var i = chapters.length - 1; i >= 0; i--) {
      if (seconds >= chapters[i].start) return chapters[i];
    }
    return chapters.isEmpty ? null : chapters.first;
  }

  /// Copy with fresh server/local listening progress, keeping all metadata.
  AbsBook copyWithProgress(AbsProgress? newProgress) => AbsBook(
        id: id,
        libraryId: libraryId,
        title: title,
        subtitle: subtitle,
        author: author,
        series: series,
        description: description,
        mediaType: mediaType,
        duration: duration,
        addedAt: addedAt,
        updatedAt: updatedAt,
        tracks: tracks,
        chapters: chapters,
        progress: newProgress,
        narrators: narrators,
        publisher: publisher,
        publishedYear: publishedYear,
        genres: genres,
        tags: tags,
        ebookFormat: ebookFormat,
        ebookIno: ebookIno,
        ebookFilename: ebookFilename,
      );

  /// Absolute book time (seconds) where [track] begins.
  double trackStart(int index) {
    var start = 0.0;
    for (final t in tracks) {
      if (t.index >= index) break;
      start += t.duration;
    }
    return start;
  }
}

/// One series in a library, from `/api/libraries/:id/series`.
class AbsSeries {
  final String id;
  final String name;
  final int bookCount;
  final String? coverItemId;
  final double totalDuration;

  const AbsSeries({
    required this.id,
    required this.name,
    required this.bookCount,
    required this.coverItemId,
    required this.totalDuration,
  });

  factory AbsSeries.fromJson(Map<String, dynamic> json) {
    final books = (json['books'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .toList() ??
        const <Map<String, dynamic>>[];
    String? coverItemId = json['coverItemId'] as String?;
    if (coverItemId == null && books.isNotEmpty) {
      final raw = books.first['id'];
      if (raw is String) coverItemId = raw;
    }
    return AbsSeries(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? 'Untitled series',
      bookCount: (json['numBooks'] as num?)?.toInt() ?? books.length,
      coverItemId: coverItemId,
      totalDuration: (json['totalDuration'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// One author in a library, from `/api/libraries/:id/authors`.
class AbsAuthor {
  final String id;
  final String name;
  final int numBooks;
  final int addedAt;

  const AbsAuthor({
    required this.id,
    required this.name,
    required this.numBooks,
    required this.addedAt,
  });

  factory AbsAuthor.fromJson(Map<String, dynamic> json) => AbsAuthor(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? 'Unknown author',
        numBooks: (json['numBooks'] as num?)?.toInt() ??
            (json['bookCount'] as num?)?.toInt() ??
            0,
        addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
      );
}

/// A narrator in a library (Audiobookshelf has only names for narrators).
class AbsNarrator {
  final String name;
  final int numBooks;

  const AbsNarrator({required this.name, required this.numBooks});

  factory AbsNarrator.fromJson(Map<String, dynamic> json) => AbsNarrator(
        name: (json['name'] as String?) ?? '',
        numBooks: (json['numBooks'] as num?)?.toInt() ??
            (json['bookCount'] as num?)?.toInt() ??
            0,
      );
}

/// A single audio file on the Vita's storage.
class DownloadEntry {
  final String itemId;
  final int trackIndex;
  String title;
  final String filename;

  /// Full path of the completed track (or the target path while downloading).
  /// Mutable so moving the download folder can update it in the manifest.
  String path;

  /// Subfolder below the download root used for this book.
  String folderName;
  String ino;
  int totalBytes;
  double duration;
  String mimeType;
  int downloadedBytes;
  bool completed;
  String? error;

  /// Set when the download queue has explicitly paused this entry.
  bool paused;

  DownloadEntry({
    required this.itemId,
    required this.trackIndex,
    required this.title,
    required this.filename,
    required this.path,
    this.folderName = '',
    required this.ino,
    required this.totalBytes,
    required this.duration,
    required this.mimeType,
    this.downloadedBytes = 0,
    this.completed = false,
    this.error,
    this.paused = false,
  });

  double get fraction =>
      totalBytes > 0 ? (downloadedBytes / totalBytes).clamp(0.0, 1.0) : 0;

  Map<String, dynamic> toJson() => {
        'itemId': itemId,
        'trackIndex': trackIndex,
        'title': title,
        'filename': filename,
        'path': path,
        'folderName': folderName,
        'ino': ino,
        'totalBytes': totalBytes,
        'duration': duration,
        'mimeType': mimeType,
        'downloadedBytes': downloadedBytes,
        'completed': completed,
        'error': error,
        'paused': paused,
      };

  factory DownloadEntry.fromJson(Map<String, dynamic> json) => DownloadEntry(
        itemId: (json['itemId'] as String?) ?? '',
        trackIndex: (json['trackIndex'] as num?)?.toInt() ?? 1,
        title: (json['title'] as String?) ?? '',
        filename: (json['filename'] as String?) ?? '',
        path: (json['path'] as String?) ?? '',
        folderName: (json['folderName'] as String?) ?? '',
        ino: (json['ino'] as String?) ?? '',
        totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
        duration: (json['duration'] as num?)?.toDouble() ?? 0,
        mimeType: (json['mimeType'] as String?) ?? '',
        downloadedBytes: (json['downloadedBytes'] as num?)?.toInt() ?? 0,
        completed: (json['completed'] as bool?) ?? false,
        error: json['error'] as String?,
        paused: (json['paused'] as bool?) ?? false,
      );
}
