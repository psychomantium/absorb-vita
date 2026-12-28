import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_vita/flutter_vita.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../player.dart';
import '../theme.dart';
import '../vita_input.dart';
import 'ebook_reader_screen.dart';
import 'player_screen.dart';

class BookDetailScreen extends StatefulWidget {
  final String itemId;
  final AbsBook? initialBook;

  const BookDetailScreen({super.key, required this.itemId, this.initialBook});

  @override
  State<BookDetailScreen> createState() => _BookDetailScreenState();
}

class _BookDetailScreenState extends State<BookDetailScreen> {
  AbsBook? _book;
  String? _error;
  bool _loading = true;
  bool _descExpanded = false;
  String? _cover;
  bool _ebookBusy = false;
  bool _ebookOpening = false;
  double? _ebookFraction;
  String? _ebookError;
  StreamSubscription<VitaNavEvent>? _padSub;

  @override
  void initState() {
    super.initState();
    _book = widget.initialBook;
    if (_book != null) {
      _cover = context.read<AbsAppState>().downloads.coverPathSync(_book!);
    }
    _padSub = VitaInput.events.listen(_onPad);
    _load();
  }

  @override
  void dispose() {
    _padSub?.cancel();
    super.dispose();
  }

  void _onPad(VitaNavEvent e) {
    if (!mounted || !isCurrentVitaRoute(context)) return;
    final app = context.read<AbsAppState>();
    final book = _book;
    if (book == null) return;
    final p = e.pressed;
    if (p & VitaButtons.start != 0) {
      if (book.tracks.isNotEmpty) _play();
    } else if (p & VitaButtons.square != 0) {
      if (book.tracks.isEmpty) {
        if (book.hasEbook) _readEbook();
        return;
      }
      if (app.downloads.isDownloaded(book)) return;
      if (app.downloads.activeForBook(book.id) == null) {
        app.downloads.enqueueBook(book);
      } else if (app.downloads.paused) {
        app.downloads.resume();
      } else {
        app.downloads.pause();
      }
    }
  }

  Future<void> _load() async {
    final app = context.read<AbsAppState>();
    try {
      final full = await app.fetchBook(widget.itemId);
      if (!mounted) return;
      setState(() {
        _book = full;
        _cover = app.downloads.coverPathSync(full) ?? _cover;
        _loading = false;
        _error = null;
      });
      if (app.downloads.coverPathSync(full) == null) {
        app.downloads.coverPath(full).then((p) {
          if (mounted && p != null) setState(() => _cover = p);
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load book details: $e';
      });
    }
  }

  Future<void> _readEbook() async {
    final app = context.read<AbsAppState>();
    var book = _book;
    if (book == null || _ebookOpening || _ebookBusy) return;
    setState(() {
      _ebookOpening = true;
      _ebookError = null;
    });
    try {
      if (book.ebookIno.isEmpty) {
        final full = await app.fetchBook(book.id);
        book = full;
        if (mounted) setState(() => _book = full);
      }
      final target = book;
      String path;
      if (app.ebooks.isDownloaded(target)) {
        path = app.ebooks.cachePath(target);
      } else if (app.online) {
        // Open immediately: the reader fetches only the ZIP central directory
        // and the pages/chapters it needs over HTTP Range instead of waiting
        // for a 100-400 MB CBZ to download first.
        path = '';
      } else {
        throw Exception(
            'This ebook is not saved offline and the server is unreachable');
      }
      if (!mounted) return;
      setState(() => _ebookOpening = false);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => EbookReaderScreen(book: target, path: path),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ebookOpening = false;
        _ebookError = 'Could not open ebook: $e';
      });
    }
  }

  Future<void> _downloadEbook() async {
    final app = context.read<AbsAppState>();
    var book = _book;
    if (book == null || _ebookBusy || _ebookOpening) return;
    setState(() {
      _ebookBusy = true;
      _ebookFraction = null;
      _ebookError = null;
    });
    try {
      if (book.ebookIno.isEmpty) {
        final full = await app.fetchBook(book.id);
        book = full;
        if (mounted) setState(() => _book = full);
      }
      final target = book;
      await app.ebooks.ensureDownloaded(
        target,
        onProgress: (got, total) {
          if (!mounted) return;
          if (total == null || total <= 0) return;
          final f = got / total;
          if (_ebookFraction == null ||
              (f - _ebookFraction!).abs() >= 0.02 ||
              f >= 1.0) {
            setState(() => _ebookFraction = f.clamp(0.0, 1.0));
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _ebookBusy = false;
        _ebookFraction = null;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
            content:
                Text('Ebook saved offline — Read will now open instantly')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _ebookBusy = false;
        _ebookFraction = null;
        _ebookError = 'Could not save ebook offline: $e';
      });
    }
  }

  Future<void> _play({double? startSeconds}) async {
    final app = context.read<AbsAppState>();
    final book = _book;
    if (book == null) return;
    // Starts playback (or buffering, for a book that is not downloaded yet)
    // and opens the player right away so it can show progress while the first
    // track is fetched.
    app.player.openBook(
      book,
      startSeconds: startSeconds,
      streamIfNeeded: true,
    );
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const PlayerScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final downloads = app.downloads;
    final book = _book ?? widget.initialBook;

    return Scaffold(
      appBar: VitaHeader(
        title: book?.title ?? 'Book',
        subtitle: book?.author,
        showBack: true,
      ),
      body: AnimatedBuilder(
        animation: downloads,
        builder: (_, __) {
          if (_loading && book == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (book == null) {
            return Center(child: Text(_error ?? 'No book data'));
          }
          final downloaded = downloads.isDownloaded(book);
          final active = downloads.activeForBook(book.id);
          final hasAudio = book.tracks.isNotEmpty;
          final hasEbook = book.hasEbook;
          final ebookCached = hasEbook && app.ebooks.isDownloaded(book);
          final ebookLabel = book.ebookFormat.isEmpty
              ? 'EBOOK'
              : book.ebookFormat.toUpperCase();
          final infoParts = <String>[
            if (hasAudio)
              '${book.tracks.length} audio file${book.tracks.length == 1 ? '' : 's'}',
            if (hasAudio && book.chapters.isNotEmpty)
              '${book.chapters.length} chapters',
            if (hasAudio) formatSeconds(book.duration),
            if (hasAudio && downloaded) 'Downloaded',
            if (hasEbook)
              '$ebookLabel ebook${ebookCached ? ' • saved offline' : ''}',
          ];
          final progress = book.progress?.progress ?? 0.0;
          final metaParts = <String>[
            if (book.publisher.isNotEmpty) book.publisher,
            if (book.publishedYear.isNotEmpty) book.publishedYear,
            if (book.genres.isNotEmpty) book.genres.join(', '),
          ];

          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CachedCover(
                      path: _cover,
                      width: 168,
                      height: 240,
                      placeholderText: book.author,
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            book.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 19, fontWeight: FontWeight.w700),
                          ),
                          if (book.subtitle.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(book.subtitle,
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontStyle: FontStyle.italic,
                                    color: Color(0xFFB6C2D4))),
                          ],
                          if (book.author.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(book.author,
                                style: const TextStyle(
                                    fontSize: 14, color: Color(0xFFB6C2D4))),
                          ],
                          if (book.narrators.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text('Narrated by ${book.narrators.join(', ')}',
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFF8E9AAE))),
                          ],
                          if (book.series.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text('Series: ${book.series}',
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFF8E9AAE))),
                          ],
                          if (metaParts.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(metaParts.join(' • '),
                                style: const TextStyle(
                                    fontSize: 11, color: Color(0xFF8E9AAE))),
                          ],
                          const SizedBox(height: 8),
                          Text(
                            infoParts.isEmpty
                                ? 'No audio or ebook file'
                                : infoParts.join(' • '),
                            style: const TextStyle(
                                fontSize: 12, color: Color(0xFF93C5FD)),
                          ),
                          if (progress > 0.001) ...[
                            const SizedBox(height: 6),
                            VitaBar(value: progress),
                            Text(
                              '${(progress * 100).toStringAsFixed(0)}% listened • '
                              '${formatSeconds(book.progress!.currentTime)}',
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xFF8E9AAE)),
                            ),
                          ],
                          if (active != null) ...[
                            const SizedBox(height: 8),
                            VitaBar(
                              value: active.fraction,
                              color: const Color(0xFF93C5FD),
                              height: 8,
                            ),
                            Text(
                              '${active.title}: ${(active.fraction * 100).toStringAsFixed(0)}% '
                              '(${formatBytes(active.downloadedBytes)} / ${formatBytes(active.totalBytes)})'
                              '${active.paused ? ' — paused' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xFF93C5FD)),
                            ),
                          ],
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (hasEbook)
                                FilledButton.icon(
                                  onPressed: (_ebookBusy || _ebookOpening)
                                      ? null
                                      : _readEbook,
                                  icon: _ebookOpening
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : const Icon(Icons.menu_book),
                                  label: Text(_ebookOpening
                                      ? 'Opening…'
                                      : 'Read $ebookLabel'),
                                ),
                              if (hasEbook && !ebookCached)
                                OutlinedButton.icon(
                                  onPressed: (_ebookBusy || _ebookOpening)
                                      ? null
                                      : _downloadEbook,
                                  icon: _ebookBusy
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : const Icon(Icons.save_alt),
                                  label: Text(_ebookBusy
                                      ? (_ebookFraction != null
                                          ? 'Saving ${(_ebookFraction! * 100).round()}%'
                                          : 'Saving…')
                                      : 'Save offline'),
                                ),
                              if (hasAudio) ...[
                                FilledButton.icon(
                                  onPressed: () => _play(),
                                  icon: const Icon(Icons.play_arrow),
                                  label: Text(
                                      downloaded ? 'Play' : 'Play (stream)'),
                                ),
                                if (!downloaded && active == null)
                                  FilledButton.icon(
                                    onPressed: () =>
                                        downloads.enqueueBook(book),
                                    icon: const Icon(Icons.download),
                                    label: const Text('Download'),
                                  ),
                                if (active != null && downloads.paused)
                                  FilledButton.icon(
                                    onPressed: downloads.resume,
                                    icon: const Icon(Icons.play_arrow),
                                    label: const Text('Resume'),
                                  )
                                else if (active != null)
                                  OutlinedButton.icon(
                                    onPressed: downloads.pause,
                                    icon: const Icon(Icons.pause),
                                    label: const Text('Pause'),
                                  ),
                                if (downloaded || active != null)
                                  OutlinedButton.icon(
                                    onPressed: () {
                                      downloads.deleteBook(book.id);
                                      if (app.player.book?.id == book.id)
                                        app.player.stop();
                                    },
                                    icon: const Icon(Icons.delete_outline),
                                    label: const Text('Delete'),
                                  ),
                              ],
                              OutlinedButton.icon(
                                onPressed: () => _load(),
                                icon: const Icon(Icons.refresh),
                                label: const Text('Refresh'),
                              ),
                            ],
                          ),
                          if (_ebookBusy && _ebookFraction != null) ...[
                            const SizedBox(height: 8),
                            VitaBar(
                                value: _ebookFraction!,
                                color: const Color(0xFF93C5FD)),
                          ],
                          if (_ebookError != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _ebookError!,
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xFFFFB4AB)),
                            ),
                          ],
                          if (hasEbook && !_ebookBusy) ...[
                            const SizedBox(height: 6),
                            const Text(
                              'Tap Read to open the ebook/comic immediately over Wi-Fi '
                              '(only the ZIP index and pages/chapters you view are fetched) '
                              'or Save offline to store the whole file in '
                              'ux0:data/ABSOR0001/ebooks for offline reading. CBZ/ZIP manga '
                              'and EPUB books open in the swipe reader; Horizontal/Vertical '
                              'and LTR/RTL are in the toolbar.',
                              style: TextStyle(
                                  fontSize: 11, color: Color(0xFF8E9AAE)),
                            ),
                          ],
                          if (hasAudio && !downloaded) ...[
                            const SizedBox(height: 8),
                            const Text(
                              'Play streams over Wi-Fi and keeps downloading in the background. '
                              'MP3, FLAC and faststart M4A/M4B start after a small buffer; M4B files with the index at the end, WAV and OGG Vorbis prepare the current file first.',
                              style: TextStyle(
                                  fontSize: 11, color: Color(0xFF8E9AAE)),
                            ),
                          ],
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              style: const TextStyle(
                                  fontSize: 12, color: Color(0xFFFFB4AB)),
                            ),
                          ],
                          if (downloads.statusMessage != null &&
                              active != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              downloads.statusMessage!,
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xFF8E9AAE)),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
                if (book.description.trim().isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text('About this book',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  Text(
                    book.description.trim(),
                    maxLines: _descExpanded ? null : 12,
                    overflow: _descExpanded
                        ? TextOverflow.visible
                        : TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12, height: 1.4, color: Color(0xFFB6C2D4)),
                  ),
                  if (book.description.trim().length > 600)
                    TextButton(
                      onPressed: () =>
                          setState(() => _descExpanded = !_descExpanded),
                      child: Text(_descExpanded ? 'Show less' : 'Show more'),
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
