import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:absorb_vita/abs_api.dart';
import 'package:absorb_vita/download_manager.dart';
import 'package:absorb_vita/ebook_parser.dart';
import 'package:absorb_vita/ebook_store.dart';
import 'package:absorb_vita/models.dart';
import 'package:absorb_vita/prefs.dart';
import 'package:absorb_vita/remote_zip_reader.dart';
import 'package:absorb_vita/update_checker.dart';
import 'package:absorb_vita/zip_reader.dart';

/// A small in-process stand-in for Audiobookshelf's REST API.
class FakeAudiobookshelf {
  final HttpServer server;
  final Uint8List audio;
  final List<Map<String, dynamic>> progressPatches = [];
  final List<String> requestPaths = [];
  int coverRequests = 0;
  int fileRequests = 0;
  int rangeRequests = 0;

  static const itemId = 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  static const libId = 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  static const ino = 'track1.mp3';
  static const ebookIno = 'ebook1';
  static final Uint8List ebookBytes = base64Decode(
      'UEsDBBQAAAAIAJl0m10mpJUHQwAAAEYAAAAQAAAAY29taWMvcGFnZTEwLnBuZ+sM8HPn5ZLiYmBg4PX0cAliYGBgBGEONgYGBnnRI51gCRfHkIpbyX/OHwjgZ2BpZWxoWdmjyMDAwODp6ueyzimhCQBQSwMEFAAAAAgAmXSbXSaklQdDAAAARgAAAA8AAABjb21pYy9wYWdlMi5wbmfrDPBz5+WS4mJgYOD19HAJYmBgYARhDjYGBgZ50SOdYAkXx5CKW8l/zh8I4GdgaWVsaFnZo8jAwMDg6ernss4poQkAUEsDBBQAAAAIAJl0m10mpJUHQwAAAEYAAAAPAAAAY29taWMvcGFnZTEucG5n6wzwc+flkuJiYGDg9fRwCWJgYGAEYQ42BgYGedEjnWAJF8eQilvJf84fCOBnYGllbGhZ2aPIwMDA4Onq57LOKaEJAFBLAwQUAAAACACZdJtdOZz7BgYAAAAEAAAAFAAAAF9fTUFDT1NYLy5fcGFnZTEucG5nyyrNywYAUEsBAhQDFAAAAAgAmXSbXSaklQdDAAAARgAAABAAAAAAAAAAAAAAAIABAAAAAGNvbWljL3BhZ2UxMC5wbmdQSwECFAMUAAAACACZdJtdJqSVB0MAAABGAAAADwAAAAAAAAAAAAAAgAFxAAAAY29taWMvcGFnZTIucG5nUEsBAhQDFAAAAAgAmXSbXSaklQdDAAAARgAAAA8AAAAAAAAAAAAAAIAB4QAAAGNvbWljL3BhZ2UxLnBuZ1BLAQIUAxQAAAAIAJl0m105nPsGBgAAAAQAAAAUAAAAAAAAAAAAAACAAVEBAABfX01BQ09TWC8uX3BhZ2UxLnBuZ1BLBQYAAAAABAAEAPoAAACJAQAAAAA=');

  FakeAudiobookshelf._(this.server, this.audio);

  static Future<FakeAudiobookshelf> start({int audioBytes = 700000}) async {
    final data = Uint8List(audioBytes);
    for (var i = 0; i < data.length; i++) {
      data[i] = (i * 31 + 7) & 0xFF;
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeAudiobookshelf._(server, data);
    server.listen(fake._handle);
    return fake;
  }

  String get baseUrl => 'http://127.0.0.1:${server.port}';

  Map<String, dynamic> get item => {
        'id': itemId,
        'libraryId': libId,
        'mediaType': 'book',
        'updatedAt': 1700000000000,
        'media': {
          'type': 'book',
          'duration': 42.0,
          'metadata': {
            'title': 'The Vita Audiobook',
            'subtitle': 'A Test Story',
            'authorName': 'A. Tester',
            'narrators': ['N. Reader'],
            'publisher': 'Vita Press',
            'publishedYear': '2026',
            'genres': ['Testing'],
          },
          'tracks': [
            {
              'index': 1,
              'title': 'Part 1',
              'contentUrl': '/api/items/$itemId/file/$ino',
              'mimeType': 'audio/mpeg',
              'codec': 'mp3',
              'duration': 42.0,
              'size': audio.length,
            },
          ],
          'chapters': [
            {'start': 0.0, 'end': 20.0, 'title': 'Chapter 1'},
            {'start': 20.0, 'end': 42.0, 'title': 'Chapter 2'},
          ],
        },
        'userMediaProgress': {
          'id': 'progress-1',
          'currentTime': 7.5,
          'duration': 42.0,
          'progress': 7.5 / 42.0,
          'isFinished': false,
        },
      };

  Future<void> _handle(HttpRequest req) async {
    requestPaths.add(req.uri.path);
    var path = req.uri.path;
    // Simulate a reverse proxy mounted at /abs: the client must keep the
    // prefix on every endpoint.
    if (path == '/abs' || path.startsWith('/abs/')) {
      path = path.length <= 4 ? '/' : path.substring(4);
    }
    final token = req.uri.queryParameters['token'];
    final auth = req.headers.value('authorization');
    final res = req.response;

    if (path == '/login' && req.method == 'POST') {
      final body =
          jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
      if (body['username'] == 'tester' && body['password'] == 'secret') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'user': {
            'id': 'u1',
            'accessToken': 'valid-token',
            'refreshToken': 'valid-refresh',
          }
        }));
      } else {
        res.statusCode = 401;
        res.write('bad credentials');
      }
      await res.close();
      return;
    }

    if (path == '/auth/refresh' && req.method == 'POST') {
      if (req.headers.value('x-refresh-token') == 'valid-refresh') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'accessToken': 'refreshed-token',
          'refreshToken': 'refreshed-refresh',
        }));
      } else {
        res.statusCode = 401;
        res.write('bad refresh token');
      }
      await res.close();
      return;
    }

    // Every other endpoint requires the token either as Bearer or ?token=.
    const validTokens = {'valid-token', 'refreshed-token'};
    final bearer =
        (auth ?? '').startsWith('Bearer ') ? auth!.substring(7) : null;
    if (!validTokens.contains(token) && !validTokens.contains(bearer)) {
      res.statusCode = 401;
      res.write('unauthorized');
      await res.close();
      return;
    }

    if (path == '/api/authorize' && req.method == 'POST') {
      await req.drain<void>();
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'user': {'id': 'u1'}
      }));
      await res.close();
      return;
    }
    if (path == '/api/libraries') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'libraries': [
          {'id': libId, 'name': 'Audiobooks', 'mediaType': 'book'},
        ]
      }));
      await res.close();
      return;
    }
    if (path == '/api/libraries/$libId/items') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'results': [item],
        'total': 1
      }));
      await res.close();
      return;
    }
    if (path == '/api/libraries/$libId/series') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'results': [
          {
            'id': 'series-1',
            'name': 'The Vita Chronicles',
            'books': [item],
          }
        ],
        'total': 1,
      }));
      await res.close();
      return;
    }
    if (path == '/api/libraries/$libId/authors') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'results': [
          {'id': 'author-1', 'name': 'A. Tester', 'numBooks': 1}
        ],
        'total': 1,
      }));
      await res.close();
      return;
    }
    if (path == '/api/libraries/$libId/narrators') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'narrators': [
          {'name': 'N. Reader', 'numBooks': 1}
        ],
      }));
      await res.close();
      return;
    }
    if (path == '/api/libraries/$libId/search') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'book': [
          {'libraryItem': item}
        ],
        'series': [
          {
            'series': {'id': 'series-1', 'name': 'The Vita Chronicles'},
            'books': [item],
          }
        ],
        'authors': [
          {
            'author': {'id': 'author-1', 'name': 'A. Tester', 'numBooks': 1}
          }
        ],
      }));
      await res.close();
      return;
    }
    if (path == '/api/me/progress') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode({
        'mediaProgress': [
          {
            'id': 'progress-1',
            'libraryItemId': itemId,
            'currentTime': 12.5,
            'duration': 42.0,
            'progress': 12.5 / 42.0,
            'isFinished': false,
            'lastUpdate': 1700000001000,
          }
        ]
      }));
      await res.close();
      return;
    }
    if (path == '/api/items/$itemId' && req.method == 'GET') {
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(item));
      await res.close();
      return;
    }
    if (path == '/api/items/$itemId/cover') {
      coverRequests++;
      res.headers.contentType = ContentType.parse('image/jpeg');
      res.add([0xFF, 0xD8, 0xFF, 0xD9]);
      await res.close();
      return;
    }
    if (path == '/api/items/$itemId/file/$ebookIno') {
      final range = req.headers.value('range');
      if (range != null) {
        rangeRequests++;
        final m = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range)!;
        final start = int.parse(m.group(1)!);
        final end = m.group(2)!.isEmpty
            ? ebookBytes.length - 1
            : int.parse(m.group(2)!);
        final last = end < ebookBytes.length ? end : ebookBytes.length - 1;
        res.statusCode = 206;
        res.headers
            .set('Content-Range', 'bytes $start-$last/${ebookBytes.length}');
        res.headers.contentLength = last - start + 1;
        res.add(Uint8List.sublistView(ebookBytes, start, last + 1));
      } else {
        res.headers.contentLength = ebookBytes.length;
        res.add(ebookBytes);
      }
      await res.close();
      return;
    }
    if (path == '/api/items/$itemId/file/$ino') {
      fileRequests++;
      final range = req.headers.value('range');
      if (range != null) {
        rangeRequests++;
        final m = RegExp(r'bytes=(\d+)-').firstMatch(range);
        final start = int.parse(m!.group(1)!);
        res.statusCode = 206;
        res.headers.set('Content-Range',
            'bytes $start-${audio.length - 1}/${audio.length}');
        res.headers.contentLength = audio.length - start;
        res.add(Uint8List.sublistView(audio, start));
      } else {
        res.headers.contentLength = audio.length;
        res.add(audio);
      }
      await res.close();
      return;
    }
    if (path == '/api/me/progress/$itemId' && req.method == 'PATCH') {
      final body = await utf8.decodeStream(req);
      progressPatches.add(jsonDecode(body) as Map<String, dynamic>);
      res.statusCode = 200;
      res.write('{}');
      await res.close();
      return;
    }
    res.statusCode = 404;
    res.write('not found: $path');
    await res.close();
  }

  Future<void> close() => server.close(force: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeAudiobookshelf server;
  late PrefsStore prefs;
  late AbsApi api;
  late DownloadManager downloads;
  Directory? sandbox;

  setUp(() async {
    // flutter_test replaces HttpClient with a 400-returning stub; restore real
    // sockets so we can exercise the API and streaming downloads end-to-end.
    HttpOverrides.global = null;
    sandbox = Directory.systemTemp.createTempSync('absorb_vita_test_');
    prefs = FilePrefsStore('${sandbox!.path}/prefs.json');
    server = await FakeAudiobookshelf.start();
    api = AbsApi(prefs);
    downloads = DownloadManager(
      api,
      dataRootOverride: sandbox!.path,
      prefs: prefs,
      downloadRootOverride: '${sandbox!.path}/downloads',
    );
    downloads.prepare();
  });

  tearDown(() async {
    api.close();
    await server.close();
    sandbox?.deleteSync(recursive: true);
  });

  test('login, library listing, cover and progress sync', () async {
    final res = await api.login(server.baseUrl, 'tester', 'secret');
    expect(res['user']['accessToken'], 'valid-token');
    expect(api.token, 'valid-token');
    expect(api.isSignedIn, isTrue);
    expect(server.requestPaths.first, '/login');

    final libs = await api.getLibraries();
    expect(libs.single.id, FakeAudiobookshelf.libId);

    final books = await api.getLibraryItems(libs.single.id);
    expect(books.single.title, 'The Vita Audiobook');
    expect(books.single.tracks.single.ino, FakeAudiobookshelf.ino);
    expect(books.single.progress?.currentTime, 7.5);
    expect(books.single.chapters.length, 2);
    expect(books.single.subtitle, 'A Test Story');
    expect(books.single.narrators, ['N. Reader']);
    expect(books.single.publisher, 'Vita Press');
    expect(books.single.publishedYear, '2026');
    expect(books.single.genres, ['Testing']);

    final cover = await downloads.coverPath(books.single);
    expect(cover, isNotNull);
    expect(File(cover!).readAsBytesSync(), [0xFF, 0xD8, 0xFF, 0xD9]);
    // Second lookup is an in-memory hit and must not touch the server.
    expect(downloads.coverPathSync(books.single), cover);
    expect(await downloads.coverPath(books.single), cover);
    expect(server.coverRequests, 1);

    await api.updateProgress(
      itemId: books.single.id,
      currentTime: 12.0,
      duration: 42.0,
    );
    expect(server.progressPatches.single['currentTime'], 12.0);
    expect(server.progressPatches.single['progress'], closeTo(12 / 42, 0.0001));

    // Library list items omit user progress; it is fetched from /api/me/progress
    // and merged onto books client-side.
    final allProgress = await api.getAllMediaProgress();
    expect(allProgress[books.single.id]?.currentTime, 12.5);
    expect(allProgress[books.single.id]?.isFinished, isFalse);
    final withProgress =
        books.single.copyWithProgress(allProgress[books.single.id]);
    expect(withProgress.progress?.currentTime, 12.5);
    expect(withProgress.title, books.single.title);
  });

  test('series and authors lists and filtered book pages', () async {
    await api.login(server.baseUrl, 'tester', 'secret');
    final series = await api.getLibrarySeries(FakeAudiobookshelf.libId);
    expect(series.total, 1);
    expect(series.series.single.id, 'series-1');
    expect(series.series.single.name, 'The Vita Chronicles');
    expect(series.series.single.bookCount, 1);
    expect(series.series.single.coverItemId, FakeAudiobookshelf.itemId);

    final seriesBooks =
        await api.getSeriesBooks(FakeAudiobookshelf.libId, 'series-1');
    expect(seriesBooks.books.single.id, FakeAudiobookshelf.itemId);

    final authors = await api.getLibraryAuthors(FakeAudiobookshelf.libId);
    expect(authors.authors.single.name, 'A. Tester');
    expect(authors.authors.single.numBooks, 1);

    final authorBooks =
        await api.getAuthorBooks(FakeAudiobookshelf.libId, 'author-1');
    expect(authorBooks.books.single.title, 'The Vita Audiobook');

    expect(api.authorImageUrl('author-1'),
        contains('/api/authors/author-1/image'));
  });

  test('server search groups books, series and authors; narrators work',
      () async {
    await api.login(server.baseUrl, 'tester', 'secret');
    final res = await api.searchLibrary(FakeAudiobookshelf.libId, 'vita');
    expect(res.books.single.id, FakeAudiobookshelf.itemId);
    expect(res.series.single.id, 'series-1');
    expect(res.series.single.bookCount, 1);
    expect(res.authors.single.name, 'A. Tester');

    final narrators = await api.getLibraryNarrators(FakeAudiobookshelf.libId);
    expect(narrators.single.name, 'N. Reader');
    expect(narrators.single.numBooks, 1);
    final nbooks =
        await api.getNarratorBooks(FakeAudiobookshelf.libId, 'N. Reader');
    expect(nbooks.books.single.id, FakeAudiobookshelf.itemId);
  });

  test('bad credentials give a readable error', () async {
    await expectLater(
      api.login(server.baseUrl, 'tester', 'wrong'),
      throwsA(
          isA<AbsApiException>().having((e) => e.statusCode, 'status', 401)),
    );
  });

  test('reverse-proxy path prefix is kept on every request', () async {
    final base = '${server.baseUrl}/abs';
    // Also exercises URL normalization: trailing slash and a scheme typed
    // after the prefilled one.
    await api.login('http://$base/', 'tester', 'secret');
    expect(api.baseUrl, base);
    final libs = await api.getLibraries();
    final books = await api.getLibraryItems(libs.single.id);
    expect(api.coverUrl(books.single.id), startsWith('$base/api/items/'));
    expect(api.fileUrl(books.single.id, books.single.tracks.single),
        startsWith('$base/api/items/'));
    expect(await downloads.coverPath(books.single), isNotNull);
    expect(server.requestPaths.every((p) => p.startsWith('/abs/')), isTrue,
        reason: server.requestPaths.toString());
  });

  test('expired access token is refreshed and the request retried', () async {
    await api.login(server.baseUrl, 'tester', 'secret');
    expect(api.refreshToken, 'valid-refresh');
    // Force the server to reject the current access token while the refresh
    // token remains good: point the client at a token the fake rejects.
    api.token = 'expired-token';
    final libs = await api.getLibraries();
    expect(libs.single.id, FakeAudiobookshelf.libId);
    expect(api.token, 'refreshed-token');
    expect(api.refreshToken, 'refreshed-refresh');
    expect(server.requestPaths, contains('/auth/refresh'));
  });

  test('download streams to disk and resumes from a partial .part file',
      () async {
    await api.login(server.baseUrl, 'tester', 'secret');
    final book = await api.getItem(FakeAudiobookshelf.itemId);

    // Simulate an interrupted download: 100 KiB already on disk.
    final entry = DownloadEntry(
      itemId: book.id,
      trackIndex: 1,
      title: 'Part 1',
      filename: '001_track1.mp3',
      path: '${downloads.downloadDir}/001_track1.mp3',
      ino: FakeAudiobookshelf.ino,
      totalBytes: book.tracks.single.size,
      duration: 42.0,
      mimeType: 'audio/mpeg',
    );
    final part = File('${entry.path}.part');
    part.writeAsBytesSync(Uint8List.sublistView(server.audio, 0, 100000));
    downloads.entries.add(entry);
    downloads.enqueueBook(book);
    final queued = downloads.entryForTrack(book.id, 1)!;

    // Wait for the queue to drain.
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (downloads.active != null && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }

    expect(queued.completed, isTrue, reason: 'error=${queued.error}');
    expect(File(queued.path).existsSync(), isTrue);
    expect(File(queued.path).readAsBytesSync(), equals(server.audio));
    expect(server.rangeRequests, greaterThanOrEqualTo(1));
    expect(downloads.isDownloaded(book), isTrue);
    expect(downloads.downloadedTracks(book.id).single.path, queued.path);
  });

  test('new downloads use readable subfolders and can be moved to another root',
      () async {
    await api.login(server.baseUrl, 'tester', 'secret');
    final book = await api.getItem(FakeAudiobookshelf.itemId);

    downloads.enqueueBook(book);
    final entry = downloads.entryForTrack(book.id, 1)!;
    expect(entry.path, contains('/downloads/The Vita Audiobook [aaaaaaaa]/'));
    expect(entry.path, endsWith('/001_track1.mp3'));
    expect(entry.folderName, 'The Vita Audiobook [aaaaaaaa]');

    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (downloads.active != null && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(entry.completed, isTrue, reason: 'error=${entry.error}');
    expect(File(entry.path).existsSync(), isTrue);

    // Change the download folder and relocate the already-downloaded track.
    final newRoot = '${sandbox!.path}/relocated/Audiobooks';
    expect(downloads.setDownloadRoot(newRoot), isTrue);
    expect(downloads.downloadRoot, newRoot);
    expect(prefs.getString(DownloadManager.downloadRootPref), newRoot);

    final summary = await downloads.moveDownloads();
    expect(summary, contains('1 track'));
    final movedPath = '$newRoot/The Vita Audiobook [aaaaaaaa]/001_track1.mp3';
    expect(entry.path, movedPath);
    expect(File(movedPath).existsSync(), isTrue);
    expect(File(movedPath).readAsBytesSync(), equals(server.audio));
    expect(downloads.downloadedTracks(book.id).single.path, movedPath);

    // The moved path is persisted in the manifest and still loads after restart.
    final reloaded = DownloadManager(
      api,
      dataRootOverride: sandbox!.path,
      prefs: prefs,
      downloadRootOverride: newRoot,
    );
    reloaded.prepare();
    expect(reloaded.downloadedTracks(book.id).single.path, movedPath);
    expect(reloaded.downloadedTracks(book.id).single.completed, isTrue);

    // Reject invalid locations without changing the current folder.
    expect(DownloadManager.validateDownloadRoot('music/Audiobooks'), isNotNull);
    expect(DownloadManager.validateDownloadRoot('ux0:'), isNotNull);
    expect(downloads.setDownloadRoot('not-a-vita-path'), isFalse);
    expect(downloads.downloadRoot, newRoot);
  });

  test('partially downloaded files and sidecars move with their entry',
      () async {
    await api.login(server.baseUrl, 'tester', 'secret');
    final book = await api.getItem(FakeAudiobookshelf.itemId);
    final oldRoot = '${sandbox!.path}/oldroot';
    downloads.setDownloadRoot(oldRoot);
    const folderName = 'The Vita Audiobook [aaaaaaaa]';
    final folder = '${downloads.downloadRoot}/$folderName';
    final path = '$folder/001_track1.mp3';
    Directory(folder).createSync(recursive: true);
    File('$path.part').writeAsBytesSync([1, 2, 3, 4]);
    File('$path.part.size').writeAsStringSync('1000');
    downloads.entries.add(DownloadEntry(
      itemId: book.id,
      trackIndex: 1,
      title: 'Part 1',
      filename: '001_track1.mp3',
      path: path,
      folderName: folderName,
      ino: FakeAudiobookshelf.ino,
      totalBytes: 1000,
      duration: 42.0,
      mimeType: 'audio/mpeg',
    ));

    final newRoot = '${sandbox!.path}/newroot';
    expect(downloads.setDownloadRoot(newRoot), isTrue);
    final summary = await downloads.moveDownloads();
    expect(summary, contains('1 track'));
    final newPath = '$newRoot/$folderName/001_track1.mp3';
    expect(downloads.entries.single.path, newPath);
    expect(File('$newPath.part').readAsBytesSync(), [1, 2, 3, 4]);
    expect(File('$newPath.part.size').readAsStringSync(), '1000');
    expect(File('$path.part').existsSync(), isFalse);
  });

  test('ebook store downloads/resumes CBZ and parser reads comics and EPUB',
      () async {
    await api.login(server.baseUrl, 'tester', 'secret');
    final raw = server.item;
    raw['libraryFiles'] = [
      {
        'ino': FakeAudiobookshelf.ebookIno,
        'fileType': 'ebook',
        'metadata': {'filename': 'comic.cbz', 'ext': '.cbz'},
      }
    ];
    (raw['media'] as Map<String, dynamic>)['ebookFormat'] = 'cbz';
    final book = AbsBook.fromJson(raw);
    expect(book.hasEbook, isTrue);
    expect(book.ebookFormat, 'cbz');
    expect(book.ebookIno, FakeAudiobookshelf.ebookIno);
    expect(book.ebookFilename, 'comic.cbz');

    final store = EbookStore(api, sandbox!.path);
    final path = store.cachePath(book);
    Directory(File(path).parent.path).createSync(recursive: true);
    File('$path.part').writeAsBytesSync(
      FakeAudiobookshelf.ebookBytes.sublist(0, 64),
    );
    var lastFraction = 0.0;
    final got = await store.ensureDownloaded(
      book,
      onProgress: (received, total) {
        if (total != null && total > 0) lastFraction = received / total;
      },
    );
    expect(got, path);
    expect(store.isDownloaded(book), isTrue);
    expect(lastFraction, 1.0);
    expect(File(path).readAsBytesSync(), FakeAudiobookshelf.ebookBytes);
    expect(server.rangeRequests, greaterThanOrEqualTo(1));

    final zip = ZipReader.open(path);
    final localPages = comicPages(zip);
    expect(
      localPages.map((e) => e.name).toList(),
      ['comic/page1.png', 'comic/page2.png', 'comic/page10.png'],
    );
    // Remote Range reader: only the central directory + requested page bytes.
    final remote = await RemoteZipReader.open(
        api, FakeAudiobookshelf.itemId, FakeAudiobookshelf.ebookIno);
    expect(
      comicPages(remote).map((e) => e.name).toList(),
      ['comic/page1.png', 'comic/page2.png', 'comic/page10.png'],
    );
    expect(
      await remote.readEntryBytes(comicPages(remote).first),
      zip.readEntry(localPages.first),
    );
    remote.close();
    zip.close();

    final epub = File('${sandbox!.path}/test.epub');
    epub.writeAsBytesSync(base64Decode(
        'UEsDBBQAAAAAAJl0m11vYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAwQUAAAACACZdJtd0GuYXXUAAACXAAAAFgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWxNjTEOAiEQAL9CaA2H9sAlJtZe4gtWXJQI7AZWc/7eWJ3dFJMZN6+1qDf2kal5fZj2eg4uUhPIDXtwnUhSLjg2VOlVimGQh9fn03G52J+PTSbipFXFWwYjH0avgbnkCJKpWcIrD8MQn3DH3VqLtsHZv77dtl9QSwMEFAAAAAgAmXSbXdFT6J+KAAAACgEAABEAAABPRUJQUy9jb250ZW50Lm9wZpXPQQ7CIBAF0KuQ2RqL7RrasxAYZCJQAhNDb2+sGqNx43Z+/ssftfQUxRVrozVrGIcTLLMqxl7MGWeVTCaPjWdFjEmQ02DDCCJU9BoYO0sbxqEHThFEQkfmyFtBDaaUSNYwrVnu8aGnCPIDmr6g6S9Ivse1QhkfdEUvyO3qfan8cZ329rMjX7/eAFBLAwQUAAAACACZdJtdXSP633IAAABaBgAAFAAAAE9FQlBTL3RleHQvY2gxLnhodG1s7dUxCgMxDATAr6hKGeE6i5o0+YYdCxRiI3MILvl9yPkXh5thWVRrYdGbwDRXQbyiqXzAM4BnXbx+BZbkbnmEbpTAlgRDHtqa0yX3caNd29O7UjiFKaFIcX+Di1zB43+9+1ZpsVgsFqfiePE8l4KPTfkBUEsDBBQAAAAIAJl0m12sNKFdMAAAADUAAAAUAAAAT0VCUFMvdGV4dC9jaDIueGh0bWyzySjJzbGzScpPqbSzKbALTk3Oz0tRSM5ILChJLVIoSa0o0bPRL7Cz0Yeo0AcrBwBQSwECFAMUAAAAAACZdJtdb2GrLBQAAAAUAAAACAAAAAAAAAAAAAAAgAEAAAAAbWltZXR5cGVQSwECFAMUAAAACACZdJtd0GuYXXUAAACXAAAAFgAAAAAAAAAAAAAAgAE6AAAATUVUQS1JTkYvY29udGFpbmVyLnhtbFBLAQIUAxQAAAAIAJl0m13RU+ifigAAAAoBAAARAAAAAAAAAAAAAACAAeMAAABPRUJQUy9jb250ZW50Lm9wZlBLAQIUAxQAAAAIAJl0m11dI/rfcgAAAFoGAAAUAAAAAAAAAAAAAACAAZwBAABPRUJQUy90ZXh0L2NoMS54aHRtbFBLAQIUAxQAAAAIAJl0m12sNKFdMAAAADUAAAAUAAAAAAAAAAAAAACAAUACAABPRUJQUy90ZXh0L2NoMi54aHRtbFBLBQYAAAAABQAFAD0BAACiAgAAAAA='));
    final ez = ZipReader.open(epub.path);
    final pages = await extractEpubPages(ez);
    ez.close();
    expect(pages.length, 3);
    expect(pages.first, contains('Hello & welcome to the book.'));
    expect(pages.last, contains('Second chapter text.'));
  });

  test('update checker detects a newer release and downloads the VPK',
      () async {
    final asset = Uint8List.fromList(List.generate(4096, (i) => i & 0xFF));
    final releaseServer =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    releaseServer.listen((req) async {
      final res = req.response;
      if (req.uri.path == '/latest') {
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'tag_name': 'v1.21',
          'name': 'Absorb Vita v1.21',
          'body': 'Test release notes',
          'html_url': 'https://example.invalid/release',
          'published_at': '2026-12-28T00:00:00Z',
          'assets': [
            {
              'name': 'absorb_vita.vpk',
              'browser_download_url':
                  'http://127.0.0.1:${releaseServer.port}/asset/absorb_vita.vpk',
            }
          ],
        }));
      } else if (req.uri.path == '/asset/absorb_vita.vpk') {
        res.headers.contentType = ContentType.binary;
        res.headers.contentLength = asset.length;
        res.add(asset);
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
    try {
      final checker = UpdateChecker(
        prefs: prefs,
        dataRoot: sandbox!.path,
        apiUrl: 'http://127.0.0.1:${releaseServer.port}/latest',
        currentVersion: '1.20',
      );
      await checker.check(manual: true);
      expect(checker.available?.tagName, 'v1.21');
      expect(checker.message, 'Update available: v1.21');
      expect(checker.showBanner, isTrue);
      expect(checker.autoCheckEnabled, isTrue);

      final path = await checker.downloadUpdate();
      expect(path, isNotNull);
      expect(path!, contains('updates'));
      expect(File(path).readAsBytesSync(), asset);
      expect(checker.downloadedPath, path);
      expect(checker.showBanner, isFalse);

      checker.skipVersion('v1.21');
      expect(checker.skippedVersion, 'v1.21');
      expect(checker.showBanner, isFalse);

      expect(UpdateChecker.compareVersions('v1.21', 'v1.20'), greaterThan(0));
      expect(UpdateChecker.compareVersions('v1.20', '1.20'), 0);
      expect(UpdateChecker.compareVersions('v1.9', 'v1.20'), lessThan(0));

      final upToDate = UpdateChecker(
        prefs: prefs,
        dataRoot: sandbox!.path,
        apiUrl: 'http://127.0.0.1:${releaseServer.port}/latest',
        currentVersion: '1.21',
      );
      await upToDate.check(manual: true);
      expect(upToDate.available, isNull);
      expect(upToDate.message, contains('Up to date'));
    } finally {
      await releaseServer.close(force: true);
    }
  });
}
