import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';
import 'prefs.dart';

/// Exception carrying a human-readable message from the server or from TLS.
class AbsApiException implements Exception {
  final String message;
  final int? statusCode;

  const AbsApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// Audiobookshelf REST client.
///
/// Uses `dart:io`'s HttpClient directly so large audio files stream to disk in
/// small chunks instead of being buffered in memory, and so a custom CA bundle
/// can be added for self-signed home servers.
class AbsApi {
  static const _kBaseUrl = 'abs_vita.base_url';
  static const _kToken = 'abs_vita.token';
  static const _kRefreshToken = 'abs_vita.refresh_token';
  static const _kUsername = 'abs_vita.username';
  static const _kPassword = 'abs_vita.password';

  final PrefsStore prefs;
  late HttpClient _client;
  String baseUrl = '';
  String? token;
  String? refreshToken;
  String? username;
  String? password;
  String? customCaPath;
  Future<bool>? _refreshing;

  AbsApi(this.prefs) {
    _client = _newClient();
    baseUrl = prefs.getString(_kBaseUrl) ?? '';
    token = prefs.getString(_kToken);
    refreshToken = prefs.getString(_kRefreshToken);
    username = prefs.getString(_kUsername);
    password = prefs.getString(_kPassword);
    customCaPath = prefs.getString(_kCustomCa);
    _applyCa(customCaPath);
  }

  static HttpClient _newClient() {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 15);
    client.idleTimeout = const Duration(seconds: 20);
    client.maxConnectionsPerHost = 4;
    client.autoUncompress = true;
    return client;
  }

  static const _kCustomCa = 'abs_vita.custom_ca';

  bool get isSignedIn => baseUrl.isNotEmpty && (token ?? '').isNotEmpty;

  /// Add a PEM CA certificate (for a self-signed HTTPS server) to Dart's
  /// trusted roots. The file lives in the app's data dir as `ca.pem`.
  Future<void> setCustomCa(String? path) async {
    customCaPath = path;
    if (path == null || path.isEmpty) {
      await prefs.remove(_kCustomCa);
    } else {
      await prefs.setString(_kCustomCa, path);
    }
    // The new context takes effect for subsequent HttpClient requests.
    _client.close(force: true);
    _client = _newClient();
    _applyCa(path);
  }

  void _applyCa(String? path) {
    if (path == null || path.isEmpty) return;
    final file = File(path);
    if (!file.existsSync()) return;
    try {
      SecurityContext.defaultContext.setTrustedCertificates(file.path);
    } catch (e) {
      // A bad PEM should not stop the app from starting.
      print('[api] could not load CA $path: $e');
    }
  }

  Future<void> saveSession({
    required String url,
    required String newToken,
    String? newRefreshToken,
    String? user,
    String? pass,
  }) async {
    baseUrl = _normalizeUrl(url);
    token = newToken;
    refreshToken = (newRefreshToken == null || newRefreshToken.isEmpty)
        ? null
        : newRefreshToken;
    username = user;
    password = pass;
    await prefs.setString(_kBaseUrl, baseUrl);
    await prefs.setString(_kToken, newToken);
    if (refreshToken != null) {
      await prefs.setString(_kRefreshToken, refreshToken!);
    } else {
      await prefs.remove(_kRefreshToken);
    }
    if (user != null) await prefs.setString(_kUsername, user);
    if (pass != null) await prefs.setString(_kPassword, pass);
  }

  Future<void> signOut() async {
    token = null;
    refreshToken = null;
    await prefs.remove(_kToken);
    await prefs.remove(_kRefreshToken);
  }

  static String _normalizeUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return '';
    // A user editing a prefilled "http://" can end up with a scheme twice
    // ("http://https://host"). Keep from the scheme onward.
    final httpsIdx = url.lastIndexOf('https://');
    final httpIdx = url.lastIndexOf('http://');
    int schemeIdx = -1;
    if (httpsIdx >= 0 && httpIdx >= 0) {
      schemeIdx = httpsIdx < httpIdx ? httpsIdx : httpIdx;
    } else if (httpsIdx >= 0) {
      schemeIdx = httpsIdx;
    } else if (httpIdx >= 0) {
      schemeIdx = httpIdx;
    }
    if (schemeIdx < 0) {
      url = 'http://$url';
    } else if (schemeIdx > 0) {
      url = url.substring(schemeIdx);
    }
    // Trim trailing slashes from the path but never from the "://" itself.
    final sep = url.indexOf('://');
    if (sep >= 0) {
      var rest = url.substring(sep + 3);
      while (rest.endsWith('/')) {
        rest = rest.substring(0, rest.length - 1);
      }
      url = url.substring(0, sep + 3) + rest;
    }
    return url;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(_normalizeUrl(baseUrl));
    // Keep any path prefix the server sits behind (a reverse proxy such as
    // https://host/audiobookshelf). Uri.resolve('/api/...') would drop it.
    var basePath = base.path;
    while (basePath.endsWith('/')) {
      basePath = basePath.substring(0, basePath.length - 1);
    }
    final rel = path.startsWith('/') ? path : '/$path';
    final resolved = base.replace(path: '$basePath$rel', queryParameters: null);
    final params = <String, String>{...?query};
    if (token != null && token!.isNotEmpty) {
      params.putIfAbsent('token', () => token!);
    }
    return resolved.replace(queryParameters: params.isEmpty ? null : params);
  }

  /// Opens a raw HTTP response. The caller must cancel or drain it.
  Future<HttpClientResponse> _open(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 20),
    bool includeTokenHeader = true,
    Map<String, String>? extraHeaders,
  }) async {
    if (baseUrl.isEmpty) {
      throw const AbsApiException('No server address configured');
    }
    final uri = _uri(path, query);
    final req = await _client.openUrl(method, uri);
    req.headers.set('Accept', 'application/json');
    if (includeTokenHeader && (token ?? '').isNotEmpty) {
      req.headers.set('Authorization', 'Bearer $token');
    }
    extraHeaders?.forEach((k, v) => req.headers.set(k, v));
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      req.headers.contentType = ContentType.json;
      req.headers.contentLength = bytes.length;
      req.add(bytes);
    }
    return req.close().timeout(timeout, onTimeout: () {
      req.abort();
      throw const AbsApiException('Request timed out');
    });
  }

  Future<(int, String)> _sendOnce(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 20),
    Map<String, String>? extraHeaders,
    bool includeTokenHeader = true,
  }) async {
    HttpClientResponse resp;
    try {
      resp = await _open(
        method,
        path,
        query: query,
        body: body,
        timeout: timeout,
        extraHeaders: extraHeaders,
        includeTokenHeader: includeTokenHeader,
      );
    } on SocketException catch (e) {
      throw AbsApiException('Cannot reach server: ${e.message}');
    } on HandshakeException catch (e) {
      throw AbsApiException('TLS certificate error: ${e.message}');
    } on AbsApiException {
      rethrow;
    } catch (e) {
      throw AbsApiException('Network error: $e');
    }
    final payload = await _readCapped(resp);
    return (resp.statusCode, payload);
  }

  Future<Map<String, dynamic>> _json(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 20),
    bool allowRefresh = true,
  }) async {
    var (status, payload) = await _sendOnce(
      method,
      path,
      query: query,
      body: body,
      timeout: timeout,
    );
    if (status == 401 && allowRefresh && await _refreshAccessToken()) {
      (status, payload) = await _sendOnce(
        method,
        path,
        query: query,
        body: body,
        timeout: timeout,
      );
    }
    if (status < 200 || status >= 300) {
      final lower = payload.toLowerCase();
      final looksHtml = lower.contains('<!doctype') || lower.contains('<html');
      final detail = looksHtml
          ? 'not an Audiobookshelf API response — check the server URL'
          : _short(payload);
      throw AbsApiException(
        'Server returned HTTP $status: $detail',
        statusCode: status,
      );
    }
    if (payload.trim().isEmpty) return {};
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map<String, dynamic>) return decoded;
      throw const AbsApiException('Unexpected server response');
    } catch (e) {
      if (e is AbsApiException) rethrow;
      throw AbsApiException(
          'Could not read server response: ${_short(payload)}');
    }
  }

  /// Exchange the refresh token for a fresh access token (Audiobookshelf
  /// `POST /auth/refresh` with `x-refresh-token`). Returns false when no
  /// refresh token exists or the server rejects it.
  Future<bool> _refreshAccessToken() {
    final inFlight = _refreshing;
    if (inFlight != null) return inFlight;
    final future = _doRefresh();
    _refreshing = future;
    future.whenComplete(() {
      if (identical(_refreshing, future)) _refreshing = null;
    });
    return future;
  }

  Future<bool> _doRefresh() async {
    final rt = refreshToken;
    if (rt == null || rt.isEmpty) return false;
    try {
      final (status, payload) = await _sendOnce(
        'POST',
        '/auth/refresh',
        timeout: const Duration(seconds: 15),
        includeTokenHeader: false,
        extraHeaders: {'x-refresh-token': rt},
      );
      if (status != 200) return false;
      final decoded = jsonDecode(payload);
      if (decoded is! Map<String, dynamic>) return false;
      final tokens = _extractTokens(decoded);
      if (tokens.access == null) return false;
      token = tokens.access;
      if (tokens.refresh != null) refreshToken = tokens.refresh;
      await prefs.setString(_kToken, token!);
      if (refreshToken != null) {
        await prefs.setString(_kRefreshToken, refreshToken!);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String> _readCapped(HttpClientResponse resp) async {
    final out = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in resp) {
      total += chunk.length;
      if (total > 512 * 1024) {
        resp.detachSocket().then((s) => s.destroy());
        break;
      }
      out.add(chunk);
    }
    return utf8.decode(out.takeBytes(), allowMalformed: true);
  }

  static String _short(String text) {
    final clean = text.replaceAll('\n', ' ').trim();
    return clean.length > 180 ? '${clean.substring(0, 180)}…' : clean;
  }

  static ({String? access, String? refresh}) _extractTokens(
    Map<String, dynamic> data,
  ) {
    final rawUser = data['user'];
    final user = rawUser is Map<String, dynamic> ? rawUser : null;
    String? read(Object? v) => (v is String && v.isNotEmpty) ? v : null;
    return (
      access: read(user?['accessToken']) ??
          read(data['accessToken']) ??
          read(user?['token']) ??
          read(data['token']),
      refresh: read(user?['refreshToken']) ?? read(data['refreshToken']),
    );
  }

  Future<Map<String, dynamic>> login(
    String url,
    String user,
    String pass,
  ) async {
    baseUrl = _normalizeUrl(url);
    final data = await _json(
      'POST',
      '/login',
      body: {
        'username': user,
        'password': pass,
      },
      allowRefresh: false,
    );
    final tokens = _extractTokens(data);
    if (tokens.access == null) {
      throw const AbsApiException('Login succeeded but no token was returned');
    }
    await saveSession(
      url: baseUrl,
      newToken: tokens.access!,
      newRefreshToken: tokens.refresh,
      user: user,
      pass: pass,
    );
    return data;
  }

  /// Verify a stored API token (or log in with one entered by the user).
  Future<Map<String, dynamic>> loginWithToken(
      String url, String apiToken) async {
    baseUrl = _normalizeUrl(url);
    token = apiToken.trim();
    final data = await _json('POST', '/api/authorize',
        timeout: const Duration(seconds: 12));
    await saveSession(url: baseUrl, newToken: token!);
    return data;
  }

  /// True when the saved token still works. Throws on network/auth failure.
  Future<bool> authorize() async {
    final data = await _json('POST', '/api/authorize',
        timeout: const Duration(seconds: 12));
    return data['user'] != null;
  }

  Future<List<AbsLibrary>> getLibraries() async {
    final data = await _json('GET', '/api/libraries');
    final list = (data['libraries'] as List<dynamic>?) ?? const [];
    return list
        .whereType<Map<String, dynamic>>()
        .map(AbsLibrary.fromJson)
        .toList();
  }

  Future<({List<AbsBook> books, int total})> getItemsPage(
    String libraryId, {
    int page = 0,
    int limit = 50,
    String sort = 'media.metadata.title',
    bool desc = false,
    String? filter,
  }) async {
    final data = await _json(
      'GET',
      '/api/libraries/$libraryId/items',
      query: {
        'page': '$page',
        'limit': '$limit',
        'sort': sort,
        'desc': desc ? '1' : '0',
        if (filter != null && filter.isNotEmpty) 'filter': filter,
      },
    );
    final list = (data['results'] as List<dynamic>?) ?? const [];
    final books =
        list.whereType<Map<String, dynamic>>().map(AbsBook.fromJson).toList();
    final total = (data['total'] as num?)?.toInt() ?? books.length;
    return (books: books, total: total);
  }

  Future<List<AbsBook>> getLibraryItems(
    String libraryId, {
    int page = 0,
    int limit = 50,
    String sort = 'media.metadata.title',
    bool desc = false,
    String? filter,
  }) async {
    final pageData = await getItemsPage(
      libraryId,
      page: page,
      limit: limit,
      sort: sort,
      desc: desc,
      filter: filter,
    );
    return pageData.books;
  }

  /// One page of a library's series. Each series carries its books.
  Future<({List<AbsSeries> series, int total})> getLibrarySeries(
    String libraryId, {
    int page = 0,
    int limit = 50,
    String sort = 'name',
    bool desc = false,
  }) async {
    final data = await _json(
      'GET',
      '/api/libraries/$libraryId/series',
      query: {
        'page': '$page',
        'limit': '$limit',
        'sort': sort,
        'desc': desc ? '1' : '0',
      },
    );
    final raw = (data['results'] as List<dynamic>?) ??
        (data['series'] as List<dynamic>?) ??
        const [];
    final series =
        raw.whereType<Map<String, dynamic>>().map(AbsSeries.fromJson).toList();
    final total = (data['total'] as num?)?.toInt() ?? series.length;
    return (series: series, total: total);
  }

  /// One page of a library's authors. Old servers return `{authors: [...]}`
  /// with everything at once; current ones `{results: [...], total}`.
  Future<({List<AbsAuthor> authors, int total})> getLibraryAuthors(
    String libraryId, {
    int page = 0,
    int limit = 100,
    String sort = 'name',
    bool desc = false,
  }) async {
    final data = await _json(
      'GET',
      '/api/libraries/$libraryId/authors',
      query: {
        'page': '$page',
        'limit': '$limit',
        'sort': sort,
        'desc': desc ? '1' : '0',
      },
    );
    final raw = (data['results'] as List<dynamic>?) ??
        (data['authors'] as List<dynamic>?) ??
        const [];
    final authors =
        raw.whereType<Map<String, dynamic>>().map(AbsAuthor.fromJson).toList();
    final total = (data['total'] as num?)?.toInt() ?? authors.length;
    return (authors: authors, total: total);
  }

  /// Books of one series, in series-sequence order.
  Future<({List<AbsBook> books, int total})> getSeriesBooks(
    String libraryId,
    String seriesId, {
    int page = 0,
    int limit = 50,
  }) {
    final filter = 'series.${base64Encode(utf8.encode(seriesId))}';
    return getItemsPage(
      libraryId,
      page: page,
      limit: limit,
      sort: 'media.metadata.series.sequence',
      desc: false,
      filter: filter,
    );
  }

  /// Books of one author, alphabetically.
  Future<({List<AbsBook> books, int total})> getAuthorBooks(
    String libraryId,
    String authorId, {
    int page = 0,
    int limit = 50,
  }) {
    final filter = 'authors.${base64Encode(utf8.encode(authorId))}';
    return getItemsPage(
      libraryId,
      page: page,
      limit: limit,
      sort: 'media.metadata.title',
      desc: false,
      filter: filter,
    );
  }

  String authorImageUrl(String authorId, {int width = 120}) => _uri(
        '/api/authors/$authorId/image',
        {'width': '$width'},
      ).toString();

  /// Narrators of a library. Recent servers list them with book counts at
  /// `/narrators`; older ones only expose names in the library filter data.
  Future<List<AbsNarrator>> getLibraryNarrators(String libraryId) async {
    try {
      final data = await _json(
        'GET',
        '/api/libraries/$libraryId/narrators',
        timeout: const Duration(seconds: 30),
      );
      final raw = (data['narrators'] as List<dynamic>?) ?? const [];
      final out = <AbsNarrator>[];
      for (final r in raw) {
        if (r is Map) {
          final n = AbsNarrator.fromJson(Map<String, dynamic>.from(r));
          if (n.name.isNotEmpty) out.add(n);
        } else if (r is String && r.isNotEmpty) {
          out.add(AbsNarrator(name: r, numBooks: 0));
        }
      }
      if (out.isNotEmpty) {
        out.sort(
            (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        return out;
      }
    } catch (_) {}
    try {
      final data = await _json(
        'GET',
        '/api/libraries/$libraryId',
        query: {'include': 'filterdata'},
      );
      final fd = data['filterdata'];
      final raw =
          (fd is Map ? (fd['narrators'] as List<dynamic>?) : null) ?? const [];
      final names = raw
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .map((s) => AbsNarrator(name: s, numBooks: 0))
          .toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return names;
    } catch (_) {
      return const [];
    }
  }

  /// Books narrated by [name], sorted by title.
  Future<({List<AbsBook> books, int total})> getNarratorBooks(
    String libraryId,
    String name, {
    int page = 0,
    int limit = 50,
  }) {
    final filter = 'narrators.${base64Encode(utf8.encode(name))}';
    return getItemsPage(
      libraryId,
      page: page,
      limit: limit,
      sort: 'media.metadata.title',
      desc: false,
      filter: filter,
    );
  }

  /// Server-side search inside one library. Returns books, series and authors
  /// that match [query].
  Future<
      ({
        List<AbsBook> books,
        List<AbsSeries> series,
        List<AbsAuthor> authors
      })> searchLibrary(
    String libraryId,
    String query, {
    int limit = 25,
  }) async {
    final data = await _json(
      'GET',
      '/api/libraries/$libraryId/search',
      query: {'q': query, 'limit': '$limit'},
      timeout: const Duration(seconds: 30),
    );
    final books = <AbsBook>[];
    for (final raw in (data['book'] as List<dynamic>?) ??
        (data['books'] as List<dynamic>?) ??
        const []) {
      if (raw is! Map) continue;
      final item = raw['libraryItem'] ?? raw;
      if (item is Map) {
        books.add(AbsBook.fromJson(Map<String, dynamic>.from(item)));
      }
    }
    final series = <AbsSeries>[];
    for (final raw in (data['series'] as List<dynamic>?) ?? const []) {
      if (raw is! Map) continue;
      final rs = raw['series'];
      final map = rs is Map
          ? Map<String, dynamic>.from(rs)
          : Map<String, dynamic>.from(raw);
      final rbooks = raw['books'];
      if (rbooks is List) map['books'] = rbooks;
      series.add(AbsSeries.fromJson(map));
    }
    final authors = <AbsAuthor>[];
    for (final raw in (data['authors'] as List<dynamic>?) ?? const []) {
      if (raw is! Map) continue;
      final ra = raw['author'];
      final map = ra is Map
          ? Map<String, dynamic>.from(ra)
          : Map<String, dynamic>.from(raw);
      authors.add(AbsAuthor.fromJson(map));
    }
    return (books: books, series: series, authors: authors);
  }

  /// All listening progress for the signed-in user, keyed by library item id.
  /// Audiobookshelf library list endpoints do not embed user progress, so the
  /// client fetches `/api/me/progress` and merges it onto books itself.
  Future<Map<String, AbsProgress>> getAllMediaProgress() async {
    final data = await _json('GET', '/api/me/progress');
    final rawList = data['mediaProgress'];
    final out = <String, AbsProgress>{};
    if (rawList is List) {
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        final itemId = map['libraryItemId'];
        if (itemId is String && itemId.isNotEmpty) {
          out[itemId] = AbsProgress.fromJson(map);
        }
      }
    }
    return out;
  }

  Future<AbsBook> getItem(String itemId) async {
    final data = await _json(
      'GET',
      '/api/items/$itemId',
      query: {'expanded': '1', 'include': 'progress'},
    );
    return AbsBook.fromJson(data);
  }

  /// `PATCH /api/me/progress/:id` — the same call Absorb uses for offline sync.
  Future<void> updateProgress({
    required String itemId,
    required double currentTime,
    required double duration,
    bool isFinished = false,
  }) async {
    final path = itemId.length > 36
        ? '${itemId.substring(0, 36)}/${itemId.substring(37)}'
        : itemId;
    await _json('PATCH', '/api/me/progress/$path', body: {
      'currentTime': currentTime,
      'duration': duration,
      'progress': duration > 0 ? (currentTime / duration).clamp(0.0, 1.0) : 0,
      if (isFinished) 'isFinished': true,
    });
  }

  String coverUrl(String itemId, {int width = 200, int? updatedAt}) {
    final query = <String, String>{'width': '$width'};
    if (updatedAt != null) query['ts'] = '$updatedAt';
    return _uri('/api/items/$itemId/cover', query).toString();
  }

  String fileUrl(String itemId, AbsTrack track) =>
      libraryFileUrl(itemId, track.ino);

  /// URL for any Audiobookshelf library file (audio track or ebook file).
  String libraryFileUrl(String itemId, String ino) =>
      _uri('/api/items/$itemId/file/$ino').toString();

  /// Opens a streaming GET for a library file (audio or ebook). Supports
  /// resuming from [rangeStart] via the HTTP Range header.
  Future<HttpClientResponse> openLibraryFile(
    String itemId,
    String ino, {
    int? rangeStart,
    int? rangeEnd,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final uri = Uri.parse(libraryFileUrl(itemId, ino));
    final req = await _client.openUrl('GET', uri);
    req.headers.set('Accept', '*/*');
    if (rangeStart != null) {
      req.headers.set(
        'Range',
        rangeEnd != null ? 'bytes=$rangeStart-$rangeEnd' : 'bytes=$rangeStart-',
      );
    }
    return req.close().timeout(timeout, onTimeout: () {
      req.abort();
      throw const AbsApiException('Download connection timed out');
    });
  }

  /// Opens a streaming GET for one audio file. Supports resuming from
  /// [rangeStart] via the HTTP Range header (Audiobookshelf/Express handles it).
  Future<HttpClientResponse> openFileStream(
    String itemId,
    AbsTrack track, {
    int? rangeStart,
    Duration timeout = const Duration(seconds: 30),
  }) =>
      openLibraryFile(itemId, track.ino,
          rangeStart: rangeStart, timeout: timeout);

  void close() => _client.close(force: true);
}
