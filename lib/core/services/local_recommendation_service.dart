// ============================================================================
// TITLE: Usher Thumbnail Fix — Step 1 of 3 (Local Recommendation Service)
// FILE: lib/core/services/local_recommendation_service.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\core\services\local_recommendation_service.dart
//
// WHAT THIS FIXES:
// - Uses your exact VideoItem fields (source: VideoPlatform.*, originalUrl)
//   and LocalLibrary getters (history, bookmarks) so the thumbnail feed
//   compiles cleanly.
// ============================================================================
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../router/player_router.dart';
import '../models/video_item.dart';
import '../storage/local_library.dart';

class LocalRecommendationService {
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const List<String> _pipedInstances = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
    'https://pipedapi.adminforge.de',
  ];

  static const List<String> _invidiousInstances = [
    'https://inv.nadeko.net',
    'https://yewtu.be',
  ];

  static const List<String> _defaultPeerTubeHosts = [
    'peertube.tv',
    'framatube.org',
    'tilvids.com',
  ];

  static const Set<String> _stopWords = {
    'the', 'and', 'for', 'with', 'from', 'that', 'this', 'what', 'when',
    'where', 'how', 'why', 'you', 'your', 'are', 'was', 'were', 'have',
    'has', 'had', 'official', 'video', 'audio', 'full', 'live', 'watch',
    'youtube', 'peertube', 'dailymotion',
  };

  final LocalLibrary library;

  LocalRecommendationService({required this.library});

  Map<String, String> get _headers => const {
        'User-Agent': _browserUserAgent,
        'Accept': 'application/json',
      };

  String deriveQueryFromHistory({String? explicitQuery}) {
    final trimmed = explicitQuery?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;

    final entries = <VideoItem>[
      ...library.history,
      ...library.bookmarks,
    ];

    if (entries.isEmpty) {
      return 'open source documentary';
    }

    final counts = <String, int>{};
    for (final item in entries.take(15)) {
      final words = item.title
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
          .split(RegExp(r'\s+'));
      for (final word in words) {
        if (word.length < 3 || _stopWords.contains(word)) continue;
        counts[word] = (counts[word] ?? 0) + 1;
      }
    }

    if (counts.isEmpty) {
      final latestTitle = entries.first.title.trim();
      return latestTitle.isNotEmpty ? latestTitle : 'open source documentary';
    }

    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(2).map((e) => e.key).join(' ');
  }

  Future<List<VideoItem>> fetchFeed({
    String? query,
    String platformFilter = 'all',
    List<String> connectedPeerTubeHosts = const [],
  }) async {
    final effectiveQuery = deriveQueryFromHistory(explicitQuery: query);
    final normalizedFilter = platformFilter.toLowerCase().trim();

    final futures = <Future<List<VideoItem>>>[];

    if (normalizedFilter == 'all' || normalizedFilter == 'youtube') {
      futures.add(_searchYouTube(effectiveQuery));
    }
    if (normalizedFilter == 'all' || normalizedFilter == 'peertube') {
      final hosts = connectedPeerTubeHosts.isNotEmpty
          ? connectedPeerTubeHosts
          : _defaultPeerTubeHosts;
      futures.add(_searchPeerTube(effectiveQuery, hosts));
    }
    if (normalizedFilter == 'all' || normalizedFilter == 'dailymotion') {
      futures.add(_searchDailymotion(effectiveQuery));
    }

    final groups = await Future.wait(futures);
    final merged = <VideoItem>[];
    final seenUrls = <String>{};

    final maxLen = groups.fold<int>(
      0,
      (prev, list) => list.length > prev ? list.length : prev,
    );

    for (int i = 0; i < maxLen; i++) {
      for (final group in groups) {
        if (i < group.length) {
          final item = group[i];
          if (seenUrls.add(item.originalUrl)) {
            merged.add(item);
          }
        }
      }
    }

    return merged;
  }

  Future<List<VideoItem>> _searchYouTube(String query) async {
    final encoded = Uri.encodeQueryComponent(query);

    for (final base in _pipedInstances) {
      try {
        final uri = Uri.parse('$base/search?q=$encoded&filter=videos');
        final res = await http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;

        final decoded = jsonDecode(res.body);
        final items = decoded is Map<String, dynamic>
            ? (decoded['items'] as List<dynamic>? ?? const [])
            : const [];

        final results = <VideoItem>[];
        for (final raw in items) {
          if (raw is! Map<String, dynamic>) continue;
          final urlPath = raw['url']?.toString() ?? '';
          final match = RegExp(r'[?&]v=([a-zA-Z0-9_-]{11})').firstMatch(urlPath);
          final videoId = match?.group(1);
          if (videoId == null || videoId.isEmpty) continue;

          final title = raw['title']?.toString().trim() ?? 'YouTube Video';
          final uploader = raw['uploaderName']?.toString().trim() ?? 'YouTube';
          final thumb = raw['thumbnail']?.toString().trim() ??
              'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

          results.add(
            VideoItem(
              id: 'yt_$videoId',
              title: title,
              channelName: uploader,
              thumbnailUrl: thumb,
              originalUrl: 'https://www.youtube.com/watch?v=$videoId',
              source: VideoPlatform.youtube,
            ),
          );
          if (results.length >= 10) break;
        }
        if (results.isNotEmpty) return results;
      } catch (_) {}
    }

    for (final base in _invidiousInstances) {
      try {
        final uri = Uri.parse('$base/api/v1/search?q=$encoded&type=video');
        final res = await http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;

        final items = jsonDecode(res.body);
        if (items is! List) continue;

        final results = <VideoItem>[];
        for (final raw in items) {
          if (raw is! Map<String, dynamic>) continue;
          final videoId = raw['videoId']?.toString().trim() ?? '';
          if (videoId.isEmpty) continue;

          final title = raw['title']?.toString().trim() ?? 'YouTube Video';
          final author = raw['author']?.toString().trim() ?? 'YouTube';

          results.add(
            VideoItem(
              id: 'yt_$videoId',
              title: title,
              channelName: author,
              thumbnailUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
              originalUrl: 'https://www.youtube.com/watch?v=$videoId',
              source: VideoPlatform.youtube,
            ),
          );
          if (results.length >= 10) break;
        }
        if (results.isNotEmpty) return results;
      } catch (_) {}
    }

    return const [];
  }

  Future<List<VideoItem>> _searchPeerTube(
    String query,
    List<String> hosts,
  ) async {
    final encoded = Uri.encodeQueryComponent(query);
    final results = <VideoItem>[];

    for (final rawHost in hosts.take(2)) {
      final host = rawHost
          .replaceFirst(RegExp(r'^https?://'), '')
          .replaceAll('/', '')
          .trim();
      if (host.isEmpty) continue;

      try {
        final uri = Uri.parse(
          'https://$host/api/v1/search/videos?search=$encoded&count=8&sort=-match',
        );
        final res = await http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 8));
        if (res.statusCode != 200) continue;

        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final data = decoded['data'] as List<dynamic>? ?? const [];

        for (final raw in data) {
          if (raw is! Map<String, dynamic>) continue;
          final uuid = raw['uuid']?.toString().trim() ??
              raw['shortUUID']?.toString().trim() ??
              '';
          if (uuid.isEmpty) continue;

          final title = raw['name']?.toString().trim() ?? 'PeerTube Video';
          final channelMap = raw['channel'] as Map<String, dynamic>?;
          final channel =
              channelMap?['displayName']?.toString().trim() ?? host;

          final thumbPath = raw['thumbnailPath']?.toString().trim() ??
              raw['previewPath']?.toString().trim() ??
              '';
          final thumbUrl = thumbPath.startsWith('http')
              ? thumbPath
              : (thumbPath.isNotEmpty ? 'https://$host$thumbPath' : '');

          final watchUrl =
              raw['url']?.toString().trim() ?? 'https://$host/w/$uuid';

          results.add(
            VideoItem(
              id: 'pt_${host}_$uuid',
              title: title,
              channelName: channel,
              thumbnailUrl: thumbUrl,
              originalUrl: watchUrl,
              source: VideoPlatform.peertube,
            ),
          );
          if (results.length >= 10) return results;
        }
      } catch (_) {}
    }

    return results;
  }

  Future<List<VideoItem>> _searchDailymotion(String query) async {
    final encoded = Uri.encodeQueryComponent(query);
    try {
      final uri = Uri.parse(
        'https://api.dailymotion.com/videos?search=$encoded&fields=id,title,thumbnail_480_url,owner.screenname,url&limit=10',
      );
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];

      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final list = decoded['list'] as List<dynamic>? ?? const [];

      final results = <VideoItem>[];
      for (final raw in list) {
        if (raw is! Map<String, dynamic>) continue;
        final id = raw['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;

        final title = raw['title']?.toString().trim() ?? 'Dailymotion Video';
        final channel =
            raw['owner.screenname']?.toString().trim() ?? 'Dailymotion';
        final thumb = raw['thumbnail_480_url']?.toString().trim() ?? '';
        final url = raw['url']?.toString().trim() ??
            'https://www.dailymotion.com/video/$id';

        results.add(
          VideoItem(
            id: 'dm_$id',
            title: title,
            channelName: channel,
            thumbnailUrl: thumb,
            originalUrl: url,
            source: VideoPlatform.dailymotion,
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    }
  }
}

// ============================================================================
// PAUSE HERE:
// Save C:\Users\SDH-ATX\Desktop\usher-player\lib\core\services\local_recommendation_service.dart
// Reply "done" when saved, and I will give you Step 2 of 3.
// ============================================================================