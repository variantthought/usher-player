import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/ai_content_detector.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';
import 'package:usher_player/ui/widgets/native_stream_player.dart';
import 'package:usher_player/ui/widgets/privacy_yt_player.dart';

void main() {
  group('Feed freshness & quoted search', () {
    test('favoriteChannelUploadLimit is capped at 2', () {
      expect(LocalRecommendationService.favoriteChannelUploadLimit, 2);
    });

    test('capFavoriteChannelItems prevents any favorite channel from exceeding 2 items total',
        () {
      final favorites = [
        FavoriteChannel(
          id: FavoriteChannel.buildId(
            platform: VideoPlatform.youtube,
            channelId: 'UC_JAKE_BROE',
          ),
          name: 'Jake Broe',
          channelId: 'UC_JAKE_BROE',
          platform: VideoPlatform.youtube,
        ),
      ];

      final feed = [
        const VideoItem(
          id: '1',
          title: 'RSS Upload 1',
          channelName: 'Jake Broe',
          channelId: 'UC_JAKE_BROE',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=1',
        ),
        const VideoItem(
          id: '2',
          title: 'RSS Upload 2',
          channelName: 'Jake Broe',
          channelId: 'UC_JAKE_BROE',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=2',
        ),
        const VideoItem(
          id: '3',
          title: 'Search Flood 3 (matched by name)',
          channelName: 'Jake Broe',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=3',
        ),
        const VideoItem(
          id: '4',
          title: 'Search Flood 4 (matched by channelId)',
          channelName: 'Jake Broe',
          channelId: 'UC_JAKE_BROE',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=4',
        ),
        const VideoItem(
          id: '5',
          title: 'Other Channel Video',
          channelName: 'Other Creator',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=5',
        ),
      ];

      final capped = LocalRecommendationService.capFavoriteChannelItems(
        feed,
        favorites,
      );
      expect(capped.map((e) => e.id).toList(), ['1', '2', '5']);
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

  group('AI content detection', () {
    test('detects PeerTube VideoAIUsageSet structured metadata', () {
      expect(
        AiContentDetector.hasPeerTubeAiUsage({
          'VideoAIUsageSet': ['generated'],
        }),
        isTrue,
      );
      expect(
        AiContentDetector.hasPeerTubeAiUsage({
          'aiUsage': {'id': 2, 'label': 'AI generated'},
        }),
        isTrue,
      );
      expect(
        AiContentDetector.hasPeerTubeAiUsage({
          'aiUsage': {'id': 0, 'label': 'None'},
        }),
        isFalse,
      );
      expect(
        AiContentDetector.hasPeerTubeAiUsage({
          'videoAIUsageSet': 'none',
        }),
        isFalse,
      );
    });

    test('detects explicit AI keywords without substring false positives', () {
      for (final kw in const [
        'AI generated short film',
        'AI-generated documentary',
        'Made with AI tools',
        'Synthetic actor test',
        'Made with Sora 2',
        'Veo 3 cinematic demo',
        'Midjourney concept trailer',
        'Runway Gen-3 test',
        'Kling animation test',
        'Pika short clip',
        'Hailuo video demo',
        'Luma animation clip',
        'Voiced by ElevenLabs',
        'Cool video #ai',
        'Demo clip #aivideo',
      ]) {
        expect(
          AiContentDetector.hasExplicitAiKeywords(title: kw),
          isTrue,
          reason: 'Expected AI detection for "$kw"',
        );
      }

      expect(
        AiContentDetector.hasExplicitAiKeywords(
          title: 'Sparkling water review video on psoriasis treatment',
          description: 'Regular camera footage shot outdoors.',
        ),
        isFalse,
      );
    });

    test('VideoItem.fromPeerTubeJson flags VideoAIUsageSet', () {
      final item = VideoItem.fromPeerTubeJson(
        {
          'uuid': 'abc-123',
          'name': 'Nature Timelapse',
          'duration': 45,
          'publishedAt': '2026-12-01T10:00:00.000Z',
          'VideoAIUsageSet': 'full',
          'channel': {'displayName': 'Creator'},
        },
        instanceHost: 'peertube.tv',
      );
      expect(item.isPossibleAi, isTrue);
      expect(item.duration, const Duration(seconds: 45));
      expect(item.durationSeconds, 45);
      expect(item.publishedAt, isNotNull);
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
        'https://odysee.com/\$/embed/linux-kernel-talk/0123456789abcdef0123456789abcdef01234567',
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
        'mergeInitialFeed round-robins distinct favorites interleaved with discovery buckets',
        () {
      final favorites = [
        FavoriteChannel(
          id: FavoriteChannel.buildId(
            platform: VideoPlatform.youtube,
            channelId: 'UC_FAV_A',
          ),
          name: 'Fav A',
          channelId: 'UC_FAV_A',
          platform: VideoPlatform.youtube,
        ),
        FavoriteChannel(
          id: FavoriteChannel.buildId(
            platform: VideoPlatform.youtube,
            channelId: 'UC_FAV_B',
          ),
          name: 'Fav B',
          channelId: 'UC_FAV_B',
          platform: VideoPlatform.youtube,
        ),
      ];

      final items = [
        VideoItem(
          id: 'fa1',
          title: 'Fav A 1',
          channelName: 'Fav A',
          channelId: 'UC_FAV_A',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=fa1',
          publishedAt: DateTime.utc(2026, 12, 16, 12),
        ),
        VideoItem(
          id: 'fa2',
          title: 'Fav A 2',
          channelName: 'Fav A',
          channelId: 'UC_FAV_A',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=fa2',
          publishedAt: DateTime.utc(2026, 12, 16, 11),
        ),
        VideoItem(
          id: 'fa3',
          title: 'Fav A 3 (capped)',
          channelName: 'Fav A',
          channelId: 'UC_FAV_A',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=fa3',
          publishedAt: DateTime.utc(2026, 12, 16, 10),
        ),
        VideoItem(
          id: 'fb1',
          title: 'Fav B 1',
          channelName: 'Fav B',
          channelId: 'UC_FAV_B',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=fb1',
          publishedAt: DateTime.utc(2026, 12, 16, 9),
        ),
        VideoItem(
          id: 'd1',
          title: 'Discovery YT',
          channelName: 'Disc YT',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=d1',
          publishedAt: DateTime.utc(2026, 12, 16, 8),
        ),
        VideoItem(
          id: 'd2',
          title: 'Discovery PT',
          channelName: 'Disc PT',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/d2',
          publishedAt: DateTime.utc(2026, 12, 16, 7),
        ),
      ];

      final merged = LocalRecommendationService.mergeInitialFeed(
        items,
        favorites: favorites,
      );

      // Pass 1 takes 1 per distinct favorite (fa1, fb1), interleaved with
      // discovery (d1, d2), before fa2 appears. fa3 is capped out.
      expect(merged.map((e) => e.id).toList(), ['fa1', 'fb1', 'd1', 'd2', 'fa2']);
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
        'quantum',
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

    test('capPerHostItems enforces max 6 items per instance/host per page', () {
      final items = <VideoItem>[
        for (int i = 0; i < 8; i++)
          VideoItem(
            id: 'pt_a_$i',
            title: 'PeerTube A $i',
            channelName: 'Channel A$i',
            instanceHost: 'peertube.tv',
            source: VideoPlatform.peertube,
            originalUrl: 'https://peertube.tv/w/a$i',
          ),
        for (int i = 0; i < 3; i++)
          VideoItem(
            id: 'pt_b_$i',
            title: 'PeerTube B $i',
            channelName: 'Channel B$i',
            instanceHost: 'framatube.org',
            source: VideoPlatform.peertube,
            originalUrl: 'https://framatube.org/w/b$i',
          ),
      ];

      final capped = LocalRecommendationService.capPerHostItems(
        items,
        maxPerHost: LocalRecommendationService.maxItemsPerHostPerPage,
      );
      final ptACount = capped.where((e) => e.instanceHost == 'peertube.tv').length;
      final ptBCount = capped.where((e) => e.instanceHost == 'framatube.org').length;
      expect(ptACount, 6);
      expect(ptBCount, 3);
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
        'assembleFiveTierFeed rotates Tiers 1->5 in rounds of max 2/tier with global channel cap and provider guard',
        () {
      const t2 = [
        VideoItem(
          id: 't2_1',
          title: 'Fav 1',
          channelName: 'FavCh',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=t2_1',
        ),
        VideoItem(
          id: 't2_2',
          title: 'Fav 2',
          channelName: 'FavCh',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=t2_2',
        ),
        VideoItem(
          id: 't2_3',
          title: 'Fav 3',
          channelName: 'FavCh2',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/t2_3',
        ),
      ];
      const t3 = [
        VideoItem(
          id: 't3_1',
          title: 'Like 1 (FavCh duplicate channel must be capped)',
          channelName: 'FavCh',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=t3_1',
        ),
        VideoItem(
          id: 't3_2',
          title: 'Like 2',
          channelName: 'LikeCh',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/@like/t3_2',
        ),
      ];
      const t4 = [
        VideoItem(
          id: 't4_1',
          title: 'Habit 1',
          channelName: 'HabitCh',
          source: VideoPlatform.directStream,
          instanceHost: 'archive.org',
          originalUrl: 'https://archive.org/details/t4_1',
        ),
      ];
      const t5 = [
        VideoItem(
          id: 't5_1',
          title: 'Fresh 1',
          channelName: 'FreshCh1',
          source: VideoPlatform.youtube,
          originalUrl: 'https://www.youtube.com/watch?v=t5_1',
        ),
        VideoItem(
          id: 't5_2',
          title: 'Fresh 2',
          channelName: 'FreshCh2',
          source: VideoPlatform.peertube,
          originalUrl: 'https://peertube.tv/w/t5_2',
        ),
        VideoItem(
          id: 't5_3',
          title: 'Fresh 3',
          channelName: 'FreshCh3',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/@fresh/t5_3',
        ),
      ];

      final feed = LocalRecommendationService.assembleFiveTierFeed(
        tier1ColdStart: const [],
        tier2Favorites: t2,
        tier3Likes: t3,
        tier4Habits: t4,
        tier5Fresh: t5,
      );

      // t3_1 is skipped because FavCh already emitted 2 items in Tier 2.
      // Round 1: t2_1, t2_2 -> t3_2 -> t4_1 -> t5_1, t5_2
      // Round 2: t2_3 -> t5_3
      expect(
        feed.map((e) => e.id).toList(),
        ['t2_1', 't2_2', 't3_2', 't4_1', 't5_1', 't5_2', 't2_3', 't5_3'],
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
