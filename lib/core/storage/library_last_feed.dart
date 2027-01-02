import 'dart:convert';

import '../services/feed_reason.dart';
import 'library_last_feed_stub.dart'
    if (dart.library.io) 'library_last_feed_io.dart'
    if (dart.library.js_interop) 'library_last_feed_web.dart'
    as platform_last_feed;

const int _schemaVersion = 2;

/// The cards that wait for the next opening, of every site, so that each tab
/// opens at once. What may no longer show is left out when they are used.
///
/// They live apart from the library, and never in the JSON backup.
class LastFeedStore {
  LastFeedStore({
    Future<String?> Function()? read,
    Future<void> Function(String)? write,
    Future<void> Function()? clear,
  })  : _read = read ?? platform_last_feed.readLastFeedJson,
        _write = write ?? platform_last_feed.writeLastFeedJson,
        _clear = clear ?? platform_last_feed.clearLastFeed;

  final Future<String?> Function() _read;
  final Future<void> Function(String) _write;
  final Future<void> Function() _clear;

  /// Nothing when there is none or the data is damaged. Also reads what a
  /// version before the new Feed saved.
  Future<List<FeedCard>> readLastFeed() async {
    try {
      final raw = await _read();
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! Map || ![1, 2].contains(decoded['schemaVersion'])) {
        return const [];
      }
      return [
        for (final list in [decoded['cards'], decoded['spares']])
          if (list is List)
            for (final card in list)
              if (FeedCard.fromJson(card) case final found?) found,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Full storage is ignored.
  Future<void> writeLastFeed(List<FeedCard> cards) async {
    if (cards.isEmpty) return;
    try {
      await _write(jsonEncode({
        'schemaVersion': _schemaVersion,
        'cards': [for (final card in cards) card.toJson()],
      }));
    } catch (_) {
      // The next opening asks the sites first.
    }
  }

  Future<void> clearLastFeed() async => _clear();
}
