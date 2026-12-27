import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../download_manager.dart';
import '../models.dart';
import '../player.dart';
import '../theme.dart';
import 'book_detail_screen.dart';

typedef BookPageLoader = Future<({List<AbsBook> books, int total})> Function(
    int page);

/// A paged list of books: the books of one series or one author.
class BookListScreen extends StatefulWidget {
  final String title;
  final String? subtitle;
  final BookPageLoader loadPage;

  const BookListScreen({
    super.key,
    required this.title,
    this.subtitle,
    required this.loadPage,
  });

  @override
  State<BookListScreen> createState() => _BookListScreenState();
}

class _BookListScreenState extends State<BookListScreen> {
  final List<AbsBook> _books = [];
  int _page = 0;
  int _total = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.loadPage(0);
      if (!mounted) return;
      setState(() {
        _books
          ..clear()
          ..addAll(page.books);
        _page = 1;
        _total = page.total;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load books: $e';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _loading || _books.length >= _total) return;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.loadPage(_page);
      if (!mounted) return;
      final seen = _books.map((b) => b.id).toSet();
      setState(() {
        _books.addAll(page.books.where((b) => !seen.contains(b.id)));
        _page++;
        _total = page.total;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final downloads = app.downloads;
    return Scaffold(
      appBar: VitaHeader(
        title: widget.title,
        subtitle: widget.subtitle ??
            (_loading
                ? 'Loading…'
                : '${_books.length}${_books.length < _total ? "+" : ""} books'),
        showBack: true,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(_error!,
                        style: const TextStyle(color: Color(0xFFFFB4AB))),
                  ),
                )
              : _books.isEmpty
                  ? const Center(
                      child: Text('No books found',
                          style: TextStyle(color: Color(0xFF8E9AAE))),
                    )
                  : Column(
                      children: [
                        if (_loadingMore)
                          const LinearProgressIndicator(minHeight: 2),
                        Expanded(
                          child: NotificationListener<ScrollNotification>(
                            onNotification: (n) {
                              if (n.metrics.pixels >=
                                  n.metrics.maxScrollExtent - 280) {
                                _loadMore();
                              }
                              return false;
                            },
                            child: ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: _books.length,
                              itemBuilder: (_, i) => _BookRow(
                                key: ValueKey(_books[i].id),
                                book: _books[i],
                                downloads: downloads,
                                onTap: () => Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => BookDetailScreen(
                                      itemId: _books[i].id,
                                      initialBook: _books[i],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
    );
  }
}

class _BookRow extends StatefulWidget {
  final AbsBook book;
  final DownloadManager downloads;
  final VoidCallback onTap;

  const _BookRow({
    super.key,
    required this.book,
    required this.downloads,
    required this.onTap,
  });

  @override
  State<_BookRow> createState() => _BookRowState();
}

class _BookRowState extends State<_BookRow> {
  String? _cover;

  @override
  void initState() {
    super.initState();
    final cached = widget.downloads.coverPathSync(widget.book);
    if (cached != null) {
      _cover = cached;
      return;
    }
    widget.downloads.coverPath(widget.book).then((p) {
      if (mounted && p != null) setState(() => _cover = p);
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.downloads,
        builder: (_, __) {
          final book = widget.book;
          final downloaded = widget.downloads.isDownloaded(book);
          final progress = book.progress?.progress ?? 0.0;
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: const Color(0xFF171B22),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                onTap: widget.onTap,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CachedCover(
                        path: _cover,
                        width: 58,
                        height: 84,
                        placeholderText: book.author,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              book.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 15, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (book.author.isNotEmpty) book.author,
                                if (book.series.isNotEmpty) book.series,
                              ].join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, color: Color(0xFFB6C2D4)),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [
                                book.tracks.length > 1
                                    ? '${book.tracks.length} files'
                                    : '1 file',
                                formatSeconds(book.duration),
                                if (downloaded) 'Downloaded',
                                if (progress > 0.001)
                                  '${(progress * 100).toStringAsFixed(0)}%',
                              ].join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xFF93C5FD)),
                            ),
                            if (progress > 0.001) ...[
                              const SizedBox(height: 5),
                              VitaBar(value: progress, height: 4),
                            ],
                          ],
                        ),
                      ),
                      if (downloaded)
                        const Padding(
                          padding: EdgeInsets.only(left: 6, top: 4),
                          child: Icon(Icons.offline_bolt,
                              size: 18, color: Color(0xFF6EE7B7)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
}
