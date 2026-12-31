import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/router/player_router.dart';
import 'package:usher_player/core/services/feed_balance.dart';
import 'package:usher_player/core/storage/library_last_feed.dart';
import 'package:usher_player/core/storage/library_last_position.dart';
import 'package:usher_player/core/storage/library_last_position_io.dart'
    as phone;

/// The real files the phone app uses, in a folder made for each test.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('usher_phone_');
    phone.forgetPlacesInMemory();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });
  tearDown(() => folder.deleteSync(recursive: true));

  const page = 'https://www.youtube.com/watch?v=v1';

  test('the place of a video is kept when the app is closed', () async {
    await LastPositionStore().writePosition(page, 754);
    phone.forgetPlacesInMemory();
    expect(await LastPositionStore().readPosition(page), 754);
    await LastPositionStore().erasePosition(page);
    phone.forgetPlacesInMemory();
    expect(await LastPositionStore().readPosition(page), isNull);
  });

  test('places saved at the same moment are all kept', () async {
    final store = LastPositionStore();
    await store.readPosition(page);
    await Future.wait([
      for (var i = 1; i <= 20; i++) store.writePosition('$page$i', i),
    ]);
    phone.forgetPlacesInMemory();
    for (var i = 1; i <= 20; i++) {
      expect(await store.readPosition('$page$i'), i);
    }
  });

  test('a damaged file does not stop anything', () async {
    File('${folder.path}/usher_last_position.json').writeAsStringSync('{"a');
    File('${folder.path}/usher_last_feed.json').writeAsStringSync('{"a');
    expect(await LastPositionStore().readPosition(page), isNull);
    expect(await LastFeedStore().readLastFeed(), isNull);
    await LastPositionStore().writePosition(page, 30);
    phone.forgetPlacesInMemory();
    expect(await LastPositionStore().readPosition(page), 30);
  });

  test('the last Feed is kept, and erased on request', () async {
    const video = VideoItem(
      id: 'v1',
      title: 'Saved clip',
      channelName: 'Chan',
      source: VideoPlatform.youtube,
      originalUrl: page,
      thumbnailUrl: '',
    );
    await LastFeedStore().writeLastFeed(const LastFeedData(cards: [
      LastFeedCard(video: video, reason: FeedReason(FeedReasonKind.popular)),
    ]));
    final saved = await LastFeedStore().readLastFeed();
    expect(saved!.cards.single.video.title, 'Saved clip');
    expect(saved.cards.single.reason.kind, FeedReasonKind.popular);
    await LastFeedStore().clearLastFeed();
    expect(await LastFeedStore().readLastFeed(), isNull);
  });
}
