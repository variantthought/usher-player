// ============================================================================
// TITLE: Usher Phase 2 Step 5B — Local Library & Bookmark Storage
// FILE: lib/core/storage/local_library.dart
// NOTE: Save this note in NotebookLM as: lib/core/storage/local_library.dart
//       Requires dependency: path_provider: ^2.1.3 in pubspec.yaml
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

  bool isBookmarked(VideoItem item) {
    return _bookmarks.contains(item);
  }

  Future<void> toggleBookmark(VideoItem item) async {
    await init();
    final existingIndex = _bookmarks.indexOf(item);
    if (existingIndex >= 0) {
      _bookmarks.removeAt(existingIndex);
    } else {
      _bookmarks.insert(0, item.copyWith(isBookmarked: true));
    }
    await _persist();
  }

  Future<void> recordWatch(VideoItem item) async {
    await init();
    _history.remove(item);
    _history.insert(0, item.copyWith(isBookmarked: isBookmarked(item)));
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
        if (!_bookmarks.contains(item)) {
          _bookmarks.insert(0, item);
        }
      }
      for (final item in incomingHistory.reversed) {
        _history.remove(item);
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
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/core/storage/local_library.dart
// DEPENDENCIES: path_provider: ^2.1.3 in pubspec.yaml
//               Imports lib/core/models/video_item.dart (Step 4B)
// VERIFY:       flutter pub get && flutter analyze lib/core/storage/local_library.dart
// NEXT FILE:    Phase 2 Step 6 — lib/providers/peertube_provider.dart
//               (PeerTube OAuth 2.0 & API Provider)
//               Reply "next" or "yes" when ready for me to display Step 6.
// ============================================================================


