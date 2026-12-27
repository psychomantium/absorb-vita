import 'dart:async';
import 'dart:io';

import 'abs_api.dart';
import 'models.dart';

/// Stores downloaded ebook/comic files (CBZ, EPUB, ...) under
/// `ux0:data/<TITLEID>/ebooks/<itemId>/`.
///
/// Files are downloaded in 64 KiB chunks with HTTP Range resume, the same way
/// audio downloads work, and kept separate from audio manifests.
class EbookStore {
  final AbsApi api;
  final String dataRoot;

  EbookStore(this.api, this.dataRoot);

  String get directory => '$dataRoot/ebooks';

  String _safeId(String s) {
    var out = s.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (out.isEmpty) out = 'book';
    return out.length > 80 ? out.substring(0, 80) : out;
  }

  String _safeFileName(AbsBook book) {
    var ext = book.ebookFormat.toLowerCase();
    if (ext.isEmpty && book.ebookFilename.contains('.')) {
      ext = book.ebookFilename.split('.').last.toLowerCase();
    }
    if (ext.isEmpty) ext = 'bin';
    var base = book.ebookFilename.isNotEmpty
        ? book.ebookFilename
        : '${book.title}.$ext';
    // Only the last path component, without archive-hostile characters.
    base = base.replaceAll('\\', '/').split('/').last;
    base = base.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_');
    base = base.replaceAll(RegExp(r'\s+'), ' ').trim();
    while (base.endsWith('.')) {
      base = base.substring(0, base.length - 1);
    }
    if (base.isEmpty) base = 'ebook.$ext';
    if (!base.toLowerCase().endsWith('.$ext')) base = '$base.$ext';
    if (base.length > 100) {
      final suffix = '.$ext';
      final keep = 100 - suffix.length;
      base = base.substring(0, keep > 1 ? keep : 1).trim() + suffix;
    }
    return base;
  }

  String cachePath(AbsBook book) =>
      '$directory/${_safeId(book.id)}/${_safeFileName(book)}';

  bool isDownloaded(AbsBook book) {
    if (!book.hasEbook) return false;
    final f = File(cachePath(book));
    return f.existsSync() && f.lengthSync() > 0;
  }

  Future<void> delete(AbsBook book) async {
    final path = cachePath(book);
    try {
      for (final p in [path, '$path.part']) {
        final f = File(p);
        if (f.existsSync()) f.deleteSync();
      }
      final dir = Directory(File(path).parent.path);
      if (dir.existsSync() && dir.listSync().isEmpty) dir.deleteSync();
    } catch (_) {}
  }

  static String _statusError(int code) => 'HTTP $code';

  /// Download the ebook file if needed and return its local path.
  /// [onProgress] receives bytes received and total (0 when unknown).
  Future<String> ensureDownloaded(
    AbsBook book, {
    void Function(int received, int? total)? onProgress,
    CancellationToken? cancel,
  }) async {
    if (!book.hasEbook)
      throw const AbsApiException('This item has no ebook file');
    if (book.ebookIno.isEmpty) {
      throw const AbsApiException(
          'Ebook file id is missing; refresh book details');
    }
    final path = cachePath(book);
    final done = File(path);
    if (done.existsSync() && done.lengthSync() > 0) return path;

    final dir = Directory(File(path).parent.path);
    dir.createSync(recursive: true);
    final part = File('$path.part');
    var start = part.existsSync() ? part.lengthSync() : 0;
    var total = 0;

    var resp = await api.openLibraryFile(
      book.id,
      book.ebookIno,
      rangeStart: start > 0 ? start : null,
    );
    if (start > 0 && resp.statusCode == 200) {
      // Server ignored Range: restart from zero.
      await resp.drain<void>().catchError((_) {});
      if (part.existsSync()) part.deleteSync();
      start = 0;
      resp = await api.openLibraryFile(book.id, book.ebookIno);
    }
    if (resp.statusCode != 200 && resp.statusCode != 206) {
      await resp.drain<void>().catchError((_) {});
      throw AbsApiException(_statusError(resp.statusCode));
    }
    var append = start > 0 && resp.statusCode == 206;
    if (!append) start = 0;

    final cr = resp.headers.value('content-range');
    if (cr != null && cr.contains('/')) {
      final n = int.tryParse(cr.split('/').last);
      if (n != null && n > 0) total = n;
    }
    if (total == 0 && resp.contentLength > 0) {
      total = start + resp.contentLength;
    }

    final raf = part.openSync(mode: append ? FileMode.append : FileMode.write);
    var received = start;
    onProgress?.call(received, total > 0 ? total : null);
    try {
      await for (final chunk in resp) {
        if (cancel?.isCancelled == true) {
          await resp.detachSocket().then((s) => s.destroy()).catchError((_) {});
          break;
        }
        raf.writeFromSync(chunk);
        received += chunk.length;
        onProgress?.call(received, total > 0 ? total : null);
      }
    } finally {
      raf.closeSync();
    }
    if (cancel?.isCancelled == true) {
      throw const AbsApiException('Ebook download cancelled');
    }
    final size = part.lengthSync();
    if (total > 0 && size < total) {
      throw const AbsApiException('Download ended early; press Read to resume');
    }
    if (size == 0) throw const AbsApiException('Empty ebook file');
    part.renameSync(path);
    onProgress?.call(size, size);
    return path;
  }
}

/// Small cancellation helper for download UI.
class CancellationToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}
