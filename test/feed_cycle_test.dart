import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/models/video_item.dart';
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
  Set<String> disabled = {'twitch'};

  @override
  bool isProviderEnabled(String providerKey) => !disabled.contains(providerKey);
}

/// Fake providers. Titles carry the search text and page, so tests can see
/// which block and cursor a card came from.
class _FakeWeb {
  final Set<String> dry;
  final int videosPerPage;
  final List<String> calls = [];

  /// When set, YouTube search returns page 1 for every page.
  bool youTubeIgnoresPage = false;

  _FakeWeb({this.dry = const {}, this.videosPerPage = 30});

  Future<http.Response> handle(http.Request r) async {
    final host = r.url.host;
    final q = r.url.queryParameters;
    if (host == 'yewtu.be') {
      if (dry.contains('youtube')) return http.Response('[]', 200);
      if (r.url.path.endsWith('/trending')) return http.Response('[]', 200);
      final page = youTubeIgnoresPage ? 1 : int.parse(q['page']!);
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
    if (host == 'www.youtube.com' && r.url.path.contains('feeds')) {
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
        for (var i = 0; i < feed.length; i++) {
          expect(_kind(feed[i]), i % 12 < 8 ? 'browse' : 'topic');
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
      final archivePages = web.calls
          .where((c) => c.startsWith('archive|browse'))
          .map((c) => int.parse(c.split('|').last))
          .toList();
      expect(archivePages.length, greaterThan(2));
      expect(archivePages, [for (var i = 1; i <= archivePages.length; i++) i]);
      final peerTubeOffsets = web.calls
          .where((c) => c.startsWith('peertube|browse'))
          .map((c) => int.parse(c.split('|').last))
          .toList();
      expect(
        peerTubeOffsets,
        [for (var i = 0; i < peerTubeOffsets.length; i++) i * 30],
      );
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
        library.dislikedTopics = ['topic'];
        final cards = await session.nextPage();
        expect(cards, isNotEmpty);
        expect(cards.map(_provider), isNot(contains('archive')));
        expect(cards.map(_kind), isNot(contains('topic')));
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
