import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'abs_api.dart';
import 'bookmarks.dart';
import 'boot_log.dart';
import 'download_manager.dart';
import 'ebook_store.dart';
import 'models.dart';
import 'player.dart';
import 'prefs.dart';
import 'screen_dim.dart';
import 'screen_lock.dart';
import 'update_checker.dart';

enum BookSort { recentlyAdded, title, author, duration, progress, updated }

extension BookSortX on BookSort {
  String get label => switch (this) {
        BookSort.recentlyAdded => 'Recently added',
        BookSort.title => 'Title',
        BookSort.author => 'Author',
        BookSort.duration => 'Duration',
        BookSort.progress => 'Progress',
        BookSort.updated => 'Last updated',
      };

  String get serverSort => switch (this) {
        BookSort.recentlyAdded => 'addedAt',
        BookSort.title => 'media.metadata.title',
        BookSort.author => 'media.metadata.authorName',
        BookSort.duration => 'media.duration',
        BookSort.progress => 'progress',
        BookSort.updated => 'updatedAt',
      };

  bool get defaultDesc => switch (this) {
        BookSort.title || BookSort.author => false,
        _ => true,
      };
}

enum BookFilter { all, inProgress, finished, notStarted, downloaded }

String _encodedProgressFilter(String value) =>
    'progress.${base64Encode(utf8.encode(value))}';

extension BookFilterX on BookFilter {
  String get label => switch (this) {
        BookFilter.all => 'All',
        BookFilter.inProgress => 'In progress',
        BookFilter.finished => 'Finished',
        BookFilter.notStarted => 'Not started',
        BookFilter.downloaded => 'Downloaded',
      };

  /// Sent as the library `filter` query parameter. Downloaded is client-side
  /// because the server has no idea what is on this console's card.
  String? get serverFilter => switch (this) {
        BookFilter.all || BookFilter.downloaded => null,
        BookFilter.inProgress => _encodedProgressFilter('in-progress'),
        BookFilter.finished => _encodedProgressFilter('finished'),
        BookFilter.notStarted => _encodedProgressFilter('not-started'),
      };
}

/// Shared application state, driven by the Audiobookshelf API and the local
/// download cache.
class AbsAppState extends ChangeNotifier {
  late final PrefsStore prefs;
  late final AbsApi api;
  late final DownloadManager downloads;
  late final EbookStore ebooks;
  late final PendingProgress pending;
  late final VitaPlayer player;
  late final ScreenDimController screenDim;
  late final ScreenLockController screenLock;
  late final BookmarkStore bookmarks;
  late final UpdateChecker updates;
  int libraryView = 0;

  bool initialized = false;
  bool busy = false;
  bool online = false;
  String? message;
  String? authError;

  /// Set when start-up could not finish; the UI shows it instead of failing
  /// silently.
  String? fatalError;

  List<AbsLibrary> libraries = const [];
  int selectedLibrary = 0;
  final Map<String, List<AbsBook>> _items = {};
  String searchQuery = '';

  static const int _pageSize = 50;
  final Map<String, int> _pages = {};
  final Map<String, bool> _hasMore = {};
  int _loadGeneration = 0;
  bool loadingMore = false;
  List<AbsBook> continueBooks = const [];
  int _continueGeneration = 0;

  /// Server listening progress keyed by library item id. Library list
  /// responses omit progress, so it is fetched from /api/me/progress and
  /// merged into books client-side (and updated as we listen).
  Map<String, AbsProgress> _progressMap = {};
  bool _progressLoaded = false;
  bool _progressRefreshing = false;
  Timer? _progressTimer;

  BookSort sort = BookSort.recentlyAdded;
  bool sortDesc = true;
  BookFilter filter = BookFilter.all;

  String? _libraryCachePath;

  /// Build every part of the app. Never throws and never blocks on the
  /// network: the caller can show the UI as soon as this returns and start
  /// [restoreSession] afterwards.
  Future<void> init() async {
    try {
      // Where the card keeps this app's data. Read before the prefs, because
      // the fallback store lives there.
      var root = 'ux0:data/ABSOR0001';
      try {
        final temp = Directory.systemTemp.path; // ux0:data/<TITLEID>/tmp
        final slash = temp.lastIndexOf('/');
        if (slash > 0) root = temp.substring(0, slash);
      } catch (e) {
        BootLog.error('init: systemTemp', e);
      }
      BootLog.attach(root);
      BootLog.write('init: data root $root');

      prefs = await PrefsStore.open(root, log: BootLog.write);
      api = AbsApi(prefs);
      downloads = DownloadManager(api, dataRootOverride: root, prefs: prefs);
      downloads.prepare();
      ebooks = EbookStore(api, root);
      pending = PendingProgress(prefs);
      player = VitaPlayer(api, downloads, pending, prefs);
      // Keep the library/Continue shelf in step with local playback and with
      // progress coming from other Audiobookshelf apps on the server.
      player.onProgressUpdate = (itemId, currentTime, duration, isFinished) {
        final old = _progressMap[itemId];
        _setBookProgress(
          itemId,
          AbsProgress(
            id: old?.id ?? itemId,
            currentTime: currentTime,
            duration: duration,
            progress:
                duration > 0 ? (currentTime / duration).clamp(0.0, 1.0) : 0.0,
            isFinished: isFinished,
            lastUpdate: DateTime.now().millisecondsSinceEpoch,
          ),
          persist: false,
        );
      };
      screenLock = ScreenLockController();
      screenLock.addListener(notifyListeners);
      screenDim =
          ScreenDimController(prefs, canFocus: () => !screenLock.locked);
      unawaited(screenDim.start());
      bookmarks = BookmarkStore(prefs);
      updates = UpdateChecker(prefs: prefs, dataRoot: root);
      updates.addListener(notifyListeners);
      // Restore the library tab, view and sort/filter choices.
      final savedSort = prefs.getString('abs_vita.sort');
      for (final s in BookSort.values) {
        if (s.name == savedSort) sort = s;
      }
      sortDesc = (prefs.getString('abs_vita.sort_desc') ??
              (sort.defaultDesc ? '1' : '0')) ==
          '1';
      final savedFilter = prefs.getString('abs_vita.filter');
      for (final f in BookFilter.values) {
        if (f.name == savedFilter) filter = f;
      }
      libraryView =
          (int.tryParse(prefs.getString('abs_vita.library_view') ?? '') ?? 0)
              .clamp(0, 3);
      _libraryCachePath = '$root/cache/libraries.json';
      initialized = true;
      BootLog.write(
        'init: ready (signed in: ${api.isSignedIn}, '
        'downloads: ${downloads.ready ? "ok" : downloads.initError})',
      );
      // Automatic update check runs in the background after startup and is
      // throttled to once per 24 hours. Failures never affect the app.
      unawaited(updates.autoCheck());
      // Periodically pick up listening-progress changes made in other
      // Audiobookshelf apps while this screen stays open.
      _progressTimer?.cancel();
      _progressTimer = Timer.periodic(const Duration(minutes: 2), (_) {
        if (initialized && online && api.isSignedIn && !busy) {
          unawaited(refreshProgress());
        }
      });
    } catch (e, stack) {
      fatalError = '$e';
      BootLog.error('init', e, stack);
    }
    notifyListeners();
  }

  List<AbsBook> get currentBooks {
    if (libraries.isEmpty) return const [];
    final id = libraries[selectedLibrary.clamp(0, libraries.length - 1)].id;
    var list = (_items[id] ?? const <AbsBook>[]).where(_matchesFilter).toList();
    final q = searchQuery.trim().toLowerCase();
    if (q.isNotEmpty) {
      list = list
          .where((b) =>
              b.title.toLowerCase().contains(q) ||
              b.author.toLowerCase().contains(q) ||
              b.series.toLowerCase().contains(q))
          .toList();
    }
    if (!online) {
      // Cached/offline list: the server did not apply sort or filter.
      list.sort(_compareBooks);
      if (sortDesc) {
        list = list.reversed.toList();
      }
    }
    return list;
  }

  bool _matchesFilter(AbsBook b) {
    final p = b.progress;
    switch (filter) {
      case BookFilter.all:
        return true;
      case BookFilter.inProgress:
        return p != null && !p.isFinished && p.progress > 0;
      case BookFilter.finished:
        return p != null && p.isFinished;
      case BookFilter.notStarted:
        return p == null || (!p.isFinished && p.progress <= 0);
      case BookFilter.downloaded:
        return downloads.isDownloaded(b);
    }
  }

  int _compareBooks(AbsBook a, AbsBook b) {
    switch (sort) {
      case BookSort.recentlyAdded:
        return a.addedAt.compareTo(b.addedAt);
      case BookSort.title:
        return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      case BookSort.author:
        return a.author.toLowerCase().compareTo(b.author.toLowerCase());
      case BookSort.duration:
        return a.duration.compareTo(b.duration);
      case BookSort.progress:
        return (a.progress?.progress ?? 0).compareTo(b.progress?.progress ?? 0);
      case BookSort.updated:
        return a.updatedAt.compareTo(b.updatedAt);
    }
  }

  AbsLibrary? get currentLibrary => libraries.isEmpty
      ? null
      : libraries[selectedLibrary.clamp(0, libraries.length - 1)];

  bool get hasMore {
    final lib = currentLibrary;
    return lib != null && (_hasMore[lib.id] ?? false);
  }

  Future<void> restoreSession() async {
    busy = true;
    authError = null;
    message = 'Connecting to ${api.baseUrl}…';
    notifyListeners();
    try {
      await api.authorize();
      online = true;
      await pending.flush(api);
      await loadLibraries();
      message = online ? 'Connected' : 'Offline — showing cached library';
    } on AbsApiException catch (e) {
      BootLog.write('session: ${e.message}');
      if (e.statusCode == 401 || e.statusCode == 403) {
        await api.signOut();
        authError = 'Saved token is no longer valid. Please sign in again.';
      } else {
        online = false;
        _loadCachedLibraries();
        message = 'Offline: ${e.message}';
      }
    } catch (e) {
      BootLog.error('session', e);
      online = false;
      _loadCachedLibraries();
      message = 'Offline: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> signIn(String url, String username, String password) async {
    busy = true;
    authError = null;
    message = 'Signing in…';
    notifyListeners();
    try {
      await api.login(url, username, password);
      online = true;
      await pending.flush(api);
      await loadLibraries();
      message = 'Signed in';
    } catch (e) {
      BootLog.error('sign in', e);
      authError = e is AbsApiException ? e.message : 'Sign in failed: $e';
      online = false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> signInWithToken(String url, String token) async {
    busy = true;
    authError = null;
    message = 'Checking API token…';
    notifyListeners();
    try {
      await api.loginWithToken(url, token);
      online = true;
      await pending.flush(api);
      await loadLibraries();
      message = 'Signed in with API token';
    } catch (e) {
      BootLog.error('token sign in', e);
      authError = e is AbsApiException ? e.message : 'Token check failed: $e';
      online = false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    await player.stop();
    await api.signOut();
    libraries = const [];
    selectedLibrary = 0;
    await prefs.remove('abs_vita.library_id');
    _items.clear();
    continueBooks = const [];
    _continueGeneration++;
    _progressMap = {};
    _progressLoaded = false;
    searchQuery = '';
    authError = null;
    message = null;
    online = false;
    notifyListeners();
  }

  Future<void> loadLibraries() async {
    downloads.retryFailedImages();
    if (api.isSignedIn) {
      // Retry progress saved while offline on every refresh too.
      unawaited(pending.flush(api));
    }
    try {
      final list = await api.getLibraries();
      libraries = list;
      final savedId = prefs.getString('abs_vita.library_id');
      if (savedId != null && savedId.isNotEmpty) {
        final idx = libraries.indexWhere((l) => l.id == savedId);
        if (idx >= 0) selectedLibrary = idx;
      }
      if (selectedLibrary >= libraries.length) selectedLibrary = 0;
      await refreshProgress(refreshShelf: false);
      _saveCachedLibraries();
      for (final lib in libraries) {
        await loadItems(lib.id, silent: true);
      }
      online = true;
    } catch (e) {
      online = false;
      if (_items.isEmpty) _loadCachedLibraries();
      message = 'Could not refresh: $e';
    }
    busy = false;
    notifyListeners();
  }

  Future<void> loadItems(
    String libraryId, {
    bool silent = false,
    bool more = false,
  }) async {
    if (more) {
      if (loadingMore || !(_hasMore[libraryId] ?? false)) return;
      loadingMore = true;
      notifyListeners();
    } else {
      if (!silent) {
        busy = true;
      }
      _loadGeneration++;
      _pages[libraryId] = 0;
      _hasMore[libraryId] = false;
      _items[libraryId] = [];
      notifyListeners();
    }
    final gen = _loadGeneration;
    final page = more ? (_pages[libraryId] ?? 0) : 0;
    try {
      final books = await api.getLibraryItems(
        libraryId,
        page: page,
        limit: _pageSize,
        sort: sort.serverSort,
        desc: sortDesc,
        filter: filter.serverFilter,
      );
      if (gen != _loadGeneration) return;
      final merged = [for (final b in books) _withProgress(b)];
      if (more) {
        _items[libraryId] = [...?_items[libraryId], ...merged];
      } else {
        _items[libraryId] = merged;
      }
      _pages[libraryId] = page + 1;
      _hasMore[libraryId] = books.length >= _pageSize;
      online = true;
      _saveCachedLibraries();
      if (!more && libraryId == currentLibrary?.id) {
        unawaited(downloads.prefetchBookCovers(books.take(24)));
        unawaited(loadContinueBooks());
      }
    } catch (e) {
      if (gen != _loadGeneration) return;
      online = false;
      message = 'Library load failed: $e';
    } finally {
      if (gen == _loadGeneration) {
        busy = false;
        loadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMore() async {
    final lib = currentLibrary;
    if (lib == null) return;
    await loadItems(lib.id, more: true, silent: true);
  }

  /// Refresh the "Continue listening" shelf for the selected library.
  Future<void> loadContinueBooks() async {
    final lib = currentLibrary;
    final gen = ++_continueGeneration;
    if (lib == null || !online) {
      if (continueBooks.isNotEmpty) {
        continueBooks = const [];
        notifyListeners();
      }
      return;
    }
    try {
      final res = await api.getItemsPage(
        lib.id,
        page: 0,
        limit: 20,
        sort: 'progress.createdAt',
        desc: true,
        filter: _encodedProgressFilter('in-progress'),
      );
      if (gen != _continueGeneration) return;
      final list = res.books.map(_withProgress).where((b) {
        final p = b.progress;
        return p != null && !p.isFinished && p.progress > 0;
      }).toList()
        ..sort((a, b) => (b.progress?.lastUpdate ?? 0)
            .compareTo(a.progress?.lastUpdate ?? 0));
      continueBooks = list.take(15).toList();
      unawaited(downloads.prefetchBookCovers(continueBooks));
      notifyListeners();
    } catch (_) {
      // Keep any shelf already shown.
    }
  }

  Future<void> applySort(BookSort newSort, bool desc) async {
    sort = newSort;
    sortDesc = desc;
    await prefs.setString('abs_vita.sort', sort.name);
    await prefs.setString('abs_vita.sort_desc', sortDesc ? '1' : '0');
    final lib = currentLibrary;
    notifyListeners();
    if (lib != null && online) {
      await loadItems(lib.id);
    }
  }

  Future<void> applyFilter(BookFilter newFilter) async {
    if (filter == newFilter) return;
    filter = newFilter;
    await prefs.setString('abs_vita.filter', filter.name);
    final lib = currentLibrary;
    notifyListeners();
    if (lib != null && online) {
      await loadItems(lib.id);
    }
  }

  Future<void> setLibraryView(int view) async {
    final v = view.clamp(0, 3);
    if (libraryView == v) return;
    libraryView = v;
    await prefs.setString('abs_vita.library_view', '$v');
    notifyListeners();
  }

  /// Fetch all server-side listening progress and merge it into cached books
  /// and the Continue shelf. Called on startup/refresh, after returning from a
  /// book or player, and when the app resumes; failures are non-fatal so
  /// offline browsing keeps working.
  Future<void> refreshProgress({bool refreshShelf = true}) async {
    if (!api.isSignedIn || _progressRefreshing) return;
    _progressRefreshing = true;
    try {
      final map = await api.getAllMediaProgress();
      _progressMap = map;
      _progressLoaded = true;
      _applyProgressToItems();
      if (refreshShelf && online) unawaited(loadContinueBooks());
    } catch (e) {
      BootLog.write('progress refresh: $e');
    } finally {
      _progressRefreshing = false;
    }
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    updates.removeListener(notifyListeners);
    screenLock.removeListener(notifyListeners);
    screenLock.dispose();
    super.dispose();
  }

  AbsBook _withProgress(AbsBook b) {
    if (_progressLoaded) return b.copyWithProgress(_progressMap[b.id]);
    final p = _progressMap[b.id] ?? b.progress;
    return p == null ? b : b.copyWithProgress(p);
  }

  void _applyProgressToItems() {
    for (final key in _items.keys.toList()) {
      _items[key] = [
        for (final b in _items[key]!) b.copyWithProgress(_progressMap[b.id]),
      ];
    }
    continueBooks = [
      for (final b in continueBooks) b.copyWithProgress(_progressMap[b.id]),
    ];
    _saveCachedLibraries();
    notifyListeners();
  }

  void _setBookProgress(String itemId, AbsProgress? progress,
      {bool persist = true}) {
    if (progress == null) {
      _progressMap.remove(itemId);
    } else {
      _progressMap[itemId] = progress;
    }
    var changed = false;
    for (final key in _items.keys.toList()) {
      final list = _items[key]!;
      final idx = list.indexWhere((b) => b.id == itemId);
      if (idx >= 0) {
        changed = true;
        final updated = [...list];
        updated[idx] = list[idx].copyWithProgress(progress);
        _items[key] = updated;
      }
    }
    final ci = continueBooks.indexWhere((b) => b.id == itemId);
    if (ci >= 0) {
      final updated = [...continueBooks];
      final keep = progress != null &&
          !progress.isFinished &&
          progress.progress > 0.0001;
      if (keep) {
        updated[ci] = continueBooks[ci].copyWithProgress(progress);
        continueBooks = updated;
      } else {
        updated.removeAt(ci);
        continueBooks = updated;
      }
      changed = true;
    }
    if (changed) {
      if (persist) _saveCachedLibraries();
      notifyListeners();
    }
  }

  Future<AbsBook> fetchBook(String itemId) async {
    final b = await api.getItem(itemId);
    // Opening a book is often how we first learn about progress made in
    // another app; push it into the cached library immediately.
    _setBookProgress(itemId, b.progress);
    return b;
  }

  void selectLibrary(int index) {
    if (index < 0 || index >= libraries.length) return;
    selectedLibrary = index;
    searchQuery = '';
    unawaited(prefs.setString('abs_vita.library_id', libraries[index].id));
    notifyListeners();
    final lib = currentLibrary;
    if (lib != null && online) {
      unawaited(loadItems(lib.id));
    }
  }

  void setSearch(String q) {
    searchQuery = q;
    notifyListeners();
  }

  void _saveCachedLibraries() {
    if (_libraryCachePath == null) return;
    try {
      final payload = {
        'libraries': libraries
            .map((l) => {
                  'id': l.id,
                  'name': l.name,
                  'mediaType': l.mediaType,
                })
            .toList(),
        'items': _items.map(
          (k, v) => MapEntry(k, v.map(_cacheBook).toList()),
        ),
      };
      final file = File(_libraryCachePath!);
      final parent = file.parent;
      if (!parent.existsSync()) parent.createSync(recursive: true);
      file.writeAsStringSync(jsonEncode(payload));
    } catch (e) {
      BootLog.error('cache write', e);
    }
  }

  Map<String, dynamic> _cacheBook(AbsBook b) => {
        'id': b.id,
        'libraryId': b.libraryId,
        'title': b.title,
        'subtitle': b.subtitle,
        'author': b.author,
        'series': b.series,
        'description': b.description,
        'narrators': b.narrators,
        'publisher': b.publisher,
        'publishedYear': b.publishedYear,
        'genres': b.genres,
        'tags': b.tags,
        'mediaType': b.mediaType,
        'ebookFormat': b.ebookFormat,
        'ebookIno': b.ebookIno,
        'ebookFilename': b.ebookFilename,
        'duration': b.duration,
        'addedAt': b.addedAt,
        'updatedAt': b.updatedAt,
        if (b.progress != null)
          'progress': {
            'id': b.progress!.id,
            'currentTime': b.progress!.currentTime,
            'duration': b.progress!.duration,
            'progress': b.progress!.progress,
            'isFinished': b.progress!.isFinished,
            'lastUpdate': b.progress!.lastUpdate,
          },
      };

  void _loadCachedLibraries() {
    if (_libraryCachePath == null) return;
    final file = File(_libraryCachePath!);
    if (!file.existsSync()) return;
    try {
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      libraries = ((data['libraries'] as List<dynamic>?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AbsLibrary.fromJson)
          .toList();
      _items.clear();
      _progressMap = {};
      _progressLoaded = false;
      ((data['items'] as Map<String, dynamic>?) ?? {}).forEach((k, raw) {
        if (raw is! List) return;
        _items[k] = raw.whereType<Map<String, dynamic>>().map((m) {
          final book = AbsBook.fromJson({
            'id': m['id'],
            'libraryId': m['libraryId'],
            'media': {
              'type': m['mediaType'],
              'duration': m['duration'],
              'ebookFormat': m['ebookFormat'],
              'metadata': {
                'title': m['title'],
                'subtitle': m['subtitle'],
                'authorName': m['author'],
                'seriesName': m['series'],
                'description': m['description'],
                'narrators': m['narrators'],
                'publisher': m['publisher'],
                'publishedYear': m['publishedYear'],
                'genres': m['genres'],
                'tags': m['tags'],
              },
            },
            if (m['ebookIno'] is String && (m['ebookIno'] as String).isNotEmpty)
              'libraryFiles': [
                {
                  'ino': m['ebookIno'],
                  'fileType': 'ebook',
                  'metadata': {
                    'filename': m['ebookFilename'] ?? '',
                    'ext': m['ebookFormat'] ?? '',
                  },
                }
              ],
            'mediaType': m['mediaType'],
            'addedAt': m['addedAt'],
            'updatedAt': m['updatedAt'],
            if (m['progress'] != null) 'userMediaProgress': m['progress'],
          });
          if (book.progress != null) {
            _progressMap[book.id] = book.progress!;
          }
          return book;
        }).toList();
      });
    } catch (e) {
      BootLog.error('cache read', e);
    }
  }
}
