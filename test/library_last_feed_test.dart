import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_reason.dart';
import 'package:usher_player/core/storage/feed_records.dart';
import 'package:usher_player/core/storage/library_last_feed.dart';
import 'package:usher_player/router/player_router.dart';

VideoItem _video(String id, {String? description}) => VideoItem(
      id: id,
      title: 'Video $id',
      channelName: 'Channel',
      source: VideoPlatform.youtube,
      originalUrl: 'https://www.youtube.com/watch?v=$id',
      description: description,
      viewCount: 7,
    );

void main() {
  String? saved;
  final store = LastFeedStore(
    read: () async => saved,
    write: (json) async => saved = json,
    clear: () async => saved = null,
  );
  setUp(() => saved = null);

  group('The cards that wait for the next opening', () {
    test('come back with their reason and views, a long text cut', () async {
      await store.writeLastFeed([
        FeedCard(
          _video('a', description: 'x' * 900),
          const FeedReason(FeedReasonKind.bookmark, detail: 'red car'),
        ),
      ]);
      final card = (await store.readLastFeed()).single;
      expect(card.video.originalUrl, _video('a').originalUrl);
      expect(card.video.viewCount, 7);
      expect(card.video.description, hasLength(300));
      expect(card.reason.text, 'From your bookmarks: red car');
    });

    test('damaged, unknown or missing: none, and no error', () async {
      for (final raw in [null, '', '{', '[]', '{"schemaVersion":9}']) {
        saved = raw;
        expect(await store.readLastFeed(), isEmpty);
      }
    });

    test('reads what the version before the new Feed saved', () async {
      saved = jsonEncode({
        'schemaVersion': 1,
        'cards': [
          {
            'video': _video('a').toJson(),
            'reason': {'kind': 'favorite', 'detail': ''},
          },
        ],
        'spares': [
          {
            'video': _video('b').toJson(),
            'reason': {'kind': 'popular', 'detail': 'YouTube'},
          },
        ],
        'lastFavoriteUrl': null,
      });
      expect(await store.readLastFeed(), hasLength(2));
    });

    test('nothing found does not erase them', () async {
      await store.writeLastFeed(
        [FeedCard(_video('a'), const FeedReason(FeedReasonKind.favorite))],
      );
      await store.writeLastFeed(const []);
      expect(await store.readLastFeed(), hasLength(1));
    });
  });

  group('Feed records', () {
    final now = DateTime(2027, 1, 2, 9);
    bool isHidden(FeedRecords r, String key, [Duration later = Duration.zero]) =>
        r.isHidden(
          {key},
          isFavorite: false,
          hideWatched: true,
          now: now.add(later),
        );

    test('the same after a restart', () {
      final records = FeedRecords()
        ..passed({'youtube:a'}, now)
        ..watched({'youtube:b'})
        ..notToday(
          {'youtube:c'},
          now,
          card: FeedCard(_video('c'), const FeedReason(FeedReasonKind.favorite)),
        )
        ..noteSubjectCard('doctor doom', 5, {'youtube:d'})
        ..setRepeatedWords('youtube::x', {'news', 'hour'});
      final again = FeedRecords()
        ..read(jsonDecode(jsonEncode(records.toJson())));
      expect(isHidden(again, 'youtube:a'), isFalse);
      expect(isHidden(again, 'youtube:a', const Duration(hours: 25)), isTrue);
      expect(isHidden(again, 'youtube:b'), isTrue);
      expect(isHidden(again, 'youtube:c'), isTrue);
      expect(again.returning(now), isEmpty);
      expect(again.returning(now.add(const Duration(days: 1))), hasLength(1));
      expect(again.cardsOfSubject('doctor doom', 5), ['youtube:d']);
      expect(again.cardsOfSubject('doctor doom', 6), isEmpty,
          reason: 'watched again: 2 new cards');
      expect(again.repeatedWords('youtube::x'), {'news', 'hour'});
    });

    test('what he passed by before the update does not come back', () {
      final day = DateTime.utc(2026, 12, 30).millisecondsSinceEpoch ~/
          Duration.millisecondsPerDay;
      final old = now.subtract(const Duration(days: 40)).millisecondsSinceEpoch;
      final records = FeedRecords()
        ..readOld(
          passed: {
            'youtube:a': [2, day],
            'youtube:b': [0, day],
          },
          randomSeen: {'youtube:c': old},
          shown: {'youtube:d': old},
        );
      expect(isHidden(records, 'youtube:a'), isTrue);
      expect(isHidden(records, 'youtube:b'), isFalse);
      expect(isHidden(records, 'youtube:c'), isTrue);
      expect(isHidden(records, 'youtube:d'), isFalse);
      expect(records.wasSeen({'youtube:d'}), isTrue);
    });
  });
}
