import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../player.dart';
import '../theme.dart';
import 'book_list_screen.dart';

/// Series view for a library: one list of series, sorted server-side, each
/// opening the books in sequence order.
class SeriesTab extends StatefulWidget {
  final String libraryId;
  final int refreshTick;

  const SeriesTab({
    super.key,
    required this.libraryId,
    required this.refreshTick,
  });

  @override
  State<SeriesTab> createState() => _SeriesTabState();
}

class _SeriesTabState extends State<SeriesTab> {
  static const _pageSize = 100;
  static const _modes = ['Name A–Z', 'Name Z–A', 'Recently added'];

  final List<AbsSeries> _series = [];
  int _mode = 0;
  int _page = 0;
  int _total = 0;
  int _gen = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  String get _sort => _mode == 2 ? 'addedAt' : 'name';
  bool get _desc => _mode != 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(covariant SeriesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryId != widget.libraryId ||
        oldWidget.refreshTick != widget.refreshTick) {
      _reload();
    }
  }

  Future<void> _reload() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
      _series.clear();
      _page = 0;
      _total = 0;
    });
    try {
      final res = await context.read<AbsAppState>().api.getLibrarySeries(
            widget.libraryId,
            page: 0,
            limit: _pageSize,
            sort: _sort,
            desc: _desc,
          );
      if (!mounted || gen != _gen) return;
      setState(() {
        _series.addAll(res.series);
        _total = res.total;
        _page = 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = 'Could not load series: $e';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _loading || _series.length >= _total) return;
    final gen = _gen;
    setState(() => _loadingMore = true);
    try {
      final res = await context.read<AbsAppState>().api.getLibrarySeries(
            widget.libraryId,
            page: _page,
            limit: _pageSize,
            sort: _sort,
            desc: _desc,
          );
      if (!mounted || gen != _gen) return;
      final seen = _series.map((s) => s.id).toSet();
      setState(() {
        _series.addAll(res.series.where((s) => !seen.contains(s.id)));
        _total = res.total;
        _page++;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted && gen == _gen) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _SortCycleBar(
          text: 'Series: ${_modes[_mode]}',
          loading: _loading,
          onTap: () {
            setState(() => _mode = (_mode + 1) % _modes.length);
            _reload();
          },
        ),
        if (_loadingMore) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(_error!,
                            style: const TextStyle(color: Color(0xFFFFB4AB))),
                      ),
                    )
                  : _series.isEmpty
                      ? const Center(
                          child: Text('No series in this library',
                              style: TextStyle(color: Color(0xFF8E9AAE))),
                        )
                      : NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n.metrics.pixels >=
                                n.metrics.maxScrollExtent - 280) {
                              _loadMore();
                            }
                            return false;
                          },
                          child: ListView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: _series.length,
                            itemBuilder: (_, i) => _SeriesRow(
                              key: ValueKey(_series[i].id),
                              series: _series[i],
                              libraryId: widget.libraryId,
                            ),
                          ),
                        ),
        ),
      ],
    );
  }
}

class _SeriesRow extends StatefulWidget {
  final AbsSeries series;
  final String libraryId;

  const _SeriesRow({super.key, required this.series, required this.libraryId});

  @override
  State<_SeriesRow> createState() => _SeriesRowState();
}

class _SeriesRowState extends State<_SeriesRow> {
  String? _cover;

  @override
  void initState() {
    super.initState();
    final app = context.read<AbsAppState>();
    final coverId = widget.series.coverItemId;
    if (coverId != null && coverId.isNotEmpty) {
      final key = 'series_${widget.series.id}.jpg';
      final cached = app.downloads.cachedImagePath(key);
      if (cached != null) {
        _cover = cached;
        return;
      }
      final url = app.api.coverUrl(coverId, width: 120);
      app.downloads.imagePath(key, url).then((p) {
        if (mounted && p != null) setState(() => _cover = p);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AbsAppState>();
    final s = widget.series;
    final duration =
        s.totalDuration > 0 ? ' • ${formatSeconds(s.totalDuration)}' : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: const Color(0xFF171B22),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => BookListScreen(
                title: s.name,
                subtitle: '${s.bookCount} books$duration',
                loadPage: (page) => app.api.getSeriesBooks(
                  widget.libraryId,
                  s.id,
                  page: page,
                  limit: 50,
                ),
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                CachedCover(
                  path: _cover,
                  width: 58,
                  height: 84,
                  placeholderText: s.name,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${s.bookCount} book${s.bookCount == 1 ? '' : 's'}$duration',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF93C5FD)),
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

/// Authors view for a library, with photos where the server has them.
class AuthorsTab extends StatefulWidget {
  final String libraryId;
  final int refreshTick;

  const AuthorsTab({
    super.key,
    required this.libraryId,
    required this.refreshTick,
  });

  @override
  State<AuthorsTab> createState() => _AuthorsTabState();
}

class _AuthorsTabState extends State<AuthorsTab> {
  static const _pageSize = 100;
  static const _modes = [
    'Name A–Z',
    'Name Z–A',
    'Most books',
    'Recently added'
  ];

  final List<AbsAuthor> _authors = [];
  int _mode = 0;
  int _page = 0;
  int _total = 0;
  int _gen = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  String get _sort {
    switch (_mode) {
      case 2:
        return 'numBooks';
      case 3:
        return 'addedAt';
      default:
        return 'name';
    }
  }

  bool get _desc => _mode == 1 || _mode == 2 || _mode == 3;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(covariant AuthorsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryId != widget.libraryId ||
        oldWidget.refreshTick != widget.refreshTick) {
      _reload();
    }
  }

  Future<void> _reload() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
      _authors.clear();
      _page = 0;
      _total = 0;
    });
    try {
      final res = await context.read<AbsAppState>().api.getLibraryAuthors(
            widget.libraryId,
            page: 0,
            limit: _pageSize,
            sort: _sort,
            desc: _desc,
          );
      if (!mounted || gen != _gen) return;
      setState(() {
        _authors.addAll(res.authors);
        _total = res.total;
        _page = 1;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = 'Could not load authors: $e';
      });
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _loading || _authors.length >= _total) return;
    final gen = _gen;
    setState(() => _loadingMore = true);
    try {
      final res = await context.read<AbsAppState>().api.getLibraryAuthors(
            widget.libraryId,
            page: _page,
            limit: _pageSize,
            sort: _sort,
            desc: _desc,
          );
      if (!mounted || gen != _gen) return;
      final seen = _authors.map((a) => a.id).toSet();
      final fresh = res.authors.where((a) => !seen.contains(a.id)).toList();
      setState(() {
        _authors.addAll(fresh);
        _total = res.total;
        _page++;
        _loadingMore = false;
        // A server that ignores paging answers with everything at once.
        if (fresh.isEmpty) _total = _authors.length;
        if (res.authors.length < _pageSize) _total = _authors.length;
      });
    } catch (_) {
      if (mounted && gen == _gen) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _SortCycleBar(
          text: 'Authors: ${_modes[_mode]}',
          loading: _loading,
          onTap: () {
            setState(() => _mode = (_mode + 1) % _modes.length);
            _reload();
          },
        ),
        if (_loadingMore) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(_error!,
                            style: const TextStyle(color: Color(0xFFFFB4AB))),
                      ),
                    )
                  : _authors.isEmpty
                      ? const Center(
                          child: Text('No authors in this library',
                              style: TextStyle(color: Color(0xFF8E9AAE))),
                        )
                      : NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n.metrics.pixels >=
                                n.metrics.maxScrollExtent - 280) {
                              _loadMore();
                            }
                            return false;
                          },
                          child: ListView.builder(
                            padding: const EdgeInsets.all(12),
                            itemCount: _authors.length,
                            itemBuilder: (_, i) => _AuthorRow(
                              key: ValueKey(_authors[i].id),
                              author: _authors[i],
                              libraryId: widget.libraryId,
                            ),
                          ),
                        ),
        ),
      ],
    );
  }
}

class _AuthorRow extends StatefulWidget {
  final AbsAuthor author;
  final String libraryId;

  const _AuthorRow({super.key, required this.author, required this.libraryId});

  @override
  State<_AuthorRow> createState() => _AuthorRowState();
}

class _AuthorRowState extends State<_AuthorRow> {
  String? _photo;

  @override
  void initState() {
    super.initState();
    final app = context.read<AbsAppState>();
    final key = 'author_${widget.author.id}.jpg';
    final cached = app.downloads.cachedImagePath(key);
    if (cached != null) {
      _photo = cached;
      return;
    }
    final url = app.api.authorImageUrl(widget.author.id, width: 120);
    app.downloads.imagePath(key, url).then((p) {
      if (mounted && p != null) setState(() => _photo = p);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = context.read<AbsAppState>();
    final a = widget.author;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: const Color(0xFF171B22),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => BookListScreen(
                title: a.name,
                subtitle: '${a.numBooks > 0 ? "${a.numBooks} books" : "Books"}',
                loadPage: (page) => app.api.getAuthorBooks(
                  widget.libraryId,
                  a.id,
                  page: page,
                  limit: 50,
                ),
              ),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                CachedCover(
                  path: _photo,
                  width: 56,
                  height: 56,
                  placeholderText: a.name,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        a.numBooks > 0
                            ? '${a.numBooks} book${a.numBooks == 1 ? '' : 's'}'
                            : 'Author',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xFF93C5FD)),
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

/// Narrators view. Audiobookshelf has only narrator names (no photos/ids).
class NarratorsTab extends StatefulWidget {
  final String libraryId;
  final int refreshTick;

  const NarratorsTab({
    super.key,
    required this.libraryId,
    required this.refreshTick,
  });

  @override
  State<NarratorsTab> createState() => _NarratorsTabState();
}

class _NarratorsTabState extends State<NarratorsTab> {
  static const _modes = ['Name A–Z', 'Name Z–A', 'Most books'];
  final List<AbsNarrator> _all = [];
  int _mode = 0;
  int _gen = 0;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void didUpdateWidget(covariant NarratorsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.libraryId != widget.libraryId ||
        oldWidget.refreshTick != widget.refreshTick) {
      _reload();
    }
  }

  Future<void> _reload() async {
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await context
          .read<AbsAppState>()
          .api
          .getLibraryNarrators(widget.libraryId);
      if (!mounted || gen != _gen) return;
      setState(() {
        _all
          ..clear()
          ..addAll(list);
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _loading = false;
        _error = 'Could not load narrators: $e';
      });
    }
  }

  List<AbsNarrator> get _sorted {
    final list = [..._all];
    switch (_mode) {
      case 1:
        list.sort(
            (a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()));
      case 2:
        list.sort((a, b) => b.numBooks.compareTo(a.numBooks));
      default:
        list.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final narrators = _sorted;
    return Column(
      children: [
        _SortCycleBar(
          text: 'Narrators: ${_modes[_mode]}',
          loading: _loading,
          onTap: () => setState(() => _mode = (_mode + 1) % _modes.length),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(_error!,
                            style: const TextStyle(color: Color(0xFFFFB4AB))),
                      ),
                    )
                  : narrators.isEmpty
                      ? const Center(
                          child: Text('No narrators in this library',
                              style: TextStyle(color: Color(0xFF8E9AAE))),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: narrators.length,
                          itemBuilder: (_, i) {
                            final n = narrators[i];
                            final app = context.read<AbsAppState>();
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Material(
                                color: const Color(0xFF171B22),
                                borderRadius: BorderRadius.circular(10),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => BookListScreen(
                                        title: n.name,
                                        subtitle: n.numBooks > 0
                                            ? '${n.numBooks} books'
                                            : 'Narrator',
                                        loadPage: (page) =>
                                            app.api.getNarratorBooks(
                                          widget.libraryId,
                                          n.name,
                                          page: page,
                                          limit: 50,
                                        ),
                                      ),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(8),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 56,
                                          height: 56,
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF222A36),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: const Icon(
                                            Icons.record_voice_over,
                                            color: Color(0xFF93C5FD),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                n.name,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight:
                                                        FontWeight.w600),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                n.numBooks > 0
                                                    ? '${n.numBooks} book${n.numBooks == 1 ? '' : 's'}'
                                                    : 'Narrator',
                                                style: const TextStyle(
                                                    fontSize: 12,
                                                    color: Color(0xFF93C5FD)),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const Icon(Icons.chevron_right,
                                            color: Color(0xFF8E9AAE)),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
        ),
      ],
    );
  }
}

class _SortCycleBar extends StatelessWidget {
  final String text;
  final bool loading;
  final VoidCallback onTap;

  const _SortCycleBar({
    required this.text,
    required this.loading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: TextButton.icon(
            onPressed: loading ? null : onTap,
            icon: const Icon(Icons.sort, size: 16),
            label: Text(text, style: const TextStyle(fontSize: 12)),
          ),
        ),
      );
}
