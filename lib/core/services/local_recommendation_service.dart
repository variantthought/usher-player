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

  static const String _defaultFallbackQuery = 'open source documentary';

  static const List<String> _invidiousInstances = [
    'https://inv.nadeko.net',
    'https://yewtu.be',
    'https://invidious.nerdvpn.de',
    'https://inv.perditum.com',
    'https://iv.datura.network',
  ];

  static const List<String> _pipedInstances = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
    'https://pipedapi.adminforge.de',
    'https://pipedapi.drgns.space',
    'https://api.piped.projectsegfau.lt',
  ];

  static const List<String> _defaultPeerTubeHosts = [
    'peertube.tv',
    'framatube.org',
    'tilvids.com',
    'tube.tchncs.de',
  ];

  static const Set<String> _channelHintWords = {
    'tv',
    'news',
    'official',
    'channel',
    'studios',
    'studio',
    'media',
    'network',
    'records',
    'vevo',
    'clips',
    'podcast',
    'show',
    'hd',
    'extra',
    'plus',
    'live',
  };

  static const Set<String> _stopWords = {
    // Common English function/filler words
    'the', 'and', 'for', 'with', 'from', 'that', 'this', 'what', 'when',
    'where', 'how', 'why', 'who', 'whom', 'whose', 'which', 'you', 'your',
    'yours', 'are', 'was', 'were', 'been', 'being', 'have', 'has', 'had',
    'does', 'did', 'doing', 'done', 'will', 'would', 'could', 'should',
    'might', 'must', 'shall', 'can', 'not', 'but', 'out', 'off', 'our',
    'ours', 'their', 'theirs', 'them', 'they', 'there', 'here', 'then',
    'than', 'too', 'very', 'just', 'now', 'only', 'also', 'into', 'onto',
    'over', 'under', 'after', 'before', 'between', 'about', 'against',
    'through', 'during', 'without', 'within', 'along', 'around', 'because',
    'while', 'again', 'further', 'once', 'all', 'any', 'both', 'each',
    'few', 'more', 'most', 'other', 'some', 'such', 'own', 'same', 'still',
    'ever', 'never', 'always', 'every', 'everything', 'nothing', 'something',
    'someone', 'everyone', 'anything', 'anyone', 'really', 'actually',
    'literally', 'maybe', 'probably', 'almost', 'already', 'back',
    'down', 'away', 'like', 'make', 'made', 'making', 'get', 'gets', 'got',
    'getting', 'know', 'knows', 'knew', 'think', 'take', 'takes', 'took',
    'see', 'seen', 'come', 'came', 'want', 'wants', 'use', 'using', 'used',
    'need', 'needs', 'try', 'tried', 'trying', 'say', 'says', 'said',
    'tell', 'told', 'look', 'looks', 'give', 'gave', 'find', 'found',
    'things', 'thing', 'stuff', 'way', 'ways', 'time', 'times', 'year',
    'years', 'day', 'days', 'today', 'tonight', 'week', 'month', 'new',
    'old', 'good', 'great', 'best', 'worst', 'top', 'big', 'real', 'true',
    'first', 'last', 'next', 'one', 'two', 'three', 'four', 'five', 'six',
    'seven', 'eight', 'nine', 'ten', 'hundred', 'thousand', 'million',
    'people', 'person', 'man', 'men', 'woman', 'women', 'guy', 'guys',
    'world', 'life', 'story',

    // Video / platform / clickbait / format filler words
    'official', 'video', 'videos', 'audio', 'full', 'live', 'watch',
    'stream', 'streaming', 'clip', 'clips', 'short', 'shorts', 'reel',
    'reels', 'trailer', 'teaser', 'promo', 'preview', 'episode', 'episodes',
    'season', 'part', 'chapter', 'series', 'show', 'channel', 'hd', 'uhd',
    'fhd', '4k', '8k', '1080p', '720p', '480p', '60fps', 'hq', 'remastered',
    'remaster', 'uncut', 'extended', 'version', 'edition', 'original',
    'feat', 'featuring', 'prod', 'remix', 'cover', 'reaction', 'react',
    'reacts', 'review', 'explained', 'explain', 'tutorial', 'guide', 'tips',
    'tricks', 'hacks', 'vlog', 'podcast', 'interview', 'highlights',
    'highlight', 'compilation', 'moments', 'moment', 'funny', 'amazing',
    'insane', 'crazy', 'epic', 'ultimate', 'complete', 'free', 'download',
    'subscribe', 'subtitled', 'subtitles', 'dubbed', 'explicit', 'clean',
    'lyric', 'lyrics', 'visualizer', 'behind', 'scenes', 'bonus', 'special',
    'youtube', 'peertube', 'dailymotion', 'archive', 'internet', 'direct',
    'web', 'untitled', 'unknown', 'creator', 'uploaded', 'upload', 'www',
    'http', 'https', 'com', 'org', 'net',
  };

  static final RegExp _placeholderTitleRegex = RegExp(
    r'^(youtube|peertube|dailymotion|direct|web)\s*[•\-|:]\s*\S+$',
    caseSensitive: false,
  );

  final LocalLibrary library;
  List<String>? _cachedDynamicInvidious;

  LocalRecommendationService({required this.library});

  Map<String, String> get _headers => const {
        'User-Agent': _browserUserAgent,
        'Accept': 'application/json',
      };

  /// Extracts pure subject/topic keywords from watched and bookmarked video
  /// titles while stripping channel names, raw IDs, brackets, and filler words.
  String deriveQueryFromHistory({String? explicitQuery}) {
    final trimmed = explicitQuery?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;

    final weightedEntries = <({VideoItem item, int weight})>[];
    final seenUrls = <String>{};

    for (int i = 0; i < library.history.length && i < 15; i++) {
      final item = library.history[i];
      if (!seenUrls.add(item.originalUrl.trim())) continue;
      final weight = i == 0 ? 4 : (i < 4 ? 3 : (i < 8 ? 2 : 1));
      weightedEntries.add((item: item, weight: weight));
    }

    for (final item in library.bookmarks.take(10)) {
      if (!seenUrls.add(item.originalUrl.trim())) continue;
      weightedEntries.add((item: item, weight: 2));
    }

    if (weightedEntries.isEmpty) {
      return _defaultFallbackQuery;
    }

    // Collect channel-name tokens across all history/bookmark items so
    // creator/channel names are excluded from subject extraction.
    final channelTokens = <String>{};
    for (final entry in weightedEntries) {
      channelTokens.addAll(_tokenizeRaw(entry.item.channelName));
    }

    final unigramScores = <String, int>{};
    final bigramScores = <String, int>{};

    for (final entry in weightedEntries) {
      final item = entry.item;
      final rawTitle = item.title.trim();
      if (rawTitle.isEmpty ||
          rawTitle.startsWith('http://') ||
          rawTitle.startsWith('https://') ||
          _placeholderTitleRegex.hasMatch(rawTitle)) {
        continue;
      }

      final subjectTokens = _extractSubjectTokens(
        title: rawTitle,
        channelName: item.channelName,
        globalChannelTokens: channelTokens,
      );

      if (subjectTokens.isEmpty) continue;

      final seenInTitle = <String>{};
      for (final token in subjectTokens) {
        if (seenInTitle.add(token)) {
          unigramScores[token] = (unigramScores[token] ?? 0) + entry.weight;
        }
      }

      final seenBigrams = <String>{};
      for (int i = 0; i < subjectTokens.length - 1; i++) {
        final a = subjectTokens[i];
        final b = subjectTokens[i + 1];
        if (a == b) continue;
        final phrase = '$a $b';
        if (seenBigrams.add(phrase)) {
          bigramScores[phrase] = (bigramScores[phrase] ?? 0) + entry.weight;
        }
      }
    }

    if (unigramScores.isEmpty) {
      return _defaultFallbackQuery;
    }

    final sortedUnigrams = unigramScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    if (bigramScores.isNotEmpty) {
      final sortedBigrams = bigramScores.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final topBigram = sortedBigrams.first;
      final topUnigram = sortedUnigrams.first;

      // Prefer a natural 2-word subject phrase when it carries strong weight
      // relative to single keywords (e.g., "quantum computing", "solar energy").
      if (topBigram.value >= 3 ||
          (topBigram.value * 2 >= topUnigram.value &&
              topBigram.key.split(' ').contains(topUnigram.key))) {
        final phraseWords = topBigram.key.split(' ').toSet();
        final extraWord = sortedUnigrams
            .where((e) => !phraseWords.contains(e.key) && e.value >= 3)
            .map((e) => e.key)
            .cast<String?>()
            .firstWhere((w) => w != null, orElse: () => null);
        return extraWord != null ? '${topBigram.key} $extraWord' : topBigram.key;
      }
    }

    return sortedUnigrams.take(3).map((e) => e.key).join(' ');
  }

  List<String> _tokenizeRaw(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r"['’]s\b"), '')
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .split(RegExp(r'\s+'))
        .where((w) => w.length >= 2)
        .toList();
  }

  List<String> _extractSubjectTokens({
    required String title,
    required String channelName,
    required Set<String> globalChannelTokens,
  }) {
    var cleaned = title;

    // Remove URLs, hashtags, and bracketed/parenthetical metadata tags.
    cleaned = cleaned.replaceAll(RegExp(r'https?:\/\/\S+'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'#\S+'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\[[^\]]*\]'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\([^)]*\)'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\{[^}]*\}'), ' ');

    // Remove exact channel name substring if embedded in the title.
    final normalizedChannel = channelName.trim();
    if (normalizedChannel.length >= 3) {
      cleaned = cleaned.replaceAll(
        RegExp(RegExp.escape(normalizedChannel), caseSensitive: false),
        ' ',
      );
    }

    // Split on attribution delimiters (|, —, –, •, " - ") and drop channel
    // attribution segments (e.g. "Topic Title | Channel Name").
    final segments = cleaned
        .split(RegExp(r'\s*(?:\||—|–|•|\s-\s)\s*'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final itemChannelTokens = _tokenizeRaw(channelName).toSet();
    final subjectSegments = <String>[];

    for (int i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final segTokens = _tokenizeRaw(seg);
      if (segTokens.isEmpty) continue;

      final isEdgeSegment = segments.length > 1 &&
          (i == 0 || i == segments.length - 1);

      if (isEdgeSegment) {
        final channelOverlap = segTokens
            .where((t) => itemChannelTokens.contains(t))
            .length;
        if (channelOverlap > 0 && channelOverlap * 2 >= segTokens.length) {
          continue;
        }
        final hasChannelHint = segTokens.any(_channelHintWords.contains);
        if (i == segments.length - 1 &&
            segTokens.length <= 3 &&
            hasChannelHint) {
          continue;
        }
      }

      subjectSegments.add(seg);
    }

    final joined = subjectSegments.isNotEmpty
        ? subjectSegments.join(' ')
        : cleaned;

    final rawWords = _tokenizeRaw(joined);
    final subjectTokens = <String>[];

    for (final word in rawWords) {
      if (word.length < 3) continue;
      if (_stopWords.contains(word)) continue;
      if (itemChannelTokens.contains(word)) continue;
      if (globalChannelTokens.contains(word)) continue;
      if (_isNoiseToken(word)) continue;
      subjectTokens.add(word);
    }

    return subjectTokens;
  }

  bool _isNoiseToken(String token) {
    // Pure numbers (years, counts, rankings)
    if (RegExp(r'^\d+$').hasMatch(token)) return true;
    // Video resolutions / frame rates / episode codes (1080p, 4k, 60fps, ep12, s01e02)
    if (RegExp(r'^\d+(p|k|fps|hz|bit|mb|gb)$').hasMatch(token)) return true;
    if (RegExp(r'^(ep|pt|part|vol|ch|no)\d+$').hasMatch(token)) return true;
    if (RegExp(r'^s\d+e\d+$').hasMatch(token)) return true;
    // Random-looking video IDs (long mixed alphanumeric without normal structure)
    if (token.length >= 8 &&
        RegExp(r'\d').hasMatch(token) &&
        RegExp(r'[a-z]').hasMatch(token) &&
        !RegExp(r'[aeiou]{1,}').hasMatch(token)) {
      return true;
    }
    // Must contain at least one letter
    if (!RegExp(r'[a-z]').hasMatch(token)) return true;
    return false;
  }

  Future<List<VideoItem>> fetchFeed({
    String? query,
    String platformFilter = 'all',
    List<String> connectedPeerTubeHosts = const [],
  }) async {
    final hasExplicitQuery = query != null && query.trim().isNotEmpty;
    final effectiveQuery = deriveQueryFromHistory(explicitQuery: query);
    final normalizedFilter = platformFilter.toLowerCase().trim();

    final topicFutures = <Future<List<VideoItem>>>[];

    if (normalizedFilter == 'all' || normalizedFilter == 'youtube') {
      topicFutures.add(_searchYouTubeMirrors(effectiveQuery));
    }
    if (normalizedFilter == 'all' || normalizedFilter == 'dailymotion') {
      topicFutures.add(_searchDailymotion(effectiveQuery));
    }
    if (normalizedFilter == 'all' || normalizedFilter == 'peertube') {
      final hosts = connectedPeerTubeHosts.isNotEmpty
          ? connectedPeerTubeHosts
          : _defaultPeerTubeHosts;
      topicFutures.add(_searchPeerTube(effectiveQuery, hosts));
    }
    if (normalizedFilter == 'all' || normalizedFilter == 'archive') {
      topicFutures.add(_searchInternetArchive(effectiveQuery));
    }

    final favoriteFuture = hasExplicitQuery
        ? Future.value(const <VideoItem>[])
        : _fetchFavoriteChannelUploads(normalizedFilter);

    final results = await Future.wait<dynamic>([
      favoriteFuture,
      Future.wait(topicFutures),
    ]);

    final favoriteItems = results[0] as List<VideoItem>;
    final groups = results[1] as List<List<VideoItem>>;

    final merged = <VideoItem>[];
    final seenUrls = <String>{};

    // Place latest uploads from starred channels naturally at the top of Feed
    for (final item in favoriteItems) {
      if (seenUrls.add(item.originalUrl)) {
        merged.add(item);
      }
    }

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

  bool _channelMatchesFilter(
    FavoriteChannel channel,
    String normalizedFilter,
  ) {
    if (normalizedFilter == 'all') return true;
    if (normalizedFilter == 'youtube') {
      return channel.platform == VideoPlatform.youtube;
    }
    if (normalizedFilter == 'peertube') {
      return channel.platform == VideoPlatform.peertube;
    }
    if (normalizedFilter == 'dailymotion') {
      return channel.platform == VideoPlatform.dailymotion;
    }
    if (normalizedFilter == 'archive') {
      return channel.instanceHost == 'archive.org';
    }
    return false;
  }

  Future<List<VideoItem>> _fetchFavoriteChannelUploads(
    String normalizedFilter,
  ) async {
    final favorites = library.favoriteChannels
        .where((c) => _channelMatchesFilter(c, normalizedFilter))
        .take(12)
        .toList();
    if (favorites.isEmpty) return const [];

    final perChannelLists = await Future.wait(
      favorites.map(_fetchUploadsForChannel),
    );

    final allUploads = <VideoItem>[];
    final seenUrls = <String>{};
    for (final list in perChannelLists) {
      for (final item in list) {
        if (seenUrls.add(item.originalUrl)) {
          allUploads.add(item);
        }
      }
    }

    allUploads.sort((a, b) {
      final aTime = a.publishedAt;
      final bTime = b.publishedAt;
      if (aTime != null && bTime != null) {
        return bTime.compareTo(aTime);
      }
      if (bTime != null) return 1;
      if (aTime != null) return -1;
      return 0;
    });

    return allUploads;
  }

  Future<List<VideoItem>> _fetchUploadsForChannel(FavoriteChannel channel) {
    if (channel.instanceHost == 'archive.org') {
      return _fetchArchiveOrgCreatorUploads(channel);
    }
    switch (channel.platform) {
      case VideoPlatform.youtube:
        return _fetchYouTubeChannelRss(channel);
      case VideoPlatform.peertube:
        return _fetchPeerTubeChannelUploads(channel);
      case VideoPlatform.dailymotion:
        return _fetchDailymotionUserUploads(channel);
      case VideoPlatform.directStream:
      case VideoPlatform.unknown:
        return Future.value(const []);
    }
  }

  String _unescapeXml(String input) {
    var result = input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'");
    result = result.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      return code != null ? String.fromCharCode(code) : m.group(0)!;
    });
    return result.trim();
  }

  Future<List<VideoItem>> _fetchYouTubeChannelRss(
    FavoriteChannel channel,
  ) async {
    final channelId = channel.channelId.trim();
    if (channelId.isEmpty) return const [];

    try {
      final rssUri = Uri.https(
        'www.youtube.com',
        '/feeds/videos.xml',
        {'channel_id': channelId},
      );
      final res = await http.get(
        rssUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/atom+xml, application/xml, text/xml',
        },
      ).timeout(const Duration(seconds: 7));

      if (res.statusCode == 200 && res.body.contains('<entry>')) {
        final entries = RegExp(r'<entry>([\s\S]*?)</entry>')
            .allMatches(res.body);
        final results = <VideoItem>[];

        for (final match in entries) {
          final block = match.group(1) ?? '';
          final videoId = RegExp(r'<yt:videoId>([^<]+)</yt:videoId>')
              .firstMatch(block)
              ?.group(1)
              ?.trim();
          if (videoId == null || videoId.isEmpty) continue;

          final rawTitle = RegExp(r'<title>([^<]+)</title>')
              .firstMatch(block)
              ?.group(1);
          final title = rawTitle != null && rawTitle.trim().isNotEmpty
              ? _unescapeXml(rawTitle)
              : 'YouTube Video';

          final rawAuthor =
              RegExp(r'<author>[\s\S]*?<name>([^<]+)</name>')
                  .firstMatch(block)
                  ?.group(1);
          final author = rawAuthor != null && rawAuthor.trim().isNotEmpty
              ? _unescapeXml(rawAuthor)
              : channel.name;

          final rawPublished = RegExp(r'<published>([^<]+)</published>')
              .firstMatch(block)
              ?.group(1)
              ?.trim();
          final publishedAt =
              rawPublished != null ? DateTime.tryParse(rawPublished) : null;

          final rawThumb =
              RegExp(r'<media:thumbnail[^>]*url="([^"]+)"')
                  .firstMatch(block)
                  ?.group(1)
                  ?.trim();
          final thumbUrl = (rawThumb != null && rawThumb.startsWith('http'))
              ? _unescapeXml(rawThumb)
              : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

          results.add(
            VideoItem(
              id: 'yt_$videoId',
              title: title,
              channelName: author,
              channelId: channelId,
              thumbnailUrl: thumbUrl,
              originalUrl: 'https://www.youtube.com/watch?v=$videoId',
              publishedAt: publishedAt,
              source: VideoPlatform.youtube,
            ),
          );
          if (results.length >= 5) break;
        }

        if (results.isNotEmpty) return results;
      }
    } catch (_) {}

    // Fallback to Invidious channel videos API if YouTube RSS fails
    final invFutures = _invidiousInstances.take(3).map((base) async {
      try {
        final uri = Uri.parse('$base/api/v1/channels/$channelId/videos');
        final res = await http
            .get(uri, headers: _headers)
            .timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) return const <VideoItem>[];

        final decoded = jsonDecode(res.body);
        final list = decoded is List
            ? decoded
            : (decoded is Map<String, dynamic>
                ? (decoded['videos'] as List<dynamic>? ?? const [])
                : const []);

        final results = <VideoItem>[];
        for (final raw in list) {
          if (raw is! Map<String, dynamic>) continue;
          final videoId = raw['videoId']?.toString().trim() ?? '';
          if (videoId.isEmpty) continue;
          final title = raw['title']?.toString().trim() ?? 'YouTube Video';
          final author = raw['author']?.toString().trim() ?? channel.name;
          final publishedSec = raw['published'] as int?;
          final thumb = _extractInvidiousThumb(raw, videoId);
          results.add(
            VideoItem(
              id: 'yt_$videoId',
              title: title,
              channelName: author,
              channelId: channelId,
              thumbnailUrl: thumb,
              originalUrl: 'https://www.youtube.com/watch?v=$videoId',
              publishedAt: publishedSec != null
                  ? DateTime.fromMillisecondsSinceEpoch(
                      publishedSec * 1000,
                      isUtc: true,
                    )
                  : null,
              source: VideoPlatform.youtube,
            ),
          );
          if (results.length >= 5) break;
        }
        return results;
      } catch (_) {
        return const <VideoItem>[];
      }
    }).toList();

    return _firstNonEmpty(invFutures);
  }

  Future<List<VideoItem>> _fetchPeerTubeChannelUploads(
    FavoriteChannel channel,
  ) async {
    final host = (channel.instanceHost ?? '')
        .replaceFirst(RegExp(r'^https?://'), '')
        .replaceAll('/', '')
        .trim();
    final handle = channel.channelId.trim();
    if (host.isEmpty || handle.isEmpty) return const [];

    try {
      final uri = Uri.https(
        host,
        '/api/v1/video-channels/$handle/videos',
        {'count': '5', 'sort': '-publishedAt'},
      );
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];

      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final data = decoded['data'] as List<dynamic>? ?? const [];

      final results = <VideoItem>[];
      for (final raw in data) {
        final parsed = _parsePeerTubeSearchItem(raw, fallbackHost: host);
        if (parsed != null) {
          results.add(
            parsed.copyWith(
              channelId: parsed.channelId ?? handle,
              instanceHost: parsed.instanceHost ?? host,
            ),
          );
        }
        if (results.length >= 5) break;
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _fetchDailymotionUserUploads(
    FavoriteChannel channel,
  ) async {
    final userId = channel.channelId.trim();
    if (userId.isEmpty) return const [];

    try {
      final uri = Uri.https(
        'api.dailymotion.com',
        '/user/$userId/videos',
        {
          'fields':
              'id,title,thumbnail_720_url,thumbnail_480_url,thumbnail_url,owner,owner.screenname,url,created_time',
          'limit': '5',
          'sort': 'recent',
        },
      );
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];

      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final list = decoded['list'] as List<dynamic>? ?? const [];

      final results = <VideoItem>[];
      for (final raw in list) {
        if (raw is! Map<String, dynamic>) continue;
        final id = raw['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;

        final title = raw['title']?.toString().trim() ?? 'Dailymotion Video';
        final channelName =
            raw['owner.screenname']?.toString().trim() ?? channel.name;
        final ownerId = raw['owner']?.toString().trim() ?? userId;
        final createdTime = raw['created_time'] as int?;
        final thumb = (raw['thumbnail_480_url'] ??
                raw['thumbnail_720_url'] ??
                raw['thumbnail_url'])
            ?.toString()
            .trim() ??
            '';
        final url = raw['url']?.toString().trim() ??
            'https://www.dailymotion.com/video/$id';

        results.add(
          VideoItem(
            id: 'dm_$id',
            title: title,
            channelName: channelName,
            channelId: ownerId,
            thumbnailUrl: thumb,
            originalUrl: url,
            publishedAt: createdTime != null
                ? DateTime.fromMillisecondsSinceEpoch(
                    createdTime * 1000,
                    isUtc: true,
                  )
                : null,
            source: VideoPlatform.dailymotion,
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _fetchArchiveOrgCreatorUploads(
    FavoriteChannel channel,
  ) async {
    final sanitized = channel.channelId
        .replaceAll(RegExp(r'[+\-&|!(){}\[\]^"~*?:\\/]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (sanitized.isEmpty) return const [];

    try {
      final uri = Uri.https(
        'archive.org',
        '/advancedsearch.php',
        <String, dynamic>{
          'q': 'creator:("$sanitized") AND mediatype:(movies)',
          'fl[]': <String>['identifier', 'title', 'creator', 'publicdate'],
          'sort[]': 'addeddate desc',
          'rows': '5',
          'page': '1',
          'output': 'json',
        },
      );

      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];

      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return const [];
      final response = decoded['response'] as Map<String, dynamic>?;
      final docs = response?['docs'] as List<dynamic>? ?? const [];

      final results = <VideoItem>[];
      for (final raw in docs) {
        if (raw is! Map<String, dynamic>) continue;
        final identifier = raw['identifier']?.toString().trim() ?? '';
        if (identifier.isEmpty) continue;

        final title = _firstString(raw['title']) ?? identifier;
        final creator = _firstString(raw['creator']) ?? channel.name;
        final rawDate = _firstString(raw['publicdate']);

        results.add(
          VideoItem(
            id: 'ia_$identifier',
            title: title,
            channelName: creator,
            channelId: channel.channelId,
            thumbnailUrl: 'https://archive.org/services/img/$identifier',
            originalUrl: 'https://archive.org/details/$identifier',
            instanceHost: 'archive.org',
            publishedAt: rawDate != null ? DateTime.tryParse(rawDate) : null,
            source: VideoPlatform.directStream,
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _firstNonEmpty(
    List<Future<List<VideoItem>>> futures,
  ) {
    if (futures.isEmpty) return Future.value(const []);
    final completer = Completer<List<VideoItem>>();
    var remaining = futures.length;

    for (final future in futures) {
      future.then((items) {
        if (items.isNotEmpty && !completer.isCompleted) {
          completer.complete(items);
        } else {
          remaining--;
          if (remaining == 0 && !completer.isCompleted) {
            completer.complete(const []);
          }
        }
      }).catchError((_) {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          completer.complete(const []);
        }
      });
    }

    return completer.future;
  }

  Future<List<String>> _fetchHealthyInvidiousMirrors() async {
    if (_cachedDynamicInvidious != null && _cachedDynamicInvidious!.isNotEmpty) {
      return _cachedDynamicInvidious!;
    }
    try {
      final uri = Uri.https(
        'api.invidious.io',
        '/instances.json',
        {'sort_by': 'health'},
      );
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return const [];

      final decoded = jsonDecode(res.body);
      if (decoded is! List) return const [];

      final healthy = <String>[];
      for (final entry in decoded) {
        if (entry is! List || entry.length < 2) continue;
        final meta = entry[1];
        if (meta is! Map<String, dynamic>) continue;
        final type = meta['type']?.toString();
        final apiEnabled = meta['api'] == true;
        final monitor = meta['monitor'] as Map<String, dynamic>?;
        final isDown = monitor?['down'] == true;
        final baseUri = meta['uri']?.toString().trim() ?? '';
        if (type == 'https' &&
            apiEnabled &&
            !isDown &&
            baseUri.startsWith('https://')) {
          final normalized = baseUri.endsWith('/')
              ? baseUri.substring(0, baseUri.length - 1)
              : baseUri;
          if (!_invidiousInstances.contains(normalized)) {
            healthy.add(normalized);
          }
        }
        if (healthy.length >= 4) break;
      }

      _cachedDynamicInvidious = healthy;
      return healthy;
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _searchYouTubeMirrors(String query) async {
    // 1. Race primary healthy Invidious and Piped mirrors in parallel
    final primaryBatch = <Future<List<VideoItem>>>[
      ..._invidiousInstances.take(3).map((b) => _queryInvidiousMirror(b, query)),
      ..._pipedInstances.take(3).map((b) => _queryPipedMirror(b, query)),
    ];
    final primaryResult = await _firstNonEmpty(primaryBatch);
    if (primaryResult.isNotEmpty) return primaryResult;

    // 2. Race remaining curated mirrors + dynamically discovered healthy Invidious mirrors
    final dynamicInvidious = await _fetchHealthyInvidiousMirrors();
    final fallbackBatch = <Future<List<VideoItem>>>[
      ..._invidiousInstances.skip(3).map((b) => _queryInvidiousMirror(b, query)),
      ..._pipedInstances.skip(3).map((b) => _queryPipedMirror(b, query)),
      ...dynamicInvidious.map((b) => _queryInvidiousMirror(b, query)),
    ];
    return _firstNonEmpty(fallbackBatch);
  }

  Future<List<VideoItem>> _queryPipedMirror(String base, String query) async {
    final encoded = Uri.encodeQueryComponent(query);
    try {
      final uri = Uri.parse('$base/search?q=$encoded&filter=videos');
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];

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
        final uploaderUrl = raw['uploaderUrl']?.toString().trim() ?? '';
        final channelMatch =
            RegExp(r'/channel/(UC[a-zA-Z0-9_-]{22})').firstMatch(uploaderUrl);
        final channelId = channelMatch?.group(1);
        final rawThumb = raw['thumbnail']?.toString().trim() ?? '';
        final thumb = rawThumb.startsWith('http')
            ? rawThumb
            : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

        results.add(
          VideoItem(
            id: 'yt_$videoId',
            title: title,
            channelName: uploader,
            channelId: channelId,
            thumbnailUrl: thumb,
            originalUrl: 'https://www.youtube.com/watch?v=$videoId',
            source: VideoPlatform.youtube,
          ),
        );
        if (results.length >= 10) break;
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _queryInvidiousMirror(
    String base,
    String query,
  ) async {
    final encoded = Uri.encodeQueryComponent(query);
    try {
      final uri = Uri.parse('$base/api/v1/search?q=$encoded&type=video');
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];

      final items = jsonDecode(res.body);
      if (items is! List) return const [];

      final results = <VideoItem>[];
      for (final raw in items) {
        if (raw is! Map<String, dynamic>) continue;
        final videoId = raw['videoId']?.toString().trim() ?? '';
        if (videoId.isEmpty) continue;

        final title = raw['title']?.toString().trim() ?? 'YouTube Video';
        final author = raw['author']?.toString().trim() ?? 'YouTube';
        final authorId = raw['authorId']?.toString().trim();
        final thumb = _extractInvidiousThumb(raw, videoId);

        results.add(
          VideoItem(
            id: 'yt_$videoId',
            title: title,
            channelName: author,
            channelId: (authorId != null && authorId.isNotEmpty)
                ? authorId
                : null,
            thumbnailUrl: thumb,
            originalUrl: 'https://www.youtube.com/watch?v=$videoId',
            source: VideoPlatform.youtube,
          ),
        );
        if (results.length >= 10) break;
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  String _extractInvidiousThumb(Map<String, dynamic> raw, String videoId) {
    final thumbs = raw['videoThumbnails'] as List<dynamic>?;
    if (thumbs != null) {
      for (final preferred in const ['hqdefault', 'high', 'medium']) {
        for (final entry in thumbs) {
          if (entry is! Map<String, dynamic>) continue;
          if (entry['quality']?.toString() == preferred) {
            final url = entry['url']?.toString().trim() ?? '';
            if (url.startsWith('https://')) return url;
          }
        }
      }
    }
    return 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
  }

  Future<List<VideoItem>> _searchPeerTube(
    String query,
    List<String> hosts,
  ) async {
    final encoded = Uri.encodeQueryComponent(query);
    final results = <VideoItem>[];
    final seenUrls = <String>{};

    // 1. Query federated SepiaSearch index first for broad topic coverage
    try {
      final sepiaUri = Uri.parse(
        'https://sepiasearch.org/api/v1/search/videos?search=$encoded&count=10&sort=-match',
      );
      final res = await http
          .get(sepiaUri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final data = decoded['data'] as List<dynamic>? ?? const [];
        for (final raw in data) {
          final item = _parsePeerTubeSearchItem(raw, fallbackHost: '');
          if (item != null && seenUrls.add(item.originalUrl)) {
            results.add(item);
          }
          if (results.length >= 10) return results;
        }
      }
    } catch (_) {}

    // 2. Query connected or default PeerTube instances
    for (final rawHost in hosts.take(3)) {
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
            .timeout(const Duration(seconds: 6));
        if (res.statusCode != 200) continue;

        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final data = decoded['data'] as List<dynamic>? ?? const [];

        for (final raw in data) {
          final item = _parsePeerTubeSearchItem(raw, fallbackHost: host);
          if (item != null && seenUrls.add(item.originalUrl)) {
            results.add(item);
          }
          if (results.length >= 10) return results;
        }
      } catch (_) {}
    }

    return results;
  }

  VideoItem? _parsePeerTubeSearchItem(
    dynamic raw, {
    required String fallbackHost,
  }) {
    if (raw is! Map<String, dynamic>) return null;
    final uuid = raw['uuid']?.toString().trim() ??
        raw['shortUUID']?.toString().trim() ??
        '';
    if (uuid.isEmpty) return null;

    final watchUrlRaw = raw['url']?.toString().trim() ?? '';
    final parsedWatchUri = Uri.tryParse(watchUrlRaw);
    final accountMap = raw['account'] as Map<String, dynamic>?;
    final host = (parsedWatchUri != null && parsedWatchUri.host.isNotEmpty)
        ? parsedWatchUri.host
        : (accountMap?['host']?.toString().trim() ?? fallbackHost);
    if (host.isEmpty) return null;

    final title = raw['name']?.toString().trim() ?? 'PeerTube Video';
    final channelMap = raw['channel'] as Map<String, dynamic>?;
    final channel = (channelMap?['displayName'] ??
            accountMap?['displayName'] ??
            host)
        .toString()
        .trim();
    final channelId =
        (channelMap?['name'] ?? channelMap?['uuid'])?.toString().trim();
    final publishedRaw = raw['publishedAt']?.toString().trim();

    final directThumb = raw['thumbnailUrl']?.toString().trim() ??
        raw['previewUrl']?.toString().trim() ??
        '';
    final thumbPath = raw['thumbnailPath']?.toString().trim() ??
        raw['previewPath']?.toString().trim() ??
        '';
    final thumbUrl = directThumb.startsWith('http')
        ? directThumb
        : (thumbPath.startsWith('http')
            ? thumbPath
            : (thumbPath.isNotEmpty ? 'https://$host$thumbPath' : ''));

    final watchUrl = watchUrlRaw.startsWith('http')
        ? watchUrlRaw
        : 'https://$host/w/$uuid';

    return VideoItem(
      id: 'pt_${host}_$uuid',
      title: title,
      channelName: channel,
      channelId: (channelId != null && channelId.isNotEmpty) ? channelId : null,
      thumbnailUrl: thumbUrl,
      originalUrl: watchUrl,
      instanceHost: host,
      publishedAt: publishedRaw != null ? DateTime.tryParse(publishedRaw) : null,
      source: VideoPlatform.peertube,
    );
  }

  Future<List<VideoItem>> _searchDailymotion(String query) async {
    final encoded = Uri.encodeQueryComponent(query);
    try {
      final uri = Uri.parse(
        'https://api.dailymotion.com/videos?search=$encoded&fields=id,title,thumbnail_720_url,thumbnail_480_url,thumbnail_url,owner,owner.screenname,url&limit=10',
      );
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 7));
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
        final ownerId = raw['owner']?.toString().trim();
        final thumb = (raw['thumbnail_480_url'] ??
                raw['thumbnail_720_url'] ??
                raw['thumbnail_url'])
            ?.toString()
            .trim() ??
            '';
        final url = raw['url']?.toString().trim() ??
            'https://www.dailymotion.com/video/$id';

        results.add(
          VideoItem(
            id: 'dm_$id',
            title: title,
            channelName: channel,
            channelId: (ownerId != null && ownerId.isNotEmpty) ? ownerId : null,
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

  Future<List<VideoItem>> _searchInternetArchive(String query) async {
    final sanitized = query
        .replaceAll(RegExp(r'[+\-&|!(){}\[\]^"~*?:\\/]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (sanitized.isEmpty) return const [];

    try {
      final uri = Uri.https(
        'archive.org',
        '/advancedsearch.php',
        <String, dynamic>{
          'q': '($sanitized) AND mediatype:(movies)',
          'fl[]': <String>['identifier', 'title', 'creator'],
          'sort[]': 'downloads desc',
          'rows': '10',
          'page': '1',
          'output': 'json',
        },
      );

      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];

      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return const [];

      final response = decoded['response'] as Map<String, dynamic>?;
      final docs = response?['docs'] as List<dynamic>? ?? const [];

      final results = <VideoItem>[];
      for (final raw in docs) {
        if (raw is! Map<String, dynamic>) continue;
        final identifier = raw['identifier']?.toString().trim() ?? '';
        if (identifier.isEmpty) continue;

        final title = _firstString(raw['title']) ?? identifier;
        final creatorRaw = _firstString(raw['creator']);
        final creator = creatorRaw ?? 'Internet Archive';

        results.add(
          VideoItem(
            id: 'ia_$identifier',
            title: title,
            channelName: creator,
            channelId: creatorRaw,
            thumbnailUrl: 'https://archive.org/services/img/$identifier',
            originalUrl: 'https://archive.org/details/$identifier',
            instanceHost: 'archive.org',
            source: VideoPlatform.directStream,
          ),
        );
        if (results.length >= 10) break;
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  String? _firstString(dynamic value) {
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isNotEmpty ? trimmed : null;
    }
    if (value is List && value.isNotEmpty) {
      return _firstString(value.first);
    }
    return null;
  }
}
