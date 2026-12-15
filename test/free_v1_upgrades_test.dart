import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/ai_content_detector.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';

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
        source: VideoPlatform.dailymotion,
        originalUrl: 'https://www.dailymotion.com/video/x3',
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

    test('VideoItem.fromDailymotionJson parses created_time and durationSeconds',
        () {
      final item = VideoItem.fromDailymotionJson({
        'id': 'x8abcde',
        'title': 'Dailymotion Clip',
        'owner.screenname': 'DM Channel',
        'duration': 312,
        'created_time': 1765000000,
      });
      expect(item.durationSeconds, 312);
      expect(
        item.publishedAt,
        DateTime.fromMillisecondsSinceEpoch(1765000000 * 1000, isUtc: true),
      );
    });
  });

  group('Player routing', () {
    test('Dailymotion URLs parse to VideoPlatform.dailymotion', () {
      final route = PlayerRouter.parseUrl('https://www.dailymotion.com/video/x8abcde');
      expect(route.platform, VideoPlatform.dailymotion);
      expect(route.videoId, 'x8abcde');
    });
  });
}
