// ============================================================================
// TITLE: Usher Thumbnail Fix — LocalLibrary URL Bookmark Helpers
// FILE: lib/core/storage/local_library.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\core\storage\local_library.dart
//
// WHAT THIS FIXES:
// - Adds String-URL-compatible isBookmarked(String url), addBookmark(VideoItem),
//   and removeBookmark(String url) methods alongside your existing JSON
//   persistence and history tracking so the thumbnail feed and player compile
//   cleanly.
// ============================================================================
import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../models/video_item.dart';

class LocalLibrary {
  static const String _fileName = 'usher_local_library.json';
  static const int _maxHistoryEntries = 200;

  List<VideoItem> _bookmarks = [];
  List<VideoItem> _history = [];
  bool _loaded = false;

  List<VideoItem> get bookmarks => List.unmodifiable(_bookmarks);
  List<VideoItem> get history => List.unmodifiable(_history);

  Future<File> _resolveLibraryFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<void> init() async {
    if (_loaded) return;
    try {
      final file = await _resolveLibraryFile();
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.isNotEmpty) {
          _hydrateFromJson(raw);
        }
      }
    } catch (_) {
      _bookmarks = [];
      _history = [];
    } finally {
      _loaded = true;
    }
  }

  void _hydrateFromJson(String rawJson) {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final rawBookmarks = decoded['bookmarks'] as List<dynamic>? ?? const [];
    final rawHistory = decoded['history'] as List<dynamic>? ?? const [];

    _bookmarks = rawBookmarks
        .map((e) => VideoItem.fromJson(e as Map<String, dynamic>)
            .copyWith(isBookmarked: true))
        .toList();

    _history = rawHistory
        .map((e) => VideoItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _persist() async {
    final file = await _resolveLibraryFile();
    await file.writeAsString(exportToJsonString(), flush: true);
  }

  bool isBookmarked(String url) {
    final target = url.trim();
    if (target.isEmpty) return false;
    return _bookmarks.any((v) => v.originalUrl.trim() == target);
  }

  Future<void> addBookmark(VideoItem item) async {
    await init();
    _bookmarks.removeWhere((v) => v.originalUrl.trim() == item.originalUrl.trim());
    _bookmarks.insert(0, item.copyWith(isBookmarked: true));
    await _persist();
  }

  Future<void> removeBookmark(String url) async {
    await init();
    final target = url.trim();
    _bookmarks.removeWhere((v) => v.originalUrl.trim() == target);
    await _persist();
  }

  Future<void> toggleBookmark(VideoItem item) async {
    await init();
    if (isBookmarked(item.originalUrl)) {
      await removeBookmark(item.originalUrl);
    } else {
      await addBookmark(item);
    }
  }

  Future<void> recordWatch(VideoItem item) async {
    await init();
    _history.removeWhere((v) => v.originalUrl.trim() == item.originalUrl.trim());
    _history.insert(0, item.copyWith(isBookmarked: isBookmarked(item.originalUrl)));
    if (_history.length > _maxHistoryEntries) {
      _history = _history.sublist(0, _maxHistoryEntries);
    }
    await _persist();
  }

  Future<void> clearHistory() async {
    await init();
    _history.clear();
    await _persist();
  }

  String exportToJsonString() {
    final payload = {
      'app': 'usher',
      'schemaVersion': 1,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'bookmarks': _bookmarks.map((v) => v.toJson()).toList(),
      'history': _history.map((v) => v.toJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<void> importFromJsonString(
    String rawJson, {
    bool merge = true,
  }) async {
    await init();
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final incomingBookmarks = (decoded['bookmarks'] as List<dynamic>? ?? const [])
        .map((e) => VideoItem.fromJson(e as Map<String, dynamic>)
            .copyWith(isBookmarked: true))
        .toList();
    final incomingHistory = (decoded['history'] as List<dynamic>? ?? const [])
        .map((e) => VideoItem.fromJson(e as Map<String, dynamic>))
        .toList();

    if (!merge) {
      _bookmarks = incomingBookmarks;
      _history = incomingHistory.take(_maxHistoryEntries).toList();
    } else {
      for (final item in incomingBookmarks.reversed) {
        if (!isBookmarked(item.originalUrl)) {
          _bookmarks.insert(0, item);
        }
      }
      for (final item in incomingHistory.reversed) {
        _history.removeWhere((v) => v.originalUrl.trim() == item.originalUrl.trim());
        _history.insert(0, item);
      }
      if (_history.length > _maxHistoryEntries) {
        _history = _history.sublist(0, _maxHistoryEntries);
      }
    }

    await _persist();
  }
}

// ============================================================================
// PAUSE HERE:
// Save C:\Users\SDH-ATX\Desktop\usher-player\lib\core\storage\local_library.dart
// Reply "done" when saved, and I will give you the single Git push command.
// ============================================================================