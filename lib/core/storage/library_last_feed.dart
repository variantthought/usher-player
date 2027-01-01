import 'dart:convert';

import '../models/video_item.dart';
import '../services/feed_balance.dart';
import 'library_last_feed_stub.dart'
    if (dart.library.io) 'library_last_feed_io.dart'
    if (dart.library.js_interop) 'library_last_feed_web.dart'
    as platform_last_feed;

const int _lastFeedSchemaVersion = 1;
const int _maxDescriptionLength = 300;

/// A card saved from the first page of the last web \"All\" Feed.
class LastFeedCard {
  const LastFeedCard({required this.video, required this.reason});
  final VideoItem video;
  final FeedReason reason;
}

/// The saved first page of the last web \"All\" Feed, shown at opening before
/// the new Feed is ready.
class LastFeedData {
  const LastFeedData({
    required this.cards,
    this.spares = const [],
    this.lastFavoriteUrl,
  });
  final List<LastFeedCard> cards;

  /// For the places of cards that may not come back.
  final List<LastFeedCard> spares;
  final String? lastFavoriteUrl;
}

/// The store for the last \"All\" Feed. Kept in the browser on the web and in
/// a file on the phone. Tests can inject a fake store through the constructor.
///
/// Its data lives under its own localStorage key (`usher_last_feed_v1`), never
/// inside the library JSON or the JSON backup.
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

  /// Reads the saved feed, or null when there is none or the data is damaged.
  Future<LastFeedData?> readLastFeed() async {
    final raw = await _read();
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (decoded['schemaVersion'] != _lastFeedSchemaVersion) return null;
      return LastFeedData(
        cards: _parseCards(decoded['cards']),
        spares: _parseCards(decoded['spares']),
        lastFavoriteUrl: decoded['lastFavoriteUrl'] as String?,
      );
    } catch (_) {
      // Damaged data: ignore it and load as today.
      return null;
    }
  }

  List<LastFeedCard> _parseCards(Object? raw) {
    final cards = <LastFeedCard>[];
    for (final rawCard in raw as List<dynamic>? ?? const []) {
      if (rawCard is! Map) continue;
      final video = VideoItem.fromJson(
        Map<String, dynamic>.from(rawCard['video'] as Map? ?? const {}),
      );
      final reasonRaw = rawCard['reason'] as Map?;
      final kindName = reasonRaw?['kind'] as String?;
      final detail = reasonRaw?['detail'] as String? ?? '';
      final kind = FeedReasonKind.values.firstWhere(
        (e) => e.name == kindName,
        orElse: () => FeedReasonKind.fresh,
      );
      cards.add(
        LastFeedCard(video: video, reason: FeedReason(kind, detail: detail)),
      );
    }
    return cards;
  }

  List<Map<String, dynamic>> _cardsToJson(List<LastFeedCard> cards) => [
        for (final card in cards)
          <String, dynamic>{
            'video': _trimDescription(card.video.toJson()),
            'reason': <String, dynamic>{
              'kind': card.reason.kind.name,
              'detail': card.reason.detail,
            },
          },
      ];

  /// Saves the first page of the \"All\" Feed. Full storage is ignored.
  Future<void> writeLastFeed(LastFeedData data) async {
    final payload = <String, dynamic>{
      'schemaVersion': _lastFeedSchemaVersion,
      'cards': _cardsToJson(data.cards),
      if (data.spares.isNotEmpty) 'spares': _cardsToJson(data.spares),
      'lastFavoriteUrl': data.lastFavoriteUrl,
    };
    try {
      await _write(const JsonEncoder.withIndent('  ').convert(payload));
    } catch (_) {
      // Full storage: ignore it and load as today.
    }
  }

  /// Erases the saved feed (used by clearHistory and backup import).
  Future<void> clearLastFeed() async => _clear();

  Map<String, dynamic> _trimDescription(Map<String, dynamic> json) {
    final desc = json['description'];
    if (desc is String && desc.length > _maxDescriptionLength) {
      return Map<String, dynamic>.from(json)..['description'] =
          desc.substring(0, _maxDescriptionLength);
    }
    return json;
  }
}
