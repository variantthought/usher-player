import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';

/// A mirror from the service's second group, tried after `yewtu.be`.
const backupMirror = 'inv.perditum.com';

/// Fake providers. Titles carry the search text and page, so tests can see
/// which block and cursor a card came from.
class FakeWeb {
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

  FakeWeb({this.dry = const {}, this.videosPerPage = 30});

  Future<http.Response> handle(http.Request r) async {
    final host = r.url.host;
    final q = r.url.queryParameters;
    if (host == 'yewtu.be' || (hasBackupMirror && host == backupMirror)) {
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

/// [count] ★ Favorite YouTube channels.
List<FavoriteChannel> youTubeChannels(int count) => [
      for (var i = 0; i < count; i++)
        FavoriteChannel(
          id: 'fav$i',
          name: 'Fav UC${'$i'.padLeft(22, 'a')}',
          channelId: 'UC${'$i'.padLeft(22, 'a')}',
          platform: VideoPlatform.youtube,
        ),
    ];
