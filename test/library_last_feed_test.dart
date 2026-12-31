import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_balance.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/core/storage/library_last_feed.dart';
import 'package:usher_player/router/player_router.dart';

VideoItem _item(
  String url, {
  String title = 'Title',
  String channel = 'Channel',
  VideoPlatform source = VideoPlatform.youtube,
  String? description,
}) =>
    VideoItem(
      id: url,
      title: title,
      channelName: channel,
      source: source,
      originalUrl: url,
      description: description,
    );

FeedReason _reason(FeedReasonKind kind, [String detail = '']) =>
    FeedReason(kind, detail: detail);

LastFeedData _savedFeed({int count = 2}) => LastFeedData(
      cards: [
        for (var i = 0; i < count; i++)
          LastFeedCard(
            video: _item('https://youtube.com/watch?v=video${i + 1}',
                title: 'video ${i + 1}', channel: 'chan ${i + 1}'),
            reason: _reason(FeedReasonKind.favorite, 'favorite ${i + 1}'),
          ),
      ],
      lastFavoriteUrl: count > 0 ? 'https://youtube.com/watch?v=video1' : null,
    );

/// A LastFeedStore backed by an in-memory JSON string, with counters.
class _TrackingStore {
  String? _json;
  int writes = 0;
  int clears = 0;
  final bool writeThrew;
  LastFeedStore? _store;
  LastFeedStore get store => _store!;

  _TrackingStore({this.writeThrew = false}) {
    _store = LastFeedStore(
      read: () async => _json,
      write: (json) async {
        writes++;
        if (writeThrew) throw Exception('full storage');
        _json = json;
      },
      clear: () async {
        clears++;
        _json = null;
      },
    );
  }

  void setJson(String? json) => _json = json;
}

class _FilterLibrary extends LocalLibrary {
  Set<String> watched = {};
  Set<String> notToday = {};
  Set<String> disabled = {};
  Set<String> blockedNames = {};
  List<String> disliked = [];
  bool hideWatched = true;
  bool _includeShorts = true;
  List<FavoriteChannel> favorites = [];

  @override
  bool get hideWatchedInFeed => hideWatched;
  @override
  bool get includeShorts => _includeShorts;
  @override
  List<String> get dislikedTopics => disliked;
  @override
  int dislikeStrength(String topic) => 1;
  @override
  List<FavoriteChannel> get favoriteChannels => favorites;
  @override
  Set<String> get watchedKeys => watched;
  @override
  Set<String> notTodayKeys({DateTime? now}) => notToday;
  @override
  bool isProviderEnabled(String providerKey) =>
      !disabled.contains(providerKey.trim().toLowerCase());
  @override
  bool isBlockedVideo(VideoItem item) => blockedNames.contains(item.channelName);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // path_provider has no plugin in plain tests; fake its channel so the
  // library JSON persist (used by clearHistory / import) does not blow up.
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final tempDir = Directory.systemTemp.createTempSync();
  channel.setMockMethodCallHandler((call) async => tempDir.path);

  group('LastFeedStore', () {
    test('reads back what was written, in order, with reasons and lastFavoriteUrl', () async {
      final tracking = _TrackingStore();
      final data = _savedFeed();
      await tracking.store.writeLastFeed(data);
      final read = await tracking.store.readLastFeed();
      expect(read, isNotNull);
      expect(read!.cards.length, 2);
      expect(read.cards[0].video.originalUrl, 'https://youtube.com/watch?v=video1');
      expect(read.cards[1].video.originalUrl, 'https://youtube.com/watch?v=video2');
      expect(read.cards[0].reason.kind, FeedReasonKind.favorite);
      expect(read.cards[0].reason.detail, 'favorite 1');
      expect(read.lastFavoriteUrl, 'https://youtube.com/watch?v=video1');
    });

    test('cuts descriptions to 300 characters', () async {
      final tracking = _TrackingStore();
      final long = 'x' * 500;
      final data = LastFeedData(
        cards: [
          LastFeedCard(
            video: _item('https://youtube.com/watch?v=long',
                description: long),
            reason: _reason(FeedReasonKind.fresh),
          ),
        ],
        lastFavoriteUrl: null,
      );
      await tracking.store.writeLastFeed(data);
      final read = await tracking.store.readLastFeed();
      expect(read!.cards[0].video.description?.length, 300);
      expect(read.cards[0].video.description, long.substring(0, 300));
    });

    test('returns null for damaged data', () async {
      final tracking = _TrackingStore()..setJson('not json');
      expect(await tracking.store.readLastFeed(), isNull);
    });

    test('returns null for an unknown schema version', () async {
      final tracking = _TrackingStore()..setJson('{"schemaVersion": 99, "cards": []}');
      expect(await tracking.store.readLastFeed(), isNull);
    });

    test('returns null when nothing was saved', () async {
      final tracking = _TrackingStore();
      expect(await tracking.store.readLastFeed(), isNull);
    });

    test('clear erases it', () async {
      final tracking = _TrackingStore()..setJson('{}');
      await tracking.store.clearLastFeed();
      expect(await tracking.store.readLastFeed(), isNull);
      expect(tracking.clears, 1);
    });

    test('a full storage write is ignored without crashing', () async {
      final tracking = _TrackingStore(writeThrew: true);
      await tracking.store.writeLastFeed(_savedFeed());
      expect(await tracking.store.readLastFeed(), isNull);
      expect(tracking.writes, 1);
    });
  });

  group('LocalRecommendationService.filterFeedItems', () {
    late _FilterLibrary library;
    late List<VideoItem> items;

    setUp(() {
      library = _FilterLibrary()
        ..watched = {}
        ..notToday = {}
        ..disabled = {}
        ..blockedNames = {}
        ..disliked = []
        ..hideWatched = true
        .._includeShorts = true
        ..favorites = [];
      items = [
        _item('https://youtube.com/watch?v=watched', title: 'watched video'),
        _item('https://youtube.com/watch?v=notoday', title: 'not today video'),
        _item('https://peertube.example/w/x', title: 'peertube video',
            channel: 'Blocked'),
        _item('https://odysee.example/ody', title: 'odysee video',
            channel: 'OdyChan', source: VideoPlatform.odysee),
        _item('https://youtube.com/shorts/abc', title: 'short video'),
        _item('https://youtube.com/watch?v=ok', title: 'ok video'),
      ];
    });

    test('keeps order and keeps allowed videos', () async {
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          <String>[
            'https://youtube.com/watch?v=watched',
            'https://youtube.com/watch?v=notoday',
            'https://peertube.example/w/x',
            'https://odysee.example/ody',
            'https://youtube.com/shorts/abc',
            'https://youtube.com/watch?v=ok',
          ]);
    });

    test('hides watched when Hide Watched is on', () async {
      library.watched = LocalRecommendationService.videoIdentityKeys(items[0]);
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          isNot(contains('https://youtube.com/watch?v=watched')));
      expect(result.any((v) => v.originalUrl == 'https://youtube.com/watch?v=ok'),
          isTrue);
    });

    test('does not hide watched when Hide Watched is off', () async {
      library.hideWatched = false;
      library.watched = {'url:https://youtube.com/watch?v=watched'};
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          contains('https://youtube.com/watch?v=watched'));
    });

    test('hides Not Today videos', () async {
      library.notToday = LocalRecommendationService.videoIdentityKeys(items[1]);
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          isNot(contains('https://youtube.com/watch?v=notoday')));
    });

    test('hides blocked channels', () async {
      library.blockedNames = {'Blocked'};
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          isNot(contains('https://peertube.example/w/x')));
    });

    test('never removes a favorited video for a disliked topic', () async {
      library.disliked = ['disliked topic'];
      final liked = _item('https://youtube.com/watch?v=liked',
          title: 'disliked topic video', channel: 'FavChan');
      library.favorites = [
        FavoriteChannel(
          id: 'f', name: 'FavChan', channelId: 'c',
          platform: VideoPlatform.youtube,
        ),
      ];
      final result = LocalRecommendationService.filterFeedItems([liked], library);
      expect(result, hasLength(1));
    });

    test('hides disabled sites', () async {
      library.disabled = {'odysee'};
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          isNot(contains('https://odysee.example/ody')));
    });

    test('hides Shorts when the Shorts toggle is off', () async {
      library._includeShorts = false;
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          isNot(contains('https://youtube.com/shorts/abc')));
    });

    test('keeps Shorts when the toggle is on', () async {
      library._includeShorts = true;
      final result = LocalRecommendationService.filterFeedItems(items, library);
      expect(result.map((v) => v.originalUrl),
          contains('https://youtube.com/shorts/abc'));
    });

    test('returns empty for empty input', () async {
      expect(LocalRecommendationService.filterFeedItems([], library), isEmpty);
    });
  });

  group('LocalLibrary last feed', () {
    test('read and write last feed round trip', () async {
      final tracking = _TrackingStore();
      final library = LocalLibrary(lastFeedStore: tracking.store);
      final data = _savedFeed();
      await library.writeLastFeed(data);
      final read = await library.readLastFeed();
      expect(read, isNotNull);
      expect(read!.cards.length, data.cards.length);
      expect(read.cards[0].video.originalUrl, data.cards[0].video.originalUrl);
      expect(read.lastFavoriteUrl, data.lastFavoriteUrl);
    });

    test('clearHistory erases the saved feed', () async {
      final tracking = _TrackingStore()..setJson('{}');
      final library = LocalLibrary(lastFeedStore: tracking.store);
      await library.writeLastFeed(_savedFeed());
      await library.clearHistory();
      expect(await library.readLastFeed(), isNull);
      expect(tracking.clears, 1);
    });

    test('backup import erases the saved feed', () async {
      final tracking = _TrackingStore()..setJson('{}');
      final library = LocalLibrary(lastFeedStore: tracking.store);
      await library.writeLastFeed(_savedFeed());
      await library.importFromJsonString('{}', merge: false);
      expect(await library.readLastFeed(), isNull);
      expect(tracking.clears, 1);
    });

    test('the exported backup does not contain the saved feed', () async {
      final tracking = _TrackingStore();
      final library = LocalLibrary(lastFeedStore: tracking.store);
      final data = _savedFeed();
      await library.writeLastFeed(data);
      final export = library.exportToJsonString();
      expect(export, isNot(contains(data.cards.first.video.originalUrl)));
      expect(export, isNot(contains('usher_last_feed')));
    });
  });
}
