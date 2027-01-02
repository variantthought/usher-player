import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_engine.dart';
import 'package:usher_player/core/services/feed_reason.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';

import 'support/fake_web.dart';

/// In-memory library, so these tests never touch the saved file.
class _FakeLibrary extends LocalLibrary {
  @override
  List<VideoItem> history = [];
  @override
  List<VideoItem> bookmarks = [];
  @override
  List<String> boostedTopics = ['deep astronomy', 'fine woodworking'];
  @override
  List<FavoriteChannel> favoriteChannels = [];
  @override
  bool includeShorts = true;
  Set<String> disabled = {'twitch'};
  @override
  bool isProviderEnabled(String providerKey) => !disabled.contains(providerKey);
  @override
  Map<String, bool> get enabledProviders =>
      {for (final s in FeedEngine.sites) s: isProviderEnabled(s)};
}

const _four = ['youtube', 'peertube', 'odysee', 'archive'];

Future<Map<String, List<VideoItem>>> _favorites(
  LocalRecommendationService service,
) async {
  final found = <String, List<VideoItem>>{};
  await service.favorites('youtube', (c, uploads) => found[c.id] = uploads);
  return found;
}

/// The whole Feed on the fake sites, until everything has answered.
Future<FeedRun> _feed(_FakeLibrary library, {String? tab}) async {
  final engine = FeedEngine(
    library: library,
    source: LocalRecommendationService(library: library),
    random: Random(7),
  );
  final run = engine.open(tab);
  await run.renew(keep: () => 0, onChange: () {});
  while (run.isWorking) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return run;
}

Future<void> _on(FakeWeb web, Future<void> Function() body) =>
    http.runWithClient(body, () => MockClient(web.handle));

void main() {

  group('The Feed on the real requests', () {
    for (final tab in <String?>[null, ..._four]) {
      test('${tab ?? 'All'}: 24 cards, 2 and 1 random of each site', () async {
        final library = _FakeLibrary()..favoriteChannels = youTubeChannels(3);
        await _on(FakeWeb(), () async {
          final run = await _feed(library, tab: tab);
          final sites = tab == null ? _four : [tab];
          final block = [
            for (final s in sites) ...[s, s],
            ...sites,
          ];
          expect(
            [for (final c in run.cards) FeedEngine.siteOf(c.video)],
            [for (var i = 0; i < 24; i++) block[i % block.length]],
          );
          if (tab == null || tab == 'youtube') {
            expect(run.cards.first.reason.kind, FeedReasonKind.favorite);
          }
        });
      });
    }

    test('Twitch on: 30 cards', () async {
      final library = _FakeLibrary()..disabled = {};
      await _on(FakeWeb(), () async {
        expect((await _feed(library)).cards, hasLength(30));
      });
    });

    test('a new user has the starter subjects, in every site', () async {
      final library = _FakeLibrary()..boostedTopics = [];
      await _on(FakeWeb(), () async {
        final run = await _feed(library);
        expect(run.cards, hasLength(24));
        for (final (i, c) in run.cards.indexed) {
          if (i % 12 < 8) expect(c.reason.kind, FeedReasonKind.starter);
        }
        expect(run.cards.first.reason.detail, 'News');
      });
    });

    test('YouTube repeats a page: another helper site is asked', () async {
      final web = FakeWeb()
        ..youTubeIgnoresPage = true
        ..hasBackupMirror = true;
      await _on(web, () async {
        final service = LocalRecommendationService(library: _FakeLibrary());
        final first = await service.search('youtube', 'fine art', 1);
        final second = await service.search('youtube', 'fine art', 2);
        final known = first.map((v) => v.originalUrl).toSet();
        expect(second.any((v) => !known.contains(v.originalUrl)), isTrue);
      });
    });
  });

  group('YouTube favorites on the web', () {
    setUp(() => LocalRecommendationService.needsHelperForYouTubeChannels = true);
    tearDown(
      () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
    );

    test('15 new Shorts do not hide the normal videos', () async {
      final library = _FakeLibrary()
        ..includeShorts = false
        ..favoriteChannels = youTubeChannels(1);
      await _on(
          FakeWeb()
            ..newestShorts = 15
            ..helpersDown = true, () async {
        final run = await _feed(library, tab: 'youtube');
        expect(run.cards.first.video.title, 'favorite clip 0');
        expect(run.cards.any((c) => c.video.title.startsWith('short')), isFalse);
      });
    });

    test('one channel that fails leaves the others alone', () async {
      final channels = youTubeChannels(3);
      final library = _FakeLibrary()..favoriteChannels = channels;
      await _on(
          FakeWeb()
            ..apiChannelFail = {channels.last.channelId}
            ..helpersDown = true, () async {
        final found =
            await _favorites(LocalRecommendationService(library: library));
        expect(found.keys, hasLength(3), reason: 'also the one that failed');
        expect(found['fav0'], isNotEmpty);
        expect(found['fav1'], isNotEmpty);
      });
    });

    test('YouTube down: the helper sites answer', () async {
      final library = _FakeLibrary()..favoriteChannels = youTubeChannels(2);
      await _on(FakeWeb()..apiDown = true, () async {
        final found =
            await _favorites(LocalRecommendationService(library: library));
        expect(found.values.every((v) => v.isNotEmpty), isTrue);
      });
    });

    test('slow helper sites hold YouTube 2 seconds at most', () async {
      final library = _FakeLibrary()..favoriteChannels = youTubeChannels(1);
      final watch = Stopwatch()..start();
      await _on(FakeWeb()..helpersSlowMs = 6000, () async {
        final found =
            await _favorites(LocalRecommendationService(library: library));
        expect(found['fav0'], isNotEmpty);
        expect(watch.elapsedMilliseconds, lessThan(4000));
      });
    });

    test('25 favorites are asked for at the same time', () async {
      final library = _FakeLibrary()..favoriteChannels = youTubeChannels(25);
      final web = FakeWeb()
        ..apiDelayMs = 300
        ..helpersDown = true;
      await _on(web, () async {
        await _favorites(LocalRecommendationService(library: library));
        expect(web.apiCalls, 3);
        expect(web.apiMostAtOnce, 3);
      });
    });
  });

  test('phone: new Shorts do not hide the normal videos', () async {
    final library = _FakeLibrary()
      ..includeShorts = false
      ..favoriteChannels = youTubeChannels(1);
    await _on(FakeWeb()..newestShorts = 6, () async {
      final run = await _feed(library, tab: 'youtube');
      expect(run.cards.first.video.title, 'favorite clip 0');
    });
  });
}
