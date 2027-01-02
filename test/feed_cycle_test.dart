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

  /// Whether the videos in [history] were watched in the last 24 hours.
  bool watchedToday = true;

  @override
  bool wasWatchedToday(VideoItem item, {DateTime? now}) => watchedToday;
  @override
  bool includeShorts = true;
  Set<String> disabled = {'twitch'};

  @override
  bool isProviderEnabled(String providerKey) => !disabled.contains(providerKey);
}

/// A library whose [watchedKeys] return an explicit set, bypassing history
/// persistence so tests can mark videos as watched without disk I/O.
class _WatchedLibrary extends _FakeLibrary {
  final Set<String> extraWatched = {};
  @override
  Set<String> get watchedKeys => {...super.watchedKeys, ...extraWatched};
}

/// A library whose [notTodayKeys] return an explicit set, bypassing
/// persistence so tests can mark videos as Not Today without disk I/O.
class _NotTodayLibrary extends _FakeLibrary {
  final Set<String> extraNotToday = {};
  @override
  Set<String> notTodayKeys({DateTime? now}) => {
    ...super.notTodayKeys(now: now),
    ...extraNotToday,
  };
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

  /// Tags of the PeerTube videos found for a search.
  Map<String, List<String>> tagsFor = {};

  /// Odysee answers searches only after this time.
  Duration odyseeSearchDelay = Duration.zero;

  /// Channels whose list comes only after [slowTime].
  Set<String> slowChannels = {};

  /// `site|browse` or `site|topic` requests that come only after [slowTime].
  Set<String> slowSites = {};
  Duration slowTime = const Duration(seconds: 5);

  /// When true, YouTube's channel lists cannot be read, as in a web page.
  bool blocksChannelLists = false;

  /// Channels the helper sites do not follow yet.
  Set<String> unknownChannels = {};
  int channelFeedCalls = 0;

  /// YouTube channel-list API (usherplayer.com/api/youtube) is down.
  bool apiDown = false;

  /// Channel IDs the /api/youtube endpoint returns null lists for.
  Set<String> apiChannelFail = {};

  /// How many Shorts each channel posted after its normal videos.
  int newestShorts = 0;

  /// Requests to usherplayer.com, and the most that ran at the same time.
  int apiCalls = 0;
  int _apiRunning = 0;
  int apiMostAtOnce = 0;

  /// Helper sites (Piped channel feed) are down.
  bool helpersDown = false;

  /// Milliseconds to delay /api/youtube responses (tests timing).
  int apiDelayMs = 0;

  /// Milliseconds to delay helper /feed/unauthenticated responses.
  int helpersSlowMs = 0;

  /// Channels that stopped posting, with the days since their last post.
  Map<String, int> stoppedChannels = {};

  /// Per-channel first-hours offset for RSS published dates.
  Map<String, int> channelFirstHours = {};

  /// The `rows` parameters last requested from archive.org (test hook).
  final List<int> archiveRowsRequested = [];

  /// The `page_size` parameters last requested from api.na-backend.odysee.com (test hook).
  final List<int> odyseePageSizeRequested = [];

  _FakeWeb({this.dry = const {}, this.videosPerPage = 30});

  Future<http.Response> handle(http.Request r) async {
    final host = r.url.host;
    final q = r.url.queryParameters;
    if (host == 'yewtu.be' || (hasBackupMirror && host == _backupMirror)) {
      if (dry.contains('youtube')) return http.Response('[]', 200);
      if (!r.url.path.endsWith('/search')) return http.Response('[]', 200);
      final page = youTubeIgnoresPage && host == 'yewtu.be' ? 1 : int.parse(q['page']!);
      final kind = q['sort_by'] == 'upload_date' ? 'browse' : 'topic';
      calls.add('youtube|$kind|${q['q']}|${q['page']}');
      return _json([
        for (var i = 0; i < videosPerPage; i++)
          {
            'type': 'video',
            'videoId': _youTubeId('$kind-${q['q']}-$page-$i'),
            'title': '$kind ${q['q']} clip $page $i',
            'author': 'YT $kind ${q['q']} $page $i',
            'authorId': 'UC$kind${q['q']}$page$i',
            'lengthSeconds': 600,
          },
      ]);
    }
    if (host == 'sepiasearch.org') {
      if (dry.contains('peertube')) return _json({'data': []});
      final query = q['search'] ?? '';
      final slug = query.replaceAll(' ', '-');
      final kind = query.isEmpty ? 'browse' : 'topic';
      calls.add('peertube|$kind|$query|${q['start']}');
      return _json({
        'data': [
          for (var i = 0; i < videosPerPage; i++)
            {
              'uuid': 'u-$slug-${q['start']}-$i',
              'name': '$kind $query clip',
              'url': 'https://pt.example/w/u-$slug-${q['start']}-$i',
              'channel': {
                'name': 'pt $query ${q['start']} $i',
                'displayName': 'PT $query ${q['start']} $i',
              },
              'tags': tagsFor[query] ?? const <String>[],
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
      final isOdyseeFavorite =
          p.containsKey('channel') || p.containsKey('channel_ids');
      if (isOdyseeFavorite) {
        final ps = p['page_size'];
        odyseePageSizeRequested.add(
          ps is int ? ps : int.tryParse(ps?.toString() ?? '') ?? -1,
        );
      }
      final slug = '$query'.replaceAll(' ', '-');
      final kind = query == '' ? 'browse' : 'topic';
      calls.add('odysee|$kind|$query|${p['page']}');
      if (kind == 'topic' && odyseeSearchDelay > Duration.zero) {
        await Future<void>.delayed(odyseeSearchDelay);
      }
      return _json({
        'result': {
          'items': [
            for (var i = 0; i < videosPerPage; i++)
              {
                'name': 'v$slug${p['page']}x$i',
                'claim_id': 'c$slug${p['page']}x$i',
                'value': {'title': '$kind $query clip'},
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
      final isArchiveFavorite = query.startsWith('creator:');
      if (isArchiveFavorite) {
        archiveRowsRequested.add(
          int.tryParse(q['rows'] ?? '') ?? -1,
        );
      }
      final kind = query.startsWith('mediatype:') ? 'browse' : 'topic';
      calls.add('archive|$kind|$query|${q['page']}');
      if (slowSites.contains('archive|$kind')) {
        await Future<void>.delayed(slowTime);
      }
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
                'title': '$kind $query clip',
              },
          ],
        },
      });
    }
    if (host == 'gql.twitch.tv') {
      return _json({
        'data': {
          'streams': {
            'edges': [
              for (var i = 0; i < 30; i++)
                {
                  'node': {
                    'title': 'stream $i',
                    'viewersCount': 100 - i,
                    'broadcaster': {'login': 'tw$i', 'displayName': 'TW$i'},
                  },
                },
            ],
          },
        },
      });
    }
    if (r.url.path == '/feed/unauthenticated') {
      if (helpersDown) return _json([]);
      if (helpersSlowMs > 0) {
        await Future.delayed(Duration(milliseconds: helpersSlowMs));
      }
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
      final list = q['playlist_id'];
      if (list != null) {
        // YouTube's list of normal videos only.
        final id = 'UC${list.substring(4)}';
        return http.Response(
          newestShorts > 0 ? _rssXml(id) : '<feed></feed>',
          200,
        );
      }
      final id = q['channel_id'];
      if (slowChannels.contains(id)) await Future<void>.delayed(slowTime);
      if (newestShorts > 0) {
        return http.Response(_rssXml('$id', shorts: newestShorts), 200);
      }
      final now = DateTime.now().toUtc();
      return http.Response(
        '<feed>${[
          for (var i = 0; i < 4; i++)
            '<entry><yt:videoId>${_youTubeId('fav-$id-$i')}</yt:videoId>'
                '<title>favorite clip $i</title>'
                '<author><name>Fav $id</name></author>'
                '<published>${now.subtract(Duration(days: stoppedChannels[id] ?? 0, hours: i + 1)).toIso8601String()}</published>'
                '</entry>',
        ].join()}</feed>',
        200,
      );
    }
    if (host == 'usherplayer.com' && r.url.path == '/api/youtube') {
      apiCalls++;
      apiMostAtOnce = max(apiMostAtOnce, ++_apiRunning);
      await Future<void>.delayed(Duration(milliseconds: apiDelayMs));
      _apiRunning--;
      if (apiDown) throw http.ClientException('api down');
      final ids = (q['channels'] ?? '').split(',').where((e) => e.isNotEmpty);
      final channels = <String, dynamic>{};
      for (final id in ids) {
        final fail = apiChannelFail.contains(id);
        channels[id] = {
          'all': fail ? null
              : _rssXml(id, shorts: newestShorts,
                  firstHours: channelFirstHours[id] ?? 30),
          'videos': fail ? null
              : _rssXml(id, firstHours: channelFirstHours[id] ?? 30),
        };
      }
      return _json({'channels': channels});
    }
    return http.Response('', 404);
  }

  http.Response _json(Object body) => http.Response(jsonEncode(body), 200);

  /// One of YouTube's lists for [channelId]: [shorts] Shorts, the newest, then
  /// 4 normal videos. YouTube's list of normal videos has no Shorts.
  /// [firstHours] offsets the published hours of the newest normal video.
  String _rssXml(String channelId, {int shorts = 0, int firstHours = 30}) {
    final now = DateTime.now().toUtc();
    String entry(String title, String key, String path, int hours) {
      final id = _youTubeId(key);
      return '<entry><yt:videoId>$id</yt:videoId>'
          '<title>$title</title>'
          '<link rel="alternate" href="https://www.youtube.com/$path$id"/>'
          '<author><name>Fav $channelId</name></author>'
          '<published>${now.subtract(Duration(hours: hours)).toIso8601String()}</published>'
          '</entry>';
    }

    // YouTube gives 15 entries at most.
    final entries = [
      for (var i = 0; i < shorts; i++)
        entry('short clip $i', 'short-$channelId-$i', 'shorts/', i + 1),
      for (var i = 0; i < 4; i++)
        entry('favorite clip $i', 'fav-$channelId-$i', 'watch?v=', firstHours + i),
    ].take(15);
    return '<feed>${entries.join()}</feed>';
  }

  static final Map<String, String> _ids = {};
  static String _youTubeId(String key) => _ids.putIfAbsent(
        key,
        () => 'v${_ids.length.toString().padLeft(10, '0')}',
      );
}

String _provider(VideoItem v) =>
    v.instanceHost == 'archive.org' ? 'archive' : v.source.name;

String _kind(VideoItem v) => v.title.split(' ').first;

const _sites = ['youtube', 'peertube', 'odysee', 'archive'];

const _fullCycle = [
  'youtube', 'youtube', 'peertube', 'peertube', //
  'odysee', 'odysee', 'archive', 'archive',
  'youtube', 'peertube', 'odysee', 'archive',
];

/// [count] ★ Favorite YouTube channels.
List<FavoriteChannel> _channels(int count) => [
      for (var i = 0; i < count; i++)
        FavoriteChannel(
          id: 'fav$i',
          name: 'Fav UC${'$i'.padLeft(22, 'a')}',
          channelId: 'UC${'$i'.padLeft(22, 'a')}',
          platform: VideoPlatform.youtube,
        ),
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

/// Every block has the sites of [block], in that order. This is JP's rule.
void _expectBlocks(
  List<VideoItem> feed,
  List<String> block, {
  required int blocks,
}) {
  expect(feed.map(_provider).toList(), [
    for (var i = 0; i < blocks; i++) ...block,
  ]);
}

void _expectNoRepeats(List<VideoItem> feed) {
  expect(feed.map((v) => v.originalUrl).toSet().length, feed.length);
}

VideoItem video(String title, {List<String> tags = const []}) => VideoItem(
      id: title,
      title: title,
      channelName: 'Someone',
      source: VideoPlatform.youtube,
      originalUrl: 'https://videos.example/${title.hashCode}',
      tags: tags,
    );

/// Known to Usher, but with nothing left on his own subjects.
_FakeLibrary _withoutTopics() => _FakeLibrary()
  ..boostedTopics = []
  ..history = [video('Long ago')]
  ..watchedToday = false;

void main() {
  group('12-card Feed cycle', () {
    test('repeats 2x2 + 4 random interest within and across pages', () async {
      await _withSession(_FakeLibrary(), _FakeWeb(), (session, _) async {
        final feed = <VideoItem>[];
        for (var page = 0; page < 6; page++) {
          final cards = await session.nextPage();
          expect(cards.length, 24, reason: 'page $page');
          expect(
            cards.skip(8).take(4).map(_provider).toList(),
            _sites,
          );
          feed.addAll(cards);
        }
        for (var step = 0; step < feed.length; step += 12) {
          final cards = feed.sublist(step, step + 12);
          // 3 topics with 2 cards each; popular videos fill the rest.
          expect(cards.take(8).where((v) => _kind(v) == 'topic').length, 6);
          expect(cards.skip(8).map(_kind), everyElement('browse'));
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
        ..apiDown = true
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

    test('newest favorite post first', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const id = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final library = _FakeLibrary()
        ..favoriteChannels = [
          FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb();
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage()];
        expect(feed.take(2).map(_kind), everyElement('favorite'));
        expect(feed.first.title, 'favorite clip 0');
      });
    });

    test('shorts on and off', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const id = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final chan = FavoriteChannel(
        id: id,
        name: 'Fav $id',
        channelId: id,
        platform: VideoPlatform.youtube,
      );

      // Shorts on: the Short appears.
      await _withSession(
        _FakeLibrary()..favoriteChannels = [chan],
        _FakeWeb()..newestShorts = 1,
        (session, _) async {
          final feed = [...await session.nextPage()];
          expect(feed.where((v) => _kind(v) == 'short').isNotEmpty, isTrue);
        },
      );

      // Shorts off: the Short is hidden, normals still lead.
      await _withSession(
        _FakeLibrary()
          ..includeShorts = false
          ..favoriteChannels = [chan],
        _FakeWeb()..newestShorts = 1,
        (session, _) async {
          final feed = [...await session.nextPage()];
          expect(feed.where((v) => _kind(v) == 'short').isEmpty, isTrue);
          expect(feed.take(2).every((v) => _kind(v) == 'favorite'), isTrue);
          expect(feed.first.title, 'favorite clip 0');
        },
      );
    });

    test('youtube down uses helpers', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      final ids = [for (final c in ['a', 'b']) 'UC${c * 22}'];
      final library = _FakeLibrary()
        ..favoriteChannels = [
          for (final id in ids)
            FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb()..apiDown = true;
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage(), ...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').map((v) => v.title).toSet();
        expect(favorites, contains('favorite clip ${ids[0]} 1'));
        expect(favorites, contains('favorite clip ${ids[1]} 1'));
        expect(favorites, isNot(contains('stranger clip')));
      });
    });

    test('helpers down still gives youtube', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const id = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final library = _FakeLibrary()
        ..favoriteChannels = [
          FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb()..helpersDown = true;
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage()];
        expect(feed.take(2).map(_kind), everyElement('favorite'));
        expect(feed.first.title, 'favorite clip 0');
      });
    });

    group('YouTube favorites on the web', () {
      setUp(() {
        LocalRecommendationService.needsHelperForYouTubeChannels = true;
      });
      tearDown(() {
        LocalRecommendationService.needsHelperForYouTubeChannels = false;
      });

      test('15 new Shorts do not hide the normal videos', () async {
        for (final shortsOn in [true, false]) {
          final library = _FakeLibrary()
            ..includeShorts = shortsOn
            ..favoriteChannels = _channels(1);
          final web = _FakeWeb()
            ..newestShorts = 15
            ..helpersDown = true;
          await _withSession(library, web, (session, _) async {
            final cards = await session.nextPage();
            expect(
              cards.first.title,
              shortsOn ? 'short clip 0' : 'favorite clip 0',
            );
            if (!shortsOn) {
              expect(cards.map(_kind), isNot(contains('short')));
            }
          });
        }
      });

      test('one channel that fails leaves the others alone', () async {
        final channels = _channels(3);
        final library = _FakeLibrary()..favoriteChannels = channels;
        final web = _FakeWeb()
          ..apiChannelFail = {channels.last.channelId}
          ..helpersDown = true;
        await _withSession(library, web, (session, _) async {
          final cards = await session.nextPage();
          expect(
            cards.map((v) => v.channelId),
            containsAll([channels[0].channelId, channels[1].channelId]),
          );
        });
      });

      test('8 YouTube favorites never take the places of another site',
          () async {
        final library = _FakeLibrary()..favoriteChannels = _channels(8);
        await _withSession(library, _FakeWeb(), (session, _) async {
          final feed = [
            for (var page = 0; page < 5; page++) ...await session.nextPage(),
          ];
          _expectBlocks(feed, _fullCycle, blocks: 10);
          // 2 new posts of favorites in each block, until all 16 are shown.
          for (var step = 0; step < 8 * 12; step += 12) {
            expect(feed.skip(step).take(2).map(_kind),
                everyElement('favorite'));
          }
          _expectNoRepeats(feed);
        });
      });

      test('slow helper sites hold YouTube 2 seconds at most', () async {
        final library = _FakeLibrary()..favoriteChannels = _channels(1);
        final web = _FakeWeb()..helpersSlowMs = 6000;
        final watch = Stopwatch()..start();
        await _withSession(library, web, (session, _) async {
          final cards = await session.nextPage();
          expect(cards.first.title, 'favorite clip 0');
          expect(watch.elapsedMilliseconds, lessThan(4000));
        });
      });

      test('25 favorites are asked for at the same time', () async {
        final library = _FakeLibrary()..favoriteChannels = _channels(25);
        final web = _FakeWeb()
          ..apiDelayMs = 300
          ..helpersDown = true;
        await _withSession(library, web, (session, _) async {
          await session.nextPage();
          expect(web.apiCalls, 3);
          expect(web.apiMostAtOnce, 3);
        });
      });

    // --- v0.25: favorite's newest post stays first until watched ---

    test('shown favorite stays first ahead of never-shown older posts',
        () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const idA = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      const idB = 'UCbbbbbbbbbbbbbbbbbbbbbb';
      // Channel A: newest post 30h ago; Channel B: newest 31h ago (older).
      final web = _FakeWeb()..channelFirstHours = {idA: 30, idB: 31};
      final library = _FakeLibrary()
        ..favoriteChannels = [
          FavoriteChannel(
            id: idA, name: 'Fav A', channelId: idA,
            platform: VideoPlatform.youtube,
          ),
          FavoriteChannel(
            id: idB, name: 'Fav B', channelId: idB,
            platform: VideoPlatform.youtube,
          ),
        ];

      // First feed: both favorites appear; capture A's clip 0 identity keys.
      final shownKeys = <String>{};
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').toList();
        final aClip0 = favorites.firstWhere((v) => v.channelId == idA);
        shownKeys.addAll(LocalRecommendationService.videoIdentityKeys(aClip0));
      });

      // Second feed: A (30h, shown before) stays first ahead of B (31h,
      // never shown). v0.24 sorts by last-shown (B wins); v0.25 sorts by
      // publishedAt newest first (A wins).
      await http.runWithClient(
        () async {
          final seen = <String>{};
          final session = LocalRecommendationService(library: library)
              .startFeedCycle(
                seenVideoIds: seen,
                lastShownAt: (item) {
                  final keys = LocalRecommendationService.videoIdentityKeys(item);
                  return shownKeys.any(keys.contains)
                      ? DateTime.now().millisecondsSinceEpoch
                      : null;
                },
                random: Random(7),
              );
          final feed = [...await session.nextPage()];
          final favorites =
              feed.where((v) => _kind(v) == 'favorite').toList();
          // A's clip 0 (30h, shown before) must be the first favorite card,
          // ahead of B's clip 0 (31h, never shown).
          final aClip0 = favorites.firstWhere(
            (v) => LocalRecommendationService.videoIdentityKeys(v)
                .any(shownKeys.contains),
          );
          expect(favorites.indexOf(aClip0), 0);
        },
        () => MockClient(web.handle),
      );
    });

    test('shown favorite removed when watched with Hide Watched on',
        () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const idA = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final web = _FakeWeb();

      // First feed: capture A's clip 0 watch keys.
      final watchedKeys = <String>{};
      await _withSession(
        _FakeLibrary()
          ..favoriteChannels = [
            FavoriteChannel(
              id: idA, name: 'Fav A', channelId: idA,
              platform: VideoPlatform.youtube,
            ),
          ],
        web,
        (session, _) async {
          final feed = [...await session.nextPage()];
          final favorites =
              feed.where((v) => _kind(v) == 'favorite').toList();
          expect(favorites.isNotEmpty, isTrue);
          final aClip0 = favorites.firstWhere(
            (v) => v.channelId == idA && v.title == 'favorite clip 0',
          );
          watchedKeys.addAll(
            LocalRecommendationService.videoIdentityKeys(aClip0),
          );
        },
      );

      // New library with A's clip 0 in watchedKeys and Hide Watched on.
      final library2 = _WatchedLibrary()
        ..favoriteChannels = [
          FavoriteChannel(
            id: idA, name: 'Fav A', channelId: idA,
            platform: VideoPlatform.youtube,
          ),
        ]
        ..hideWatchedInFeed = true
        ..extraWatched.addAll(watchedKeys);

      // New feed: A's clip 0 is watched/Not Today; clip 1 and clip 2 take its place.
      await _withSession(library2, web, (session, _) async {
        final feed = [...await session.nextPage()];
        expect(
          feed
              .where((v) => _kind(v) == 'favorite')
              .map((v) => v.title)
              .toSet(),
          {'favorite clip 1', 'favorite clip 2'},
        );
      });
    });

    test('shown favorite removed when marked Not Today', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const idA = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final web = _FakeWeb();

      // First feed: capture A's clip 0 video identity keys.
      final notTodayKeys = <String>{};
      await _withSession(
        _FakeLibrary()
          ..favoriteChannels = [
            FavoriteChannel(
              id: idA, name: 'Fav A', channelId: idA,
              platform: VideoPlatform.youtube,
            ),
          ],
        web,
        (session, _) async {
          final feed = [...await session.nextPage()];
          final favorites =
              feed.where((v) => _kind(v) == 'favorite').toList();
          expect(favorites.isNotEmpty, isTrue);
          final aClip0 = favorites.firstWhere(
            (v) => v.channelId == idA && v.title == 'favorite clip 0',
          );
          notTodayKeys.addAll(
            LocalRecommendationService.videoIdentityKeys(aClip0),
          );
        },
      );

      // New library with A's clip 0 in notTodayKeys.
      final library2 = _NotTodayLibrary()
        ..favoriteChannels = [
          FavoriteChannel(
            id: idA, name: 'Fav A', channelId: idA,
            platform: VideoPlatform.youtube,
          ),
        ]
        ..extraNotToday.addAll(notTodayKeys);

      // New feed: A's clip 0 is watched/Not Today; clip 1 and clip 2 take its place.
      await _withSession(library2, web, (session, _) async {
        final feed = [...await session.nextPage()];
        expect(
          feed
              .where((v) => _kind(v) == 'favorite')
              .map((v) => v.title)
              .toSet(),
          {'favorite clip 1', 'favorite clip 2'},
        );
      });
    });

    test('two quiet favorites: not shown yet comes before shown even if older',
        () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const idA = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      const idB = 'UCbbbbbbbbbbbbbbbbbbbbbb';
      // Both channels are quiet: all uploads older than 14 days (336h).
      // A: 400h ago (shown before); B: 401h ago (older, never shown).
      final web = _FakeWeb()..channelFirstHours = {idA: 400, idB: 401};
      final library = _FakeLibrary()
        ..favoriteChannels = [
          FavoriteChannel(
            id: idA, name: 'Fav A', channelId: idA,
            platform: VideoPlatform.youtube,
          ),
          FavoriteChannel(
            id: idB, name: 'Fav B', channelId: idB,
            platform: VideoPlatform.youtube,
          ),
        ];

      // First feed: both appear; capture A's clip 0 identity keys.
      final shownKeys = <String>{};
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').toList();
        final aClip0 = favorites.firstWhere((v) => v.channelId == idA);
        shownKeys.addAll(LocalRecommendationService.videoIdentityKeys(aClip0));
      });

      // Second feed: both quiet. B (401h, never shown) comes before A (400h,
      // shown before) even though B's post is older.
      await http.runWithClient(
        () async {
          final seen = <String>{};
          final session = LocalRecommendationService(library: library)
              .startFeedCycle(
                seenVideoIds: seen,
                lastShownAt: (item) {
                  final keys = LocalRecommendationService.videoIdentityKeys(item);
                  return shownKeys.any(keys.contains)
                      ? DateTime.now().millisecondsSinceEpoch
                      : null;
                },
                random: Random(7),
              );
          final feed = [...await session.nextPage()];
          final favorites =
              feed.where((v) => _kind(v) == 'favorite').toList();
          expect(favorites.length, 2);
          final bClip0 = favorites.firstWhere((v) => v.channelId == idB);
          final aClip0 = favorites.firstWhere((v) => v.channelId == idA);
          expect(favorites.indexOf(bClip0), 0);
          expect(favorites.indexOf(aClip0), 1);
        },
        () => MockClient(web.handle),
      );
    });
  });

    test('phone: 15 new Shorts do not hide the normal videos', () async {
      for (final shortsOn in [true, false]) {
        final library = _FakeLibrary()
          ..includeShorts = shortsOn
          ..favoriteChannels = _channels(1);
        final web = _FakeWeb()..newestShorts = 15;
        await _withSession(library, web, (session, _) async {
          final cards = await session.nextPage();
          expect(
            cards.first.title,
            shortsOn ? 'short clip 0' : 'favorite clip 0',
          );
          if (!shortsOn) {
            expect(cards.map(_kind), isNot(contains('short')));
          }
        });
      }
    });

    test('phone: 6 new Shorts do not hide the normal videos', () async {
      final library = _FakeLibrary()
        ..includeShorts = false
        ..favoriteChannels = _channels(1);
      final web = _FakeWeb()..newestShorts = 6;
      await _withSession(library, web, (session, _) async {
        final cards = await session.nextPage();
        expect(cards.first.title, 'favorite clip 0');
        expect(cards.map(_kind), isNot(contains('short')));
      });
    });

    test('a site with nothing never gives its places to another', () async {
      final web = _FakeWeb(dry: {'odysee'});
      await _withSession(_FakeLibrary(), web, (session, _) async {
        final feed = [
          for (var page = 0; page < 3; page++) ...await session.nextPage(),
        ];
        _expectBlocks(
          feed,
          _fullCycle.where((s) => s != 'odysee').toList(),
          blocks: 6,
        );
      });
    });

    test('Twitch on: 2 of each site, Twitch too, then 5 random', () async {
      final library = _FakeLibrary()
        ..disabled = {}
        ..favoriteChannels = _channels(3);
      await _withSession(library, _FakeWeb(), (session, _) async {
        final feed = [
          for (var page = 0; page < 3; page++) ...await session.nextPage(),
        ];
        _expectBlocks(
          feed,
          [
            for (final site in [..._sites, 'twitch']) ...[site, site],
            ..._sites,
            'twitch',
          ],
          blocks: 6,
        );
        _expectNoRepeats(feed);
      });
    });

    test('each site goes through all its options at its own pace', () async {
      final library = _FakeLibrary()
        ..favoriteChannels = _channels(4)
        ..bookmarks = [
          for (final t in ['Baroque violin', 'Slow bread', 'Alpine hiking',
              'Copper kettles'])
            video(t),
        ]
        ..boostedTopics = ['astronomy', 'woodworking', 'jazz', 'origami'];
      // Archive has nothing of the user's interests.
      final web = _FakeWeb()..noTopics = {'archive'};
      await _withSession(library, web, (session, _) async {
        final feed = [
          for (var page = 0; page < 6; page++) ...await session.nextPage(),
        ];
        _expectBlocks(feed, _fullCycle, blocks: 12);
        List<FeedReasonKind> places(int first) => [
              for (var step = 0; step < feed.length; step += 12)
                for (final v in feed.skip(step + first).take(2))
                  session.reasonFor(v)!.kind,
            ];
        List<FeedReasonKind> times(int n, FeedReasonKind kind) =>
            List.filled(n, kind);
        // YouTube: its 4 favorites, then all 4 bookmarks, then More My Kind.
        expect(places(0).take(8), times(8, FeedReasonKind.favorite));
        // The others are not kept back by YouTube, and each has all 4 of both.
        for (final first in [2, 4]) {
          final own = places(first).take(16);
          expect(own.where((k) => k == FeedReasonKind.bookmark).length, 8);
          expect(own.where((k) => k == FeedReasonKind.moreMyKind).length, 8);
          expect(own.take(6), times(6, FeedReasonKind.bookmark));
        }
        expect(places(6).toSet(), {FeedReasonKind.popular});
        // One topic never floods a block.
        for (var step = 0; step < feed.length; step += 12) {
          final topics = <String, int>{};
          for (final v in feed.skip(step).take(8)) {
            final reason = session.reasonFor(v)!;
            if (reason.kind == FeedReasonKind.bookmark ||
                reason.kind == FeedReasonKind.moreMyKind) {
              topics.update(reason.detail, (n) => n + 1, ifAbsent: () => 1);
            }
          }
          expect(topics.values.every((n) => n <= 2), isTrue);
        }
        _expectNoRepeats(feed);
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
          // Popular videos are read in a random order, each page once.
          if (search.key.contains('|browse|')) {
            expect(search.value.toSet().length, search.value.length);
            continue;
          }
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
        expect(cards.length, 24);
        expect(
          cards.where((v) => _provider(v) == 'archive').map(_kind).toSet(),
          {'browse'},
        );
      });
    });

    test('serves favorites, bookmarks, More My Kind, then history', () async {
      final library = _FakeLibrary()
        ..favoriteChannels = _channels(12)
        ..bookmarks = [
          for (final t in ['Baroque violin', 'Slow bread', 'Alpine hiking',
              'Copper kettles'])
            video(t),
        ]
        ..boostedTopics = ['astronomy', 'woodworking', 'jazz', 'origami']
        ..history = [
          for (final t in ['Iran war', 'Coral reefs', 'Steam engines',
              'Desert foxes'])
            video(t),
        ];
      await _withSession(library, _FakeWeb(), (session, _) async {
        final steps = <List<VideoItem>>[];
        for (var page = 0; page < 6; page++) {
          final cards = await session.nextPage();
          expect(cards.length, 24);
          steps
            ..add(cards.sublist(0, 12))
            ..add(cards.sublist(12));
        }
        FeedReasonKind kind(VideoItem v) => session.reasonFor(v)!.kind;
        _expectBlocks(steps.expand((s) => s).toList(), _fullCycle, blocks: 12);
        for (final step in steps) {
          // YouTube has 2 favorites for each of the 12 blocks.
          expect(step.take(2).map(kind), everyElement(FeedReasonKind.favorite));
          // Never picked from the user's own topics.
          expect(step.skip(8).map(_kind), everyElement('browse'));
        }
        // The other sites have no favorite: all 4 bookmarks, all 4 of More My
        // Kind, then history.
        final after = <FeedReasonKind>[];
        for (final first in [2, 4, 6]) {
          final own = [
            for (final step in steps) ...step.skip(first).take(2).map(kind),
          ];
          final firstHistory = own.indexOf(FeedReasonKind.history);
          final before =
              firstHistory < 0 ? own.take(16) : own.take(firstHistory);
          expect(
            before.where((k) => k == FeedReasonKind.bookmark).length,
            greaterThanOrEqualTo(8),
          );
          expect(
            before.where((k) => k == FeedReasonKind.moreMyKind).length,
            greaterThanOrEqualTo(8),
          );
          after.addAll(own);
        }
        // 2 cards for each of the 4 topics of the last 24 hours, in all.
        expect(after.where((k) => k == FeedReasonKind.history).length, 8);
        _expectNoRepeats(steps.expand((s) => s).toList());
      });
    });

    test('a site without a topic keeps its places', () async {
      final library = _FakeLibrary()
        ..boostedTopics = []
        ..bookmarks = [
          for (final t in ['Baroque violin', 'Slow bread', 'Alpine hiking',
              'Copper kettles'])
            video(t),
        ];
      final web = _FakeWeb()..noTopics = {'archive'};
      await _withSession(library, web, (session, _) async {
        final cards = await session.nextPage();
        _expectBlocks(cards, _fullCycle, blocks: 2);
        FeedReasonKind kind(VideoItem v) => session.reasonFor(v)!.kind;
        expect(cards.take(6).map(kind), everyElement(FeedReasonKind.bookmark));
        expect(cards.skip(6).take(2).map(kind),
            everyElement(FeedReasonKind.popular));
      });
    });

    test('a history topic gives the same 2 cards for 3 days of use', () async {
      var now = DateTime(2027, 1, 1, 10);
      final library = _FakeLibrary()
        ..clock = (() => now)
        ..boostedTopics = []
        ..history = [video('Iran war explained', tags: ['iran', 'war'])];
      Future<Set<String>> topicCards() async {
        final found = <String>{};
        await _withSession(library, _FakeWeb(), (session, _) async {
          for (var page = 0; page < 3; page++) {
            for (final v in await session.nextPage()) {
              final reason = session.reasonFor(v)!;
              if (reason.kind != FeedReasonKind.history) continue;
              expect(reason.detail, 'iran war');
              final keys = LocalRecommendationService.videoIdentityKeys(v);
              if (library.noteHistoryCard(keys)) {
                library.markHistoryCardShown(reason.sources);
              }
              found.add(v.originalUrl);
            }
          }
        });
        return found;
      }

      void pass(Set<String> urls) {
        for (final url in urls) {
          library.markPassed(LocalRecommendationService.videoIdentityKeys(
            VideoItem(
              id: url,
              title: '',
              channelName: '',
              source: PlayerRouter.parseUrl(url).platform,
              originalUrl: url,
            ),
          ));
        }
      }

      final first = await topicCards();
      expect(first.length, 2);
      expect(await topicCards(), first, reason: 'after a refresh');
      for (var day = 0; day < 3; day++) {
        expect(await topicCards(), first, reason: 'day $day');
        pass(first);
        now = now.add(const Duration(days: 1));
      }
      expect(await topicCards(), isEmpty, reason: 'after 3 days');
      library.history = [video('Coral reefs')];
      library.watchedToday = false;
      expect(await topicCards(), isEmpty, reason: 'topic no longer open');
    });

    test('one topic never takes more than 2 cards a step', () async {
      final library = _FakeLibrary()..boostedTopics = ['astronomy'];
      await _withSession(library, _FakeWeb(), (session, _) async {
        final cards = await session.nextPage();
        for (final step in [cards.take(12), cards.skip(12)]) {
          expect(step.where((v) => _kind(v) == 'topic').length, 2);
        }
      });
    });

    group('Closest to you', () {
      Future<List<List<VideoItem>>> blocksOf(
        _FakeLibrary library,
        _FakeWeb web,
        List<FeedReason Function(VideoItem)> reasons,
      ) async {
        final blocks = <List<VideoItem>>[];
        await _withSession(library, web, (session, _) async {
          reasons.add((v) => session.reasonFor(v)!);
          for (var page = 0; page < 2; page++) {
            final cards = await session.nextPage();
            _expectBlocks(cards, _fullCycle, blocks: 2);
            blocks
              ..add(cards.sublist(0, 12))
              ..add(cards.sublist(12));
          }
        });
        _expectNoRepeats([for (final b in blocks) ...b]);
        return blocks;
      }

      test('a related subject comes after the topic, before popular videos',
          () async {
        final web = _FakeWeb()
          ..tagsFor = {
            'quantum physics': [
              'Quantum Physics',
              'Physics',
              'full movie',
              'Particle Physics',
            ],
          };
        final reasons = <FeedReason Function(VideoItem)>[];
        final blocks = await blocksOf(
          _FakeLibrary()..boostedTopics = ['quantum physics'],
          web,
          reasons,
        );
        final reason = reasons.single;
        for (final block in blocks) {
          List<VideoItem> of(FeedReasonKind kind) =>
              block.take(8).where((v) => reason(v).kind == kind).toList();
          expect(of(FeedReasonKind.moreMyKind).length, 2);
          final related = of(FeedReasonKind.related);
          expect(related.length, 2);
          for (final v in related) {
            expect(v.title, contains('particle physics'));
            expect(reason(v).text, 'Close to: quantum physics');
          }
          expect(of(FeedReasonKind.popular).length +
              of(FeedReasonKind.fresh).length, 4);
          // The 4 random cards stay random.
          expect(block.skip(8).map(_kind), everyElement('browse'));
        }
        // The words of a tag are never looked for alone.
        for (final word in ['physics', 'particle', 'quantum', 'full movie']) {
          expect(web.calls.where((c) => c.contains('|$word|')), isEmpty);
        }
      });

      /// Two topics whose bookmarks already have a useful tag.
      _FakeLibrary twoTopics() => _FakeLibrary()
        ..boostedTopics = []
        ..bookmarks = [
          video('Quantum physics', tags: ['particle physics']),
          video('Roman history', tags: ['roman empire']),
        ];

      test('two sites never wait for the same related subject', () async {
        final reasons = <FeedReason Function(VideoItem)>[];
        final web = _FakeWeb();
        final blocks = await blocksOf(twoTopics(), web, reasons);
        for (final block in blocks) {
          final related = [
            for (final v in block.take(8))
              if (reasons.single(v).kind == FeedReasonKind.related)
                reasons.single(v).detail,
          ];
          expect(related.length, 4);
          expect(related.toSet().length, 2);
        }
        expect(web.calls.toSet().length, web.calls.length);
      });

      test('a site with nothing on a related subject is asked once', () async {
        final web = _FakeWeb()..noTopics = {'archive'};
        await blocksOf(twoTopics(), web, []);
        for (final words in ['particle', 'empire']) {
          expect(
            web.calls
                .where((c) => c.startsWith('archive|') && c.contains(words))
                .length,
            lessThanOrEqualTo(1),
          );
        }
      });

      test('a slow site does not hold the Feed', () async {
        // Odysee's own topics are not asked for: YouTube and PeerTube, first
        // in line, take the 2 cards of each.
        final web = _FakeWeb()..odyseeSearchDelay = const Duration(seconds: 7);
        await _withSession(twoTopics(), web, (session, _) async {
          final clock = Stopwatch()..start();
          final cards = await session.nextPage();
          expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
          _expectBlocks(cards, _fullCycle, blocks: 2);
        });
        expect(
          web.calls.where((c) => c.startsWith('odysee|topic|')).length,
          1,
          reason: 'one request at a time',
        );
      });

      test('nothing related: popular videos, as before', () async {
        final reasons = <FeedReason Function(VideoItem)>[];
        final blocks = await blocksOf(
          _FakeLibrary()
            ..boostedTopics = []
            // One channel only, and no word in common.
            ..bookmarks = [video('Baroque violin', tags: ['wooden boats'])],
          _FakeWeb(),
          reasons,
        );
        expect(
          blocks.expand((b) => b).map((v) => reasons.single(v).kind),
          isNot(contains(FeedReasonKind.related)),
        );
      });

      test('a watched video never brings related subjects', () async {
        final reasons = <FeedReason Function(VideoItem)>[];
        final blocks = await blocksOf(
          _FakeLibrary()
            ..boostedTopics = []
            ..history = [
              video('Iran war explained', tags: ['persian gulf', 'iran oil']),
            ],
          _FakeWeb()
            ..tagsFor = {
              'iran war': ['persian gulf', 'iran oil'],
            },
          reasons,
        );
        expect(
          blocks.expand((b) => b).map((v) => reasons.single(v).kind),
          isNot(contains(FeedReasonKind.related)),
        );
      });

      test('Less Like This also counts for related subjects', () async {
        final reasons = <FeedReason Function(VideoItem)>[];
        final blocks = await blocksOf(
          _FakeLibrary()
            ..boostedTopics = ['quantum physics']
            ..dislikedTopics = ['particle physics'],
          _FakeWeb()
            ..tagsFor = {
              'quantum physics': ['particle physics'],
            },
          reasons,
        );
        expect(
          blocks.expand((b) => b).map((v) => reasons.single(v).kind),
          isNot(contains(FeedReasonKind.related)),
        );
      });
    });

    test('words stay together', () {
      bool holds(String title) => LocalRecommendationService.holdsAllWords(
            video(title),
            'red car',
          );
      expect(holds('My red sports car'), isTrue);
      expect(holds('Red cars of Cuba'), isTrue);
      expect(holds('Red wine'), isFalse);
      expect(holds('Car repair'), isFalse);

      final found = LocalRecommendationService.keepWordsTogether(
        [video('Red wine'), video('The red car'), video('Beyoncé live')],
        'the red car',
      );
      expect(found.map((v) => v.title), ['The red car']);
      expect(
        LocalRecommendationService.keepWordsTogether(
          [video('Beyoncé live')],
          'beyonce live',
        ),
        hasLength(1),
      );
    });

    test('More My Kind keeps the words of a video together', () {
      final service = LocalRecommendationService(library: _FakeLibrary());
      expect(
        service.extractTopicPhraseForVideo(
          video('Understanding quantum physics today',
              tags: ['quantum physics']),
        ),
        'quantum physics',
      );
      // Words saved one by one by older versions.
      final library = _FakeLibrary()
        ..boostedTopics = ['physics', 'quantum', 'jazz']
        ..watchedToday = false
        ..history = [video('Quantum physics lecture')];
      expect(
        LocalRecommendationService(library: library)
            .deriveInterests()
            .subjects
            .map((s) => s.key),
        ['quantum physics', 'jazz'],
      );
    });

    test('every favorite is shown, 2 cards of its site in each block',
        () async {
      for (final channels in [1, 5, 13]) {
        final library = _FakeLibrary()
          ..favoriteChannels = _channels(channels)
          ..boostedTopics = ['astronomy'];
        await _withSession(library, _FakeWeb(), (session, _) async {
          final feed = <VideoItem>[];
          while (feed.length < (channels + 1) * 12) {
            feed.addAll(await session.nextPage());
          }
          final favorites =
              feed.where((v) => _kind(v) == 'favorite').toList();
          expect(favorites.length, channels * 2, reason: '$channels');
          expect(favorites.map((v) => v.channelName).toSet().length, channels);
          expect(session.lastFavoriteUrl, favorites.last.originalUrl);
        });
      }
    });

    test('the second card has the most buzz for its age', () {
      final now = DateTime.utc(2026, 12, 27);
      VideoItem upload(String title, int daysAgo, int? views) => VideoItem(
            id: title,
            title: title,
            channelName: 'Fav',
            source: VideoPlatform.youtube,
            originalUrl: 'https://videos.example/$title',
            publishedAt: now.subtract(Duration(days: daysAgo)),
            viewCount: views,
          );
      String? pick(List<VideoItem> v) =>
          LocalRecommendationService.mostBuzz(v, now: now)?.title;
      expect(pick([upload('a', 2, 200), upload('b', 5, 9000)]), 'b');
      expect(pick([upload('a', 2, 2000), upload('b', 10, 3000)]), 'a');
      expect(pick([upload('a', 2, null), upload('b', 5, 9000)]), 'a');
      expect(pick([]), isNull);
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
      final library = _withoutTopics();
      await _withSession(library, _FakeWeb(), (session, _) async {
        final cards = await session.nextPage();
        expect(cards.map(_provider).toList(), [..._fullCycle, ..._fullCycle]);
        expect(cards.map(_kind).toSet(), {'browse'});
      });
    });

    test('youtube fails at once, helpers answer after 4s', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const id = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final library = _FakeLibrary()
        ..includeShorts = false
        ..favoriteChannels = [
          FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb()
        ..apiDown = true
        ..helpersSlowMs = 4000;
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage()];
        expect(feed.take(2).map(_kind), everyElement('favorite'));
        expect(feed.first.title, contains('favorite clip'));
      });
    });

    test('helper Shorts, Shorts on and off', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const id = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final chan = FavoriteChannel(
        id: id,
        name: 'Fav $id',
        channelId: id,
        platform: VideoPlatform.youtube,
      );

      await _withSession(
        _FakeLibrary()..favoriteChannels = [chan],
        _FakeWeb()..apiDown = true,
        (session, _) async {
          final feed = [...await session.nextPage()];
          final shorts = feed.where((v) => v.originalUrl.contains('/shorts/'));
          expect(shorts.isNotEmpty, isTrue,
              reason: 'Shorts on: helper Shorts should appear');
        },
      );

      await _withSession(
        _FakeLibrary()
          ..includeShorts = false
          ..favoriteChannels = [chan],
        _FakeWeb()..apiDown = true,
        (session, _) async {
          final feed = [...await session.nextPage()];
          final shorts = feed.where((v) => v.originalUrl.contains('/shorts/'));
          expect(shorts.isEmpty, isTrue,
              reason: 'Shorts off: helper Shorts should be hidden');
        },
      );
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
        expect(feed.length, 24, reason: 'visit $visit');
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

    group('No Repeat Cards', () {
      /// Opens a new Feed as after a restart, and scrolls through [pages].
      Future<List<VideoItem>> restart(
        _FakeLibrary library,
        _FakeWeb web,
        int visit, {
        int pages = 1,
      }) =>
          http.runWithClient(
            () async {
              final now = DateTime(2026, 1, 1).add(Duration(days: visit * 3));
              final session = LocalRecommendationService(library: library)
                  .startFeedCycle(
                seenVideoIds: <String>{},
                randomShownAt: (v) => library.randomSeenAt(
                  LocalRecommendationService.videoIdentityKeys(v),
                  now: now,
                ),
                random: Random(visit),
              );
              final feed = <VideoItem>[];
              for (var i = 0; i < pages; i++) {
                feed.addAll(await session.nextPage());
              }
              final random = [
                for (final v in feed)
                  if (const {FeedReasonKind.popular, FeedReasonKind.fresh}
                      .contains(session.reasonFor(v)?.kind))
                    v,
              ];
              for (final v in random) {
                library.markRandomSeen(
                  LocalRecommendationService.videoIdentityKeys(v),
                  now: now,
                );
              }
              _expectBlocks(feed, _fullCycle, blocks: pages * 2);
              return random;
            },
            () => MockClient(web.handle),
          );

      test('30 restarts in 3 months: no random video comes back', () async {
        // No preferences: the 2x2 is random too.
        final library = _withoutTopics();
        final web = _FakeWeb();
        final all = <VideoItem>[];
        for (var visit = 0; visit < 30; visit++) {
          final random = await restart(library, web, visit);
          expect(random.length, 24, reason: 'visit $visit');
          all.addAll(random);
        }
        _expectNoRepeats(all);
      });

      test('with preferences: the 4 random do not come back either', () async {
        final library = _FakeLibrary()..favoriteChannels = _channels(3);
        final web = _FakeWeb();
        final all = <VideoItem>[];
        for (var visit = 0; visit < 20; visit++) {
          all.addAll(await restart(library, web, visit, pages: 2));
        }
        expect(all.length, greaterThanOrEqualTo(20 * 16));
        _expectNoRepeats(all);
      });

      test('does not always start at the top of the list', () async {
        final firstPages = <String>{};
        for (var visit = 0; visit < 10; visit++) {
          final web = _FakeWeb();
          await restart(_withoutTopics(), web, visit);
          firstPages.add(
            web.calls.firstWhere((c) => c.startsWith('peertube|browse|')),
          );
        }
        expect(firstPages.length, greaterThan(1));
      });

      test('nothing else left: the one seen longest ago comes first', () async {
        final library = _withoutTopics()
          ..disabled = {'twitch', 'peertube', 'odysee', 'archive'};
        final web = _FakeWeb(videosPerPage: 12)..youTubeIgnoresPage = true;
        Future<List<String>> open(int day) => http.runWithClient(
              () async {
                final now = DateTime(2026, 1, 1).add(Duration(days: day));
                final page = await LocalRecommendationService(library: library)
                    .startFeedCycle(
                      seenVideoIds: <String>{},
                      randomShownAt: (v) => library.randomSeenAt(
                        LocalRecommendationService.videoIdentityKeys(v),
                        now: now,
                      ),
                      random: Random(day),
                    )
                    .nextPage();
                for (final v in page) {
                  library.markRandomSeen(
                    LocalRecommendationService.videoIdentityKeys(v),
                    now: now,
                  );
                }
                return [for (final v in page) v.originalUrl];
              },
              () => MockClient(web.handle),
            );
        final first = await open(0);
        final second = await open(1);
        expect(first.length, 6);
        expect(second.toSet().intersection(first.toSet()), isEmpty);
        // All 12 are seen: the 6 of the first day return, not the last 6.
        expect((await open(2)).toSet(), first.toSet());
      });

      test('remembered after 30 days, and not in the backup', () {
        final library = LocalLibrary();
        const keys = {'url:https://youtu.be/dQw4w9WgXcQ', 'youtube:dQw4w9WgXcQ'};
        final seenAt = DateTime(2026, 1, 1);
        library.markRandomSeen(keys, now: seenAt);
        expect(
          library.randomSeenAt(
            const {'url:https://m.youtube.com/x', 'youtube:dQw4w9WgXcQ'},
            now: seenAt.add(const Duration(days: 200)),
          ),
          seenAt.millisecondsSinceEpoch,
        );
        expect(library.exportToJsonString(), isNot(contains('dQw4w9WgXcQ')));
      });
    });

    group('Make Room', () {
      late DateTime now;
      setUp(() => now = DateTime(2027, 1, 1, 10));

      Set<String> keysOf(VideoItem v) =>
          LocalRecommendationService.videoIdentityKeys(v);

      /// Opens a new Feed: every card with the reason it is there.
      Future<List<({VideoItem video, FeedReasonKind kind})>> open(
        _FakeLibrary library,
        _FakeWeb web, {
        int pages = 1,
        List<String> block = _fullCycle,
      }) =>
          http.runWithClient(() async {
            library.clock = () => now;
            final session = LocalRecommendationService(library: library)
                .startFeedCycle(
              seenVideoIds: <String>{},
              lastShownAt: (v) => library.lastShownInFeed(keysOf(v), now: now),
              randomShownAt: (v) => library.randomSeenAt(keysOf(v), now: now),
              random: Random(7),
            );
            final feed = <VideoItem>[];
            for (var i = 0; i < pages; i++) {
              feed.addAll(await session.nextPage());
            }
            _expectBlocks(feed, block, blocks: pages * 2);
            return [
              for (final v in feed)
                (video: v, kind: session.reasonFor(v)!.kind),
            ];
          }, () => MockClient(web.handle));

      /// The user scrolls through all the cards and chooses none.
      void passAll(
        _FakeLibrary library,
        List<({VideoItem video, FeedReasonKind kind})> feed,
      ) {
        for (final (:video, :kind) in feed) {
          library.markShownInFeed(keysOf(video), now: now);
          if (kind.daysInPlace == null) {
            library.markRandomSeen(keysOf(video), now: now);
          } else {
            library.markPassed(keysOf(video));
          }
        }
      }

      Set<String> urls(
        List<({VideoItem video, FeedReasonKind kind})> feed,
        FeedReasonKind kind,
      ) =>
          {
            for (final c in feed)
              if (c.kind == kind) c.video.originalUrl,
          };

      test("JP's days", () {
        expect(
          {for (final k in FeedReasonKind.values) k.name: k.daysInPlace},
          {
            'favorite': 7,
            'bookmark': 1,
            'moreMyKind': 4,
            'history': 3,
            'related': 1,
            'popular': null,
            'fresh': null,
            'starter': null,
          },
        );
      });

      test('a favorite keeps its place 7 days, then bookmarks take it',
          () async {
        final library = _FakeLibrary()..favoriteChannels = _channels(1);
        final web = _FakeWeb();
        final first = urls(await open(library, web), FeedReasonKind.favorite);
        expect(first.length, 2);
        for (var day = 1; day <= 7; day++) {
          final feed = await open(library, web);
          expect(urls(feed, FeedReasonKind.favorite), first, reason: 'day $day');
          passAll(library, feed);
          // Again on the same day: it still counts as one.
          passAll(library, await open(library, web));
          now = now.add(const Duration(days: 1));
        }
        final after = await open(library, web);
        expect(urls(after, FeedReasonKind.favorite), isEmpty);
        expect(after.where((c) => first.contains(c.video.originalUrl)), isEmpty);
        // YouTube's places go on with the next preference.
        expect(after.take(2).map((c) => c.kind).toSet(),
            {FeedReasonKind.moreMyKind});
      });

      test('the place goes to the next favorite', () async {
        final library = _FakeLibrary()
          ..favoriteChannels = _channels(3)
          ..boostedTopics = [];
        final web = _FakeWeb();
        final feed = await open(library, web);
        final leader = feed.first.video;
        for (var day = 0; day < 7; day++) {
          library
            ..clock = (() => now)
            ..markPassed(keysOf(leader));
          now = now.add(const Duration(days: 1));
        }
        final after = await open(library, web);
        expect(after.first.kind, FeedReasonKind.favorite);
        expect(after.map((c) => c.video.originalUrl),
            isNot(contains(leader.originalUrl)));
      });

      test('a new post comes first with its own days', () async {
        final library = _FakeLibrary()..favoriteChannels = _channels(1);
        final web = _FakeWeb();
        for (var day = 0; day < 7; day++) {
          passAll(library, await open(library, web));
          now = now.add(const Duration(days: 1));
        }
        expect(urls(await open(library, web), FeedReasonKind.favorite), isEmpty);
        web.newestShorts = 1; // Something new from the channel.
        final feed = await open(library, web);
        expect(feed.first.kind, FeedReasonKind.favorite);
        expect(feed.first.video.title, startsWith('short clip'));
      });

      test('time away changes nothing', () async {
        final library = _FakeLibrary()..favoriteChannels = _channels(1);
        final web = _FakeWeb();
        final feed = await open(library, web);
        passAll(library, feed);
        now = now.add(const Duration(days: 60));
        expect(urls(await open(library, web), FeedReasonKind.favorite),
            urls(feed, FeedReasonKind.favorite));
      });

      test('More My Kind 4 days, bookmarks 1 day', () async {
        for (final (kind, days) in [
          (FeedReasonKind.moreMyKind, 4),
          (FeedReasonKind.bookmark, 1),
        ]) {
          now = DateTime(2027, 1, 1, 10);
          final library = _FakeLibrary()..clock = () => now;
          final card = video('A card');
          for (var day = 0; day < days; day++) {
            expect(library.hasMadeRoom(keysOf(card), kind.daysInPlace), isFalse);
            library.markPassed(keysOf(card));
            expect(library.hasMadeRoom(keysOf(card), kind.daysInPlace), isFalse,
                reason: 'it keeps its place until the end of the day');
            now = now.add(const Duration(days: 1));
          }
          expect(library.hasMadeRoom(keysOf(card), kind.daysInPlace), isTrue);
        }
      });

      test('45 days with few videos: the 2x2 + 4 always holds', () async {
        final library = _FakeLibrary()
          ..favoriteChannels = _channels(3)
          ..bookmarks = [video('Red car race', tags: ['red', 'car'])];
        final web = _FakeWeb();
        final daysOf = <String, Set<DateTime>>{};
        for (var day = 0; day < 45; day++) {
          final feed = await open(library, web, pages: 2);
          for (final c in feed) {
            if (c.kind == FeedReasonKind.bookmark) {
              daysOf.putIfAbsent(c.video.originalUrl, () => {}).add(now);
            }
          }
          passAll(library, feed);
          now = now.add(const Duration(days: 1));
        }
        expect(daysOf, isNotEmpty);
        expect(daysOf.values.map((d) => d.length).toSet(), {1},
            reason: 'no bookmark card on a second day');
      });

      test('a site with nothing else gives the passed videos again', () async {
        final library = _FakeLibrary()
          ..disabled = {'twitch', 'peertube', 'odysee', 'archive'}
          ..boostedTopics = ['jazz'];
        final web = _FakeWeb(videosPerPage: 3)..youTubeIgnoresPage = true;
        final all = <String>{};
        for (var day = 0; day < 8; day++) {
          final feed = await open(library, web, block: const [
            'youtube', 'youtube', 'youtube', //
          ]);
          all.addAll(feed.map((c) => c.video.originalUrl));
          passAll(library, feed);
          now = now.add(const Duration(days: 1));
        }
        expect(all, isNotEmpty);
      });

      test('the clock goes back a day: no day more, no early leave', () {
        final library = LocalLibrary()..clock = () => now;
        final keys = keysOf(video('A card'));
        library.markPassed(keys);
        now = now.subtract(const Duration(days: 1));
        expect(library.hasMadeRoom(keys, 1), isFalse);
        library.markPassed(keys);
        now = now.add(const Duration(days: 2));
        expect(library.hasMadeRoom(keys, 1), isTrue);
        expect(library.hasMadeRoom(keys, 2), isFalse);
      });

      test('choosing a video starts its days again', () {
        final library = LocalLibrary()..clock = () => now;
        final keys = keysOf(video('A card'));
        library.markPassed(keys);
        now = now.add(const Duration(days: 1));
        expect(library.hasMadeRoom(keys, 1), isTrue);
        library.forgetPassed(keys);
        expect(library.hasMadeRoom(keys, 1), isFalse);
      });

      test('not in the backup', () {
        final library = LocalLibrary()
          ..markPassed(const {'youtube:dQw4w9WgXcQ'});
        expect(library.exportToJsonString(), isNot(contains('dQw4w9WgXcQ')));
      });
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

    test('Archive Shorts toggle only changes what is shown', () async {
      final web = _FakeWeb();

      // a. Requests 15 videos with Shorts on and off.
      for (final shortsOn in [true, false]) {
        web.archiveRowsRequested.clear();
        final library = _FakeLibrary()
          ..includeShorts = shortsOn
          ..favoriteChannels = [
            FavoriteChannel(
              id: 'ar1',
              name: 'Test Archive',
              channelId: 'testcreator',
              platform: VideoPlatform.directStream,
              instanceHost: 'archive.org',
            ),
          ];
        await _withSession(library, web, (session, _) async {
          await session.nextPage();
          expect(web.archiveRowsRequested, contains(15));
        });
      }

      // b. Shorts on, 8 newest watched, Hide Watched on: next 2 appear.
      final watchedKeys = <String>{};
      await _withSession(
        _FakeLibrary()
          ..includeShorts = true
          ..favoriteChannels = [
            FavoriteChannel(
              id: 'ar1',
              name: 'Test Archive',
              channelId: 'testcreator',
              platform: VideoPlatform.directStream,
              instanceHost: 'archive.org',
            ),
          ],
        web,
        (session, _) async {
          final feed = [...await session.nextPage()];
          final favorites =
              feed.where((v) => v.instanceHost == 'archive.org').toList();
          expect(favorites.isNotEmpty, isTrue);
          for (final v in favorites.take(8)) {
            watchedKeys.addAll(
              LocalRecommendationService.videoIdentityKeys(v),
            );
          }
        },
      );

      final library2 = _WatchedLibrary()
        ..includeShorts = true
        ..favoriteChannels = [
          FavoriteChannel(
            id: 'ar1',
            name: 'Test Archive',
            channelId: 'testcreator',
            platform: VideoPlatform.directStream,
            instanceHost: 'archive.org',
          ),
        ]
        ..hideWatchedInFeed = true
        ..extraWatched.addAll(watchedKeys);

      await _withSession(library2, web, (session, _) async {
        final feed = [...await session.nextPage()];
        final favorites =
            feed.where((v) => v.instanceHost == 'archive.org').toList();
        expect(favorites.length, greaterThanOrEqualTo(2),
            reason: 'next 2 uploads appear after 8 watched');
        for (final v in favorites) {
          final keys = LocalRecommendationService.videoIdentityKeys(v);
          expect(keys.any(watchedKeys.contains), isFalse,
              reason: 'watched video should not reappear');
        }
      });

      // c. Shorts off: no Short is shown, normal videos are.
      web.archiveRowsRequested.clear();
      final library3 = _FakeLibrary()
        ..includeShorts = false
        ..favoriteChannels = [
          FavoriteChannel(
            id: 'ar1',
            name: 'Test Archive',
            channelId: 'testcreator',
            platform: VideoPlatform.directStream,
            instanceHost: 'archive.org',
          ),
        ];
      await _withSession(library3, web, (session, _) async {
        final feed = [...await session.nextPage()];
        final favorites =
            feed.where((v) => v.instanceHost == 'archive.org').toList();
        expect(favorites.isNotEmpty, isTrue);
        expect(web.archiveRowsRequested, contains(15));
        for (final v in favorites) {
          expect(v.originalUrl, isNot(contains('/shorts/')));
        }
      });
    });

    test('Odysee Shorts toggle only changes what is shown', () async {
      final web = _FakeWeb();

      // a. Requests 15 videos with Shorts on and off.
      for (final shortsOn in [true, false]) {
        web.odyseePageSizeRequested.clear();
        final library = _FakeLibrary()
          ..includeShorts = shortsOn
          ..favoriteChannels = [
            FavoriteChannel(
              id: 'od1',
              name: 'Test Odysee',
              channelId: 'testclaim',
              platform: VideoPlatform.odysee,
            ),
          ];
        await _withSession(library, web, (session, _) async {
          await session.nextPage();
          expect(web.odyseePageSizeRequested, contains(15));
        });
      }

      // b. Shorts on, 8 newest watched, Hide Watched on: next 2 appear.
      final watchedKeys = <String>{};
      await _withSession(
        _FakeLibrary()
          ..includeShorts = true
          ..favoriteChannels = [
            FavoriteChannel(
              id: 'od1',
              name: 'Test Odysee',
              channelId: 'testclaim',
              platform: VideoPlatform.odysee,
            ),
          ],
        web,
        (session, _) async {
          final feed = [...await session.nextPage()];
          final favorites =
              feed.where((v) => v.source == VideoPlatform.odysee).toList();
          expect(favorites.isNotEmpty, isTrue);
          for (final v in favorites.take(8)) {
            watchedKeys.addAll(
              LocalRecommendationService.videoIdentityKeys(v),
            );
          }
        },
      );

      final library2 = _WatchedLibrary()
        ..includeShorts = true
        ..favoriteChannels = [
          FavoriteChannel(
            id: 'od1',
            name: 'Test Odysee',
            channelId: 'testclaim',
            platform: VideoPlatform.odysee,
          ),
        ]
        ..hideWatchedInFeed = true
        ..extraWatched.addAll(watchedKeys);

      await _withSession(library2, web, (session, _) async {
        final feed = [...await session.nextPage()];
        final favorites =
            feed.where((v) => v.source == VideoPlatform.odysee).toList();
        expect(favorites.length, greaterThanOrEqualTo(2),
            reason: 'next 2 uploads appear after 8 watched');
        for (final v in favorites) {
          final keys = LocalRecommendationService.videoIdentityKeys(v);
          expect(keys.any(watchedKeys.contains), isFalse,
              reason: 'watched video should not reappear');
        }
      });

      // c. Shorts off: no Short is shown, normal videos are.
      web.odyseePageSizeRequested.clear();
      final library3 = _FakeLibrary()
        ..includeShorts = false
        ..favoriteChannels = [
          FavoriteChannel(
            id: 'od1',
            name: 'Test Odysee',
            channelId: 'testclaim',
            platform: VideoPlatform.odysee,
          ),
        ];
      await _withSession(library3, web, (session, _) async {
        final feed = [...await session.nextPage()];
        final favorites =
            feed.where((v) => v.source == VideoPlatform.odysee).toList();
        expect(favorites.isNotEmpty, isTrue);
        expect(web.odyseePageSizeRequested, contains(15));
        for (final v in favorites) {
          expect(v.originalUrl, isNot(contains('/shorts/')));
        }
      });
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

  group('No Old Posts (v0.53)', () {
    String idOf(int i) => 'UC${'$i'.padLeft(22, 'a')}';
    VideoItem post(int days, {String host = '', VideoPlatform? site}) =>
        VideoItem(
          id: 'p$days',
          title: 'post',
          channelName: 'Someone',
          source: site ?? VideoPlatform.youtube,
          originalUrl: 'https://videos.example/$days',
          instanceHost: host.isEmpty ? null : host,
          publishedAt: DateTime.now().toUtc().subtract(Duration(days: days)),
        );

    test('1 year for YouTube, PeerTube and Odysee, no limit for Archive', () {
      for (final site in [
        VideoPlatform.youtube,
        VideoPlatform.peertube,
        VideoPlatform.odysee,
      ]) {
        bool isTooOld(int days) =>
            LocalRecommendationService.isTooOld(post(days, site: site));
        expect(isTooOld(360), isFalse);
        expect(isTooOld(370), isTrue);
      }
      expect(
        LocalRecommendationService.isTooOld(post(
          9000,
          host: 'archive.org',
          site: VideoPlatform.directStream,
        )),
        isFalse,
      );
      expect(LocalRecommendationService.isTooOld(video('no date')), isFalse);
    });

    test('favorites: new posts, under 3 months, up to 1 year, nothing older',
        () async {
      final library = _FakeLibrary()
        ..boostedTopics = []
        ..favoriteChannels = _channels(5);
      final web = _FakeWeb()
        ..stoppedChannels = {
          idOf(0): 1000,
          idOf(1): 200,
          idOf(2): 60,
          idOf(4): 370,
        };
      await _withSession(library, web, (session, _) async {
        final feed = [
          for (var i = 0; i < 4; i++) ...await session.nextPage(),
        ];
        _expectBlocks(feed, _fullCycle, blocks: 8);
        final order = <String>[
          for (final v in feed)
            if (session.reasonFor(v)?.kind == FeedReasonKind.favorite)
              v.channelName,
        ].toSet().toList();
        expect(order, [
          for (final i in [3, 2, 1]) 'Fav ${idOf(i)}',
        ]);
      });
    });
  });

  group('One Long Feed (v0.51)', () {
    Future<void> goesOn(Set<String> disabled, List<String> block) async {
      final library = _FakeLibrary()
        ..favoriteChannels = _channels(6)
        ..disabled = disabled;
      late List<VideoItem> last;
      await _withSession(library, _FakeWeb(), (session, _) async {
        last = await session.nextPage();
      });
      _expectBlocks(last, block, blocks: 2);
      await _withSession(library, _FakeWeb(), (session, _) async {
        final page = await session.nextPage();
        final below = session.continueBelow(page, last);
        _expectBlocks(below, block, blocks: 2);
        for (final card in below) {
          expect(session.reasonFor(card), isNotNull);
        }
        final more = await session.nextPage();
        _expectBlocks(more, block, blocks: 2);
        _expectNoRepeats([...last, ...below, ...more]);
      });
    }

    test('goes on below the last Feed with 2 x 12 cards, nothing twice',
        () => goesOn({'twitch'}, _fullCycle));

    test('with Twitch on, 2 x 15 cards, and the same with Load More',
        () => goesOn({}, const [
              'youtube', 'youtube', 'peertube', 'peertube', //
              'odysee', 'odysee', 'archive', 'archive', 'twitch', 'twitch',
              'youtube', 'peertube', 'odysee', 'archive', 'twitch',
            ]));

    test('spare cards are videos not given yet, and stay in the Feed',
        () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(12);
      await _withSession(library, _FakeWeb(), (session, _) async {
        final page = await session.nextPage();
        final spares = session.spareCards();
        final given = {for (final v in page) v.originalUrl};
        expect(spares.any((c) => given.contains(c.video.originalUrl)), isFalse);
        for (final site in _sites) {
          final ofSite = spares.where((c) => _provider(c.video) == site);
          expect(ofSite.where((c) => c.reason.kind.isRandom).length,
              greaterThanOrEqualTo(2), reason: site);
        }
        expect(session.spareCards().map((c) => c.video.originalUrl),
            spares.map((c) => c.video.originalUrl));
        _expectBlocks(await session.nextPage(), _fullCycle, blocks: 2);
      });
    });
  });

  group("Same Rules in Every Tab (v0.55): a site's own tab", () {
    String idOf(int i) => 'UC${'$i'.padLeft(22, 'a')}';
    Future<void> withTab(
      String site,
      _FakeLibrary library,
      _FakeWeb web,
      Future<void> Function(FeedCycleSession tab) body, {
      int seed = 7,
    }) =>
        http.runWithClient(() async {
          Set<String> keys(VideoItem v) =>
              LocalRecommendationService.videoIdentityKeys(v);
          await body(
            LocalRecommendationService(library: library).startFeedCycle(
              site: site,
              seenVideoIds: {},
              random: Random(seed),
              lastShownAt: (v) => library.lastShownInFeed(keys(v)),
              randomShownAt: (v) => library.randomSeenAt(keys(v)),
            ),
          );
        }, () => MockClient(web.handle));

    for (final site in _sites) {
      test('$site: 2 of the user, 1 random, and repeat, 24 cards', () async {
        await withTab(site, _FakeLibrary(), _FakeWeb(), (tab) async {
          final feed = <VideoItem>[];
          for (var page = 0; page < 3; page++) {
            final cards = await tab.nextPage();
            expect(cards.length, 24, reason: 'page $page');
            expect(cards.map(_provider).toSet(), {site});
            for (final (i, card) in cards.indexed) {
              if (i % 3 == 2) {
                expect(tab.reasonFor(card)!.kind.isRandom, isTrue);
              }
            }
            expect(
              cards.where((v) =>
                  tab.reasonFor(v)!.kind == FeedReasonKind.moreMyKind),
              hasLength(greaterThanOrEqualTo(6)),
              reason: 'page $page',
            );
            feed.addAll(cards);
          }
          _expectNoRepeats(feed);
        });
      });

      test('$site: random cards already seen do not come back', () async {
        final library = _FakeLibrary()..boostedTopics = [];
        final seen = <String>{};
        for (var visit = 0; visit < 3; visit++) {
          await withTab(site, library, _FakeWeb(), seed: visit, (tab) async {
            for (final v in await tab.nextPage()) {
              expect(seen.add(v.originalUrl), isTrue, reason: 'visit $visit');
              library.markRandomSeen(
                  LocalRecommendationService.videoIdentityKeys(v));
            }
          });
        }
      });
    }

    test('a video watched once gives 2 cards, not half of the tab', () async {
      final library = _FakeLibrary()
        ..favoriteChannels = _channels(3)
        ..history = [video('Doctor Doom')];
      await withTab('youtube', library, _FakeWeb(), (tab) async {
        final feed = [
          for (var page = 0; page < 4; page++) ...await tab.nextPage(),
        ];
        expect(
          feed.where((v) => v.title.toLowerCase().contains('doom')),
          hasLength(2),
        );
      });
    });

    test('favorites that answer late are not lost', () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(12);
      final web = _FakeWeb()
        ..slowChannels = {for (var i = 3; i < 12; i++) idOf(i)};
      await withTab('youtube', library, web, (tab) async {
        final first = await tab.nextPage();
        expect(tab.reasonFor(first.first)?.kind, FeedReasonKind.favorite);
        await Future<void>.delayed(const Duration(seconds: 3));
        final feed = [
          ...first,
          ...await tab.nextPage(),
        ];
        final channels = {
          for (final v in feed)
            if (tab.reasonFor(v)?.kind == FeedReasonKind.favorite)
              v.channelName,
        };
        expect(channels, hasLength(12));
      });
    });

    test('only the favorites of the site are asked for', () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(4);
      await withTab('odysee', library, _FakeWeb(), (tab) async {
        final cards = await tab.nextPage();
        expect(cards.map(_provider).toSet(), {'odysee'});
        expect(tab.lastFavoriteUrl, isNull);
      });
    });
  });

  group('New User (v0.56): no favorites, no topics, no history', () {
    for (final site in [null, ..._sites]) {
      test('${site ?? 'All'}: the same rule, with the starter subjects',
          () async {
        final library = _FakeLibrary()..boostedTopics = [];
        final block =
            site == null ? _fullCycle : List.filled(3, site);
        final random = site == null ? 4 : 1;
        final seen = <String>{};
        for (var visit = 0; visit < 2; visit++) {
          await http.runWithClient(() async {
            final session = LocalRecommendationService(library: library)
                .startFeedCycle(
              site: site,
              seenVideoIds: {},
              random: Random(visit),
              randomShownAt: (v) => library.randomSeenAt(
                  LocalRecommendationService.videoIdentityKeys(v)),
            );
            final subjects = <String>[];
            for (var page = 0; page < 3; page++) {
              final cards = await session.nextPage();
              _expectBlocks(cards, block, blocks: 24 ~/ block.length);
              for (final (i, v) in cards.indexed) {
                final isStarterPlace =
                    i % block.length < block.length - random;
                final reason = session.reasonFor(v)!;
                expect(
                  reason.kind == FeedReasonKind.starter,
                  isStarterPlace,
                  reason: 'page $page, card $i',
                );
                expect(reason.kind.isRandom, isTrue);
                if (isStarterPlace && !subjects.contains(reason.detail)) {
                  subjects.add(reason.detail);
                }
                expect(seen.add(v.originalUrl), isTrue);
                library.markRandomSeen(
                    LocalRecommendationService.videoIdentityKeys(v));
              }
            }
            expect(subjects, ['News', 'Sports', 'Science', 'Trailers']);
          }, () => MockClient(_FakeWeb().handle));
        }
      });
    }

    test('the first favorite ends it', () async {
      final library = _FakeLibrary()
        ..boostedTopics = []
        ..favoriteChannels = _channels(1);
      await _withSession(library, _FakeWeb(), (session, _) async {
        final cards = await session.nextPage();
        _expectBlocks(cards, _fullCycle, blocks: 2);
        expect(session.reasonFor(cards.first)?.kind, FeedReasonKind.favorite);
        expect(
          cards.where((v) =>
              session.reasonFor(v)!.kind == FeedReasonKind.starter),
          isEmpty,
        );
      });
    });
  });

  group('No Long Wait (v0.49)', () {
    String idOf(int i) => 'UC${'$i'.padLeft(22, 'a')}';
    bool isFavorite(VideoItem v, int i) => v.channelName == 'Fav ${idOf(i)}';

    test('one slow favorite does not hold the Feed, and comes later',
        () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(6);
      final web = _FakeWeb()..slowChannels = {idOf(0)};
      await _withSession(library, web, (session, _) async {
        final clock = Stopwatch()..start();
        final first = await session.nextPage();
        expect(clock.elapsed, lessThan(const Duration(milliseconds: 4500)));
        _expectBlocks(first, _fullCycle, blocks: 2);
        for (final card in first.take(2)) {
          expect(session.reasonFor(card)?.kind, FeedReasonKind.favorite);
        }
        expect(first.any((v) => isFavorite(v, 0)), isFalse);
        expect(session.lastFavoriteUrl, isNull);

        await Future<void>.delayed(const Duration(seconds: 3));
        final next = await session.nextPage();
        _expectBlocks(next, _fullCycle, blocks: 2);
        expect(next.any((v) => isFavorite(v, 0)), isTrue);
        _expectNoRepeats([...first, ...next]);
      });
    });

    test('when all favorites of a site are late, a little more patience',
        () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(2);
      final web = _FakeWeb()
        ..slowChannels = {idOf(0), idOf(1)}
        ..slowTime = const Duration(seconds: 4);
      await _withSession(library, web, (session, _) async {
        final first = await session.nextPage();
        _expectBlocks(first, _fullCycle, blocks: 2);
        expect(session.reasonFor(first.first)?.kind, FeedReasonKind.favorite);
      });
    });

    test('old posts do not take the places of favorites that are late',
        () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(6);
      final web = _FakeWeb()
        ..slowChannels = {idOf(0), idOf(1)}
        ..stoppedChannels = {for (var i = 2; i < 6; i++) idOf(i): 200};
      await _withSession(library, web, (session, _) async {
        final first = await session.nextPage();
        _expectBlocks(first, _fullCycle, blocks: 2);
        for (final card in first.take(2)) {
          expect(isFavorite(card, 0) || isFavorite(card, 1), isTrue);
        }
      });
    });

    test('old posts wait for a favorite that is much too late, then come after',
        () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(4);
      final web = _FakeWeb()
        ..slowChannels = {idOf(0)}
        ..slowTime = const Duration(milliseconds: 6500)
        ..stoppedChannels = {for (var i = 1; i < 4; i++) idOf(i): 200};
      await _withSession(library, web, (session, _) async {
        final clock = Stopwatch()..start();
        final first = await session.nextPage();
        expect(clock.elapsed, lessThan(const Duration(seconds: 7)));
        _expectBlocks(first, _fullCycle, blocks: 2);
        bool isOld(VideoItem v) => [1, 2, 3].any((i) => isFavorite(v, i));
        expect(first.any(isOld), isFalse);

        await Future<void>.delayed(const Duration(seconds: 2));
        final next = [...await session.nextPage(), ...await session.nextPage()];
        _expectBlocks(next, _fullCycle, blocks: 4);
        final firstNew = next.indexWhere((v) => isFavorite(v, 0));
        expect(firstNew, 0);
        expect(next.where(isOld).length, 3);
        _expectNoRepeats([...first, ...next]);
      });
    });

    test('old posts are not lost when the late favorite has nothing',
        () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(3);
      final web = _FakeWeb()
        ..slowChannels = {idOf(0)}
        ..slowTime = const Duration(seconds: 30)
        ..stoppedChannels = {idOf(1): 200, idOf(2): 200};
      await _withSession(library, web, (session, _) async {
        final first = await session.nextPage();
        await Future<void>.delayed(const Duration(seconds: 7));
        final next = [...await session.nextPage(), ...await session.nextPage()];
        _expectBlocks([...first, ...next], _fullCycle, blocks: 6);
        expect(next.where((v) => isFavorite(v, 1)), isNotEmpty);
        expect(next.where((v) => isFavorite(v, 2)), isNotEmpty);
      });
    });

    test('a slow search on a topic leaves its places for this block',
        () async {
      final library = _FakeLibrary()..boostedTopics = ['quantum physics'];
      final web = _FakeWeb()
        ..slowSites = {'archive|topic'}
        ..slowTime = const Duration(seconds: 8);
      await _withSession(library, web, (session, _) async {
        final clock = Stopwatch()..start();
        final first = await session.nextPage();
        expect(clock.elapsed, lessThan(const Duration(seconds: 7)));
        _expectBlocks(first, _fullCycle, blocks: 2);
      });
    });

    test('a site that is much too slow does not hold the others', () async {
      final library = _FakeLibrary()..favoriteChannels = _channels(3);
      final web = _FakeWeb()
        ..slowSites = {'archive|browse'}
        ..slowTime = const Duration(milliseconds: 7500);
      await _withSession(library, web, (session, _) async {
        final clock = Stopwatch()..start();
        final first = await session.nextPage();
        expect(clock.elapsed, lessThan(const Duration(milliseconds: 7200)));
        expect(first.where((v) => _provider(v) == 'youtube'), hasLength(6));
        await Future<void>.delayed(const Duration(seconds: 4));
        final next = await session.nextPage();
        _expectBlocks(next, _fullCycle, blocks: 2);
      });
    });
  });
}
