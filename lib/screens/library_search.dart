import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import 'book_detail_screen.dart';
import 'book_list_screen.dart';

/// Server-side search within one library, grouped like Absorb: books, series
/// and authors. Debounced so typing on the Vita keyboard does not fire a
/// request for every character.
class LibrarySearchView extends StatefulWidget {
  final String libraryId;
  final String query;

  const LibrarySearchView({
    super.key,
    required this.libraryId,
    required this.query,
  });

  @override
  State<LibrarySearchView> createState() => _LibrarySearchViewState();
}

class _LibrarySearchViewState extends State<LibrarySearchView> {
  Timer? _debounce;
  int _gen = 0;
  bool _loading = false;
  String? _error;
  bool _searched = false;
  List<AbsBook> _books = const [];
  List<AbsSeries> _series = const [];
  List<AbsAuthor> _authors = const [];

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(covariant LibrarySearchView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query ||
        oldWidget.libraryId != widget.libraryId) {
      _schedule();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _gen++;
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    final q = widget.query.trim();
    if (q.isEmpty) {
      _gen++;
      setState(() {
        _loading = false;
        _searched = false;
        _books = const [];
        _series = const [];
        _authors = const [];
        _error = null;
      });
      return;
    }
    setState(() => _loading = true);
    _debounce = Timer(const Duration(milliseconds: 350), () => _search(q));
  }

  Future<void> _search(String q) async {
    final gen = ++_gen;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await context
          .read<AbsAppState>()
          .api
          .searchLibrary(widget.libraryId, q, limit: 25);
      if (!mounted || gen != _gen) return;
      setState(() {
        _books = res.books;
        _series = res.series;
        _authors = res.authors;
        _loading = false;
        _searched = true;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _searched = true;
        _error = 'Search failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final downloads = app.downloads;
    final api = app.api;
    if (_loading && !_searched) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(_error!,
              style: const TextStyle(color: Color(0xFFFFB4AB))),
        ),
      );
    }
    final empty = _books.isEmpty && _series.isEmpty && _authors.isEmpty;
    if (empty) {
      return Center(
        child: Text(
          _searched
              ? 'No results for "${widget.query.trim()}"'
              : 'Type to search',
          style: const TextStyle(fontSize: 14, color: Color(0xFF8E9AAE)),
        ),
      );
    }
    final children = <Widget>[];
    if (_loading) {
      children.add(const LinearProgressIndicator(minHeight: 2));
    }
    if (_books.isNotEmpty) {
      children.add(const _SectionTitle('Books'));
      for (final b in _books) {
        children.add(_SearchResultTile(
          key: ValueKey('book-${b.id}'),
          title: b.title,
          subtitle: [
            if (b.author.isNotEmpty) b.author,
            if (b.duration > 0) formatSecondsShort(b.duration),
          ].join(' • '),
          initialCover: downloads.coverPathSync(b),
          loadCover: () => downloads.coverPath(b),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => BookDetailScreen(itemId: b.id, initialBook: b),
            ),
          ),
        ));
      }
    }
    if (_series.isNotEmpty) {
      children.add(const _SectionTitle('Series'));
      for (final s in _series) {
        final seriesKey = 'series_${s.id}.jpg';
        final seriesCoverId = s.coverItemId;
        children.add(_SearchResultTile(
          key: ValueKey('series-${s.id}'),
          title: s.name,
          subtitle: '${s.bookCount} book${s.bookCount == 1 ? '' : 's'}',
          icon: Icons.collections_bookmark,
          initialCover: downloads.cachedImagePath(seriesKey),
          loadCover: (seriesCoverId == null || seriesCoverId.isEmpty)
              ? () async => null
              : () => downloads.imagePath(
                    seriesKey,
                    api.coverUrl(seriesCoverId, width: 120),
                  ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => BookListScreen(
                title: s.name,
                subtitle: '${s.bookCount} books',
                loadPage: (page) => api.getSeriesBooks(
                  widget.libraryId,
                  s.id,
                  page: page,
                  limit: 50,
                ),
              ),
            ),
          ),
        ));
      }
    }
    if (_authors.isNotEmpty) {
      children.add(const _SectionTitle('Authors'));
      for (final a in _authors) {
        final authorKey = 'author_${a.id}.jpg';
        children.add(_SearchResultTile(
          key: ValueKey('author-${a.id}'),
          title: a.name,
          subtitle: a.numBooks > 0
              ? '${a.numBooks} book${a.numBooks == 1 ? '' : 's'}'
              : 'Author',
          icon: Icons.person,
          initialCover: downloads.cachedImagePath(authorKey),
          loadCover: () => downloads.imagePath(
            authorKey,
            api.authorImageUrl(a.id, width: 120),
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => BookListScreen(
                title: a.name,
                subtitle: a.numBooks > 0 ? '${a.numBooks} books' : 'Author',
                loadPage: (page) => api.getAuthorBooks(
                  widget.libraryId,
                  a.id,
                  page: page,
                  limit: 50,
                ),
              ),
            ),
          ),
        ));
      }
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      children: children,
    );
  }
}

String formatSecondsShort(double sec) {
  final total = sec.round();
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  if (h > 0) return '${h}h ${m}m';
  return '${m}m';
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
        child: Text(
          text,
          style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: Color(0xFF93C5FD)),
        ),
      );
}

class _SearchResultTile extends StatefulWidget {
  final String title;
  final String subtitle;
  final IconData? icon;
  final String? initialCover;
  final Future<String?> Function() loadCover;
  final VoidCallback onTap;

  const _SearchResultTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.loadCover,
    required this.onTap,
    this.icon,
    this.initialCover,
  });

  @override
  State<_SearchResultTile> createState() => _SearchResultTileState();
}

class _SearchResultTileState extends State<_SearchResultTile> {
  String? _cover;

  @override
  void initState() {
    super.initState();
    _cover = widget.initialCover;
    if (_cover != null) return;
    widget.loadCover().then((p) {
      if (mounted && p != null) setState(() => _cover = p);
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasCover = widget.icon == null || _cover != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: const Color(0xFF171B22),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: widget.onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                if (hasCover)
                  CachedCover(
                    path: _cover,
                    width: 44,
                    height: 44,
                    placeholderText: widget.title,
                  )
                else
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0xFF222A36),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Icon(widget.icon,
                        color: const Color(0xFF93C5FD), size: 22),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                      ),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFFB6C2D4)),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: Color(0xFF8E9AAE)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
