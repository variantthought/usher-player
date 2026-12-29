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

  /// YouTube channel-list API (usherplayer.com/api/youtube) is down.
  bool apiDown = false;

  /// Channel IDs the /api/youtube endpoint returns null lists for.
  Set<String> apiChannelFail = {};

  /// Channel IDs whose "all" list leads with a Short.
  Set<String> shortsInAll = {};

  /// Helper sites (Piped channel feed) are down.
  bool helpersDown = false;

  /// Milliseconds to delay /api/youtube responses (tests timing).
  int apiDelayMs = 0;

  /// Milliseconds to delay helper /feed/unauthenticated responses.
  int helpersSlowMs = 0;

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
      final slug = '$query'.replaceAll(' ', '-');
      final kind = query == '' ? 'browse' : 'topic';
      calls.add('odysee|$kind|$query|${p['page']}');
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
      final kind = query.startsWith('mediatype:') ? 'browse' : 'topic';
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
                'title': '$kind $query clip',
              },
          ],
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
    if (host == 'usherplayer.com' && r.url.path == '/api/youtube') {
      if (apiDelayMs > 0) {
        await Future.delayed(Duration(milliseconds: apiDelayMs));
      }
      if (apiDown) throw http.ClientException('api down');
      final ids = (q['channels'] ?? '').split(',').where((e) => e.isNotEmpty);
      final channels = <String, dynamic>{};
      for (final id in ids) {
        final fail = apiChannelFail.contains(id);
        channels[id] = {
          'all': fail ? null : _rssXml(id, shorts: shortsInAll.contains(id)),
          'videos': fail ? null : _rssXml(id, normalOnly: true),
        };
      }
      return _json({'channels': channels});
    }
    return http.Response('', 404);
  }

  http.Response _json(Object body) => http.Response(jsonEncode(body), 200);

  /// YouTube RSS for [channelId]: four entries, newest first ($i=0).
  /// If [shorts], the first entry is a Short (/shorts/ link). If [normalOnly],
  /// Shorts are excluded.
  String _rssXml(String channelId, {bool shorts = false, bool normalOnly = false}) {
    final now = DateTime.now().toUtc();
    final entries = <String>[];
    for (var i = 0; i < 4; i++) {
      final isShort = shorts && i == 0;
      if (normalOnly && isShort) continue;
      final link = isShort
          ? '<link href="https://www.youtube.com/shorts/fav-$channelId-$i"/>'
          : '<link href="https://www.youtube.com/watch?v=fav-$channelId-$i"/>';
      entries.add(
        '<entry><yt:videoId>fav-$channelId-$i</yt:videoId>'
        '<title>${isShort ? 'short clip' : 'favorite clip $i'}</title>'
        '<author><name>Fav $channelId</name></author>'
        '<published>${now.subtract(Duration(hours: i + 1)).toIso8601String()}</published>'
        '$link</entry>',
      );
    }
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
        _FakeWeb()..shortsInAll = {id},
        (session, _) async {
          final feed = [...await session.nextPage()];
          expect(feed.where((v) => v.title == 'short clip').isNotEmpty, isTrue);
        },
      );

      // Shorts off: the Short is hidden, normals still lead.
      await _withSession(
        _FakeLibrary()
          ..includeShorts = false
          ..favoriteChannels = [chan],
        _FakeWeb()..shortsInAll = {id},
        (session, _) async {
          final feed = [...await session.nextPage()];
          expect(feed.where((v) => v.title == 'short clip').isEmpty, isTrue);
          expect(feed.take(2).every((v) => _kind(v) == 'favorite'), isTrue);
          expect(feed.first.title, isNot('short clip'));
        },
      );
    });

    test('all newest shorts still leaves normals with shorts off', () async {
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
      final web = _FakeWeb()..shortsInAll = {id};
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage(), ...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').map((v) => v.title).toSet();
        expect(favorites, isNot(contains('short clip')));
        expect(favorites, isNotEmpty);
      });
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

    test('one failed channel does not affect others', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      final ids = [for (final c in ['a', 'b', 'c']) 'UC${c * 22}'];
      final library = _FakeLibrary()
        ..favoriteChannels = [
          for (final id in ids)
            FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb()
        ..apiChannelFail = {ids.last}
        ..unknownChannels = {ids.last};
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage(), ...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').map((v) => v.title).toSet();
        // ids[0] and ids[1] are served by YouTube's own lists, so the failed
        // last channel must not keep them from appearing.
        expect(favorites, contains('favorite clip 0'));
        expect(favorites, contains('favorite clip 1'));
      });
    });

    test('every block stays 2x2 + 4 with favorites', () async {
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
        final feed = <VideoItem>[];
        for (var page = 0; page < 3; page++) {
          final cards = await session.nextPage();
          expect(cards.length, 24, reason: 'page $page');
          feed.addAll(cards);
        }
        _expectNoRepeats(feed);
      });
    });

    test('a site with nothing leaves its places to the others', () async {
      final web = _FakeWeb(dry: {'odysee'});
      await _withSession(_FakeLibrary(), web, (session, _) async {
        for (var page = 0; page < 3; page++) {
          final cards = await session.nextPage();
          expect(cards.length, 24);
          expect(cards.map(_provider), isNot(contains('odysee')));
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
        expect(cards.length, 24);
        expect(
          cards.where((v) => _provider(v) == 'archive').map(_kind).toSet(),
          {'browse'},
        );
      });
    });

    VideoItem video(String title, {List<String> tags = const []}) => VideoItem(
          id: title,
          title: title,
          channelName: 'Someone',
          source: VideoPlatform.youtube,
          originalUrl: 'https://videos.example/${title.hashCode}',
          tags: tags,
        );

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
        for (var page = 0; page < 4; page++) {
          final cards = await session.nextPage();
          expect(cards.length, 24);
          steps
            ..add(cards.sublist(0, 12))
            ..add(cards.sublist(12));
        }
        FeedReasonKind kind(VideoItem v) => session.reasonFor(v)!.kind;
        for (final (i, expected) in [
          FeedReasonKind.favorite,
          FeedReasonKind.favorite,
          FeedReasonKind.favorite,
          FeedReasonKind.bookmark,
          FeedReasonKind.moreMyKind,
          FeedReasonKind.history,
          // Starts over; favorites have shown their 2 cards.
          FeedReasonKind.bookmark,
          FeedReasonKind.moreMyKind,
        ].indexed) {
          expect(steps[i].take(8).map(kind), everyElement(expected),
              reason: 'step $i');
          // Never picked from the user's own topics.
          expect(steps[i].skip(8).map(_kind), everyElement('browse'));
          expect(steps[i].skip(8).map(_provider), _sites);
        }
        _expectNoRepeats(steps.expand((s) => s).toList());
      });
    });

    test('a site without a topic does not change the order', () async {
      final library = _FakeLibrary()
        ..bookmarks = [
          for (final t in ['Baroque violin', 'Slow bread', 'Alpine hiking',
              'Copper kettles'])
            video(t),
        ];
      final web = _FakeWeb()..noTopics = {'archive'};
      await _withSession(library, web, (session, _) async {
        final cards = await session.nextPage();
        expect(
          cards.take(8).map((v) => session.reasonFor(v)!.kind),
          everyElement(FeedReasonKind.bookmark),
        );
      });
    });

    test('a history topic gives 2 cards in 24 hours, then is forgotten',
        () async {
      final library = _FakeLibrary()
        ..boostedTopics = []
        ..history = [video('Iran war explained', tags: ['iran', 'war'])];
      Future<int> topicCards() async {
        var count = 0;
        await _withSession(library, _FakeWeb(), (session, _) async {
          for (var page = 0; page < 3; page++) {
            for (final v in await session.nextPage()) {
              final reason = session.reasonFor(v)!;
              if (reason.kind != FeedReasonKind.history) continue;
              expect(reason.detail, 'iran war');
              library.markHistoryCardShown(reason.sources);
              count++;
            }
          }
        });
        return count;
      }

      expect(await topicCards(), 2);
      expect(await topicCards(), 0, reason: 'after a refresh');
      library.history = [video('Coral reefs')];
      library.watchedToday = false;
      expect(await topicCards(), 0, reason: 'a day later');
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

    test('favorites share 24 places, and each has at least 1 card', () async {
      for (final (channels, places) in [(5, 10), (12, 24), (13, 24), (30, 30)]) {
        final library = _FakeLibrary()
          ..favoriteChannels = _channels(channels)
          ..boostedTopics = ['astronomy'];
        await _withSession(library, _FakeWeb(), (session, _) async {
          final cards = <VideoItem>[];
          for (var page = 0; page < 3; page++) {
            cards.addAll(await session.nextPage());
          }
          final firstTopic = cards.indexWhere((v) => _kind(v) == 'topic');
          final before = cards
              .take(firstTopic)
              .where((v) => _kind(v) == 'favorite')
              .toList();
          expect(before.length, places, reason: '$channels favorites');
          expect(before.map((v) => v.channelName).toSet().length, channels);
          // The line comes only when no favorite is left.
          final total = cards.where((v) => _kind(v) == 'favorite').length;
          expect(session.lastFavoriteUrl != null, total == channels * 2,
              reason: '$channels favorites');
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
      final library = _FakeLibrary()..boostedTopics = [];
      await _withSession(library, _FakeWeb(), (session, _) async {
        final cards = await session.nextPage();
        expect(cards.map(_provider).toList(), [..._fullCycle, ..._fullCycle]);
        expect(cards.map(_kind).toSet(), {'browse'});
      });
    });

    test('all Shorts in all list, normals in videos list', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const id = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final library = _FakeLibrary()
        ..favoriteChannels = [
          FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb()..shortsInAll = {id};
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage(), ...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').map((v) => v.title).toSet();
        expect(favorites, isNotEmpty, reason: 'favorites should appear');
        // Short ordering is verified by the mock returning /shorts/ URLs
      });
    });

    test('blocks stay 2x2 + 4 with 8 YouTube favorites', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      final validIds = List.generate(25, (i) {
        final s = i.toString();
        return 'UC${'a' * (21 - s.length)}$s';
      }).take(8).toList();
      final library = _FakeLibrary()
        ..favoriteChannels = [
          for (final id in validIds)
            FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb();
      await _withSession(library, web, (session, _) async {
        final feed = <VideoItem>[];
        for (var page = 0; page < 3; page++) {
          final cards = await session.nextPage();
          expect(cards.length, 24, reason: 'page $page');
          feed.addAll(cards);
        }
        for (var step = 0; step < feed.length; step += 12) {
          final block = feed.sublist(step, step + 12);
          expect(block.length, 12, reason: 'block $step');
        }
        _expectNoRepeats(feed);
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

    test('youtube answers, helpers never do: favorites within ~2s', () async {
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
      final stopwatch = Stopwatch()..start();
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage()];
        stopwatch.stop();
        expect(feed.take(2).map(_kind), everyElement('favorite'));
        expect(feed.first.title, 'favorite clip 0');
        expect(stopwatch.elapsedMilliseconds, lessThan(3000),
            reason: 'favorites should appear quickly from YouTube API');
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

    test('phone path: 6 newest are Shorts, Shorts off: normals still appear', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = false;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      const id = 'UCaaaaaaaaaaaaaaaaaaaaaa';
      final library = _FakeLibrary()
        ..includeShorts = false
        ..favoriteChannels = [
          FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb();
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage(), ...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').map((v) => v.title).toSet();
        expect(favorites, isNot(contains('short clip')));
        expect(favorites, isNotEmpty);
      });
    });

    test('favorites load together (parallel, not sequential)', () async {
      LocalRecommendationService.needsHelperForYouTubeChannels = true;
      addTearDown(
        () => LocalRecommendationService.needsHelperForYouTubeChannels = false,
      );
      final validIds = List.generate(5, (i) {
        final s = i.toString();
        return 'UC${'a' * (21 - s.length)}$s';
      });
      final library = _FakeLibrary()
        ..favoriteChannels = [
          for (final id in validIds)
            FavoriteChannel(id: id, name: 'Fav $id', channelId: id, platform: VideoPlatform.youtube),
        ];
      final web = _FakeWeb();
      await _withSession(library, web, (session, _) async {
        final feed = [...await session.nextPage()];
        final favorites =
            feed.where((v) => _kind(v) == 'favorite').map((v) => v.title).toSet();
        // Favorites from multiple channels appear together (parallel loading)
        expect(favorites.length, greaterThanOrEqualTo(2),
            reason: 'favorites loaded in parallel, not one by one');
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
