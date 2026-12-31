import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/ai_content_detector.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';
import 'package:usher_player/ui/widgets/native_stream_player.dart';
import 'package:usher_player/ui/widgets/privacy_yt_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // path_provider has no plugin in plain tests; fake its channel so the
  // library JSON persist does not blow up. Every test gets its own empty
  // folder so one test's saved library cannot leak into another test or run.
  String? _tempFolder;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  channel.setMockMethodCallHandler((call) async =>
      _tempFolder ?? Directory.systemTemp.path);

  setUp(() async {
    _tempFolder = Directory.systemTemp.createTempSync('usher_test_').path;
  });

  tearDown(() {
    try {
      Directory(_tempFolder!).deleteSync(recursive: true);
    } catch (_) {}
    _tempFolder = null;
  });

  group('Feed freshness & quoted search', () {
    test('favoriteChannelUploadLimit is capped at 2', () {
      expect(LocalRecommendationService.favoriteChannelUploadLimit, 2);
    });

    test('sortNewestFirst orders publishedAt descending with nulls last', () {
      final older = VideoItem(
        id: '1',
        title: 'Older',
        channelName: 'Ch',
        source: VideoPlatform.youtube,
        originalUrl: 'https://www.youtube.com/watch?v=1',
        publishedAt: DateTime.utc(2025, 1, 1),
      );
      final newest = VideoItem(
        id: '2',
        title: 'Newest',
        channelName: 'Ch',
        source: VideoPlatform.peertube,
        originalUrl: 'https://peertube.tv/w/2',
        publishedAt: DateTime.utc(2026, 6, 15),
      );
      const undated = VideoItem(
        id: '3',
        title: 'Undated',
        channelName: 'Ch',
        source: VideoPlatform.directStream,
        originalUrl: 'https://archive.org/details/sample-3',
      );

      final items = [undated, older, newest];
      LocalRecommendationService.sortNewestFirst(items);

      expect(items.map((e) => e.id).toList(), ['2', '1', '3']);
    });

    test('extractQuotedPhrases and filterByQuotedPhrases enforce exact phrases', () {
      final phrases = LocalRecommendationService.extractQuotedPhrases(
        '"quantum computing" documentary “open source”',
      );
      expect(phrases, ['quantum computing', 'open source']);

      const matchItem = VideoItem(
        id: 'a',
        title: 'Quantum   Computing Documentary',
        channelName: 'Science Lab',
        description: 'Built on open source simulators.',
        source: VideoPlatform.youtube,
        originalUrl: 'https://www.youtube.com/watch?v=a',
      );
      const partialItem = VideoItem(
        id: 'b',
        title: 'Quantum Mechanics and Computing',
        channelName: 'Science Lab',
        description: 'open source',
        source: VideoPlatform.youtube,
        originalUrl: 'https://www.youtube.com/watch?v=b',
      );

      final filtered = LocalRecommendationService.filterByQuotedPhrases(
        [matchItem, partialItem],
        phrases,
      );
      expect(filtered.map((e) => e.id).toList(), ['a']);
    });

    test('capPerChannelItems caps every channel globally to max 2', () {
      const feed = [
        VideoItem(
          id: '1',
          title: 'Video 1',
          channelName: 'Tech Lab',
          channelId: 'ch_tech',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=1',
        ),
        VideoItem(
          id: '2',
          title: 'Video 2',
          channelName: 'Tech Lab',
          channelId: 'ch_tech',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=2',
        ),
        VideoItem(
          id: '3',
          title: 'Video 3',
          channelName: 'Tech Lab',
          channelId: 'ch_tech',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=3',
        ),
        VideoItem(
          id: '4',
          title: 'PeerTube Video',
          channelName: 'Fediverse Creator',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/4',
        ),
      ];

      final capped = LocalRecommendationService.capPerChannelItems(
        feed,
        const [],
        maxPerChannel: 2,
      );
      expect(capped.map((e) => e.id).toList(), ['1', '2', '4']);
    });

    test('interleaveProviderBuckets prevents more than 2 consecutive items per provider',
        () {
      final items = [
        VideoItem(
          id: 'yt1',
          title: 'YT 1',
          channelName: 'A',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt1',
          publishedAt: DateTime.utc(2026, 12, 16, 10),
        ),
        VideoItem(
          id: 'yt2',
          title: 'YT 2',
          channelName: 'B',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt2',
          publishedAt: DateTime.utc(2026, 12, 16, 9),
        ),
        VideoItem(
          id: 'yt3',
          title: 'YT 3',
          channelName: 'C',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt3',
          publishedAt: DateTime.utc(2026, 12, 16, 8),
        ),
        VideoItem(
          id: 'pt1',
          title: 'PT 1',
          channelName: 'D',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/pt1',
          publishedAt: DateTime.utc(2026, 12, 15, 10),
        ),
        VideoItem(
          id: 'od1',
          title: 'OD 1',
          channelName: 'E',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/od1:1',
          publishedAt: DateTime.utc(2026, 12, 14, 10),
        ),
      ];

      final interleaved = LocalRecommendationService.interleaveProviderBuckets(
        items,
        maxConsecutivePerProvider: 2,
      );

      expect(interleaved.length, 5);
      // First two can be YouTube, 3rd must switch to another provider.
      expect(interleaved[0].source, VideoPlatform.youtube);
      expect(interleaved[1].source, VideoPlatform.youtube);
      expect(interleaved[2].source, isNot(VideoPlatform.youtube));
    });

    test(
        'interleaveProviderBuckets rotates strictly 2-by-2 across YouTube -> PeerTube -> Odysee -> Archive',
        () {
      final items = [
        for (int i = 1; i <= 3; i++)
          VideoItem(
            id: 'ia$i',
            title: 'IA $i',
            channelName: 'IACh$i',
            source: VideoPlatform.directStream,
            instanceHost: 'archive.org',
            originalUrl: 'https://archive.org/details/ia$i',
            publishedAt: DateTime.utc(2026, 12, 16, 15 - i),
          ),
        for (int i = 1; i <= 3; i++)
          VideoItem(
            id: 'od$i',
            title: 'OD $i',
            channelName: 'ODCh$i',
            source: VideoPlatform.odysee,
            originalUrl: 'https://odysee.com/od$i:$i',
            publishedAt: DateTime.utc(2026, 12, 16, 12 - i),
          ),
        for (int i = 1; i <= 3; i++)
          VideoItem(
            id: 'yt$i',
            title: 'YT $i',
            channelName: 'YTCh$i',
            source: VideoPlatform.youtube,
            originalUrl: 'https://www.youtube.com/watch?v=yt$i',
            publishedAt: DateTime.utc(2026, 12, 15, 10 - i),
          ),
        for (int i = 1; i <= 3; i++)
          VideoItem(
            id: 'pt$i',
            title: 'PT $i',
            channelName: 'PTCh$i',
            source: VideoPlatform.peertube,
            originalUrl: 'https://peertube.tv/w/pt$i',
            publishedAt: DateTime.utc(2026, 12, 14, 10 - i),
          ),
      ];

      final mixed = LocalRecommendationService.interleaveProviderBuckets(
        items,
        maxConsecutivePerProvider: 2,
      );

      expect(mixed.map((v) => v.id).toList(), [
        'yt1',
        'yt2',
        'pt1',
        'pt2',
        'od1',
        'od2',
        'ia1',
        'ia2',
        'yt3',
        'pt3',
        'od3',
        'ia3',
      ]);
    });

    test(
        'interleaveProviderBuckets places provider favorites at top of own bucket and skips dry providers seamlessly',
        () {
      final favorites = [
        FavoriteChannel(
          id: FavoriteChannel.buildId(
            platform: VideoPlatform.youtube,
            channelId: 'UC_FAV_YT',
          ),
          name: 'Fav YT',
          channelId: 'UC_FAV_YT',
          platform: VideoPlatform.youtube,
        ),
        FavoriteChannel(
          id: FavoriteChannel.buildId(
            platform: VideoPlatform.odysee,
            channelId: 'od_fav_claim',
          ),
          name: 'Fav Odysee',
          channelId: 'od_fav_claim',
          platform: VideoPlatform.odysee,
        ),
      ];

      final items = [
        // Newer non-favorite YouTube videos
        VideoItem(
          id: 'yt_new',
          title: 'YT Non-Fav Newest',
          channelName: 'Random YT',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_new',
          publishedAt: DateTime.utc(2026, 12, 16, 12),
        ),
        // Older ★ Favorite YouTube uploads (should sit at top of YouTube bucket)
        VideoItem(
          id: 'yt_fav_2',
          title: 'YT Fav Older',
          channelName: 'Fav YT',
          channelId: 'UC_FAV_YT',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_fav_2',
          publishedAt: DateTime.utc(2026, 12, 14, 10),
        ),
        VideoItem(
          id: 'yt_fav_1',
          title: 'YT Fav Newer',
          channelName: 'Fav YT',
          channelId: 'UC_FAV_YT',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_fav_1',
          publishedAt: DateTime.utc(2026, 12, 15, 10),
        ),
        // PeerTube has only 1 item (should emit 1 and move straight to Odysee)
        VideoItem(
          id: 'pt_only',
          title: 'PT Only',
          channelName: 'PT Ch',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/pt_only',
          publishedAt: DateTime.utc(2026, 12, 16, 11),
        ),
        // Odysee has 1 favorite + 2 non-favorites
        VideoItem(
          id: 'od_new',
          title: 'OD Non-Fav Newest',
          channelName: 'Random OD',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/od_new:1',
          publishedAt: DateTime.utc(2026, 12, 16, 10),
        ),
        VideoItem(
          id: 'od_fav_1',
          title: 'OD Fav',
          channelName: 'Fav Odysee',
          channelId: 'od_fav_claim',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/od_fav_1:1',
          publishedAt: DateTime.utc(2026, 12, 10, 10),
        ),
        VideoItem(
          id: 'od_old',
          title: 'OD Non-Fav Older',
          channelName: 'Random OD 2',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/od_old:2',
          publishedAt: DateTime.utc(2026, 12, 9, 10),
        ),
        // Archive has 0 items (dry provider — skipped seamlessly)
      ];

      final mixed = LocalRecommendationService.interleaveProviderBuckets(
        items,
        maxConsecutivePerProvider: 2,
        favorites: favorites,
      );

      expect(mixed.map((v) => v.id).toList(), [
        'yt_fav_1',
        'yt_fav_2',
        'pt_only',
        'od_fav_1',
        'od_new',
        'yt_new',
        'od_old',
      ]);
    });

    test('capPerChannelItems respects existingItems across Load More pages',
        () {
      final favorites = [
        FavoriteChannel(
          id: FavoriteChannel.buildId(
            platform: VideoPlatform.youtube,
            channelId: 'UC_FAV',
          ),
          name: 'Fav Channel',
          channelId: 'UC_FAV',
          platform: VideoPlatform.youtube,
        ),
      ];

      const page1 = [
        VideoItem(
          id: '1',
          title: 'Fav Upload 1',
          channelName: 'Fav Channel',
          channelId: 'UC_FAV',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=1',
        ),
        VideoItem(
          id: '2',
          title: 'Fav Upload 2',
          channelName: 'Fav Channel',
          channelId: 'UC_FAV',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=2',
        ),
      ];

      const page2 = [
        VideoItem(
          id: '3',
          title: 'Fav Search Hit 3 (must be capped)',
          channelName: 'Fav Channel',
          channelId: 'UC_FAV',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=3',
        ),
        VideoItem(
          id: '4',
          title: 'Other Creator Page 2',
          channelName: 'Other Creator',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=4',
        ),
      ];

      final cappedPage2 = LocalRecommendationService.capPerChannelItems(
        page2,
        favorites,
        maxPerChannel: 2,
        existingItems: page1,
      );

      expect(cappedPage2.map((v) => v.id).toList(), ['4']);
    });

    test('BlockedChannel round-trips through JSON cleanly', () {
      final blocked = BlockedChannel(
        id: BlockedChannel.buildId(
          platform: VideoPlatform.youtube,
          channelId: 'UC_BLOCK',
          name: 'Blocked Creator',
        ),
        name: 'Blocked Creator',
        channelId: 'UC_BLOCK',
        platform: VideoPlatform.youtube,
      );

      final parsed = BlockedChannel.fromJson(blocked.toJson());
      expect(parsed.id, blocked.id);
      expect(parsed.name, 'Blocked Creator');
      expect(parsed.channelId, 'UC_BLOCK');
      expect(parsed.platform, VideoPlatform.youtube);
    });
  });

  group('Possible AI content (v0.42)', () {
    String? why(String title, {String? description, List<String> tags = const []}) =>
        AiContentDetector.reason(
            title: title, description: description, tags: tags);

    test("PeerTube's four answers from the creator", () {
      bool? said(int id, String label) => AiContentDetector.declaration({
            'aiUsage': {'id': id, 'label': label},
          });
      expect(said(1, 'Not specified'), isNull);
      expect(said(2, 'No AI-generated content'), isFalse);
      expect(said(3, 'Contains AI-generated content'), isTrue);
      expect(said(4, 'AI-generated'), isTrue);
      expect(AiContentDetector.declaration({}), isNull);
    });

    VideoItem peerTube(int aiUsage, {String name = 'Nature Timelapse'}) =>
        VideoItem.fromPeerTubeJson(
          {
            'uuid': 'abc-123',
            'name': name,
            'duration': 45,
            'publishedAt': '2026-12-01T10:00:00.000Z',
            'aiUsage': {'id': aiUsage, 'label': 'x'},
            'channel': {'displayName': 'Creator'},
          },
          instanceHost: 'peertube.tv',
        );

    test('an ordinary PeerTube video has no label', () {
      final item = peerTube(1, name: "Why Spillway Gates Don't Rust Out");
      expect(AiContentDetector.reasonFor(item), isNull);
      expect(item.duration, const Duration(seconds: 45));
      expect(item.durationSeconds, 45);
      expect(item.publishedAt, isNotNull);
    });

    test("the creator's word comes first, also after a save", () {
      final yes = VideoItem.fromJson(peerTube(4).toJson());
      expect(AiContentDetector.reasonFor(yes), AiContentDetector.declaredReason);
      final no = VideoItem.fromJson(
          peerTube(2, name: 'AI generated look, painted by hand').toJson());
      expect(AiContentDetector.reasonFor(no), isNull);
    });

    test('a label saved by an older version is not believed', () {
      final json = peerTube(1).toJson()..['isPossibleAi'] = true;
      expect(AiContentDetector.reasonFor(VideoItem.fromJson(json)), isNull);
    });

    test('clear words in the title or tags', () {
      for (final title in const [
        'AI generated short film',
        'AI-generated fantasy trailer',
        'AI generated documentary on Rome',
        'Made with AI',
        'A dream, created entirely with artificial intelligence',
        'The last city, made with Sora 2',
        'Animated with Kling',
        'Voiced by ElevenLabs',
        'Cool video #aivideo',
      ]) {
        expect(why(title), startsWith('Found in its title'), reason: title);
      }
      expect(why('Ocean', tags: ['sea', '#AI-Generated']),
          'Found in its tags: “#AI-Generated”.');
    });

    test('the name of a tool, or a word with another sense, is not enough', () {
      for (final title in const [
        'Sora plays the piano',
        'Veo a mi familia',
        'Paris runway show 2026',
        'Synthetic oil or mineral oil',
        'Luma Arcade walk',
        'Pika pika Pikachu',
        'Kling and Klang',
        'Made with love',
        'Not AI generated: real footage of the storm',
        'Made with AI subtitles',
      ]) {
        expect(why(title), isNull, reason: title);
      }
      expect(why('A walk', tags: ['ai', 'sora', 'synthetic', 'runway']), isNull);
    });

    test('a show, an interview or the news about AI', () {
      for (final title in const [
        'Interview: the artist who fears AI generated art',
        'How to spot AI-generated videos',
        'Evening news: a deepfake of the president',
        'AI generated music explained',
        'Debate: films made with AI',
        'Documentary: Real Artists Fighting AI Generated Art',
      ]) {
        expect(why(title, tags: ['ai generated', 'ai video']), isNull,
            reason: title);
      }
    });

    test('a description counts only when it is about the video itself', () {
      for (final text in const [
        'This video was made with AI.',
        'This video is AI-generated.',
        'This short film was created entirely with Midjourney and Kling.',
        'Warning. Contains AI-generated images.',
        'Hello\nDisclaimer: AI-generated content',
        'Created entirely with Runway ML.',
        'Visuals made using Midjourney and Luma.',
        'Voiced with ElevenLabs, animated with Pika.',
        'All songs on this mix were generated by AI.',
        'A story of the sea. Animated with Kling 2',
      ]) {
        expect(why('A walk', description: text),
            startsWith('Found in its description'), reason: text);
      }
      for (final text in const [
        'We talk with a lawyer about AI-generated films and deepfakes.',
        'This video explains how pictures are made with AI.',
        'This video is not AI-generated.',
        'This video was made with AI subtitles.',
        'My tools: Midjourney, ElevenLabs, Runway.',
        'Images generated by AI are everywhere.',
        'Music made with AI worries many artists.',
        'Made with love in Paris.',
      ]) {
        expect(why('A walk', description: text), isNull, reason: text);
      }
    });
  });

  group('Player routing', () {
    test('Dailymotion URLs parse to VideoPlatform.unknown (unsupported)', () {
      final fullRoute =
          PlayerRouter.parseUrl('https://www.dailymotion.com/video/x8abcde');
      expect(fullRoute.platform, VideoPlatform.unknown);
      expect(fullRoute.videoId, isEmpty);

      final shortRoute = PlayerRouter.parseUrl('https://dai.ly/x8abcde');
      expect(shortRoute.platform, VideoPlatform.unknown);
      expect(shortRoute.videoId, isEmpty);
    });

    test('Odysee and lbry:// URLs parse cleanly into VideoPlatform.odysee', () {
      final channelRoute = PlayerRouter.parseUrl(
        'https://odysee.com/@Veritasium:a/quantum-demo:4f8e9b?r=track123&t=45',
      );
      expect(channelRoute.platform, VideoPlatform.odysee);
      expect(channelRoute.claimName, 'quantum-demo');
      expect(channelRoute.claimId, '4f8e9b');
      expect(channelRoute.originalUrl, 'https://odysee.com/quantum-demo:4f8e9b');

      final directRoute = PlayerRouter.parseUrl(
        'https://odysee.com/open-source-film:abcdef1234?r=abc',
      );
      expect(directRoute.platform, VideoPlatform.odysee);
      expect(directRoute.claimName, 'open-source-film');
      expect(directRoute.claimId, 'abcdef1234');
      expect(
        directRoute.originalUrl,
        'https://odysee.com/open-source-film:abcdef1234',
      );

      final embedRoute = PlayerRouter.parseUrl(
        'https://odysee.com/\$/embed/open-source-film/abcdef1234?r=xyz',
      );
      expect(embedRoute.platform, VideoPlatform.odysee);
      expect(embedRoute.claimName, 'open-source-film');
      expect(embedRoute.claimId, 'abcdef1234');

      final lbryRoute = PlayerRouter.parseUrl(
        'lbry://@Creator#1/my-video#99aa88bb?r=track',
      );
      expect(lbryRoute.platform, VideoPlatform.odysee);
      expect(lbryRoute.claimName, 'my-video');
      expect(lbryRoute.claimId, '99aa88bb');
      expect(lbryRoute.originalUrl, 'https://odysee.com/my-video:99aa88bb');
    });

    test('VideoItem.fromOdyseeJson maps Odysee claim metadata cleanly', () {
      final item = VideoItem.fromOdyseeJson({
        'claim_id': '0123456789abcdef0123456789abcdef01234567',
        'name': 'linux-kernel-talk',
        'timestamp': 1765000000,
        'value': {
          'title': 'Linux Kernel Deep Dive',
          'description': 'A technical walkthrough.',
          'release_time': '1766000000',
          'thumbnail': {'url': 'https://thumbs.odycdn.com/thumb.webp'},
          'video': {'duration': 930},
          'tags': ['linux', 'opensource'],
        },
        'signing_channel': {
          'claim_id': 'fedcba9876543210fedcba9876543210fedcba98',
          'name': '@LinuxChannel',
          'value': {'title': 'Linux Channel'},
        },
      });

      expect(item.source, VideoPlatform.odysee);
      expect(item.title, 'Linux Kernel Deep Dive');
      expect(item.channelName, 'Linux Channel');
      expect(item.channelId, 'fedcba9876543210fedcba9876543210fedcba98');
      expect(item.durationSeconds, 930);
      expect(
        item.publishedAt,
        DateTime.fromMillisecondsSinceEpoch(1766000000 * 1000, isUtc: true),
      );
      expect(item.thumbnailUrl, 'https://thumbs.odycdn.com/thumb.webp');
      expect(
        item.originalUrl,
        'https://odysee.com/linux-kernel-talk:0123456789abcdef0123456789abcdef01234567',
      );
      expect(
        item.streamUrl,
        'https://odysee.com/\$/embed/linux-kernel-talk:0123456789abcdef0123456789abcdef01234567',
      );
    });

    test('Twitch channel, mobile, video, and clip URLs parse cleanly', () {
      final chRoute = PlayerRouter.parseUrl('https://www.twitch.tv/NASA');
      expect(chRoute.platform, VideoPlatform.twitch);
      expect(chRoute.twitchType, TwitchRouteType.channel);
      expect(chRoute.videoId, 'nasa');
      expect(chRoute.originalUrl, 'https://www.twitch.tv/nasa');

      final mobileRoute = PlayerRouter.parseUrl('https://m.twitch.tv/shroud');
      expect(mobileRoute.platform, VideoPlatform.twitch);
      expect(mobileRoute.twitchType, TwitchRouteType.channel);
      expect(mobileRoute.videoId, 'shroud');

      final vodRoute =
          PlayerRouter.parseUrl('https://twitch.tv/videos/1234567890?t=01h02m');
      expect(vodRoute.platform, VideoPlatform.twitch);
      expect(vodRoute.twitchType, TwitchRouteType.video);
      expect(vodRoute.videoId, '1234567890');
      expect(vodRoute.originalUrl, 'https://www.twitch.tv/videos/1234567890');

      final clipRoute = PlayerRouter.parseUrl(
        'https://clips.twitch.tv/AwesomeClipSlug123',
      );
      expect(clipRoute.platform, VideoPlatform.twitch);
      expect(clipRoute.twitchType, TwitchRouteType.clip);
      expect(clipRoute.videoId, 'AwesomeClipSlug123');
      expect(
        clipRoute.originalUrl,
        'https://clips.twitch.tv/AwesomeClipSlug123',
      );
    });

    test('LocalLibrary.defaultEnabledProviders defaults twitch to false (opt-in) and excludes dailymotion',
        () {
      expect(LocalLibrary.defaultEnabledProviders['twitch'], isFalse);
      expect(LocalLibrary.defaultEnabledProviders['youtube'], isTrue);
      expect(LocalLibrary.defaultEnabledProviders['peertube'], isTrue);
      expect(LocalLibrary.defaultEnabledProviders['odysee'], isTrue);
      expect(LocalLibrary.defaultEnabledProviders['archive'], isTrue);
      expect(LocalLibrary.defaultEnabledProviders.containsKey('dailymotion'), isFalse);
      expect(LocalLibrary().isProviderEnabled('dailymotion'), isFalse);
    });

    test('LocalRecommendationService.isShortVideo identifies <= 60s and /shorts/ URLs',
        () {
      const shortByDuration = VideoItem(
        id: 's1',
        title: 'Quick Clip',
        channelName: 'Ch',
        source: VideoPlatform.youtube,
        originalUrl: 'https://www.youtube.com/watch?v=abc12345678',
        duration: Duration(seconds: 60),
      );
      const shortByUrl = VideoItem(
        id: 's2',
        title: 'Vertical Clip',
        channelName: 'Ch',
        source: VideoPlatform.youtube,
        originalUrl: 'https://www.youtube.com/shorts/abc12345678',
      );
      const regularVideo = VideoItem(
        id: 'r1',
        title: 'Full Episode',
        channelName: 'Ch',
        source: VideoPlatform.youtube,
        originalUrl: 'https://www.youtube.com/watch?v=xyz12345678',
        duration: Duration(seconds: 61),
      );
      const unknownDuration = VideoItem(
        id: 'r2',
        title: 'Undated Video',
        channelName: 'Ch',
        source: VideoPlatform.peertube,
        originalUrl: 'https://peertube.tv/w/abc',
      );

      expect(LocalRecommendationService.isShortVideo(shortByDuration), isTrue);
      expect(LocalRecommendationService.isShortVideo(shortByUrl), isTrue);
      expect(LocalRecommendationService.isShortVideo(regularVideo), isFalse);
      expect(LocalRecommendationService.isShortVideo(unknownDuration), isFalse);
    });
  });

  group('Cold-start seed & Auto-CC preferences', () {
    test('LocalLibrary defaults autoCaptionsEnabled and buzzSeedEnabled to true',
        () {
      final library = LocalLibrary();
      expect(library.autoCaptionsEnabled, isTrue);
      expect(library.buzzSeedEnabled, isTrue);
      expect(library.starterBannerDismissed, isFalse);
      expect(library.effectiveInteractionCount, 0);
    });

    test('LocalLibrary JSON export includes autoCaptionsEnabled and buzzSeedEnabled',
        () {
      final library = LocalLibrary();
      final exported = library.exportToJsonString();
      expect(exported, contains('"autoCaptionsEnabled": true'));
      expect(exported, contains('"buzzSeedEnabled": true'));
      expect(exported, contains('"starterBannerDismissed": false'));
    });

    test('LocalRecommendationService.hasLocalTasteSignals is false on fresh library and retires after 3 explicit interactions',
        () async {
      final library = LocalLibrary();
      final service = LocalRecommendationService(library: library);
      expect(service.hasLocalTasteSignals, isFalse);

      // 3 explicit dislike/block interactions retire cold-start quickly
      await library.dislikeTopics(['clickbait']);
      await library.dislikeTopics(['gossip']);
      await library.blockChannel(
        BlockedChannel(
          id: BlockedChannel.buildId(
            platform: VideoPlatform.youtube,
            name: 'SpamCh',
          ),
          name: 'SpamCh',
          platform: VideoPlatform.youtube,
        ),
      );
      expect(library.effectiveInteractionCount, greaterThanOrEqualTo(3));
      expect(service.hasLocalTasteSignals, isTrue);
    });

    test('buildColdStartQueryPlan enforces exact News -> Sports -> Science -> Trailers 2026 order',
        () {
      final enPresetPlan = LocalRecommendationService.buildColdStartQueryPlan(
        lang: 'en',
        buzzSeedEnabled: false,
        buzzKeywords: const ['summit', 'climate'],
      );
      expect(enPresetPlan.length, 4);
      expect(enPresetPlan[0].query, contains('CNN International'));
      expect(enPresetPlan[0].query, contains('BBC'));
      expect(enPresetPlan[0].query, contains('PBS'));
      expect(enPresetPlan[0].query, isNot(contains('summit')));
      expect(enPresetPlan[0].sortByDate, isTrue);
      expect(enPresetPlan[1].query, 'sports highlights');
      expect(enPresetPlan[2].query, 'science documentary');
      expect(enPresetPlan[3].query, 'official trailer 2026');
      expect(enPresetPlan[3].sortByDate, isTrue);

      final frBuzzPlan = LocalRecommendationService.buildColdStartQueryPlan(
        lang: 'fr',
        buzzSeedEnabled: true,
        buzzKeywords: const ['europe', 'climat'],
      );
      expect(frBuzzPlan[0].query, contains('France 24'));
      expect(frBuzzPlan[0].query, contains('europe climat'));
      expect(frBuzzPlan[3].query, 'bande annonce officielle 2026');
      expect(frBuzzPlan[3].sortByDate, isTrue);
    });

    test('PrivacyYtPlayer.buildCaptionQueryParams and NativeStreamPlayer.selectPreferredSubtitleUrl respect autoCaptions & phone language',
        () {
      expect(
        PrivacyYtPlayer.buildCaptionQueryParams(
          autoCaptions: false,
          languageCode: 'fr',
        ),
        isEmpty,
      );
      expect(
        PrivacyYtPlayer.buildCaptionQueryParams(
          autoCaptions: true,
          languageCode: 'fr',
        ),
        '&cc_load_policy=1&hl=fr&cc_lang_pref=fr',
      );
      expect(
        PrivacyYtPlayer.buildCaptionQueryParams(
          autoCaptions: true,
          languageCode: 'und',
        ),
        '&cc_load_policy=1&hl=en&cc_lang_pref=en',
      );

      const tracks = [
        'https://archive.org/download/film/film.spa.srt',
        'https://archive.org/download/film/film.fra.vtt',
      ];
      expect(
        NativeStreamPlayer.selectPreferredSubtitleUrl(
          tracks,
          languageCode: 'fr',
        ),
        'https://archive.org/download/film/film.fra.vtt',
      );
      // Falls back to first available track when device language has no exact match
      expect(
        NativeStreamPlayer.selectPreferredSubtitleUrl(
          tracks,
          languageCode: 'ja',
        ),
        'https://archive.org/download/film/film.spa.srt',
      );
    });

    test('fetchFeed skips Twitch queries unless enabledProviders[twitch] is true AND favoriteChannels has a Twitch channel',
        () async {
      final library = LocalLibrary();
      final service = LocalRecommendationService(library: library);

      // Default: twitch disabled, 0 favorites
      expect(await service.fetchFeed(platformFilter: 'twitch'), isEmpty);

      // Twitch enabled, still 0 Twitch favorites -> skipped
      await library.setProviderEnabled('twitch', true);
      expect(await service.fetchFeed(platformFilter: 'twitch'), isEmpty);
    });
  });

  group('Feed balance lock & clean topic filtering', () {
    test(
        'capPerChannelItems normalizes channel keys across mirrors, @handles, and missing IDs',
        () {
      const feed = [
        VideoItem(
          id: '1',
          title: 'Video 1',
          channelName: '@Veritasium',
          channelId: 'UC_VERITASIUM',
          instanceHost: 'inv.nadeko.net',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=1',
        ),
        VideoItem(
          id: '2',
          title: 'Video 2',
          channelName: '  veritasium  ',
          instanceHost: 'pipedapi.kavin.rocks',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=2',
        ),
        VideoItem(
          id: '3',
          title: 'Video 3 (must be capped)',
          channelName: 'Veritasium',
          channelId: 'UC_VERITASIUM',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=3',
        ),
        VideoItem(
          id: '4',
          title: 'PeerTube Host A',
          channelName: 'Creator',
          channelId: 'creator@peertube.tv',
          instanceHost: 'peertube.tv',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/4',
        ),
      ];

      final capped = LocalRecommendationService.capPerChannelItems(
        feed,
        const [],
        maxPerChannel: 2,
      );
      expect(capped.map((e) => e.id).toList(), ['1', '2', '4']);
    });

    test(
        'extractTopicKeywordsForVideo and deriveQueryFromHistory strip fragments/pronouns and suppress disliked/blocked conflicts',
        () async {
      final library = LocalLibrary();
      await library.dislikeTopics(['quantum']);
      await library.blockChannel(
        BlockedChannel(
          id: BlockedChannel.buildId(
            platform: VideoPlatform.youtube,
            channelId: 'UC_BLOCKED',
            name: 'BlockedCreator',
          ),
          name: 'BlockedCreator',
          channelId: 'UC_BLOCKED',
          platform: VideoPlatform.youtube,
        ),
      );
      await library.boostTopics([
        'the',
        'you',
        'don',
        'blockedcreator',
        'fusion',
      ]);

      final service = LocalRecommendationService(library: library);
      const video = VideoItem(
        id: 'v1',
        title: "Why you don't know myself @HostName about quantum astrophysics",
        channelName: 'ScienceHost',
        source: VideoPlatform.youtube,
        originalUrl: 'https://www.youtube.com/watch?v=v1',
      );

      final keywords = service.extractTopicKeywordsForVideo(video);
      expect(keywords, ['astrophysics']);

      final query = service.deriveQueryFromHistory();
      expect(query, 'fusion');
    });

    test('capPerProviderItems caps cold-start viewport items per provider', () {
      final items = <VideoItem>[
        for (int i = 0; i < 4; i++)
          VideoItem(
            id: 'yt_$i',
            title: 'YT $i',
            channelName: 'YT Ch $i',
            source: VideoPlatform.youtube,
            originalUrl: 'https://www.youtube.com/watch?v=yt$i',
          ),
        for (int i = 0; i < 4; i++)
          VideoItem(
            id: 'od_$i',
            title: 'Odysee $i',
            channelName: 'Odysee Ch $i',
            source: VideoPlatform.odysee,
            originalUrl: 'https://odysee.com/@ch$i/v$i',
          ),
      ];

      final capped = LocalRecommendationService.capPerProviderItems(
        items,
        maxPerProvider: 2,
      );
      expect(capped.where((e) => e.source == VideoPlatform.youtube).length, 2);
      expect(capped.where((e) => e.source == VideoPlatform.odysee).length, 2);
    });

    test('VideoItem.sanitizeTitle strips raw URLs from card titles', () {
      expect(
        VideoItem.sanitizeTitle('Science Talk https://youtu.be/abc123'),
        'Science Talk',
      );
      expect(
        VideoItem.sanitizeTitle(
          'https://www.youtube.com/watch?v=abc123',
          fallbackChannel: 'PBS',
        ),
        'PBS Video',
      );
    });

    test(
        'enforceMaxConsecutivePerProvider caps runs to 2 and resumes capped provider after another emits',
        () {
      const items = [
        VideoItem(
          id: 'yt1',
          title: 'YT 1',
          channelName: 'A',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt1',
        ),
        VideoItem(
          id: 'yt2',
          title: 'YT 2',
          channelName: 'B',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt2',
        ),
        VideoItem(
          id: 'yt3',
          title: 'YT 3',
          channelName: 'C',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt3',
        ),
        VideoItem(
          id: 'pt1',
          title: 'PT 1',
          channelName: 'D',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/pt1',
        ),
        VideoItem(
          id: 'od1',
          title: 'OD 1',
          channelName: 'E',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/@e/od1',
        ),
      ];

      final balanced =
          LocalRecommendationService.enforceMaxConsecutivePerProvider(
        items,
        maxConsecutivePerProvider: 2,
      );
      expect(balanced.map((e) => e.id).toList(), ['yt1', 'yt2', 'pt1', 'yt3', 'od1']);
    });

    test(
        'extra ★ Favorites on one provider roll into next 2x2 cycles on All without pushing out other providers',
        () {
      final favorites = [
        for (final ch in ['A', 'B', 'C'])
          FavoriteChannel(
            id: FavoriteChannel.buildId(
              platform: VideoPlatform.youtube,
              channelId: 'UC_FAV_$ch',
            ),
            name: 'Fav $ch',
            channelId: 'UC_FAV_$ch',
            platform: VideoPlatform.youtube,
          ),
      ];

      final items = <VideoItem>[
        // 3 starred YouTube channels x 2 uploads = 6 YouTube favorite uploads
        VideoItem(
          id: 'yt_favA_1',
          title: 'YT Fav A 1',
          channelName: 'Fav A',
          channelId: 'UC_FAV_A',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_favA_1',
          publishedAt: DateTime.utc(2026, 12, 20, 12),
        ),
        VideoItem(
          id: 'yt_favA_2',
          title: 'YT Fav A 2',
          channelName: 'Fav A',
          channelId: 'UC_FAV_A',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_favA_2',
          publishedAt: DateTime.utc(2026, 12, 19, 12),
        ),
        VideoItem(
          id: 'yt_favB_1',
          title: 'YT Fav B 1',
          channelName: 'Fav B',
          channelId: 'UC_FAV_B',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_favB_1',
          publishedAt: DateTime.utc(2026, 12, 20, 11),
        ),
        VideoItem(
          id: 'yt_favB_2',
          title: 'YT Fav B 2',
          channelName: 'Fav B',
          channelId: 'UC_FAV_B',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_favB_2',
          publishedAt: DateTime.utc(2026, 12, 19, 11),
        ),
        VideoItem(
          id: 'yt_favC_1',
          title: 'YT Fav C 1',
          channelName: 'Fav C',
          channelId: 'UC_FAV_C',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_favC_1',
          publishedAt: DateTime.utc(2026, 12, 20, 10),
        ),
        VideoItem(
          id: 'yt_favC_2',
          title: 'YT Fav C 2',
          channelName: 'Fav C',
          channelId: 'UC_FAV_C',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_favC_2',
          publishedAt: DateTime.utc(2026, 12, 19, 10),
        ),
        // General YouTube discovery (newer timestamp than favorites, must still sit below YT favorites)
        VideoItem(
          id: 'yt_disc_1',
          title: 'YT Disc 1',
          channelName: 'YT Disc Ch 1',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=yt_disc_1',
          publishedAt: DateTime.utc(2026, 12, 21, 15),
        ),
        for (int i = 1; i <= 4; i++)
          VideoItem(
            id: 'pt_$i',
            title: 'PT $i',
            channelName: 'PT Ch $i',
            source: VideoPlatform.peertube,
            originalUrl: 'https://peertube.tv/w/pt_$i',
            publishedAt: DateTime.utc(2026, 12, 20, 10 - i),
          ),
        for (int i = 1; i <= 4; i++)
          VideoItem(
            id: 'od_$i',
            title: 'OD $i',
            channelName: 'OD Ch $i',
            source: VideoPlatform.odysee,
            originalUrl: 'https://odysee.com/od_$i:$i',
            publishedAt: DateTime.utc(2026, 12, 20, 10 - i),
          ),
        for (int i = 1; i <= 4; i++)
          VideoItem(
            id: 'ia_$i',
            title: 'IA $i',
            channelName: 'IA Ch $i',
            source: VideoPlatform.directStream,
            instanceHost: 'archive.org',
            originalUrl: 'https://archive.org/details/ia_$i',
            publishedAt: DateTime.utc(2026, 12, 20, 10 - i),
          ),
      ];

      // 1. Merged "All" feed: strict 2x2 rotation across all 4 default providers
      final allMerged = LocalRecommendationService.interleaveProviderBuckets(
        items,
        maxConsecutivePerProvider: 2,
        favorites: favorites,
      );
      expect(
        allMerged.take(16).map((e) => e.id).toList(),
        [
          // Cycle 1
          'yt_favA_1',
          'yt_favB_1',
          'pt_1',
          'pt_2',
          'od_1',
          'od_2',
          'ia_1',
          'ia_2',
          // Cycle 2 (extra YT favorites roll into cycle 2 ahead of yt_disc_1)
          'yt_favC_1',
          'yt_favA_2',
          'pt_3',
          'pt_4',
          'od_3',
          'od_4',
          'ia_3',
          'ia_4',
        ],
      );
      // Remaining YT favorites still precede yt_disc_1
      expect(
        allMerged.skip(16).map((e) => e.id).toList(),
        ['yt_favB_2', 'yt_favC_2', 'yt_disc_1'],
      );

      // 2. Single-provider YouTube chip: all YT favorites interleaved round-robin at top before discovery
      final ytOnly = items
          .where((e) => e.source == VideoPlatform.youtube)
          .toList();
      final singleChip = LocalRecommendationService.interleaveProviderBuckets(
        ytOnly,
        maxConsecutivePerProvider: 2,
        favorites: favorites,
      );
      expect(
        singleChip.map((e) => e.id).toList(),
        [
          'yt_favA_1',
          'yt_favB_1',
          'yt_favC_1',
          'yt_favA_2',
          'yt_favB_2',
          'yt_favC_2',
          'yt_disc_1',
        ],
      );
    });
  });
}
