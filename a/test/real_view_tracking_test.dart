import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/services/real_view_tracker.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';

/// In-memory library, so these tests never touch the saved file.
class _FakeLibrary extends LocalLibrary {
  @override
  final List<VideoItem> history;
  @override
  final bool hideWatchedInFeed;

  _FakeLibrary({required this.history, required this.hideWatchedInFeed});
}

VideoItem _video(String url, {VideoPlatform source = VideoPlatform.youtube}) {
  return VideoItem(
    id: url,
    title: 'Video',
    channelName: 'Channel',
    source: source,
    originalUrl: url,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RealViewTracker', () {
    late Duration now;
    late RealViewTracker tracker;

    setUp(() {
      now = Duration.zero;
      tracker = RealViewTracker(clock: () => now);
    });

    bool sample(int position, {bool isPlaying = true, int? duration = 100}) {
      return tracker.addProgress(
        PlaybackProgress(
          isPlaying: isPlaying,
          position: Duration(seconds: position),
          duration: duration == null ? null : Duration(seconds: duration),
        ),
      );
    }

    test('counts as watched at 50% real playback, not before', () {
      sample(0);
      for (var second = 1; second < 50; second++) {
        now += const Duration(seconds: 1);
        expect(sample(second), isFalse, reason: 'at ${second}s');
      }
      now += const Duration(seconds: 1);
      expect(sample(50), isTrue);
    });

    test('seeking past the middle does not count', () {
      sample(0);
      now += const Duration(seconds: 1);
      expect(sample(90), isFalse);
      expect(tracker.played, Duration.zero);
    });

    test('paused time does not count', () {
      sample(0);
      now += const Duration(seconds: 1);
      sample(1, isPlaying: false);
      now += const Duration(minutes: 10);
      expect(sample(1), isFalse);
      expect(tracker.played, const Duration(seconds: 1));
    });

    test('a sample without a position is not counted twice', () {
      sample(0);
      now += const Duration(seconds: 1);
      tracker.addProgress(const PlaybackProgress(isPlaying: true));
      sample(1);
      expect(tracker.played, const Duration(seconds: 1));
    });

    test('live streams count after 30 seconds of playback', () {
      const live = PlaybackProgress(isPlaying: true, isLive: true);
      tracker.addProgress(live);
      for (var second = 1; second < 30; second++) {
        now += const Duration(seconds: 1);
        expect(tracker.addProgress(live), isFalse);
      }
      now += const Duration(seconds: 1);
      expect(tracker.addProgress(live), isTrue);
    });

    test('a short pre-roll ad does not shrink the expected length', () {
      tracker = RealViewTracker(
        expectedDuration: const Duration(seconds: 100),
        clock: () => now,
      );
      sample(0, duration: 10);
      for (var second = 1; second <= 10; second++) {
        now += const Duration(seconds: 1);
        expect(sample(second, duration: 10), isFalse);
      }
    });
  });

  group('hideWatchedInFeed', () {
    final feed = [
      _video('https://www.youtube.com/watch?v=aaaaaaaaaaa'),
      _video('https://www.youtube.com/watch?v=bbbbbbbbbbb'),
    ];
    final history = [_video('https://youtu.be/aaaaaaaaaaa')];

    test('is on by default and included in the saved JSON', () {
      final library = LocalLibrary();
      expect(library.hideWatchedInFeed, isTrue);
      expect(
        library.exportToJsonString(),
        contains('"hideWatchedInFeed": true'),
      );
    });

    group('after the update to version 4', () {
      late File saved;

      setUp(() {
        final folder = Directory.systemTemp.createTempSync('usher_test');
        addTearDown(() => folder.deleteSync(recursive: true));
        saved = File('${folder.path}/usher_local_library.json');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => folder.path,
        );
      });

      Future<LocalLibrary> openApp() async {
        final library = LocalLibrary();
        await library.init();
        return library;
      }

      test('an "off" saved by an older version turns on, the rest stays',
          () async {
        saved.writeAsStringSync(
          '{"schemaVersion": 3, "hideWatchedInFeed": false, '
          '"includeShorts": false}',
        );
        final library = await openApp();
        expect(library.hideWatchedInFeed, isTrue);
        expect(library.includeShorts, isFalse);
      });

      test('turning it off afterwards is remembered', () async {
        saved.writeAsStringSync(
          '{"schemaVersion": 3, "hideWatchedInFeed": false}',
        );
        await (await openApp()).setHideWatchedInFeed(false);
        expect((await openApp()).hideWatchedInFeed, isFalse);
      });

      test('an older backup does not turn it off, a new one can', () async {
        final library = await openApp();
        for (final merge in [true, false]) {
          await library.importFromJsonString(
            '{"schemaVersion": 3, "hideWatchedInFeed": false}',
            merge: merge,
          );
          expect(library.hideWatchedInFeed, isTrue, reason: 'merge: $merge');
        }
        await library.importFromJsonString(
          '{"schemaVersion": 4, "hideWatchedInFeed": false}',
        );
        expect(library.hideWatchedInFeed, isFalse);
      });
    });

    test('keeps watched videos when off', () {
      final library = _FakeLibrary(history: history, hideWatchedInFeed: false);
      expect(LocalRecommendationService.filterWatched(feed, library), feed);
    });

    test('removes watched videos when on, across URL variants', () {
      final library = _FakeLibrary(history: history, hideWatchedInFeed: true);
      expect(
        LocalRecommendationService.filterWatched(feed, library),
        [feed.last],
      );
    });

    test('a watched Twitch live stream never hides its channel', () {
      final channel = _video(
        'https://www.twitch.tv/somechannel',
        source: VideoPlatform.twitch,
      );
      final library =
          _FakeLibrary(history: [channel], hideWatchedInFeed: true);
      expect(
        LocalRecommendationService.filterWatched([channel], library),
        [channel],
      );
    });
  });
}
