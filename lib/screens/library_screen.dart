import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_vita/flutter_vita.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../download_manager.dart';
import '../models.dart';
import '../player.dart';
import '../theme.dart';
import '../vita_input.dart';
import 'book_detail_screen.dart';
import 'downloads_screen.dart';
import 'library_search.dart';
import 'library_views.dart';
import 'player_screen.dart';
import 'settings_screen.dart';
import 'update_dialog.dart';

class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _searchOpen = false;
  int _view = 0; // 0 books, 1 series, 2 authors, 3 narrators
  int _refreshTick = 0;
  final _searchController = TextEditingController();
  StreamSubscription<VitaNavEvent>? _padSub;

  @override
  void initState() {
    super.initState();
    _view = context.read<AbsAppState>().libraryView;
    _padSub = VitaInput.events.listen(_onPad);
  }

  @override
  void dispose() {
    _padSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onPad(VitaNavEvent e) {
    if (!mounted || !isCurrentVitaRoute(context)) return;
    final app = context.read<AbsAppState>();
    final p = e.pressed;
    if (p & VitaButtons.start != 0) {
      if (app.player.book != null) {
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const PlayerScreen()),
        );
      }
    } else if (p & VitaButtons.select != 0) {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const DownloadsScreen()),
      );
    } else if (p & VitaButtons.triangle != 0) {
      if (_view == 0) _showSortSheet(context, app);
    } else if (p & VitaButtons.square != 0) {
      if (_view == 0) {
        if (!app.busy) app.loadLibraries();
      } else {
        setState(() => _refreshTick++);
      }
    } else if (p & (VitaButtons.l | VitaButtons.r) != 0) {
      if (app.libraries.length > 1) {
        final delta = (p & VitaButtons.r != 0) ? 1 : -1;
        final n = app.libraries.length;
        app.selectLibrary((app.selectedLibrary + delta + n) % n);
      } else if (p & VitaButtons.r != 0) {
        app.loadMore();
      }
    }
  }

  Future<void> _openBook(BuildContext context, AbsBook book) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BookDetailScreen(itemId: book.id, initialBook: book),
      ),
    );
    if (!context.mounted) return;
    // Progress may have changed while listening/reading (or from another
    // Audiobookshelf app); ask the server now that we're back on the library.
    unawaited(context.read<AbsAppState>().refreshProgress());
  }

  void _showSortSheet(BuildContext context, AbsAppState app) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF171B22),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Sort by (${app.sortDesc ? "descending" : "ascending"}) — tap the current sort to reverse',
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFF8E9AAE)),
                ),
              ),
              ...BookSort.values.map((s) {
                final selected = s == app.sort;
                return ListTile(
                  dense: true,
                  leading: Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: selected
                        ? const Color(0xFF6EE7B7)
                        : const Color(0xFF8E9AAE),
                  ),
                  title: Text(s.label, style: const TextStyle(fontSize: 14)),
                  trailing: selected
                      ? Icon(
                          app.sortDesc
                              ? Icons.arrow_downward
                              : Icons.arrow_upward,
                          size: 18,
                          color: const Color(0xFF6EE7B7))
                      : null,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    if (selected) {
                      app.applySort(s, !app.sortDesc);
                    } else {
                      app.applySort(s, s.defaultDesc);
                    }
                  },
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBooksView(
    AbsAppState app,
    DownloadManager downloads,
    List<AbsBook> books,
  ) {
    final lib = app.currentLibrary;
    final query = app.searchQuery.trim();
    final serverSearch = app.online && lib != null && query.isNotEmpty;
    final showContinue = !serverSearch &&
        query.isEmpty &&
        app.filter == BookFilter.all &&
        app.continueBooks.isNotEmpty;

    final Widget results;
    if (serverSearch) {
      results = LibrarySearchView(libraryId: lib.id, query: query);
    } else {
      results = Column(
        children: [
          if (showContinue)
            _ContinueShelf(
              books: app.continueBooks,
              downloads: downloads,
              onOpen: (b) => _openBook(context, b),
            ),
          if (app.loadingMore) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: books.isEmpty
                ? Center(
                    child: Text(
                      app.busy
                          ? 'Loading library…'
                          : (query.isNotEmpty
                              ? 'No matching books'
                              : app.filter != BookFilter.all
                                  ? 'No books match this filter'
                                  : 'No books in this library'),
                      style: const TextStyle(
                          fontSize: 15, color: Color(0xFF8E9AAE)),
                    ),
                  )
                : NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n.metrics.pixels >= n.metrics.maxScrollExtent - 320 &&
                          app.hasMore &&
                          !app.loadingMore &&
                          !app.busy &&
                          app.online) {
                        app.loadMore();
                      }
                      return false;
                    },
                    child: GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 4,
                        mainAxisSpacing: 14,
                        crossAxisSpacing: 12,
                        childAspectRatio: 0.72,
                      ),
                      addRepaintBoundaries: false,
                      addAutomaticKeepAlives: false,
                      addSemanticIndexes: false,
                      itemCount: books.length,
                      itemBuilder: (_, i) => _BookTile(
                        key: ValueKey(books[i].id),
                        book: books[i],
                        downloads: downloads,
                        onTap: () => _openBook(context, books[i]),
                      ),
                    ),
                  ),
          ),
        ],
      );
    }

    return Column(
      children: [
        if (query.isEmpty)
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: BookFilter.values.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final f = BookFilter.values[i];
                return ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text(f.label, style: const TextStyle(fontSize: 12)),
                  selected: app.filter == f,
                  onSelected: (_) => app.applyFilter(f),
                );
              },
            ),
          ),
        if (_searchOpen)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
            child: TextField(
              controller: _searchController,
              autofocus: true,
              decoration: InputDecoration(
                hintText: 'Search the library (books, series, authors)',
                isDense: true,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: () {
                    _searchController.clear();
                    app.setSearch('');
                  },
                ),
              ),
              onChanged: app.setSearch,
            ),
          ),
        if (app.message != null && app.busy)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(app.message!,
                style: const TextStyle(fontSize: 12, color: Color(0xFF93C5FD))),
          ),
        Expanded(child: results),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AbsAppState>();
    final downloads = app.downloads;
    final player = app.player;
    final books = app.currentBooks;
    final lib = app.currentLibrary;
    final downloadedFiles = downloads.entries.where((e) => e.completed).length;
    const viewNames = ['Books', 'Series', 'Authors', 'Narrators'];

    Widget content;
    if (_view == 0) {
      content = Expanded(child: _buildBooksView(app, downloads, books));
    } else if (lib == null) {
      content = const Expanded(child: SizedBox.shrink());
    } else if (_view == 1) {
      content = Expanded(
        child: SeriesTab(
          key: ValueKey('series-${lib.id}'),
          libraryId: lib.id,
          refreshTick: _refreshTick,
        ),
      );
    } else if (_view == 2) {
      content = Expanded(
        child: AuthorsTab(
          key: ValueKey('authors-${lib.id}'),
          libraryId: lib.id,
          refreshTick: _refreshTick,
        ),
      );
    } else {
      content = Expanded(
        child: NarratorsTab(
          key: ValueKey('narrators-${lib.id}'),
          libraryId: lib.id,
          refreshTick: _refreshTick,
        ),
      );
    }

    return Scaffold(
      appBar: VitaHeader(
        title: lib?.name ?? 'Absorb Vita',
        subtitle: app.online
            ? (_view == 0
                ? '${books.length}${app.hasMore ? '+' : ''} books • '
                    '${app.sort.label}${app.sortDesc ? " ↓" : " ↑"} • '
                    '$downloadedFiles files downloaded'
                : '${viewNames[_view]} • $downloadedFiles files downloaded')
            : 'Offline • cached library',
        actions: [
          if (_view == 0)
            IconButton(
              tooltip: 'Sort & filter',
              icon: const Icon(Icons.sort),
              onPressed: () => _showSortSheet(context, app),
            ),
          if (_view == 0)
            IconButton(
              tooltip: 'Search',
              icon: const Icon(Icons.search),
              onPressed: () => setState(() {
                _searchOpen = !_searchOpen;
                if (!_searchOpen) {
                  _searchController.clear();
                  app.setSearch('');
                }
              }),
            ),
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh),
            onPressed: (_view == 0 && app.busy)
                ? null
                : () {
                    if (_view == 0) {
                      app.loadLibraries();
                    }
                    setState(() => _refreshTick++);
                  },
          ),
        ],
      ),
      body: Column(
        children: [
          if (app.libraries.length > 1)
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: app.libraries.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) => ChoiceChip(
                  label: Text(app.libraries[i].name),
                  selected: i == app.selectedLibrary,
                  onSelected: (_) => app.selectLibrary(i),
                ),
              ),
            ),
          UpdateBanner(app: app),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
            child: Row(
              children: [
                for (var i = 0; i < viewNames.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(viewNames[i],
                        style: const TextStyle(fontSize: 12)),
                    selected: _view == i,
                    onSelected: (_) {
                      setState(() => _view = i);
                      app.setLibraryView(i);
                    },
                  ),
                ],
              ],
            ),
          ),
          content,
          _BottomBar(
            downloads: downloads,
            player: player,
            onTab: (tab) {
              switch (tab) {
                case 1:
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const DownloadsScreen()),
                  );
                case 2:
                  if (player.book != null) {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const PlayerScreen()),
                    );
                  }
                case 3:
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  );
              }
            },
          ),
        ],
      ),
    );
  }
}

class _ContinueShelf extends StatelessWidget {
  final List<AbsBook> books;
  final DownloadManager downloads;
  final void Function(AbsBook) onOpen;

  const _ContinueShelf({
    required this.books,
    required this.downloads,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 138,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(12, 6, 12, 4),
              child: Text(
                'Continue listening',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
            Expanded(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: books.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, i) => _ContinueTile(
                  key: ValueKey('continue-${books[i].id}'),
                  book: books[i],
                  downloads: downloads,
                  onTap: () => onOpen(books[i]),
                ),
              ),
            ),
          ],
        ),
      );
}

class _ContinueTile extends StatefulWidget {
  final AbsBook book;
  final DownloadManager downloads;
  final VoidCallback onTap;

  const _ContinueTile({
    super.key,
    required this.book,
    required this.downloads,
    required this.onTap,
  });

  @override
  State<_ContinueTile> createState() => _ContinueTileState();
}

class _ContinueTileState extends State<_ContinueTile> {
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
  Widget build(BuildContext context) {
    final b = widget.book;
    return SizedBox(
      width: 64,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CachedCover(
              path: _cover,
              width: 64,
              height: 86,
              placeholderText: b.author,
            ),
            const SizedBox(height: 2),
            Text(
              b.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10),
            ),
            const SizedBox(height: 2),
            VitaBar(value: b.progress?.progress ?? 0, height: 3),
          ],
        ),
      ),
    );
  }
}

class _BookTile extends StatefulWidget {
  final AbsBook book;
  final DownloadManager downloads;
  final VoidCallback onTap;

  const _BookTile(
      {super.key,
      required this.book,
      required this.downloads,
      required this.onTap});

  @override
  State<_BookTile> createState() => _BookTileState();
}

class _BookTileState extends State<_BookTile> {
  String? _cover;

  @override
  void initState() {
    super.initState();
    final cached = widget.downloads.coverPathSync(widget.book);
    if (cached != null) {
      _cover = cached;
      return;
    }
    widget.downloads.coverPath(widget.book).then((path) {
      if (mounted && path != null) setState(() => _cover = path);
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.downloads,
        builder: (_, __) {
          final book = widget.book;
          final downloads = widget.downloads;
          final downloaded = downloads.isDownloaded(book);
          final active = downloads.activeForBook(book.id);
          final progress = book.progress?.progress ?? 0.0;

          return Focus(
            onFocusChange: (_) => setState(() {}),
            child: Builder(
              builder: (context) {
                final focused = Focus.of(context).hasFocus;
                return InkWell(
                  onTap: widget.onTap,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: focused
                          ? Border.all(color: const Color(0xFF6EE7B7), width: 2)
                          : null,
                      color: focused ? const Color(0x1A6EE7B7) : null,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CachedCover(
                                path: _cover,
                                width: double.infinity,
                                height: double.infinity,
                                placeholderText:
                                    book.author.isEmpty ? null : book.author,
                              ),
                              if (downloaded)
                                const Positioned(
                                  right: 4,
                                  top: 4,
                                  child: Icon(Icons.offline_bolt,
                                      size: 18, color: Color(0xFF6EE7B7)),
                                ),
                              if (active != null)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  bottom: 0,
                                  child: VitaBar(
                                    value: active.fraction,
                                    color: const Color(0xFF93C5FD),
                                    height: 6,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          book.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        if (progress > 0.01)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: VitaBar(value: progress, height: 3),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      );
}

class _BottomBar extends StatelessWidget {
  final DownloadManager downloads;
  final VitaPlayer player;
  final void Function(int) onTab;

  const _BottomBar({
    required this.downloads,
    required this.player,
    required this.onTab,
  });

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: downloads,
        builder: (_, __) => Container(
          height: 54,
          decoration: const BoxDecoration(
            color: Color(0xFF141920),
            border: Border(top: BorderSide(color: Color(0xFF2B3240))),
          ),
          child: Row(
            children: [
              _Tab(
                  icon: Icons.library_books,
                  label: 'Library',
                  onTap: () => onTab(0)),
              _Tab(
                icon: Icons.download,
                label: 'Downloads',
                badge: downloads.active != null ? '…' : null,
                onTap: () => onTab(1),
              ),
              _Tab(
                icon: Icons.play_arrow,
                label: 'Player',
                enabled: player.book != null,
                onTap: () => onTab(2),
              ),
              _Tab(
                  icon: Icons.settings,
                  label: 'Settings',
                  onTap: () => onTab(3)),
            ],
          ),
        ),
      );
}

class _Tab extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool enabled;
  final String? badge;
  final VoidCallback onTap;

  const _Tab({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
    this.badge,
  });

  @override
  Widget build(BuildContext context) => Expanded(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 21,
                    color: enabled
                        ? const Color(0xFFC9D3E0)
                        : const Color(0xFF4B5567)),
                const SizedBox(height: 2),
                Text(
                  badge == null ? label : '$label $badge',
                  style: TextStyle(
                    fontSize: 11,
                    color: enabled
                        ? const Color(0xFFC9D3E0)
                        : const Color(0xFF4B5567),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
