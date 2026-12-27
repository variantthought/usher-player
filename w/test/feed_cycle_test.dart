import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_balance.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';

/// In-memory library, so these tests never touch the saved file.
class _FakeLibrary extends LocalLibrary {
  @override
  List<VideoItem> history = [];
  @override
  List<VideoItem> bookmarks = [];
  @override
  List<String> boostedTopics = ['astronomy', 'woodworking', 'jazz'];
  @override
  List<String> dislikedTopics = [];
  @override
  List<FavoriteChannel> favoriteChannels = [];
  @override
  bool hideWatchedInFeed = false;
  @override
  bool includeShorts = true;
  Set<String> disabled = {'twitch'};

  @override
  bool isProviderEnabled(String providerKey) => !disabled.contains(providerKey);
}

/// A mirror from the service's second group, tried after `yewtu.be`.
const _backupMirror = 'inv.perditum.com';

/// Fake providers. Titles carry the search text and page, so tests can see
/// which block and cursor a card came from.
class _FakeWeb {
  final Set<String> dry;
  final int videosPerPage;
  final List<String> calls = [];

  /// When set, YouTube search returns page 1 for every page.
  bool youTubeIgnoresPage = false;

  /// When true, a backup YouTube mirror serves real later pages.
  bool hasBackupMirror = false;

  /// Providers whose topic searches find nothing.
  Set<String> noTopics = {};

  /// When true, YouTube's channel lists cannot be read, as in a web page.
  bool blocksChannelLists = false;

  /// Channels the helper sites do not follow yet.
  Set<String> unknownChannels = {};
  int channelFeedCalls = 0;

  _FakeWeb({this.dry = const {}, this.videosPerPage = 30});

  Future<http.Response> handle(http.Request r) async {
    final host = r.url.host;
    final q = r.url.queryParameters;
    if (host == 'yewtu.be' || (hasBackupMirror && host == _backupMirror)) {
      if (dry.contains('youtube')) return http.Response('[]', 200);
      if (r.url.path.endsWith('/trending')) return http.Response('[]', 200);
      final page = youTubeIgnoresPage && host == 'yewtu.be' ? 1 : int.parse(q['page']!);
      final kind = q['sort_by'] == 'upload_date' ? 'browse' : 'topic';
      calls.add('youtube|$kind|${q['q']}|${q['page']}');
      return _json([
        for (var i = 0; i < videosPerPage; i++)
          {
            'type': 'video',
            'videoId': _youTubeId('$kind-${q['q']}-$page-$i'),
            'title': '$kind clip $page $i',
            'author': 'YT $kind ${q['q']} $page $i',
            'authorId': 'UC$kind${q['q']}$page$i',
            'lengthSeconds': 600,
          },
      ]);
    }
    if (host == 'sepiasearch.org') {
      if (dry.contains('peertube')) return _json({'data': []});
      final query = q['search'] ?? '';
      final kind = query.isEmpty ? 'browse' : 'topic';
      calls.add('peertube|$kind|$query|${q['start']}');
      return _json({
        'data': [
          for (var i = 0; i < videosPerPage; i++)
            {
              'uuid': 'u-$query-${q['start']}-$i',
              'name': '$kind clip',
              'url': 'https://pt.example/w/u-$query-${q['start']}-$i',
              'channel': {
                'name': 'pt $query ${q['start']} $i',
                'displayName': 'PT $query ${q['start']} $i',
              },
              'duration': 600,
            },
        ],
      });
    }
    if (host == 'api.na-backend.odysee.com') {
      if (dry.contains('odysee')) {
        return _json({
          'result': {'items': []},
        });
      }
      final p = jsonDecode(r.body)['params'] as Map<String, dynamic>;
      final query = p['text'] ?? '';
      final kind = query == '' ? 'browse' : 'topic';
      calls.add('odysee|$kind|$query|${p['page']}');
      return _json({
        'result': {
          'items': [
            for (var i = 0; i < videosPerPage; i++)
              {
                'name': 'v$query${p['page']}x$i',
                'claim_id': 'c$query${p['page']}x$i',
                'value': {'title': '$kind clip'},
                // No channel: anonymous uploads are not one channel either.
              },
          ],
        },
      });
    }
    if (host == 'archive.org') {
      if (dry.contains('archive')) {
        return _json({
          'response': {'docs': []},
        });
      }
      final query = q['q']!;
      final kind = query == 'mediatype:(movies)' ? 'browse' : 'topic';
      calls.add('archive|$kind|$query|${q['page']}');
      if (kind == 'topic' && noTopics.contains('archive')) {
        return _json({
          'response': {'docs': []},
        });
      }
      return _json({
        'response': {
          'docs': [
            // No creator: these must not be capped as one channel.
            for (var i = 0; i < videosPerPage; i++)
              {
                'identifier': 'ia${query.hashCode}-${q['page']}-$i',
                'title': '$kind clip',
              },
          ],
        },
      });
    }
    if (r.url.path == '/feed/unauthenticated') {
      channelFeedCalls++;
      return _json([
        for (final id in q['channels']!.split(','))
          if (!unknownChannels.contains(id))
            for (var i = 0; i < 6; i++)
              {
                'url': '/watch?v=${_youTubeId('helper-$id-$i')}',
                'title': i == 0 ? 'short clip' : 'favorite clip $id $i',
                'uploaderName': 'Fav $id',
                'uploaderUrl': '/channel/$id',
                'duration': 600,
                'isShort': i == 0,
                'uploaded': DateTime.now()
                    .subtract(Duration(hours: i + 1))
                    .millisecondsSinceEpoch,
              },
      ]);
    }
    if (host == 'api.piped.private.coffee' && r.url.path == '/search') {
      if (!q['q']!.startsWith('Fav ')) return http.Response('', 404);
      final id = q['q']!.substring(4);
      return _json({
        'items': [
          for (final owner in [id, 'UCzzzzzzzzzzzzzzzzzzzzzz'])
            {
              'url': '/watch?v=${_youTubeId('named-$owner')}',
              'title': owner == id ? 'favorite clip by name' : 'stranger clip',
              'uploaderName': 'Fav $id',
              'uploaderUrl': '/channel/$owner',
              'duration': 600,
            },
        ],
      });
    }
    if (host == 'www.youtube.com' && r.url.path.contains('feeds')) {
      if (blocksChannelLists) throw http.ClientException('blocked');
      final id = q['channel_id'];
      final now = DateTime.now().toUtc();
      return http.Response(
        '<feed>${[
          for (var i = 0; i < 4; i++)
            '<entry><yt:videoId>${_youTubeId('fav-$id-$i')}</yt:videoId>'
                '<title>favorite clip $i</title>'
                '<author><name>Fav $id</name></author>'
                '<published>${now.subtract(Duration(hours: i + 1)).toIso8601String()}</published>'
                '</entry>',
        ].join()}</feed>',
        200,
      );
    }
    return http.Response('', 404);
  }

  http.Response _json(Object body) => http.Response(jsonEncode(body), 200);

  static final Map<String, String> _ids = {};
  static String _youTubeId(String key) => _ids.putIfAbsent(
        key,
        () => 'v${_ids.length.toString().padLeft(10, '0')}',
      );
}

String _provider(VideoItem v) =>
    v.instanceHost == 'archive.org' ? 'archive' : v.source.name;

String _kind(VideoItem v) => v.title.split(' ').first;

const _fullCycle = [
  'youtube', 'youtube', 'peertube', 'peertube', //
  'odysee', 'odysee', 'archive', 'archive',
  'youtube', 'peertube', 'odysee', 'archive',
];

Future<void> _withSession(
  _FakeLibrary library,
  _FakeWeb web,
  Future<void> Function(FeedCycleSession session, Set<String> seen) body,
) {
  return http.runWithClient(
    () async {
      final seen = <String>{};
      final session = LocalRecommendationService(library: library)
          .startFeedCycle(seenVideoIds: seen, random: Random(7));
      await body(session, seen);
    },
    () => MockClient(web.handle),
  );
}

void _expectNoRepeats(List<VideoItem> feed) {
  expect(feed.map((v) => v.originalUrl).toSet().length, feed.length);
}

void main() {
  group('12-card Feed cycle', () {
    test('repeats 2x2 + 4 random interest within and across pages', () async {
      await _withSession(_FakeLibrary(), _FakeWeb(), (session, _) async {
        final feed = <VideoItem>[];
        for (var page = 0; page < 6; page++) {
          final cards = await session.nextPage();
          expect(
            cards.map(_provider).toList(),
            [..._fullCycle, ..._fullCycle],
            reason: 'page $page',
          );
          feed.addAll(cards);
        }
        // Three subjects of 2 cards each; new things take the other places.
        for (var i = 0; i < feed.length; i += 12) {
          final topics = feed.skip(i).take(12).where((v) => _kind(v) == 'topic');
          expect(topics.length, inInclusiveRange(3, 6), reason: 'round $i');
        }
        _expectNoRepeats(feed);
        expect(session.hasMore, isTrue);
      });
    });

    test('puts at most 2 latest uploads per favorite first', () async {
      final library = _FakeLibrary()
        ..favoriteChannels = [
          const FavoriteChannel(
            id: 'fav',
            name: 'Fav UCaaaaaaaaaaaaaaaaaaaaaa',
            channelId: 'UCaaaaaaaaaaaaaaaaaaaaaa',
            platform: VideoPlatform.youtube,
          ),
        ];
      await _withSession(library, _FakeWeb(), (session, _) async {
        final feed = [
          ...await session.nextPage(),
          ...await session.nextPage(),
        ];
        expect(
          feed.take(2).map((v) => v.title),
          ['favorite clip 0', 'favorite clip 1'],
        );
        expect(feed.where((v) => _kind(v) == 'favorite').length, 2);
      });
    });

    test('the web player gets YouTube favorites from the helper sites',
        () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      final ids = [for (final c in ['a', 'b', 'c']) 'UC${c * 22}'];
      final library = _FakeLibrary()
        ..includeShorts = false
        ..favoriteChannels = [
          for (final id in ids)
            FavoriteChannel(
              id: id,
              name: 'Fav $id',
              channelId: id,
              platform: VideoPlatform.youtube,
            ),
        ];
      final web = _FakeWeb()
        ..blocksChannelLists = true
        ..unknownChannels = {ids.last};
      await _withSession(library, web, (session, _) async {
        final feed = [
          ...await session.nextPage(),
          ...await session.nextPage(),
        ];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').map((v) => v.title);
        expect(favorites.toSet(), {
          for (final id in ids.take(2))
            for (final i in [1, 2]) 'favorite clip $id $i',
          'favorite clip by name',
        });
        expect(feed.take(2).map(_kind), everyElement('favorite'));
        expect(feed.map(_kind), isNot(contains('stranger')));
        expect(feed.map(_kind), isNot(contains('short')));
        // One request per helper site, not one per channel.
        expect(web.channelFeedCalls, lessThanOrEqualTo(5));
      });
    });

    test('skips dry providers without filling their place', () async {
      final web = _FakeWeb(dry: {'odysee'});
      await _withSession(_FakeLibrary(), web, (session, _) async {
        final cycle = _fullCycle.where((p) => p != 'odysee').toList();
        for (var page = 0; page < 3; page++) {
          final cards = await session.nextPage();
          expect(cards.map(_provider).toList(), [...cycle, ...cycle]);
        }
      });
    });

    test('advances real page cursors without skipping a page', () async {
      final web = _FakeWeb(videosPerPage: 5);
      await _withSession(_FakeLibrary(), web, (session, _) async {
        for (var page = 0; page < 5; page++) {
          await session.nextPage();
        }
      });
      final cursors = <String, List<int>>{};
      for (final call in web.calls) {
        final split = call.lastIndexOf('|');
        cursors
            .putIfAbsent(call.substring(0, split), () => [])
            .add(int.parse(call.substring(split + 1)));
      }
      for (final provider in ['archive', 'peertube']) {
        final searches =
            cursors.entries.where((e) => e.key.startsWith('$provider|'));
        expect(searches.any((e) => e.value.length > 1), isTrue);
        for (final search in searches) {
          expect(
            search.value,
            [
              for (var i = 0; i < search.value.length; i++)
                provider == 'archive' ? i + 1 : i * 30,
            ],
            reason: search.key,
          );
        }
      }
      expect(web.calls.toSet().length, web.calls.length);
    });

    test('never re-appends videos when YouTube repeats its first page',
        () async {
      final web = _FakeWeb(videosPerPage: 6)..youTubeIgnoresPage = true;
      await _withSession(_FakeLibrary(), web, (session, _) async {
        final feed = <VideoItem>[];
        for (var page = 0; page < 14; page++) {
          feed.addAll(await session.nextPage());
        }
        _expectNoRepeats(feed);
        // YouTube has run out; the last page carries on without it.
        expect(feed.skip(feed.length - 9).map(_provider),
            isNot(contains('youtube')));
      });
    });

    test('tries another YouTube mirror when a later page only repeats',
        () async {
      final web = _FakeWeb(videosPerPage: 6)
        ..youTubeIgnoresPage = true
        ..hasBackupMirror = true;
      await _withSession(_FakeLibrary(), web, (session, _) async {
        final feed = <VideoItem>[];
        for (var page = 0; page < 14; page++) {
          feed.addAll(await session.nextPage());
        }
        _expectNoRepeats(feed);
        expect(feed.skip(feed.length - 9).map(_provider), contains('youtube'));
      });
    });

    test('Block B uses discovery when a provider finds no topics', () async {
      final web = _FakeWeb()..noTopics = {'archive'};
      await _withSession(_FakeLibrary(), web, (session, _) async {
        final cards = await session.nextPage();
        expect(cards.map(_provider).toList(), [..._fullCycle, ..._fullCycle]);
        expect(
          cards.where((v) => _provider(v) == 'archive').map(_kind).toSet(),
          {'browse'},
        );
      });
    });

    test('Block A empties each source before using the next one', () {
      Map<String, List<VideoItem>> source(String name, int count) => {
            'youtube': [
              for (var i = 0; i < count; i++)
                VideoItem(
                  id: '$name$i',
                  title: name,
                  channelName: '$name channel $i',
                  source: VideoPlatform.youtube,
                  originalUrl: 'https://videos.example/$name$i',
                ),
            ],
          };
      final cards = LocalRecommendationService.composeFeedCycles(
        blockA: [
          source('favorite', 1),
          source('like', 2),
          source('bookmark', 1),
          source('habit', 1),
          source('discovery', 3),
        ],
        interest: [source('random', 3)],
        seenVideoIds: {},
        channelCounts: {},
        cycles: 3,
      );
      expect(cards.map((v) => v.title), [
        'favorite', 'like', 'random', //
        'like', 'bookmark', 'random',
        'habit', 'discovery', 'random',
      ]);
    });

    test('ranks boosted topics ahead of watched videos', () {
      final library = _FakeLibrary()
        ..boostedTopics = ['astronomy']
        ..history = [
          VideoItem(
            id: 'h',
            title: 'Dovetail joinery woodworking',
            channelName: 'Someone',
            source: VideoPlatform.youtube,
            originalUrl: 'https://youtu.be/aaaaaaaaaaa',
          ),
        ];
      final tiers =
          LocalRecommendationService(library: library).deriveInterestTiers();
      expect(tiers['astronomy'], 1);
      expect(tiers.values, contains(2));
    });

    VideoItem video(String title, {List<String> tags = const []}) => VideoItem(
          id: title,
          title: title,
          channelName: 'Someone',
          source: VideoPlatform.youtube,
          originalUrl: 'https://videos.example/${title.hashCode}',
          tags: tags,
        );

    test('serves bookmarks, then More My Kind, then watched videos', () {
      final library = _FakeLibrary()
        ..bookmarks = [video('Baroque violin masterclass')]
        ..boostedTopics = ['astronomy']
        ..history = [
          video('Dovetail joinery basics'),
          video('Dovetail joinery advanced'),
        ];
      final interests =
          LocalRecommendationService(library: library).deriveInterests();
      expect(
        interests.subjects.map((s) => s.tier).toSet().toList(),
        InterestTier.values,
      );
      expect(interests.subjects.any((s) => s.isHint), isFalse);
    });

    test('one watched video gives one card a round, and only in the + 4',
        () async {
      final library = _FakeLibrary()
        ..boostedTopics = []
        ..history = [
          video('Iran war explained', tags: ['iran', 'war', 'tehran']),
        ];
      await _withSession(library, _FakeWeb(), (session, _) async {
        for (var page = 0; page < 3; page++) {
          final cards = await session.nextPage();
          expect(
            cards.map(_provider).toList(),
            [..._fullCycle, ..._fullCycle],
          );
          for (final round in [cards.take(12), cards.skip(12)]) {
            expect(round.take(8).map(_kind), everyElement('browse'));
            expect(round.skip(8).where((v) => _kind(v) == 'topic').length, 1);
          }
        }
      });
    });

    test('one subject never takes more than 2 cards a round', () async {
      for (final library in [
        _FakeLibrary()..boostedTopics = ['astronomy'],
        _FakeLibrary()
          ..boostedTopics = []
          ..history = [
            for (var i = 0; i < 6; i++) video('Iran war part$i'),
          ],
      ]) {
        await _withSession(library, _FakeWeb(), (session, _) async {
          final cards = await session.nextPage();
          for (final round in [cards.take(12), cards.skip(12)]) {
            expect(
              round.where((v) => _kind(v) == 'topic').length,
              inInclusiveRange(1, 2),
            );
          }
        });
      }
    });

    test('a general video on the same subject counts for the limit', () {
      final iran = FeedSubject({'iran', 'war'}, InterestTier.history);
      final balance = FeedBalance(subjects: [iran], foundWith: {})
        ..startRound();
      for (final title in ['Iran today', 'War news']) {
        expect(balance.hasRoomFor(video(title), isInterest: false), isTrue);
        balance.count(video(title), isInterest: false);
      }
      expect(balance.hasRoomFor(video('In Iran'), isInterest: false), isFalse);
      expect(balance.hasRoomFor(video('Jazz'), isInterest: false), isTrue);
      balance.startRound();
      expect(balance.hasRoomFor(video('In Iran'), isInterest: false), isTrue);
    });

    test('ends when every provider is out of videos', () async {
      final web = _FakeWeb(dry: {'youtube', 'peertube', 'odysee', 'archive'});
      await _withSession(_FakeLibrary(), web, (session, _) async {
        var pages = 0;
        while (session.hasMore && pages < 20) {
          expect(await session.nextPage(), isEmpty);
          pages++;
        }
        expect(session.hasMore, isFalse);
      });
    });

    test('applies filters changed after the first page to both blocks',
        () async {
      final library = _FakeLibrary();
      await _withSession(library, _FakeWeb(), (session, _) async {
        await session.nextPage();
        library.disabled = {'twitch', 'archive'};
        final cards = await session.nextPage();
        expect(cards, isNotEmpty);
        expect(cards.map(_provider), isNot(contains('archive')));
      });
    });

    test('hides watched videos in both blocks only when asked', () async {
      final watched = <VideoItem>[];
      await _withSession(_FakeLibrary(), _FakeWeb(), (session, _) async {
        watched.addAll(await session.nextPage());
      });
      final library = _FakeLibrary()
        ..history = watched
        ..hideWatchedInFeed = true;
      await _withSession(library, _FakeWeb(), (session, _) async {
        final urls = (await session.nextPage()).map((v) => v.originalUrl);
        expect(urls, isNotEmpty);
        expect(
          urls.toSet().intersection(watched.map((v) => v.originalUrl).toSet()),
          isEmpty,
        );
      });
    });

    test('keeps the pattern when there are favorites but no topics yet',
        () async {
      final library = _FakeLibrary()..boostedTopics = [];
      await _withSession(library, _FakeWeb(), (session, _) async {
        final cards = await session.nextPage();
        expect(
          cards.map(_provider).toList(),
          [..._fullCycle, ..._fullCycle],
        );
      });
    });
  });

  group('Feed memory', () {
    test('a new Feed leaves out videos shown in an earlier one', () async {
      final library = _FakeLibrary();
      int? lastShownAt(VideoItem v) => library
          .lastShownInFeed(LocalRecommendationService.videoIdentityKeys(v));

      Future<List<VideoItem>> newFeed() => http.runWithClient(
            () => LocalRecommendationService(library: library)
                .startFeedCycle(
                  seenVideoIds: <String>{},
                  lastShownAt: lastShownAt,
                  random: Random(7),
                )
                .nextPage(),
            () => MockClient(_FakeWeb().handle),
          );

      final all = <VideoItem>[];
      for (var visit = 0; visit < 4; visit++) {
        final feed = await newFeed();
        expect(
          feed.map(_provider).toList(),
          [..._fullCycle, ..._fullCycle],
          reason: 'visit $visit',
        );
        for (final v in feed) {
          library.markShownInFeed(
            LocalRecommendationService.videoIdentityKeys(v),
          );
        }
        all.addAll(feed);
      }
      _expectNoRepeats(all);
    });

    const favorite = FavoriteChannel(
      id: 'fav',
      name: 'Fav UCaaaaaaaaaaaaaaaaaaaaaa',
      channelId: 'UCaaaaaaaaaaaaaaaaaaaaaa',
      platform: VideoPlatform.youtube,
    );

    Future<List<VideoItem>> openFeed(_FakeLibrary library) =>
        http.runWithClient(
          () => LocalRecommendationService(library: library)
              .startFeedCycle(
                seenVideoIds: <String>{},
                lastShownAt: (v) => library.lastShownInFeed(
                  LocalRecommendationService.videoIdentityKeys(v),
                ),
                random: Random(7),
              )
              .nextPage(),
          () => MockClient(_FakeWeb().handle),
        );

    test('favorites lead every new Feed until watched', () async {
      final library = _FakeLibrary()
        ..favoriteChannels = [favorite]
        ..hideWatchedInFeed = true;
      for (var visit = 0; visit < 4; visit++) {
        final feed = await openFeed(library);
        expect(
          feed.take(2).map((v) => v.title).toSet(),
          {'favorite clip 0', 'favorite clip 1'},
          reason: 'visit $visit',
        );
        for (final v in feed) {
          library.markShownInFeed(
            LocalRecommendationService.videoIdentityKeys(v),
          );
        }
      }
      // The channel's next videos take the place of the watched ones.
      library.history = (await openFeed(library)).take(2).toList();
      expect(
        (await openFeed(library)).take(2).map((v) => v.title).toSet(),
        {'favorite clip 2', 'favorite clip 3'},
      );
    });

    test('favorites not shown yet come first, then those shown longest ago',
        () async {
      final library = _FakeLibrary()
        ..favoriteChannels = [
          for (final c in ['a', 'b', 'c', 'd', 'e'])
            FavoriteChannel(
              id: c,
              name: 'Fav UC${c * 22}',
              channelId: 'UC${c * 22}',
              platform: VideoPlatform.youtube,
            ),
        ];
      final shown = <String>[];
      var time = DateTime.now().subtract(const Duration(hours: 1));
      for (var visit = 0; visit < 5; visit++) {
        final favorites =
            (await openFeed(library)).where((v) => _kind(v) == 'favorite');
        expect(favorites.length, 4, reason: 'visit $visit');
        for (final v in favorites) {
          shown.add(v.originalUrl);
          time = time.add(const Duration(seconds: 1));
          library.markShownInFeed(
            LocalRecommendationService.videoIdentityKeys(v),
            now: time,
            since: time,
          );
        }
      }
      // 5 channels with 2 videos each: all 10 have their turn, twice.
      expect(shown.take(10).toSet().length, 10);
      expect(shown.skip(10).toSet().length, 10);
    });

    test('videos shown before come back when there is nothing newer', () async {
      final library = _FakeLibrary()..boostedTopics = [];
      final web = _FakeWeb(videosPerPage: 3)..youTubeIgnoresPage = true;
      Future<List<VideoItem>> feed() => http.runWithClient(
            () => LocalRecommendationService(library: library)
                .startFeedCycle(
                  seenVideoIds: <String>{},
                  lastShownAt: (_) => 1,
                  random: Random(7),
                )
                .nextPage(),
            () => MockClient(web.handle),
          );
      expect((await feed()).map(_provider), contains('youtube'));
    });

    test('forgets a video after 30 days and matches URL variants', () {
      final library = LocalLibrary();
      final shownAt = DateTime(2026, 1, 1);
      const saved = {'url:https://youtu.be/dQw4w9WgXcQ', 'youtube:dQw4w9WgXcQ'};
      const variant = {'url:https://m.youtube.com/x', 'youtube:dQw4w9WgXcQ'};

      expect(library.markShownInFeed(saved, now: shownAt), isTrue);
      expect(library.markShownInFeed(variant, now: shownAt), isFalse);
      expect(
        library.wasShownInFeed(
          variant,
          now: shownAt.add(const Duration(days: 29)),
        ),
        isTrue,
      );
      expect(
        library.wasShownInFeed(
          variant,
          now: shownAt.add(const Duration(days: 31)),
        ),
        isFalse,
      );
    });

    test('stays out of the exported backup', () {
      final library = LocalLibrary()..markShownInFeed({'youtube:dQw4w9WgXcQ'});
      expect(library.exportToJsonString(), isNot(contains('dQw4w9WgXcQ')));
    });
  });

  test('videoIdentityKeys matches URL variants of one video', () {
    VideoItem video(String url) => VideoItem(
          id: url,
          title: 'Video',
          channelName: 'Channel',
          source: VideoPlatform.youtube,
          originalUrl: url,
        );
    final a = LocalRecommendationService.videoIdentityKeys(
      video('https://youtu.be/dQw4w9WgXcQ'),
    );
    final b = LocalRecommendationService.videoIdentityKeys(
      video('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
    );
    expect(a.intersection(b), isNotEmpty);
  });
}
