import 'dart:convert';

import 'prefs.dart';

class AbsBookmark {
  final double time;
  final String chapter;
  final int createdAt;

  const AbsBookmark({
    required this.time,
    required this.chapter,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'time': time,
        'chapter': chapter,
        'createdAt': createdAt,
      };

  factory AbsBookmark.fromJson(Map<String, dynamic> json) => AbsBookmark(
        time: (json['time'] as num?)?.toDouble() ?? 0,
        chapter: (json['chapter'] as String?) ?? '',
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      );
}

/// Local bookmarks stored on the Vita, keyed by library item id. Newest
/// first when listed; tapping one seeks the player there.
class BookmarkStore {
  static const _prefix = 'abs_vita.bookmarks.';
  final PrefsStore prefs;

  BookmarkStore(this.prefs);

  List<AbsBookmark> forBook(String itemId) {
    final raw = prefs.getString('$_prefix$itemId');
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final list = decoded
          .whereType<Map>()
          .map((e) => AbsBookmark.fromJson(Map<String, dynamic>.from(e)))
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (_) {
      return const [];
    }
  }

  Future<void> add(String itemId, double time, String chapter) async {
    final list = [...forBook(itemId)];
    // Avoid stacking duplicates at practically the same spot.
    list.removeWhere((b) => (b.time - time).abs() < 2);
    list.insert(
      0,
      AbsBookmark(
        time: time,
        chapter: chapter,
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (list.length > 50) list.removeRange(50, list.length);
    await _save(itemId, list);
  }

  Future<void> remove(String itemId, int createdAt) async {
    final list = [...forBook(itemId)]
      ..removeWhere((b) => b.createdAt == createdAt);
    await _save(itemId, list);
  }

  Future<void> _save(String itemId, List<AbsBookmark> list) async {
    if (list.isEmpty) {
      await prefs.remove('$_prefix$itemId');
    } else {
      await prefs.setString(
        '$_prefix$itemId',
        jsonEncode(list.map((b) => b.toJson()).toList()),
      );
    }
  }
}
