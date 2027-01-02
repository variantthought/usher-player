import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;
import '../../providers/odysee_provider.dart';
import '../../router/player_router.dart';
import '../models/video_item.dart';
import '../storage/local_library.dart';
import 'ai_content_detector.dart';
import 'source_health.dart';
import 'feed_balance.dart';
import 'word_families.dart';

class LocalRecommendationService {
  static const int favoriteChannelUploadLimit = 2;
  static const int quietChannelUploadLimit = 1;
  static const Duration recentUploadWindow = Duration(days: 14);

  /// No Old Posts, the same for every user: posts under 3 months come first,
  /// then those up to 1 year, and nothing older. Not for Archive, where old
  /// films are the point, and never for a search.
  static const Duration freshPostWindow = Duration(days: 90);
  static const Duration oldestPost = Duration(days: 365);
  static const Set<String> _sitesWithoutOldPosts = {
    'youtube',
    'peertube',
    'odysee',
  };

  /// Whether the Feed leaves [item] out for its age. A post without a date
  /// stays.
  static bool isTooOld(VideoItem item, {DateTime? now}) =>
      _isOlderThan(oldestPost, item, now);

  static bool _isOlderThan(Duration age, VideoItem item, [DateTime? now]) {
    final at = item.publishedAt;
    return at != null &&
        _sitesWithoutOldPosts.contains(sourceKeyOf(item)) &&
        (now ?? DateTime.now()).toUtc().difference(at.toUtc()) > age;
  }

  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const String _twitchGqlEndpoint = 'https://gql.twitch.tv/gql';
  static const String _twitchGqlClientId = 'kimne78kx3ncx6brgo4mv6wki5h1ko';

  static const String _defaultFallbackQuery = 'open source documentary';

  static const List<String> _invidiousInstances = [
    'https://yewtu.be',
    'https://invidious.nerdvpn.de',
    'https://inv.nadeko.net',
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
    // Common English function/filler words & pronouns
    'the', 'and', 'for', 'with', 'from', 'that', 'this', 'these', 'those',
    'what', 'when', 'where', 'how', 'why', 'who', 'whom', 'whose', 'which',
    'you', 'your', 'yours', 'yourself', 'yourselves', 'me', 'my', 'mine',
    'myself', 'we', 'us', 'our', 'ours', 'ourselves', 'he', 'him', 'his',
    'himself', 'she', 'her', 'hers', 'herself', 'it', 'its', 'itself',
    'they', 'them', 'their', 'theirs', 'themselves', 'somebody', 'nobody',
    'everybody', 'anybody', 'are', 'was', 'were', 'been', 'being', 'have',
    'has', 'had', 'does', 'did', 'doing', 'done', 'will', 'would', 'could',
    'should', 'might', 'must', 'shall', 'can', 'not', 'but', 'out', 'off',
    'there', 'here', 'then', 'than', 'too', 'very', 'just', 'now', 'only',
    'also', 'into', 'onto', 'over', 'under', 'after', 'before', 'between',
    'about', 'against', 'through', 'during', 'without', 'within', 'along',
    'around', 'because', 'while', 'again', 'further', 'once', 'all', 'any',
    'both', 'each', 'few', 'more', 'most', 'other', 'some', 'such', 'own',
    'same', 'still', 'ever', 'never', 'always', 'every', 'everything',
    'nothing', 'something', 'someone', 'everyone', 'anything', 'anyone',
    'really', 'actually', 'literally', 'maybe', 'probably', 'almost',
    'already', 'back', 'down', 'away', 'like', 'make', 'made', 'making',
    'get', 'gets', 'got', 'getting', 'know', 'knows', 'knew', 'think',
    'take', 'takes', 'took', 'see', 'seen', 'come', 'came', 'want',
    'wants', 'use', 'using', 'used', 'need', 'needs', 'try', 'tried',
    'trying', 'say', 'says', 'said', 'tell', 'told', 'look', 'looks',
    'give', 'gave', 'find', 'found', 'things', 'thing', 'stuff', 'way',
    'ways', 'time', 'times', 'year', 'years', 'day', 'days', 'today',
    'tonight', 'week', 'month', 'new', 'old', 'good', 'great', 'best',
    'worst', 'top', 'big', 'real', 'true', 'first', 'last', 'next', 'one',
    'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten',
    'hundred', 'thousand', 'million', 'people', 'person', 'man', 'men',
    'woman', 'women', 'guy', 'guys', 'world', 'life', 'story',

    // Contraction fragments & short conversational filler
    'don', 'didn', 'doesn', 'isn', 'aren', 'wasn', 'weren', 'haven', 'hasn',
    'hadn', 'won', 'wouldn', 'couldn', 'shouldn', 'mustn', 'mightn', 'shan',
    'needn', 'cant', 'wont', 'dont', 'didnt', 'doesnt', 'isnt', 'arent',
    'wasnt', 'werent', 'havent', 'hasnt', 'hadnt', 'wouldnt', 'couldnt',
    'shouldnt', 'let', 'ive', 'youre', 'theyre', 'youve', 'theyve',
    'youll', 'theyll', 'youd', 'theyd', 'hes', 'shes', 'thats', 'whats',
    'whos', 'heres', 'theres',

    // Video / platform / broadcast / clickbait / format filler words
    'official', 'video', 'videos', 'audio', 'full', 'live', 'watch',
    'stream', 'streaming', 'news', 'breaking', 'broadcast', 'update',
    'updates', 'report', 'reports', 'daily', 'latest', 'clip', 'clips',
    'short', 'shorts', 'reel', 'reels', 'trailer', 'teaser', 'promo',
    'preview', 'episode', 'episodes', 'season', 'part', 'chapter',
    'series', 'show', 'channel', 'hd', 'uhd', 'fhd', '4k', '8k', '1080p',
    '720p', '480p', '60fps', 'hq', 'remastered', 'remaster', 'uncut',
    'extended', 'version', 'edition', 'original', 'feat', 'featuring',
    'prod', 'remix', 'cover', 'reaction', 'react', 'reacts', 'review',
    'explained', 'explain', 'tutorial', 'guide', 'tips', 'tricks', 'hacks',
    'vlog', 'podcast', 'interview', 'highlights', 'highlight',
    'compilation', 'moments', 'moment', 'funny', 'amazing', 'insane',
    'crazy', 'epic', 'ultimate', 'complete', 'free', 'download',
    'subscribe', 'subtitled', 'subtitles', 'dubbed', 'explicit', 'clean',
    'lyric', 'lyrics', 'visualizer', 'behind', 'scenes', 'bonus',
    'special', 'youtube', 'peertube', 'odysee', 'lbry', 'archive',
    'internet', 'direct', 'web', 'untitled', 'unknown', 'creator',
    'uploaded', 'upload', 'www', 'http', 'https', 'com', 'org', 'net',
  };

  static final RegExp _placeholderTitleRegex = RegExp(
    r'^(youtube|peertube|odysee|direct|web)\s*[•\-|:]\s*\S+$',
    caseSensitive: false,
  );

  static final RegExp _quotedPhraseRegex = RegExp(r'["“]([^"”]+)["”]');

  final LocalLibrary library;
  final SourceHealth health;
  late final OdyseeProvider _odyseeProvider;
  List<String>? _cachedDynamicInvidious;

  LocalRecommendationService({
    required this.library,
    OdyseeProvider? odyseeProvider,
  }) : health = SourceHealth() {
    _odyseeProvider = odyseeProvider ?? OdyseeProvider(health: health);
  }

  Map<String, String> get _headers => const {
        'User-Agent': _browserUserAgent,
        'Accept': 'application/json',
      };

  /// Extracts exact quoted phrases ("...") from a manual search query.
  static List<String> extractQuotedPhrases(String rawQuery) {
    final phrases = <String>[];
    final seen = <String>{};
    for (final match in _quotedPhraseRegex.allMatches(rawQuery)) {
      final phrase = (match.group(1) ?? '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (phrase.isNotEmpty && seen.add(phrase.toLowerCase())) {
        phrases.add(phrase);
      }
    }
    return phrases;
  }

  /// Strips quotation marks for upstream provider APIs that do not parse quotes cleanly.
  static String stripQuotesForUpstream(String rawQuery) {
    return rawQuery
        .replaceAll(RegExp(r'["“”]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Strictly filters candidate videos so every exact quoted phrase appears in metadata.
  static List<VideoItem> filterByQuotedPhrases(
    List<VideoItem> items,
    List<String> quotedPhrases,
  ) {
    if (quotedPhrases.isEmpty) return items;
    final normalizedPhrases = quotedPhrases
        .map((p) => p.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase())
        .where((p) => p.isNotEmpty)
        .toList();
    if (normalizedPhrases.isEmpty) return items;

    return items.where((item) {
      final haystack = [
        item.title,
        item.channelName,
        item.description ?? '',
        item.tags.join(' '),
      ]
          .join(' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .toLowerCase();
      return normalizedPhrases.every(haystack.contains);
    }).toList();
  }

  /// Returns true if a video is considered short-form (<= 60s or /shorts/ URL).
  static bool isShortVideo(VideoItem item) {
    if (item.originalUrl.toLowerCase().contains('/shorts/')) return true;
    final dur = item.duration;
    return dur != null && dur.inSeconds > 0 && dur.inSeconds <= 60;
  }

  /// Drops "Not Today" videos from [items], and watched ones when
  /// `hideWatchedInFeed` is on.
  static List<VideoItem> filterWatched(
    List<VideoItem> items,
    LocalLibrary library,
  ) {
    if (items.isEmpty) return items;
    final watchedKeys =
        library.hideWatchedInFeed ? library.watchedKeys : const <String>{};
    final notToday = library.notTodayKeys();
    if (watchedKeys.isEmpty && notToday.isEmpty) return items;
    return items
        .where((item) =>
            !LocalLibrary.watchKeysFor(item).any(watchedKeys.contains) &&
            !videoIdentityKeys(item).any(notToday.contains))
        .toList();
  }

  /// Filters [items] with the user's current Feed settings: watched videos
  /// (when Hide Watched is on), Not Today, blocked channels, Less Like This,
  /// sites turned off and the Shorts toggle. Keeps the original order.
  static List<VideoItem> filterFeedItems(
    List<VideoItem> items,
    LocalLibrary library,
  ) {
    if (items.isEmpty) return items;
    final disliked = DislikedFamilies(
      library.dislikedTopics,
      strengthOf: library.dislikeStrength,
    );
    final watched = library.hideWatchedInFeed ? library.watchedKeys : const <String>{};
    final notToday = library.notTodayKeys();
    return items.where((item) {
      final site = _providerBucketKey(item);
      if (!library.isProviderEnabled(site) || library.isBlockedVideo(item)) {
        return false;
      }
      if (disliked.leavesOut(item) &&
          _findMatchingFavoriteChannel(item, library.favoriteChannels) == null) {
        return false;
      }
      if (!library.includeShorts && isShortVideo(item)) return false;
      if (watched.isNotEmpty &&
          LocalLibrary.watchKeysFor(item).any(watched.contains)) {
        return false;
      }
      if (notToday.isNotEmpty &&
          LocalRecommendationService.videoIdentityKeys(item)
              .any(notToday.contains)) {
        return false;
      }
      return true;
    }).toList();
  }

  /// Strips generic broadcast and filler stop-words from extracted tokens.
  static List<String> stripBroadcastStopWords(Iterable<String> tokens) {
    return tokens
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty && !_stopWords.contains(t))
        .toList();
  }

  /// Filters search hits to recent uploads within [window] when a timestamp is
  /// available; items without a timestamp are preserved.
  static List<VideoItem> filterRecentUploads(
    List<VideoItem> items, {
    DateTime? now,
    Duration window = recentUploadWindow,
  }) {
    if (items.isEmpty) return const [];
    final cutoff = (now ?? DateTime.now().toUtc()).subtract(window);
    return items.where((item) {
      final published = item.publishedAt;
      if (published == null) return true;
      return !published.toUtc().isBefore(cutoff);
    }).toList();
  }

  /// Selects up to [activeLimit] recent uploads for an active channel, or falls
  /// back to at most [quietLimit] (1) latest upload from the channel's own feed
  /// sorted newest-first when the channel has no recent uploads.
  static List<VideoItem> selectChannelUploadsWithQuietFallback(
    List<VideoItem> channelUploads, {
    DateTime? now,
    Duration recentWindow = recentUploadWindow,
    int activeLimit = favoriteChannelUploadLimit,
    int quietLimit = quietChannelUploadLimit,
  }) {
    if (channelUploads.isEmpty) return const [];
    final sorted = List<VideoItem>.from(channelUploads);
    sortNewestFirst(sorted);
    final cutoff = (now ?? DateTime.now().toUtc()).subtract(recentWindow);
    final recent = sorted.where((item) {
      final published = item.publishedAt;
      return published != null && !published.toUtc().isBefore(cutoff);
    }).toList();
    if (recent.isNotEmpty) {
      return recent.take(activeLimit).toList();
    }
    return sorted.take(quietLimit).toList();
  }

  /// Sorts Feed items newest-first (publishedAt descending), with undated items last.
  static void sortNewestFirst(List<VideoItem> items) {
    items.sort((a, b) {
      final aTime = a.publishedAt;
      final bTime = b.publishedAt;
      if (aTime != null && bTime != null) {
        return bTime.compareTo(aTime);
      }
      if (bTime != null) return 1;
      if (aTime != null) return -1;
      return 0;
    });
  }

  static String _normalizeChannelName(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.startsWith('@')) s = s.substring(1);
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _normalizeChannelId(String? raw) {
    var s = (raw ?? '').trim().toLowerCase();
    if (s.startsWith('@')) s = s.substring(1);
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static FavoriteChannel? _findMatchingFavoriteChannel(
    VideoItem item,
    List<FavoriteChannel> favorites,
  ) {
    final itemHost = item.instanceHost?.trim().toLowerCase() ?? '';
    final isArchive =
        itemHost == 'archive.org' || item.originalUrl.contains('archive.org/');
    final itemChannelId = _normalizeChannelId(item.channelId);
    final itemChannelName = _normalizeChannelName(item.channelName);

    for (final fav in favorites) {
      final favHost = fav.instanceHost?.trim().toLowerCase() ?? '';
      if (isArchive) {
        if (favHost != 'archive.org') continue;
      } else if (fav.platform != item.source) {
        continue;
      }

      if (item.source == VideoPlatform.peertube &&
          itemHost.isNotEmpty &&
          favHost.isNotEmpty &&
          itemHost != favHost) {
        continue;
      }

      final favId = _normalizeChannelId(fav.channelId);
      final favName = _normalizeChannelName(fav.name);

      if (itemChannelId.isNotEmpty && favId.isNotEmpty && favId == itemChannelId) {
        return fav;
      }
      if (itemChannelName.isNotEmpty &&
          favName.isNotEmpty &&
          favName == itemChannelName) {
        return fav;
      }
    }
    return null;
  }

  static List<String> _normalizedChannelKeys(
    VideoItem item,
    List<FavoriteChannel> favorites,
  ) {
    final matchedFav = _findMatchingFavoriteChannel(item, favorites);
    if (matchedFav != null) return ['fav:${matchedFav.id}'];

    final platformKey = _providerBucketKey(item);
    final hostPart = item.source == VideoPlatform.peertube
        ? (item.instanceHost?.trim().toLowerCase() ?? '')
        : '';
    final chId = _normalizeChannelId(item.channelId);
    final chName = _normalizeChannelName(item.channelName);

    final keys = <String>[];
    if (chId.isNotEmpty) {
      keys.add('$platformKey|$hostPart|id:$chId');
    }
    // Archive and Odysee uploads without a creator share a placeholder name.
    // They are not one channel, so the cap must not count them together.
    final isUncredited = chId.isEmpty &&
        ((platformKey == 'archive' && chName == 'internet archive') ||
            (platformKey == 'odysee' && chName == 'odysee'));
    if (chName.isNotEmpty && !isUncredited) {
      final nameKey = '$platformKey|$hostPart|name:$chName';
      if (!keys.contains(nameKey)) {
        keys.add(nameKey);
      }
    }
    if (keys.isEmpty) {
      keys.add('url:${item.originalUrl.trim()}');
    }
    return keys;
  }

  static String _canonicalChannelKey(
    VideoItem item,
    List<FavoriteChannel> favorites,
  ) {
    return _normalizedChannelKeys(item, favorites).first;
  }

  /// Enforces a strict global per-channel counter across the entire merged Feed
  /// (including previously loaded pages via [existingItems]) so no channel
  /// (starred ★ Favorite or general search) exceeds [maxPerChannel].
  static List<VideoItem> capPerChannelItems(
    List<VideoItem> items,
    List<FavoriteChannel> favorites, {
    int maxPerChannel = favoriteChannelUploadLimit,
    Iterable<VideoItem> existingItems = const [],
  }) {
    if (items.isEmpty || maxPerChannel <= 0) return const [];

    final channelCounts = <String, int>{};
    for (final existing in existingItems) {
      for (final key in _normalizedChannelKeys(existing, favorites)) {
        channelCounts[key] = (channelCounts[key] ?? 0) + 1;
      }
    }

    final capped = <VideoItem>[];

    for (final item in items) {
      final keys = _normalizedChannelKeys(item, favorites);
      if (keys.any((k) => (channelCounts[k] ?? 0) >= maxPerChannel)) {
        continue;
      }
      for (final k in keys) {
        channelCounts[k] = (channelCounts[k] ?? 0) + 1;
      }
      capped.add(item);
    }

    return capped;
  }

  /// The source a Feed card counts for: `youtube`, `peertube`, `odysee`,
  /// `archive` or `twitch`.
  static String sourceKeyOf(VideoItem item) => _providerBucketKey(item);

  static String _providerBucketKey(VideoItem item) {
    if (item.instanceHost == 'archive.org' ||
        item.originalUrl.contains('archive.org/')) {
      return 'archive';
    }
    return item.source.name;
  }

  /// Caps items per provider bucket (e.g., max 2 per enabled provider on the
  /// cold-start initial viewport) while preserving round-robin order.
  static List<VideoItem> capPerProviderItems(
    List<VideoItem> items, {
    int maxPerProvider = favoriteChannelUploadLimit,
  }) {
    if (items.isEmpty || maxPerProvider <= 0) return const [];
    final providerCounts = <String, int>{};
    final capped = <VideoItem>[];
    for (final item in items) {
      final providerKey = _providerBucketKey(item);
      final count = providerCounts[providerKey] ?? 0;
      if (count >= maxPerProvider) continue;
      providerCounts[providerKey] = count + 1;
      capped.add(item);
    }
    return capped;
  }

  /// Enforces a post-merge consecutive provider cap on "All" Feed results:
  /// emits items in priority order, temporarily skipping any provider that has
  /// reached [maxConsecutivePerProvider] consecutive items until another enabled
  /// provider emits (resetting the consecutive counter). Never drops valid
  /// remainder items when only one provider remains.
  static List<VideoItem> enforceMaxConsecutivePerProvider(
    List<VideoItem> items, {
    int maxConsecutivePerProvider = 2,
    List<VideoItem> existingItems = const [],
  }) {
    if (items.isEmpty || maxConsecutivePerProvider < 1) {
      return List<VideoItem>.from(items);
    }

    String? lastProvider;
    var consecutiveCount = 0;
    if (existingItems.isNotEmpty) {
      lastProvider = _providerBucketKey(existingItems.last);
      for (var i = existingItems.length - 1; i >= 0; i--) {
        if (_providerBucketKey(existingItems[i]) == lastProvider) {
          consecutiveCount++;
        } else {
          break;
        }
      }
    }

    final remaining = List<VideoItem>.from(items);
    final output = <VideoItem>[];

    while (remaining.isNotEmpty) {
      var pickedIndex = -1;
      for (var i = 0; i < remaining.length; i++) {
        final provider = _providerBucketKey(remaining[i]);
        if (provider != lastProvider ||
            consecutiveCount < maxConsecutivePerProvider) {
          pickedIndex = i;
          break;
        }
      }

      if (pickedIndex == -1) {
        output.addAll(remaining);
        break;
      }

      final chosen = remaining.removeAt(pickedIndex);
      final provider = _providerBucketKey(chosen);
      if (provider == lastProvider) {
        consecutiveCount++;
      } else {
        lastProvider = provider;
        consecutiveCount = 1;
      }
      output.add(chosen);
    }

    return output;
  }

  /// Whether [item] is left out because the user wants less of its word
  /// family. ★ Favorite channels are never affected.
  bool _isLessened(VideoItem item, DislikedFamilies disliked) =>
      disliked.leavesOut(item) &&
      _findMatchingFavoriteChannel(item, library.favoriteChannels) == null;

  static const List<String> _providerRotationOrder = [
    'youtube',
    'peertube',
    'odysee',
    'archive',
    'twitch',
  ];

  static List<VideoItem> _interleaveBucketsCore(
    Map<String, List<VideoItem>> buckets, {
    required int maxConsecutivePerProvider,
  }) {
    if (buckets.isEmpty) return const [];
    if (buckets.length == 1) {
      return List<VideoItem>.from(buckets.values.first);
    }

    final chunkSize =
        maxConsecutivePerProvider < 1 ? 1 : maxConsecutivePerProvider;

    // Enforce strict canonical rotation order:
    // YouTube -> PeerTube -> Odysee -> Archive (-> Twitch -> others).
    final bucketOrder = buckets.keys.toList()
      ..sort((a, b) {
        final aIdx = _providerRotationOrder.indexOf(a);
        final bIdx = _providerRotationOrder.indexOf(b);
        if (aIdx != -1 && bIdx != -1) return aIdx.compareTo(bIdx);
        if (aIdx != -1) return -1;
        if (bIdx != -1) return 1;
        return a.compareTo(b);
      });

    final cursors = <String, int>{for (final k in bucketOrder) k: 0};
    final result = <VideoItem>[];

    while (true) {
      var emittedAny = false;
      for (final key in bucketOrder) {
        final list = buckets[key]!;
        var cursor = cursors[key]!;
        var taken = 0;
        while (cursor < list.length && taken < chunkSize) {
          result.add(list[cursor]);
          cursor++;
          taken++;
          emittedAny = true;
        }
        cursors[key] = cursor;
      }
      if (!emittedAny) break;
    }

    return result;
  }

  static List<VideoItem> _roundRobinFavoriteChannels(
    List<VideoItem> favItems,
    List<FavoriteChannel> favorites,
  ) {
    if (favItems.length <= 1) return List<VideoItem>.from(favItems);

    final byChannel = <String, List<VideoItem>>{};
    for (final item in favItems) {
      final key = _canonicalChannelKey(item, favorites);
      byChannel.putIfAbsent(key, () => <VideoItem>[]).add(item);
    }

    for (final group in byChannel.values) {
      sortNewestFirst(group);
    }

    final orderedGroups = byChannel.values.toList()
      ..sort((a, b) {
        final aTime = a.first.publishedAt;
        final bTime = b.first.publishedAt;
        if (aTime != null && bTime != null) return bTime.compareTo(aTime);
        if (bTime != null) return 1;
        if (aTime != null) return -1;
        return 0;
      });

    final result = <VideoItem>[];
    var pass = 0;
    while (true) {
      var emitted = false;
      for (final group in orderedGroups) {
        if (pass < group.length) {
          result.add(group[pass]);
          emitted = true;
        }
      }
      if (!emitted) break;
      pass++;
    }
    return result;
  }

  /// Sorts each active provider bucket (YouTube, PeerTube, Odysee, Archive,
  /// etc.) newest-first (publishedAt descending) independently — placing that
  /// provider's ★ Favorite channel uploads at the top of its own bucket
  /// round-robined across distinct favorite channels and downranking disliked
  /// topics below — then applies fair 2-by-2 round-robin rotation across enabled
  /// providers (`2 YouTube -> 2 PeerTube -> 2 Odysee -> 2 Archive -> repeat`),
  /// skipping dry providers seamlessly without dropping any remaining items.
  static List<VideoItem> interleaveProviderBuckets(
    List<VideoItem> items, {
    int maxConsecutivePerProvider = 2,
    Iterable<String> dislikedTopics = const [],
    List<FavoriteChannel> favorites = const [],
  }) {
    if (items.length <= 1) return List<VideoItem>.from(items);

    final families = DislikedFamilies(dislikedTopics);
    final dislikedItems = Set<VideoItem>.identity()
      ..addAll(items.where((v) => families.strengthForVideo(v) > 0));

    final buckets = <String, List<VideoItem>>{};
    for (final item in items) {
      final key = _providerBucketKey(item);
      buckets.putIfAbsent(key, () => <VideoItem>[]).add(item);
    }

    // Sort each provider bucket independently:
    // 1. That provider's ★ Favorite channel uploads at the top (round-robined
    //    across distinct favorite channels, newest-first per channel).
    // 2. Non-favorite items below (non-disliked before disliked, newest-first).
    for (final entry in buckets.entries) {
      final list = entry.value;
      final favItems = <VideoItem>[];
      final nonFavItems = <VideoItem>[];
      for (final item in list) {
        if (favorites.isNotEmpty &&
            _findMatchingFavoriteChannel(item, favorites) != null) {
          favItems.add(item);
        } else {
          nonFavItems.add(item);
        }
      }

      nonFavItems.sort((a, b) {
        final aDisliked = dislikedItems.contains(a);
        final bDisliked = dislikedItems.contains(b);
        if (aDisliked != bDisliked) {
          return aDisliked ? 1 : -1;
        }
        final aTime = a.publishedAt;
        final bTime = b.publishedAt;
        if (aTime != null && bTime != null) {
          return bTime.compareTo(aTime);
        }
        if (bTime != null) return 1;
        if (aTime != null) return -1;
        return 0;
      });

      final orderedFavs = favItems.isEmpty
          ? const <VideoItem>[]
          : _roundRobinFavoriteChannels(favItems, favorites);

      buckets[entry.key] = [...orderedFavs, ...nonFavItems];
    }

    return _interleaveBucketsCore(
      buckets,
      maxConsecutivePerProvider: maxConsecutivePerProvider,
    );
  }

  ({
    Set<String> dislikedPhrases,
    Set<String> dislikedTokens,
    Set<String> blockedChannelTokens,
    Set<String> blockedChannelNames,
  }) _collectTasteSuppressionSets() {
    final dislikedPhrases = library.dislikedTopics
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toSet();

    // Words of a larger family stay usable on their own.
    final dislikedTokens = <String>{};
    for (final phrase in dislikedPhrases) {
      if (phrase.contains(' ')) continue;
      for (final tok in _tokenizeRaw(phrase)) {
        if (tok.length >= 3) dislikedTokens.add(tok);
      }
    }

    final blockedChannelTokens = <String>{};
    final blockedChannelNames = <String>{};
    for (final blocked in library.blockedChannels) {
      final normName = _normalizeChannelName(blocked.name);
      if (normName.isNotEmpty) blockedChannelNames.add(normName);
      final normId = _normalizeChannelId(blocked.channelId);
      if (normId.isNotEmpty) blockedChannelNames.add(normId);
      blockedChannelTokens.addAll(_tokenizeRaw(blocked.name));
      if (blocked.channelId != null) {
        blockedChannelTokens.addAll(_tokenizeRaw(blocked.channelId!));
      }
    }

    return (
      dislikedPhrases: dislikedPhrases,
      dislikedTokens: dislikedTokens,
      blockedChannelTokens: blockedChannelTokens,
      blockedChannelNames: blockedChannelNames,
    );
  }

  bool _isSuppressedTopicPhrase(
    String rawTopic, {
    required Set<String> dislikedPhrases,
    required Set<String> blockedChannelNames,
  }) {
    final clean = rawTopic.trim().toLowerCase();
    if (clean.isEmpty) return true;
    if (dislikedPhrases.contains(clean)) return true;
    if (blockedChannelNames.contains(_normalizeChannelName(clean))) return true;
    return DislikedFamilies(dislikedPhrases).strengthFor(clean) > 0;
  }

  /// The subject words of a video that "Less Like This" lowers as one family.
  /// Words disliked before are kept, so a repeated tap finds its family again.
  List<String> extractWordFamilyForVideo(VideoItem item) =>
      _extractTopicKeywords(item, keepDisliked: true);

  /// Extracts clean subject topic keywords from a single video (used by the
  /// "👍 More My Kind" taste button).
  List<String> extractTopicKeywordsForVideo(VideoItem item) =>
      _extractTopicKeywords(item, keepDisliked: false);

  List<String> _extractTopicKeywords(
    VideoItem item, {
    required bool keepDisliked,
  }) {
    final suppression = _collectTasteSuppressionSets();
    final globalChannelTokens = <String>{
      ..._tokenizeRaw(item.channelName),
      if (item.channelId != null) ..._tokenizeRaw(item.channelId!),
      for (final fav in library.favoriteChannels) ...{
        ..._tokenizeRaw(fav.name),
        ..._tokenizeRaw(fav.channelId),
      },
      for (final h in library.history.take(15)) ..._tokenizeRaw(h.channelName),
      for (final b in library.bookmarks.take(10)) ..._tokenizeRaw(b.channelName),
      ...suppression.blockedChannelTokens,
    };
    final tokens = _extractSubjectTokens(
      title: item.title,
      channelName: item.channelName,
      globalChannelTokens: globalChannelTokens,
    );
    final unique = <String>[];
    final seen = <String>{};
    for (final t in tokens) {
      if (suppression.blockedChannelNames.contains(t) ||
          (!keepDisliked &&
              (suppression.dislikedPhrases.contains(t) ||
                  suppression.dislikedTokens.contains(t)))) {
        continue;
      }
      if (seen.add(t)) unique.add(t);
      if (unique.length >= 4) break;
    }
    return unique;
  }

  /// Extracts pure subject/topic keywords from watched and bookmarked video
  /// titles while stripping channel names, raw IDs, brackets, and filler words.
  String deriveQueryFromHistory({String? explicitQuery}) {
    final trimmed = explicitQuery?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;

    final isEarlyTastePhase = library.effectiveInteractionCount <= 5;
    final weightedEntries = <({VideoItem item, int weight})>[];
    final seenUrls = <String>{};

    for (int i = 0; i < library.history.length && i < 15; i++) {
      final item = library.history[i];
      if (!seenUrls.add(item.originalUrl.trim())) continue;
      final weight = isEarlyTastePhase
          ? (i == 0 ? 10 : (i < 5 ? 8 : 3))
          : (i == 0 ? 4 : (i < 4 ? 3 : (i < 8 ? 2 : 1)));
      weightedEntries.add((item: item, weight: weight));
    }

    for (final item in library.bookmarks.take(10)) {
      if (!seenUrls.add(item.originalUrl.trim())) continue;
      weightedEntries.add((item: item, weight: isEarlyTastePhase ? 8 : 2));
    }

    if (weightedEntries.isEmpty && library.boostedTopics.isEmpty) {
      return _defaultFallbackQuery;
    }

    final suppression = _collectTasteSuppressionSets();

    // Collect channel-name tokens across all history/bookmark items,
    // starred ★ Favorite channels, AND blocked channels so creator/channel
    // names are excluded from general topic keyword queries.
    final channelTokens = <String>{
      ...suppression.blockedChannelTokens,
    };
    for (final entry in weightedEntries) {
      channelTokens.addAll(_tokenizeRaw(entry.item.channelName));
      if (entry.item.channelId != null) {
        channelTokens.addAll(_tokenizeRaw(entry.item.channelId!));
      }
    }
    for (final fav in library.favoriteChannels) {
      channelTokens.addAll(_tokenizeRaw(fav.name));
      channelTokens.addAll(_tokenizeRaw(fav.channelId));
    }

    final unigramScores = <String, int>{};
    final bigramScores = <String, int>{};

    // Apply user taste boosts ("👍 More My Kind") with high priority, stripping
    // stop-words, single-letter/fragment tokens, raw pronouns/names, and
    // suppressing any conflicts with dislikedTopics or blockedChannels.
    for (int i = 0; i < library.boostedTopics.length && i < 12; i++) {
      final rawTopic = library.boostedTopics[i].trim().toLowerCase();
      if (_isSuppressedTopicPhrase(
        rawTopic,
        dislikedPhrases: suppression.dislikedPhrases,
        blockedChannelNames: suppression.blockedChannelNames,
      )) {
        continue;
      }
      final boostWeight = isEarlyTastePhase
          ? (i < 5 ? 12 : 6)
          : (i < 4 ? 6 : 4);
      final words = _tokenizeRaw(rawTopic)
          .where((w) =>
              w.length >= 3 &&
              !_stopWords.contains(w) &&
              !channelTokens.contains(w) &&
              !suppression.dislikedPhrases.contains(w) &&
              !suppression.dislikedTokens.contains(w) &&
              !suppression.blockedChannelNames.contains(w) &&
              !_isNoiseToken(w))
          .toList();
      for (final w in words) {
        unigramScores[w] = (unigramScores[w] ?? 0) + boostWeight;
      }
      if (words.length >= 2) {
        final phrase = '${words[0]} ${words[1]}';
        bigramScores[phrase] = (bigramScores[phrase] ?? 0) + boostWeight;
      }
    }

    for (final entry in weightedEntries) {
      final item = entry.item;
      if (library.isBlockedVideo(item)) continue;
      final rawTitle = item.title.trim();
      if (rawTitle.isEmpty ||
          rawTitle.startsWith('http://') ||
          rawTitle.startsWith('https://') ||
          _placeholderTitleRegex.hasMatch(rawTitle)) {
        continue;
      }

      final combinedText = [
        rawTitle,
        if (item.tags.isNotEmpty) item.tags.join(' '),
      ].join(' ');
      final subjectTokens = _extractSubjectTokens(
        title: combinedText,
        channelName: item.channelName,
        globalChannelTokens: channelTokens,
      )
          .where((t) =>
              !suppression.dislikedPhrases.contains(t) &&
              !suppression.dislikedTokens.contains(t) &&
              !suppression.blockedChannelNames.contains(t))
          .toList();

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
        .replaceAll(RegExp(r"n['’]t\b"), '')
        .replaceAll(RegExp(r"['’](?:re|ve|ll|d|m|s)\b"), '')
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

    // Remove URLs, hashtags, @handles, and bracketed/parenthetical metadata tags.
    cleaned = cleaned.replaceAll(RegExp(r'https?:\/\/\S+'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'#\S+'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'@\S+'), ' ');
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

  static const int providerPageLimit = 30;

  final Map<String, String> _pipedNextPageTokens = <String, String>{};
  bool _lastBrowseUsedYouTubeTrending = false;

  bool get hasLocalTasteSignals =>
      library.history.isNotEmpty ||
      library.bookmarks.isNotEmpty ||
      library.favoriteChannels.isNotEmpty ||
      library.boostedTopics.isNotEmpty ||
      library.effectiveInteractionCount >= 3;

  static String resolvedDeviceLanguage() {
    final code = PlatformDispatcher.instance.locale.languageCode
        .trim()
        .toLowerCase();
    if (code.isEmpty || code == 'und') return 'en';
    return code;
  }

  Future<List<VideoItem>> fetchFeed({
    String? query,
    String platformFilter = 'all',
    List<String> connectedPeerTubeHosts = const [],
    int page = 1,
    Future<List<VideoItem>> Function()? fetchExtraTier2,
  }) async {
    final safePage = page < 1 ? 1 : page;
    if (safePage == 1) {
      _pipedNextPageTokens.clear();
      _lastBrowseUsedYouTubeTrending = false;
    }

    final hasExplicitQuery = query != null && query.trim().isNotEmpty;
    final normalizedFilter = platformFilter.toLowerCase().trim();
    if (normalizedFilter == 'twitch') {
      if (!library.isProviderEnabled('twitch')) return const <VideoItem>[];
      if (!hasExplicitQuery) {
        if (safePage > 1) return const <VideoItem>[];
        return _fetchTwitchBrowse();
      }
    }

    final isFreshGlobalBrowse = !hasExplicitQuery && !hasLocalTasteSignals;

    if (isFreshGlobalBrowse && normalizedFilter != 'twitch') {
      final seeded = await _fetchColdStartSeedFeed(
        platformFilter: normalizedFilter,
        connectedPeerTubeHosts: connectedPeerTubeHosts,
        page: safePage,
      );
      if (seeded.isNotEmpty) {
        return seeded;
      }
    }

    if (hasExplicitQuery) {
      return _fetchExplicitSearchFeed(
        query: query.trim(),
        normalizedFilter: normalizedFilter,
        connectedPeerTubeHosts: connectedPeerTubeHosts,
        page: safePage,
      );
    }

    if (safePage == 1) {
      return _fetchFiveTierBrowsePage1(
        normalizedFilter: normalizedFilter,
        connectedPeerTubeHosts: connectedPeerTubeHosts,
        fetchExtraTier2: fetchExtraTier2,
      );
    }

    // Page > 1 (Load More): fetch deeper pages across all enabled providers
    // and return them in strict 2-by-2 provider rotation without artificial host caps.
    return _fetchPersonalizedBrowseNextPage(
      normalizedFilter: normalizedFilter,
      connectedPeerTubeHosts: connectedPeerTubeHosts,
      page: safePage,
    );
  }

  /// Twitch's own tab: the starred channels first, then the most watched live
  /// streams of the moment, so it is never empty for lack of a star.
  Future<List<VideoItem>> _fetchTwitchBrowse() async {
    final (favorites, popular) = await (
      _guardProvider(() => _fetchFavoriteChannelUploads('twitch')),
      _guardProvider(_fetchTwitchPopular),
    ).wait;
    final disliked = _dislikedFamilies();
    final seenUrls = <String>{};
    return [
      for (final item in filterWatched([...favorites, ...popular], library))
        if (!library.isBlockedVideo(item) &&
            !_isLessened(item, disliked) &&
            seenUrls.add(item.originalUrl))
          item,
    ];
  }

  /// Uploads of favorites that were late for the first page of a site's tab.
  /// They come with the next one.
  List<VideoItem> _lateUploads = [];

  Future<List<VideoItem>> _fetchPersonalizedBrowseNextPage({
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
    required int page,
  }) async {
    final derivedQuery = deriveQueryFromHistory();
    final hasCustomTasteQuery =
        derivedQuery.isNotEmpty && derivedQuery != _defaultFallbackQuery;

    final futures = <Future<List<VideoItem>>>[
      _fetchTier5Fresh(
        normalizedFilter: normalizedFilter,
        connectedPeerTubeHosts: connectedPeerTubeHosts,
        page: page,
        limit: providerPageLimit,
        youTubeFallbackQuery: derivedQuery,
      ),
      if (hasCustomTasteQuery && normalizedFilter != 'twitch')
        _searchEnabledProvidersForQuery(
          upstreamQuery: derivedQuery,
          rawQuery: derivedQuery,
          normalizedFilter: normalizedFilter,
          connectedPeerTubeHosts: connectedPeerTubeHosts,
          limit: providerPageLimit,
          page: page,
          recentOnly: false,
        ),
    ];

    final groups = [
      for (final group in await Future.wait(futures))
        filterWatched(group, library),
      filterWatched([..._lateUploads], library),
    ];
    _lateUploads.clear();
    final disliked = _dislikedFamilies();
    final combined = <VideoItem>[];
    final seenUrls = <String>{};
    for (final group in groups) {
      for (final item in group) {
        if (library.isBlockedVideo(item)) continue;
        if (_isLessened(item, disliked)) continue;
        if (!library.includeShorts && isShortVideo(item)) continue;
        if (seenUrls.add(item.originalUrl)) {
          combined.add(item);
        }
      }
    }

    combined.removeWhere(isTooOld);
    sortNewestFirst(combined);
    final capped = capPerChannelItems(
      combined,
      library.favoriteChannels,
      maxPerChannel: favoriteChannelUploadLimit,
    );
    final interleaved = interleaveProviderBuckets(
      capped,
      maxConsecutivePerProvider: 2,
      dislikedTopics: library.dislikedTopics,
      favorites: library.favoriteChannels,
    );
    if (normalizedFilter == 'all') {
      return enforceMaxConsecutivePerProvider(
        interleaved,
        maxConsecutivePerProvider: 2,
      );
    }
    return interleaved;
  }

  /// Identity keys of [item] for the Feed's seen list, so one video matches
  /// across URL variants and PeerTube instances.
  static Set<String> videoIdentityKeys(VideoItem item) {
    final uuid = item.source == VideoPlatform.peertube
        ? _uuidRegex.firstMatch(item.id)?.group(0)
        : null;
    return {
      'url:${item.originalUrl.trim()}',
      if (uuid != null) 'peertube:${uuid.toLowerCase()}',
      ...LocalLibrary.watchKeysFor(item),
    };
  }

  static final RegExp _uuidRegex = RegExp(
    r'[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}',
    caseSensitive: false,
  );

  /// Starts a new personalized Feed. Call [FeedCycleSession.nextPage] for the
  /// first page and for each Load More.
  ///
  /// [site] makes it the Feed of that site's own tab: the same rules as "All",
  /// with the videos of that site only.
  ///
  /// [lastShownAt] tells when an earlier Feed showed a video, or null. That
  /// never hides a video: it only comes after the ones not shown yet.
  ///
  /// [randomShownAt] tells the same for the random videos, which do not come
  /// back while their site has others. Without it, [lastShownAt] is used.
  FeedCycleSession startFeedCycle({
    required Set<String> seenVideoIds,
    String? site,
    List<String> connectedPeerTubeHosts = const [],
    Future<List<VideoItem>> Function()? fetchExtraTier2,
    bool Function(VideoItem item)? isAllowed,
    int? Function(VideoItem item)? lastShownAt,
    int? Function(VideoItem item)? randomShownAt,
    Random? random,
  }) {
    _pipedNextPageTokens.clear();
    return FeedCycleSession._(
      this,
      site: site,
      seenVideoIds: seenVideoIds,
      peerTubeHosts: connectedPeerTubeHosts.isNotEmpty
          ? connectedPeerTubeHosts
          : _defaultPeerTubeHosts,
      fetchExtraTier2: fetchExtraTier2,
      isAllowed: isAllowed,
      lastShownAt: lastShownAt,
      randomShownAt: randomShownAt ?? lastShownAt,
      random: random ?? Random(),
    );
  }

  /// Fetches one page from one provider: its newest videos when [query] is
  /// empty, otherwise matches for [query]. [isNew] tells videos already fetched
  /// apart, so YouTube can try other mirrors when a later page only repeats.
  Future<List<VideoItem>> _fetchProviderPage(
    String provider, {
    required String query,
    required int page,
    required List<String> peerTubeHosts,
    required bool Function(VideoItem item) isNew,
  }) async {
    const limit = providerPageLimit;
    final isNewOnLaterPage = page > 1 ? isNew : null;
    return _guardProvider(() {
      switch (provider) {
        case 'youtube':
          return _youTubeWithRssFallback(
            () => _searchYouTubeMirrors(
              query.isEmpty ? _newThingsQuery() : query,
              limit: limit,
              page: page,
              sortByDate: query.isEmpty,
              isNew: isNewOnLaterPage,
            ),
            query: query,
            page: page,
          );
        case 'peertube':
          return _searchPeerTube(
            query,
            peerTubeHosts,
            limit: limit,
            page: page,
          );
        case 'odysee':
          return _odyseeProvider.searchVideos(
            query,
            limit: limit,
            page: page,
            holdNewUploads: true,
          );
        case 'archive':
          return _searchInternetArchive(
            query,
            rows: limit,
            page: page,
            sortByNewest: true,
          );
        default:
          return Future.value(const <VideoItem>[]);
      }
    });
  }

  /// The user's languages, the phone's or the browser's first choice first.
  static List<String> _languages() => {
        resolvedDeviceLanguage(),
        for (final locale in PlatformDispatcher.instance.locales)
          locale.languageCode.toLowerCase(),
      }.where((code) => code.length == 2).toList();

  static const Map<String, String> _archiveLanguages = {
    'en': 'eng OR English',
    'fr': 'fre OR fra OR French',
    'es': 'spa OR Spanish',
    'de': 'ger OR deu OR German',
    'pt': 'por OR Portuguese',
    'it': 'ita OR Italian',
    'nl': 'dut OR nld OR Dutch',
    'ru': 'rus OR Russian',
    'zh': 'chi OR zho OR Chinese',
    'ja': 'jpn OR Japanese',
    'ar': 'ara OR Arabic',
    'hi': 'hin OR Hindi',
  };

  /// One page of the popular videos of one site: in the user's languages, or
  /// with [anyLanguage] the site's general list. YouTube and Twitch have one
  /// page, without a language.
  Future<List<VideoItem>> _fetchPopularPage(
    String provider,
    int page, {
    required bool anyLanguage,
  }) {
    final languages = anyLanguage ? const <String>[] : _languages();
    return _guardProvider(() async {
      switch (provider) {
        case 'youtube':
          return page == 1 && !anyLanguage
              ? await _fetchYouTubePopular()
              : const [];
        case 'peertube':
          return _fetchPeerTubePopular(page, languages);
        case 'odysee':
          return _odyseeProvider.fetchPopular(
            limit: providerPageLimit,
            page: page,
            languages: languages,
          );
        case 'archive':
          return _searchInternetArchive(
            '',
            rows: providerPageLimit,
            page: page,
            popularIn: languages,
          );
        case 'twitch':
          return page == 1 && !anyLanguage
              ? await _fetchTwitchPopular()
              : const [];
        default:
          return const [];
      }
    });
  }

  /// The most watched live streams on Twitch, one per channel.
  Future<List<VideoItem>> _fetchTwitchPopular() async {
    const query = r'''
      query UsherPopularTwitch {
        streams(first: 30) {
          edges {
            node {
              title
              createdAt
              viewersCount
              previewImageURL(width: 640, height: 360)
              broadcaster {
                login
                displayName
              }
              game {
                name
              }
            }
          }
        }
      }
    ''';
    try {
      final res = await http
          .post(
            Uri.parse(_twitchGqlEndpoint),
            headers: const {
              'Client-ID': _twitchGqlClientId,
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'query': query}),
          )
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) {
        health.failed('twitch', SourceHealth.reasonForStatus(res.statusCode));
        return const [];
      }
      final decoded = jsonDecode(res.body);
      final data = decoded is Map ? decoded['data'] : null;
      final streams = data is Map ? data['streams'] : null;
      final edges = streams is Map ? streams['edges'] : null;
      if (edges is! List) {
        health.failed('twitch', 'unexpected answer');
        return const [];
      }
      health.answered('twitch');

      final items = <VideoItem>[];
      for (final edge in edges) {
        final node = edge is Map ? edge['node'] : null;
        final broadcaster = node is Map ? node['broadcaster'] : null;
        if (node is! Map || broadcaster is! Map) continue;
        final login = broadcaster['login']?.toString().trim().toLowerCase();
        if (login == null || login.isEmpty) continue;
        final name = broadcaster['displayName']?.toString().trim() ?? '';
        final title = node['title']?.toString().trim() ?? '';
        final game = node['game'];
        final gameName = game is Map ? game['name']?.toString().trim() : null;
        items.add(
          VideoItem(
            id: 'twitch_live_$login',
            title: title.isEmpty ? 'Live on Twitch' : 'LIVE: $title',
            channelName: name.isEmpty ? login : name,
            channelId: login,
            thumbnailUrl: node['previewImageURL']?.toString(),
            originalUrl: 'https://www.twitch.tv/$login',
            instanceHost: 'twitch.tv',
            publishedAt: _parseFlexibleDate(node['createdAt']?.toString()),
            tags: [if (gameName != null && gameName.isNotEmpty) gameName],
            source: VideoPlatform.twitch,
            viewCount: _viewCount(node['viewersCount']),
          ),
        );
      }
      return items;
    } catch (e) {
      health.failed('twitch', SourceHealth.reasonFor(e));
      return const [];
    }
  }

  /// The popular lists of the YouTube helper sites. They have no language.
  Future<List<VideoItem>> _fetchYouTubePopular() async {
    final country = PlatformDispatcher.instance.locale.countryCode ?? 'US';
    final lists = await Future.wait([
      _firstNonEmpty([
        for (final base in _invidiousInstances)
          _queryInvidiousTrending(base, limit: 60, path: 'popular'),
      ]),
      _firstNonEmpty([
        for (final base in _pipedInstances)
          _queryPipedTrending(base, limit: 60, region: country),
      ]),
    ]);
    final seen = <String>{};
    final popular = [
      ...lists.first,
      // This list is mostly live streams, which are not for a random card.
      ...lists.last.where((v) => v.durationSeconds > 0),
    ].where((v) => seen.add(v.originalUrl)).toList();
    if (popular.isNotEmpty) health.answered('youtube');
    return popular;
  }

  /// The most liked PeerTube videos of the last 30 days.
  Future<List<VideoItem>> _fetchPeerTubePopular(
    int page,
    List<String> languages,
  ) async {
    try {
      final since = DateTime.now().toUtc().subtract(const Duration(days: 30));
      final res = await http
          .get(
            Uri.https('sepiasearch.org', '/api/v1/search/videos', {
              'sort': '-likes',
              'startDate': since.toIso8601String(),
              'nsfw': 'false',
              if (languages.isNotEmpty) 'languageOneOf': languages,
              'count': '$providerPageLimit',
              'start': '${(page - 1) * providerPageLimit}',
            }),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      health.answered('peertube');
      return [
        for (final raw in decoded['data'] as List<dynamic>? ?? const [])
          if (_parsePeerTubeSearchItem(raw, fallbackHost: '')
              case final item?)
            item,
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Keeps the videos that hold all words of a typed search, small words aside.
  /// Of a long search, three words out of four are enough.
  static List<VideoItem> keepWordsTogether(
    List<VideoItem> items,
    String query,
  ) {
    final words = WordFamily.wordsOf(_plain(query))
        .where((w) => !_stopWords.contains(w))
        .toSet();
    if (words.length < 2) return items;
    final needed = words.length <= 3 ? words.length : (words.length * 0.75).ceil();
    return items
        .where((v) => _heldWords(v, words, withChannel: true) >= needed)
        .toList();
  }

  /// Explicit manual search across all enabled providers + matching favorite uploads.
  Future<List<VideoItem>> _fetchExplicitSearchFeed({
    required String query,
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
    required int page,
  }) async {
    final quotedPhrases = extractQuotedPhrases(query);
    final upstreamQuery =
        quotedPhrases.isNotEmpty ? stripQuotesForUpstream(query) : query;

    final providerFuture = normalizedFilter == 'twitch'
        ? (page == 1
            ? _guardProvider(_fetchTwitchPopular)
            : Future.value(const <VideoItem>[]))
        : _searchEnabledProvidersForQuery(
            upstreamQuery: upstreamQuery,
            rawQuery: query,
            normalizedFilter: normalizedFilter,
            connectedPeerTubeHosts: connectedPeerTubeHosts,
            limit: providerPageLimit,
            page: page,
            recentOnly: false,
          );

    final shouldCheckFavorites = page == 1 &&
        library.favoriteChannels.isNotEmpty &&
        (normalizedFilter == 'twitch' ||
            library.favoriteChannels.any(
              (c) => _channelMatchesFilter(c, normalizedFilter),
            ));
    final favoriteFuture = shouldCheckFavorites
        ? _guardProvider(() => _fetchFavoriteChannelUploads(normalizedFilter))
        : Future.value(const <VideoItem>[]);

    final results = await Future.wait<List<VideoItem>>([
      favoriteFuture,
      providerFuture,
    ]);

    final searchTerms = _extractSearchTerms(upstreamQuery);
    final matchingFavorites = results[0].where((item) {
      if (quotedPhrases.isNotEmpty &&
          filterByQuotedPhrases([item], quotedPhrases).isEmpty) {
        return false;
      }
      if (searchTerms.isEmpty) return true;
      final haystack = [
        item.title,
        item.channelName,
        item.channelId ?? '',
        item.description ?? '',
        item.tags.join(' '),
      ].join(' ').toLowerCase();
      return searchTerms.every(haystack.contains);
    }).toList();

    final merged = <VideoItem>[];
    final seenUrls = <String>{};
    for (final list in [matchingFavorites, results[1]]) {
      for (final item in list) {
        if (library.isBlockedVideo(item)) continue;
        if (!library.includeShorts && isShortVideo(item)) continue;
        if (seenUrls.add(item.originalUrl)) {
          merged.add(item);
        }
      }
    }

    var filtered = quotedPhrases.isNotEmpty
        ? filterByQuotedPhrases(merged, quotedPhrases)
        : keepWordsTogether(merged, query);

    if (normalizedFilter == 'twitch' && quotedPhrases.isEmpty) {
      final queryTerms = _tokenizeRaw(upstreamQuery);
      if (queryTerms.isNotEmpty) {
        filtered = filtered.where((item) {
          final haystack = [
            item.title,
            item.channelName,
            item.channelId ?? '',
            item.tags.join(' '),
          ].join(' ').toLowerCase();
          return queryTerms.every((term) => haystack.contains(term));
        }).toList();
      }
    }

    sortNewestFirst(filtered);
    final capped = capPerChannelItems(
      filtered,
      library.favoriteChannels,
      maxPerChannel: favoriteChannelUploadLimit,
    );

    final interleaved = interleaveProviderBuckets(
      capped,
      maxConsecutivePerProvider: 2,
      dislikedTopics: library.dislikedTopics,
      favorites: library.favoriteChannels,
    );
    if (normalizedFilter == 'all') {
      return enforceMaxConsecutivePerProvider(
        interleaved,
        maxConsecutivePerProvider: 2,
      );
    }
    return interleaved;
  }

  /// Fetches ★ Favorite channel uploads, taste-based discovery (Likes/Bookmarks +
  /// Watch History Habits), and Fresh browse across all enabled providers in
  /// parallel, prioritizing ★ Favorites at the top of each provider's own
  /// newest-first bucket and merging enabled buckets in strict 2-by-2 rotation.
  Future<List<VideoItem>> _fetchFiveTierBrowsePage1({
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
    Future<List<VideoItem>> Function()? fetchExtraTier2,
  }) async {
    final likesQueries = deriveLikesQueries();
    final habitQueries = deriveHabitQueries();

    final late = _lateUploads = <VideoItem>[];
    final tier2Future =
        _fetchFavoriteChannelUploads(normalizedFilter, onLate: late.addAll);
    final extraTier2Future = fetchExtraTier2 != null
        ? _guardProvider(fetchExtraTier2, timeout: const Duration(seconds: 8))
        : Future.value(const <VideoItem>[]);
    final tier3Future = (normalizedFilter == 'twitch' || likesQueries.isEmpty)
        ? Future.value(const <VideoItem>[])
        : _fetchTier3Likes(
            queries: likesQueries,
            normalizedFilter: normalizedFilter,
            connectedPeerTubeHosts: connectedPeerTubeHosts,
          );
    final tier4Future = (normalizedFilter == 'twitch' || habitQueries.isEmpty)
        ? Future.value(const <VideoItem>[])
        : _fetchTier4Habits(
            queries: habitQueries,
            normalizedFilter: normalizedFilter,
            connectedPeerTubeHosts: connectedPeerTubeHosts,
          );
    final tier5Future = normalizedFilter == 'twitch'
        ? Future.value(const <VideoItem>[])
        : _fetchTier5Fresh(
            normalizedFilter: normalizedFilter,
            connectedPeerTubeHosts: connectedPeerTubeHosts,
            page: 1,
            limit: providerPageLimit,
          );

    final tiers = [
      tier2Future,
      extraTier2Future,
      tier3Future,
      tier4Future,
      tier5Future,
    ];
    final fetched = List<List<VideoItem>>.filled(tiers.length, const []);
    for (final (i, tier) in tiers.indexed) {
      tier.then((items) => fetched[i] = items, onError: (Object _) {});
    }
    // The favorites have their own limit; the others do not hold them.
    var hasFavorites = false;
    tier2Future.then((_) => hasFavorites = true, onError: (Object _) {
      hasFavorites = true;
    });
    await _waitEnough(
      Future.wait(tiers),
      () => hasFavorites && fetched.any((items) => items.isNotEmpty),
      soon: const Duration(seconds: 4),
      late: const Duration(seconds: 16),
    );
    // Filter before the channel caps below, so unwatched videos fill the slots.
    final results = [
      for (final group in fetched) filterWatched(group, library),
    ];

    final disliked = _dislikedFamilies();
    final favoriteUploads = <VideoItem>[];
    final seenUrls = <String>{};
    final fetchedFavoriteIds = <String>{};

    for (final item in results[0]) {
      if (library.isBlockedVideo(item)) continue;
      if (_isLessened(item, disliked)) continue;
      if (!library.includeShorts && isShortVideo(item)) continue;
      if (seenUrls.add(item.originalUrl)) {
        favoriteUploads.add(item);
        final matchedFav =
            _findMatchingFavoriteChannel(item, library.favoriteChannels);
        if (matchedFav != null) {
          fetchedFavoriteIds.add(matchedFav.id);
        }
      }
    }

    final discoveryCandidates = <VideoItem>[];
    for (final group in [results[1], results[2], results[3], results[4]]) {
      for (final item in group) {
        if (library.isBlockedVideo(item)) continue;
        if (_isLessened(item, disliked)) continue;
        if (!library.includeShorts && isShortVideo(item)) continue;
        final matchedFav =
            _findMatchingFavoriteChannel(item, library.favoriteChannels);
        // Preserve each favorite channel's strict max-2 active / max-1 quiet cap
        // already selected in _fetchFavoriteChannelUploads.
        if (matchedFav != null && fetchedFavoriteIds.contains(matchedFav.id)) {
          continue;
        }
        if (seenUrls.add(item.originalUrl)) {
          discoveryCandidates.add(item);
        }
      }
    }
    sortNewestFirst(discoveryCandidates);

    final combined = <VideoItem>[
      ...favoriteUploads,
      ...discoveryCandidates,
    ];
    // Old posts only when there is nothing else, so that a tab is not empty.
    if (!combined.every(isTooOld)) combined.removeWhere(isTooOld);
    final capped = capPerChannelItems(
      combined,
      library.favoriteChannels,
      maxPerChannel: favoriteChannelUploadLimit,
    );

    final interleaved = interleaveProviderBuckets(
      capped,
      maxConsecutivePerProvider: 2,
      dislikedTopics: library.dislikedTopics,
      favorites: library.favoriteChannels,
    );

    if (normalizedFilter == 'all') {
      return enforceMaxConsecutivePerProvider(
        interleaved,
        maxConsecutivePerProvider: 2,
      );
    }
    return interleaved;
  }

  DislikedFamilies _dislikedFamilies() => DislikedFamilies(
        library.dislikedTopics,
        strengthOf: library.dislikeStrength,
      );

  /// Search words of each usable boosted topic ("👍 More My Kind"), without
  /// filler words, channel names, and disliked or blocked terms.
  List<List<String>> _cleanBoostedTopics(
    ({
      Set<String> dislikedPhrases,
      Set<String> dislikedTokens,
      Set<String> blockedChannelTokens,
      Set<String> blockedChannelNames,
    }) suppression,
    Set<String> channelTokens,
  ) {
    final topics = <List<String>>[];
    for (final rawTopic in library.boostedTopics.take(12)) {
      final clean = rawTopic.trim().toLowerCase();
      if (_isSuppressedTopicPhrase(
        clean,
        dislikedPhrases: suppression.dislikedPhrases,
        blockedChannelNames: suppression.blockedChannelNames,
      )) {
        continue;
      }
      final words = _tokenizeRaw(clean)
          .where((w) =>
              w.length >= 3 &&
              !_stopWords.contains(w) &&
              !channelTokens.contains(w) &&
              !suppression.dislikedPhrases.contains(w) &&
              !suppression.dislikedTokens.contains(w) &&
              !suppression.blockedChannelNames.contains(w) &&
              !_isNoiseToken(w))
          .toList();
      if (words.isNotEmpty) topics.add(words);
    }
    return topics;
  }

  /// Whether [item] holds every word of [query], so "red car" never brings a
  /// video about something else red.
  static bool holdsAllWords(
    VideoItem item,
    String query, {
    bool withDescription = true,
  }) {
    final words = WordFamily.wordsOf(_plain(query));
    return _heldWords(item, words, withDescription: withDescription) ==
        words.length;
  }

  static int _heldWords(
    VideoItem item,
    Set<String> words, {
    bool withChannel = false,
    bool withDescription = true,
  }) {
    final text = _plain([
      item.title,
      if (withDescription) item.description ?? '',
      ...item.tags,
      if (withChannel) ...[item.channelName, item.channelId ?? ''],
    ].join(' '));
    final textWords = WordFamily.wordsOf(text);
    // Chinese, Japanese and similar texts have no spaces between words.
    return words
        .where((w) =>
            textWords.contains(w) ||
            (w.runes.any((r) => r >= 0x0E00) && text.contains(w)))
        .length;
  }

  /// Lower case without accents.
  static String _plain(String text) {
    const from = 'àáâãäåçèéêëìíîïñòóôõöùúûüýÿ';
    const to = 'aaaaaaceeeeiiiinooooouuuuyy';
    final buffer = StringBuffer();
    for (final char in text.toLowerCase().split('')) {
      final at = from.indexOf(char);
      buffer.write(at < 0 ? char : to[at]);
    }
    return buffer.toString();
  }

  /// The two neighboring words of a title that say most: shared with the
  /// user's other videos first, then those the uploader also gave as tags.
  static List<String> _bestPhrase(
    List<String> words,
    VideoItem item, [
    Map<String, int> shared = const {},
  ]) {
    if (words.length <= 2) return words;
    final tags = WordFamily.wordsOf(item.tags.join(' '));
    int rank(String w) =>
        max(0, (shared[w] ?? 0) - 1) * 2 +
        (WordFamily.wordsOf(w).any(tags.contains) ? 1 : 0);
    var best = 0;
    for (var i = 1; i < words.length - 1; i++) {
      if (rank(words[i]) + rank(words[i + 1]) >
          rank(words[best]) + rank(words[best + 1])) {
        best = i;
      }
    }
    return words.sublist(best, best + 2);
  }

  /// The topic "👍 More My Kind" saves for a video: its words stay together.
  String extractTopicPhraseForVideo(VideoItem item) =>
      _bestPhrase(extractTopicKeywordsForVideo(item), item).join(' ');

  /// The user's topics for the "All" Feed, in the order they are served:
  /// bookmarks, "👍 More My Kind", then the videos watched lately.
  FeedInterests deriveInterests() {
    final suppression = _collectTasteSuppressionSets();
    final interests = FeedInterests();
    final favoriteTokens = <String>{
      ...suppression.blockedChannelTokens,
      for (final fav in library.favoriteChannels) ...{
        ..._tokenizeRaw(fav.name),
        ..._tokenizeRaw(fav.channelId),
      },
    };

    List<String> tokensOf(VideoItem item) => _extractSubjectTokens(
          title: item.title.trim(),
          channelName: item.channelName,
          globalChannelTokens: favoriteTokens,
        )
            .where((t) =>
                !suppression.dislikedPhrases.contains(t) &&
                !suppression.dislikedTokens.contains(t) &&
                !suppression.blockedChannelNames.contains(t))
            .toSet()
            .toList();

    bool isUsable(VideoItem item) {
      final title = item.title.trim();
      return title.isNotEmpty &&
          !title.startsWith('http') &&
          !_placeholderTitleRegex.hasMatch(title) &&
          !library.isBlockedVideo(item);
    }

    void addVideos(List<VideoItem> items, InterestTier tier) {
      final words = {for (final item in items) item: tokensOf(item)};
      final shared = <String, int>{};
      for (final word in words.values.expand((w) => w)) {
        shared[word] = (shared[word] ?? 0) + 1;
      }
      for (final item in items) {
        interests.add(
          _bestPhrase(words[item]!, item, shared),
          tier,
          source: tier == InterestTier.history ? item.originalUrl : null,
        );
      }
    }

    final bookmarks = library.bookmarks.where(isUsable).take(12).toList();
    addVideos(bookmarks, InterestTier.bookmark);

    // Before v0.21 each word was saved alone, the last one first. Two that
    // stand together in a saved or watched title are one topic again.
    final titles = [
      for (final item in bookmarks.followedBy(library.history.take(30)))
        tokensOf(item),
    ];
    final boosted = _cleanBoostedTopics(suppression, favoriteTokens);
    for (var i = 0; i < boosted.length; i++) {
      var words = boosted[i];
      if (words.length == 1 && i + 1 < boosted.length) {
        final next = boosted[i + 1];
        final belongTogether = next.length == 1 &&
            titles.any((t) =>
                t.contains(next.first) &&
                t.indexOf(next.first) + 1 == t.indexOf(words.first));
        if (belongTogether) {
          words = [next.first, words.first];
          i++;
        }
      }
      interests.add(words.take(3).toList(), InterestTier.boosted);
    }

    addVideos(
      library.history
          .where((v) => isUsable(v) && library.isHistoryOpen(v))
          .take(15)
          .toList(),
      InterestTier.history,
    );
    return interests;
  }

  /// What YouTube is asked for when no helper site has a popular list. Not a
  /// topic of the user, which has its own place.
  static String _newThingsQuery() =>
      _sciencePresetsByLang[resolvedDeviceLanguage()] ??
      _defaultFallbackQuery;

  /// Tier 3: Derives clean topic queries from explicit `boostedTopics` and
  /// saved `bookmarks`, suppressing any overlap with `dislikedTopics` or `blockedChannels`.
  List<String> deriveLikesQueries() {
    final suppression = _collectTasteSuppressionSets();
    final channelTokens = <String>{
      ...suppression.blockedChannelTokens,
      for (final b in library.bookmarks.take(12)) ..._tokenizeRaw(b.channelName),
      for (final fav in library.favoriteChannels) ...{
        ..._tokenizeRaw(fav.name),
        ..._tokenizeRaw(fav.channelId),
      },
    };

    final queries = <String>[];
    final seenQueries = <String>{};

    // 1. Explicit boostedTopics ("👍 More My Kind")
    final boostedTokens = <String>[];
    for (final words in _cleanBoostedTopics(suppression, channelTokens)) {
      for (final w in words) {
        if (!boostedTokens.contains(w)) boostedTokens.add(w);
      }
    }
    if (boostedTokens.isNotEmpty) {
      final q = boostedTokens.take(3).join(' ');
      if (seenQueries.add(q)) queries.add(q);
    }

    // 2. Saved bookmarks
    final bookmarkScores = <String, int>{};
    for (final item in library.bookmarks.take(12)) {
      if (library.isBlockedVideo(item)) continue;
      final combinedText = [
        item.title,
        if (item.tags.isNotEmpty) item.tags.join(' '),
      ].join(' ');
      final tokens = _extractSubjectTokens(
        title: combinedText,
        channelName: item.channelName,
        globalChannelTokens: channelTokens,
      ).where((t) =>
          !suppression.dislikedPhrases.contains(t) &&
          !suppression.dislikedTokens.contains(t) &&
          !suppression.blockedChannelNames.contains(t));
      for (final t in tokens) {
        bookmarkScores[t] = (bookmarkScores[t] ?? 0) + 1;
      }
    }
    if (bookmarkScores.isNotEmpty) {
      final sorted = bookmarkScores.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final q = sorted.take(3).map((e) => e.key).join(' ');
      if (q.isNotEmpty && seenQueries.add(q)) {
        queries.add(q);
      }
    }

    return queries;
  }

  /// Tier 4: Extracts recurring subject keywords from recent `watchHistory`
  /// titles and tags, stripping channel names, fragments, and broadcast stop-words.
  List<String> deriveHabitQueries() {
    if (library.history.isEmpty) return const [];

    final suppression = _collectTasteSuppressionSets();
    final channelTokens = <String>{
      ...suppression.blockedChannelTokens,
      for (final h in library.history.take(15)) ...{
        ..._tokenizeRaw(h.channelName),
        if (h.channelId != null) ..._tokenizeRaw(h.channelId!),
      },
      for (final fav in library.favoriteChannels) ...{
        ..._tokenizeRaw(fav.name),
        ..._tokenizeRaw(fav.channelId),
      },
    };

    final isEarlyTastePhase = library.effectiveInteractionCount <= 5;
    final unigramScores = <String, int>{};
    final bigramScores = <String, int>{};

    for (int i = 0; i < library.history.length && i < 15; i++) {
      final item = library.history[i];
      if (library.isBlockedVideo(item)) continue;
      final rawTitle = item.title.trim();
      if (rawTitle.isEmpty ||
          rawTitle.startsWith('http://') ||
          rawTitle.startsWith('https://') ||
          _placeholderTitleRegex.hasMatch(rawTitle)) {
        continue;
      }

      final weight = isEarlyTastePhase
          ? (i == 0 ? 10 : (i < 5 ? 8 : 3))
          : (i == 0 ? 4 : (i < 4 ? 3 : (i < 8 ? 2 : 1)));
      final combinedText = [
        rawTitle,
        if (item.tags.isNotEmpty) item.tags.join(' '),
      ].join(' ');
      final tokens = _extractSubjectTokens(
        title: combinedText,
        channelName: item.channelName,
        globalChannelTokens: channelTokens,
      )
          .where((t) =>
              !suppression.dislikedPhrases.contains(t) &&
              !suppression.dislikedTokens.contains(t) &&
              !suppression.blockedChannelNames.contains(t))
          .toList();

      final seenInItem = <String>{};
      for (final t in tokens) {
        if (seenInItem.add(t)) {
          unigramScores[t] = (unigramScores[t] ?? 0) + weight;
        }
      }
      final seenBigrams = <String>{};
      for (int j = 0; j < tokens.length - 1; j++) {
        if (tokens[j] == tokens[j + 1]) continue;
        final phrase = '${tokens[j]} ${tokens[j + 1]}';
        if (seenBigrams.add(phrase)) {
          bigramScores[phrase] = (bigramScores[phrase] ?? 0) + weight;
        }
      }
    }

    if (unigramScores.isEmpty) return const [];

    final sortedUnigrams = unigramScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final queries = <String>[];
    final usedWords = <String>{};

    if (bigramScores.isNotEmpty) {
      final sortedBigrams = bigramScores.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final topBigram = sortedBigrams.first;
      if (topBigram.value >= 3) {
        queries.add(topBigram.key);
        usedWords.addAll(topBigram.key.split(' '));
      }
    }

    if (queries.isEmpty) {
      final primary = sortedUnigrams.take(3).map((e) => e.key).toList();
      queries.add(primary.join(' '));
      usedWords.addAll(primary);
    }

    final secondary = sortedUnigrams
        .where((e) => !usedWords.contains(e.key) && e.value >= 2)
        .take(2)
        .map((e) => e.key)
        .toList();
    if (secondary.isNotEmpty) {
      queries.add(secondary.join(' '));
    }

    return queries;
  }

  static List<VideoItem> _preferRecentOrTopUpProviderGroup(
    List<VideoItem> group,
  ) {
    if (group.isEmpty) return const [];
    final isArchiveGroup = group.every(
      (item) =>
          item.instanceHost == 'archive.org' ||
          item.originalUrl.contains('archive.org/'),
    );
    if (isArchiveGroup) {
      return group;
    }
    final recent = filterRecentUploads(group);
    if (recent.length >= 8) return recent;
    if (recent.isEmpty) return group;
    final seen = recent.map((e) => e.originalUrl).toSet();
    final sortedRest = List<VideoItem>.from(group);
    sortNewestFirst(sortedRest);
    return [
      ...recent,
      ...sortedRest.where((e) => seen.add(e.originalUrl)),
    ];
  }

  Future<List<VideoItem>> _fetchTier3Likes({
    required List<String> queries,
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
  }) async {
    final perQueryLimit = queries.length > 1 ? 18 : providerPageLimit;
    final groups = await Future.wait(
      queries.take(2).map(
            (q) => _searchEnabledProvidersForQuery(
              upstreamQuery: q,
              rawQuery: q,
              normalizedFilter: normalizedFilter,
              connectedPeerTubeHosts: connectedPeerTubeHosts,
              limit: perQueryLimit,
              page: 1,
              recentOnly: true,
            ),
          ),
    );

    final combined = <VideoItem>[];
    final seen = <String>{};
    for (final group in groups) {
      for (final item in group) {
        if (seen.add(item.originalUrl)) {
          combined.add(item);
        }
      }
    }

    sortNewestFirst(combined);

    return interleaveProviderBuckets(
      combined,
      maxConsecutivePerProvider: 2,
      dislikedTopics: library.dislikedTopics,
      favorites: library.favoriteChannels,
    );
  }

  Future<List<VideoItem>> _fetchTier4Habits({
    required List<String> queries,
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
  }) async {
    final perQueryLimit = queries.length > 1 ? 18 : providerPageLimit;
    final groups = await Future.wait(
      queries.take(2).map(
            (q) => _searchEnabledProvidersForQuery(
              upstreamQuery: q,
              rawQuery: q,
              normalizedFilter: normalizedFilter,
              connectedPeerTubeHosts: connectedPeerTubeHosts,
              limit: perQueryLimit,
              page: 1,
              recentOnly: true,
            ),
          ),
    );

    final combined = <VideoItem>[];
    final seen = <String>{};
    for (final group in groups) {
      for (final item in group) {
        if (seen.add(item.originalUrl)) {
          combined.add(item);
        }
      }
    }

    sortNewestFirst(combined);
    return interleaveProviderBuckets(
      combined,
      maxConsecutivePerProvider: 2,
      dislikedTopics: library.dislikedTopics,
      favorites: library.favoriteChannels,
    );
  }

  Future<List<VideoItem>> _fetchTier5Fresh({
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
    required int page,
    required int limit,
    String? youTubeFallbackQuery,
  }) async {
    final futures = <Future<List<VideoItem>>>[];
    final ytFallback =
        (youTubeFallbackQuery != null && youTubeFallbackQuery.trim().isNotEmpty)
            ? youTubeFallbackQuery.trim()
            : _defaultFallbackQuery;

    if ((normalizedFilter == 'all' || normalizedFilter == 'youtube') &&
        library.isProviderEnabled('youtube')) {
      futures.add(
        _youTubeWithRssFallback(
          () => _fetchYouTubeFreshBrowse(
            fallbackQuery: ytFallback,
            limit: limit,
            page: page,
          ),
          query: '',
          page: page,
        ),
      );
    }
    if ((normalizedFilter == 'all' || normalizedFilter == 'peertube') &&
        library.isProviderEnabled('peertube')) {
      final hosts = connectedPeerTubeHosts.isNotEmpty
          ? connectedPeerTubeHosts
          : _defaultPeerTubeHosts;
      futures.add(
        _searchPeerTube('', hosts, limit: limit, page: page),
      );
    }
    if ((normalizedFilter == 'all' || normalizedFilter == 'odysee') &&
        library.isProviderEnabled('odysee')) {
      futures.add(
        _odyseeProvider.fetchRecentVideos(
          limit: limit,
          page: page,
          holdNewUploads: true,
        ),
      );
    }
    if ((normalizedFilter == 'all' || normalizedFilter == 'archive') &&
        library.isProviderEnabled('archive')) {
      futures.add(
        _searchInternetArchive(
          '',
          rows: limit,
          page: page,
          sortByNewest: true,
        ),
      );
    }

    if (futures.isEmpty) return const [];

    final groups = await Future.wait(
      futures.map((f) => _guardProvider(() => f)),
    );

    final disliked = _dislikedFamilies();
    final items = <VideoItem>[];
    final seen = <String>{};
    for (final group in groups) {
      for (final item in _preferRecentOrTopUpProviderGroup(group)) {
        if (library.isBlockedVideo(item)) continue;
        if (_isLessened(item, disliked)) continue;
        if (!library.includeShorts && isShortVideo(item)) continue;
        if (seen.add(item.originalUrl)) {
          items.add(item);
        }
      }
    }

    return interleaveProviderBuckets(
      items,
      maxConsecutivePerProvider: 2,
      dislikedTopics: library.dislikedTopics,
      favorites: library.favoriteChannels,
    );
  }

  Future<List<VideoItem>> _searchEnabledProvidersForQuery({
    required String upstreamQuery,
    required String rawQuery,
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
    required int limit,
    required int page,
    required bool recentOnly,
  }) async {
    final futures = <Future<List<VideoItem>>>[];

    if ((normalizedFilter == 'all' || normalizedFilter == 'youtube') &&
        library.isProviderEnabled('youtube')) {
      futures.add(
        _youTubeWithRssFallback(
          () => _searchYouTubeMirrors(
            upstreamQuery,
            limit: limit,
            page: page,
          ),
          query: upstreamQuery,
          page: page,
        ),
      );
    }
    if ((normalizedFilter == 'all' || normalizedFilter == 'peertube') &&
        library.isProviderEnabled('peertube')) {
      final hosts = connectedPeerTubeHosts.isNotEmpty
          ? connectedPeerTubeHosts
          : _defaultPeerTubeHosts;
      futures.add(
        _searchPeerTube(
          upstreamQuery,
          hosts,
          limit: limit,
          page: page,
        ),
      );
    }
    if ((normalizedFilter == 'all' || normalizedFilter == 'odysee') &&
        library.isProviderEnabled('odysee')) {
      futures.add(
        _odyseeProvider.searchVideos(
          upstreamQuery,
          limit: limit,
          page: page,
          // A search the user typed shows everything.
          holdNewUploads: recentOnly,
        ),
      );
    }
    if ((normalizedFilter == 'all' || normalizedFilter == 'archive') &&
        library.isProviderEnabled('archive')) {
      futures.add(
        _searchInternetArchive(
          rawQuery,
          rows: limit,
          page: page,
          sortByNewest: recentOnly,
        ),
      );
    }

    if (futures.isEmpty) return const [];

    final groups = await Future.wait(
      futures.map((f) => _guardProvider(() => f)),
    );

    final disliked = _dislikedFamilies();
    final items = <VideoItem>[];
    final seen = <String>{};
    for (final group in groups) {
      final candidates =
          recentOnly ? _preferRecentOrTopUpProviderGroup(group) : group;
      for (final item in candidates) {
        if (library.isBlockedVideo(item)) continue;
        if (recentOnly && _isLessened(item, disliked)) continue;
        if (!library.includeShorts && isShortVideo(item)) continue;
        if (seen.add(item.originalUrl)) {
          items.add(item);
        }
      }
    }
    return items;
  }

  /// Runs a provider fetch so a slow, failing, or rate-limited source can never
  /// stall or crash the Feed; returns an empty list instead.
  Future<List<VideoItem>> _guardProvider(
    Future<List<VideoItem>> Function() run, {
    Duration timeout = const Duration(seconds: 15),
    String? source,
  }) async {
    try {
      return await run().timeout(
        timeout,
        onTimeout: () {
          if (source != null) health.failed(source, 'too slow');
          return const <VideoItem>[];
        },
      );
    } catch (_) {
      return const <VideoItem>[];
    }
  }

  List<String> _extractSearchTerms(String query) {
    final rawTokens = _tokenizeRaw(query);
    if (rawTokens.isEmpty) return const <String>[];
    final meaningful = stripBroadcastStopWords(rawTokens);
    return meaningful.isNotEmpty ? meaningful : rawTokens;
  }

  /// Fetches YouTube items from public Piped/Invidious mirrors; if every mirror
  /// fails or returns nothing, falls back to favorite YouTube channel RSS feeds.
  Future<List<VideoItem>> _youTubeWithRssFallback(
    Future<List<VideoItem>> Function() mirrorFetch, {
    required String query,
    required int page,
  }) async {
    final mirrorItems = await _guardProvider(
      mirrorFetch,
      source: 'youtube',
    );
    if (mirrorItems.isNotEmpty || page > 1) return mirrorItems;

    final favorites = library.favoriteChannels
        .where((c) =>
            c.platform == VideoPlatform.youtube &&
            c.instanceHost != 'archive.org')
        .toList();
    if (favorites.isEmpty) return const <VideoItem>[];

    final lists = await Future.wait(
      favorites.map(
        (c) => _guardProvider(
          () => _fetchYouTubeChannelRss(c),
          timeout: const Duration(seconds: 10),
        ),
      ),
    );
    final terms =
        query.trim().isEmpty ? const <String>[] : _extractSearchTerms(query);
    final out = <VideoItem>[];
    final seen = <String>{};
    for (final list in lists) {
      for (final item in list) {
        if (terms.isNotEmpty) {
          final haystack =
              '${item.title} ${item.channelName} ${item.tags.join(' ')}'
                  .toLowerCase();
          if (!terms.any(haystack.contains)) continue;
        }
        if (seen.add(item.originalUrl)) out.add(item);
      }
    }
    sortNewestFirst(out);
    return out.take(providerPageLimit).toList();
  }

  bool get _shouldFetchFavoriteTwitch =>
      library.enabledProviders['twitch'] == true &&
      library.favoriteChannels.any((c) => c.platform == VideoPlatform.twitch);

  bool _channelMatchesFilter(
    FavoriteChannel channel,
    String normalizedFilter,
  ) {
    if (normalizedFilter == 'all') {
      return (channel.platform == VideoPlatform.youtube &&
              channel.instanceHost != 'archive.org' &&
              library.isProviderEnabled('youtube')) ||
          (channel.platform == VideoPlatform.peertube &&
              library.isProviderEnabled('peertube')) ||
          (channel.platform == VideoPlatform.odysee &&
              library.isProviderEnabled('odysee')) ||
          (channel.instanceHost == 'archive.org' &&
              library.isProviderEnabled('archive')) ||
          (channel.platform == VideoPlatform.twitch &&
              _shouldFetchFavoriteTwitch);
    }
    if (normalizedFilter == 'twitch') {
      return channel.platform == VideoPlatform.twitch &&
          _shouldFetchFavoriteTwitch;
    }
    if (normalizedFilter == 'youtube') {
      return channel.platform == VideoPlatform.youtube &&
          channel.instanceHost != 'archive.org' &&
          library.isProviderEnabled('youtube');
    }
    if (normalizedFilter == 'peertube') {
      return channel.platform == VideoPlatform.peertube &&
          library.isProviderEnabled('peertube');
    }
    if (normalizedFilter == 'odysee') {
      return channel.platform == VideoPlatform.odysee &&
          library.isProviderEnabled('odysee');
    }
    if (normalizedFilter == 'archive') {
      return channel.instanceHost == 'archive.org' &&
          library.isProviderEnabled('archive');
    }
    return false;
  }

  /// A web page may not read YouTube's own channel lists, so the web player
  /// asks the helper sites that also serve its YouTube search.
  @visibleForTesting
  static bool needsHelperForYouTubeChannels = kIsWeb;

  static const int _channelsPerHelperRequest = 20;

  /// usherplayer.com/api/youtube accepts at most 10 channel IDs per request.
  static const int _youtubeApiGroupSize = 10;

  static final RegExp _youTubeChannelIdRegex =
      RegExp(r'^UC[a-zA-Z0-9_-]{22}$');

  bool _isYouTubeChannel(FavoriteChannel c) =>
      c.platform == VideoPlatform.youtube &&
      c.instanceHost != 'archive.org' &&
      _youTubeChannelIdRegex.hasMatch(c.channelId.trim());

  /// The newest uploads of [channels] by channel ID. Channels the helper sites
  /// do not know yet are left out.
  Future<Map<String, List<VideoItem>>> _fetchYouTubeUploadsFromHelperSites(
    List<FavoriteChannel> channels,
  ) async {
    final ids = {for (final c in channels) c.channelId.trim()}.toList();
    final batches = await Future.wait([
      for (var i = 0; i < ids.length; i += _channelsPerHelperRequest)
        _guardProvider(
          () => _firstNonEmpty([
            for (final base in _pipedInstances)
              _fetchPipedChannelFeed(
                base,
                ids.skip(i).take(_channelsPerHelperRequest).join(','),
              ),
          ]),
          timeout: const Duration(seconds: 7),
        ),
    ]);
    final byChannel = <String, List<VideoItem>>{};
    for (final item in batches.expand((b) => b)) {
      final id = item.channelId;
      if (id != null) byChannel.putIfAbsent(id, () => []).add(item);
    }
    return byChannel;
  }

  /// Asks YouTube, through usherplayer.com, for the uploads of [channels] in
  /// groups of 10. All groups start at once. Gives, for each channel ID, the
  /// answer of its group, so a slow or failed group never holds the others.
  Map<String, Future<Map<String, List<VideoItem>>>> _startYouTubeApi(
    List<FavoriteChannel> channels,
  ) {
    final names = {
      for (final c in channels) c.channelId.trim(): c.name,
    };
    final ids = names.keys.toList();
    final answers = <String, Future<Map<String, List<VideoItem>>>>{};
    for (var i = 0; i < ids.length; i += _youtubeApiGroupSize) {
      final group = ids.skip(i).take(_youtubeApiGroupSize).toList();
      final answer = _fetchYouTubeApiGroup(group, names);
      for (final id in group) {
        answers[id] = answer;
      }
    }
    return answers;
  }

  /// One group of [_startYouTubeApi]. Joins "all" and "videos" by video ID.
  /// Channels YouTube did not answer for are left out. Never throws.
  Future<Map<String, List<VideoItem>>> _fetchYouTubeApiGroup(
    List<String> ids,
    Map<String, String> names,
  ) async {
    try {
      final res = await http.get(
        Uri.parse(
          'https://usherplayer.com/api/youtube?channels=${ids.join(',')}',
        ),
        headers: const {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const {};
      final decoded = jsonDecode(res.body);
      final lists = decoded is Map ? decoded['channels'] : null;
      if (lists is! Map) return const {};

      final uploads = <String, List<VideoItem>>{};
      for (final id in ids) {
        final entry = lists[id];
        if (entry is! Map) continue;
        final byId = <String, VideoItem>{};
        for (final xml in [entry['all'], entry['videos']]) {
          if (xml is! String) continue;
          final items =
              _parseYouTubeRssItems(xml, id, channelName: names[id] ?? '');
          for (final item in items) {
            byId.putIfAbsent(item.id, () => item);
          }
        }
        if (byId.isNotEmpty) uploads[id] = byId.values.toList();
      }
      return uploads;
    } catch (_) {
      return const {};
    }
  }

  /// The uploads of one favorite on the web: YouTube first. The helper sites
  /// add missing video lengths, for which YouTube's answer waits 2 seconds at
  /// most, and replace YouTube when it did not answer. Name search comes last.
  Future<List<VideoItem>> _fetchYouTubeUploadsForWeb(
    FavoriteChannel channel, {
    required Future<Map<String, List<VideoItem>>>? youTube,
    required Future<Map<String, List<VideoItem>>> helperSites,
  }) async {
    final id = channel.channelId.trim();
    final uploads = (await youTube)?[id] ?? const <VideoItem>[];
    if (uploads.isEmpty) {
      final backup = (await helperSites)[id] ?? const <VideoItem>[];
      return backup.isNotEmpty
          ? backup
          : await _searchYouTubeChannelByName(channel);
    }
    final helped = await helperSites.timeout(
      const Duration(seconds: 2),
      onTimeout: () => const <String, List<VideoItem>>{},
    );
    final lengths = {
      for (final v in helped[id] ?? const <VideoItem>[]) v.id: v.duration,
    };
    return [
      for (final v in uploads)
        v.duration == null && lengths[v.id] != null
            ? v.copyWith(duration: lengths[v.id])
            : v,
    ];
  }

  Future<List<VideoItem>> _fetchPipedChannelFeed(
    String base,
    String channelIds,
  ) async {
    try {
      final res = await http
          .get(
            Uri.parse('$base/feed/unauthenticated?channels=$channelIds'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is! List) return const [];
      return _parsePipedVideoList(decoded, limit: decoded.length);
    } catch (_) {
      return const [];
    }
  }

  /// Finds uploads of a channel the helper sites do not follow yet.
  Future<List<VideoItem>> _searchYouTubeChannelByName(
    FavoriteChannel channel,
  ) async {
    final found = await _firstNonEmpty([
      for (final base in _pipedInstances) _queryPipedMirror(base, channel.name),
    ]);
    return found
        .where((v) => v.channelId == channel.channelId.trim())
        .toList();
  }

  Future<List<VideoItem>> _fetchFavoriteChannelUploads(
    String normalizedFilter, {
    void Function(List<VideoItem> uploads)? onLate,
  }) async {
    final allUploads = <VideoItem>[];
    final seenUrls = <String>{};
    final lists = await _fetchFavoriteLists(
      normalizedFilter,
      onLate: onLate == null
          ? null
          : (late) =>
              onLate(selectChannelUploadsWithQuietFallback(late.uploads)),
    );
    for (final list in lists) {
      for (final item in selectChannelUploadsWithQuietFallback(list.uploads)) {
        if (seenUrls.add(item.originalUrl)) allUploads.add(item);
      }
    }
    sortNewestFirst(allUploads);
    return allUploads;
  }

  /// The Feed cards of each ★ Favorite: its latest upload, then the one with the
  /// most buzz in the last 14 days. A channel with nothing new in that time is
  /// quiet and has only its latest upload.
  /// A favorite that is late comes with [onLate], also when it has nothing.
  Future<List<_FavoriteCards>> _fetchFavoriteCards({
    String? site,
    required void Function(FavoriteChannel channel) isLate,
    required void Function(FavoriteChannel channel, _FavoriteCards? cards)
        onLate,
  }) async {
    final lists = await _fetchFavoriteLists(
      site ?? 'all',
      isLate: isLate,
      onLate: (late) =>
          onLate(late.channel, _cardsOf(late.channel, late.uploads)),
    );
    return [
      for (final (:channel, :uploads) in lists)
        if (_cardsOf(channel, uploads) case final cards?) cards,
    ];
  }

  /// The site whose places a favorite takes.
  static String _siteOfFavorite(FavoriteChannel c) =>
      c.instanceHost == 'archive.org' ? 'archive' : c.platform.name;

  static _FavoriteCards? _cardsOf(
    FavoriteChannel channel,
    List<VideoItem> uploads,
  ) {
    if (uploads.isEmpty) return null;
    final cutoff = DateTime.now().toUtc().subtract(recentUploadWindow);
    final sorted = [...uploads];
    sortNewestFirst(sorted);
    final recent = sorted
        .where((v) =>
            v.publishedAt != null && !v.publishedAt!.toUtc().isBefore(cutoff))
        .toList();
    return (
      channel: channel,
      first: sorted.first,
      second: mostBuzz(recent.skip(1).toList()),
      isQuiet: recent.isEmpty,
    );
  }

  /// The upload of one channel that is watched most for its age. Without view
  /// counts, the newest one. Only ever compares a channel with itself.
  static VideoItem? mostBuzz(List<VideoItem> uploads, {DateTime? now}) {
    if (uploads.isEmpty) return null;
    if (uploads.any((v) => v.viewCount == null)) return uploads.first;
    final time = now ?? DateTime.now().toUtc();
    double buzz(VideoItem v) {
      final hours = time.difference(v.publishedAt ?? time).inHours;
      return v.viewCount! / max(24, hours);
    }

    return uploads.reduce((a, b) => buzz(b) > buzz(a) ? b : a);
  }

  Future<List<({FavoriteChannel channel, List<VideoItem> uploads})>>
      _fetchFavoriteLists(
    String normalizedFilter, {
    void Function(FavoriteChannel channel)? isLate,
    void Function(({FavoriteChannel channel, List<VideoItem> uploads}) late)?
        onLate,
  }) async {
    final seenTwitchSlugs = <String>{};
    final favorites = <FavoriteChannel>[];
    for (final channel in library.favoriteChannels) {
      if (!_channelMatchesFilter(channel, normalizedFilter)) continue;
      if (channel.platform == VideoPlatform.twitch) {
        final slug = channel.channelId.trim().toLowerCase();
        if (slug.isEmpty || !seenTwitchSlugs.add(slug)) continue;
      }
      favorites.add(channel);
    }
    if (favorites.isEmpty) return const [];

    final webYouTube = needsHelperForYouTubeChannels
        ? favorites.where(_isYouTubeChannel).toList()
        : const <FavoriteChannel>[];
    final youTube = _startYouTubeApi(webYouTube);
    final helperSites = _fetchYouTubeUploadsFromHelperSites(webYouTube);
    final running = [
      ...favorites.map(
        (c) => needsHelperForYouTubeChannels && _isYouTubeChannel(c)
            ? _guardProvider(
                () => _fetchYouTubeUploadsForWeb(
                  c,
                  youTube: youTube[c.channelId.trim()],
                  helperSites: helperSites,
                ),
                timeout: const Duration(seconds: 16),
              )
            : _guardProvider(
                () => _fetchUploadsForChannel(c),
                timeout: const Duration(seconds: 12),
              ),
      ),
    ];
    final answers = List<List<VideoItem>?>.filled(running.length, null);
    for (final (i, answer) in running.indexed) {
      answer.then((list) => answers[i] = list);
    }

    ({FavoriteChannel channel, List<VideoItem> uploads}) listOf(
      int i,
      List<VideoItem> list,
    ) {
      final disliked = _dislikedFamilies();
      return (
          channel: favorites[i],
          // Watched and "Not Today" videos leave their place to the channel's
          // next.
          uploads: filterWatched(list, library)
              .where((item) =>
                  !library.isBlockedVideo(item) &&
                  !_isLessened(item, disliked) &&
                  (library.includeShorts || !isShortVideo(item)))
              .toList(),
      );
    }

    if (onLate == null) {
      await Future.wait(running);
    } else {
      // Enough: 2 favorites with new posts on each site that has some, or all
      // the answers of that site. One slow channel does not hold the others,
      // and old posts do not take the first places from the late ones.
      final sites = favorites.map(_siteOfFavorite).toSet();
      final cutoff = DateTime.now().toUtc().subtract(recentUploadWindow);
      bool hasNewPost(String site, List<VideoItem>? uploads) =>
          uploads != null &&
          uploads.any((v) =>
              site == 'archive' ||
              site == 'twitch' ||
              v.publishedAt == null ||
              !v.publishedAt!.toUtc().isBefore(cutoff));
      await _waitEnough(
        Future.wait(running),
        () => sites.every((site) {
          var found = 0;
          var isAll = true;
          for (final (i, channel) in favorites.indexed) {
            if (_siteOfFavorite(channel) != site) continue;
            final answer = answers[i];
            if (answer == null) isAll = false;
            if (hasNewPost(site, answer)) found++;
          }
          return isAll || found >= 2;
        }),
      );
    }
    final ready = [...answers];
    if (onLate != null) {
      for (final (i, answer) in running.indexed) {
        if (ready[i] != null) continue;
        isLate?.call(favorites[i]);
        answer.then((list) => onLate(listOf(i, list)));
      }
    }
    return [
      for (final (i, list) in ready.indexed)
        if (list != null) listOf(i, list),
    ];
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
      case VideoPlatform.odysee:
        return _fetchOdyseeChannelUploads(channel);
      case VideoPlatform.twitch:
        return _shouldFetchFavoriteTwitch
            ? _fetchTwitchFavoriteChannelItems(channel)
            : Future.value(const []);
      case VideoPlatform.directStream:
      case VideoPlatform.unknown:
        return Future.value(const []);
    }
  }

  Future<List<VideoItem>> _fetchTwitchFavoriteChannelItems(
    FavoriteChannel channel,
  ) async {
    if (!_shouldFetchFavoriteTwitch) return const [];
    final slug = channel.channelId.trim().toLowerCase();
    if (slug.isEmpty || !RegExp(r'^[a-z0-9_]+$').hasMatch(slug)) {
      return const [];
    }

    const gqlQuery = r'''
      query UsherFavoriteTwitchChannel($login: String!) {
        user(login: $login) {
          login
          displayName
          profileImageURL(width: 300)
          stream {
            id
            title
            createdAt
            previewImageURL(width: 640, height: 360)
            game {
              name
            }
          }
          videos(first: 4, sort: TIME) {
            edges {
              node {
                id
                title
                publishedAt
                createdAt
                lengthSeconds
                previewThumbnailURL(width: 640, height: 360)
                game {
                  name
                }
              }
            }
          }
        }
      }
    ''';

    try {
      final res = await http
          .post(
            Uri.parse(_twitchGqlEndpoint),
            headers: const {
              'Client-ID': _twitchGqlClientId,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'User-Agent': _browserUserAgent,
            },
            body: jsonEncode({
              'query': gqlQuery,
              'variables': {'login': slug},
            }),
          )
          .timeout(const Duration(seconds: 7));

      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return const [];
      final data = decoded['data'];
      if (data is! Map<String, dynamic>) return const [];
      final user = data['user'];
      if (user is! Map<String, dynamic>) return const [];

      final login = (user['login']?.toString().trim().toLowerCase() ?? slug);
      final rawDisplayName = user['displayName']?.toString().trim();
      final displayName = (rawDisplayName != null && rawDisplayName.isNotEmpty)
          ? rawDisplayName
          : (channel.name.trim().isNotEmpty ? channel.name.trim() : login);
      final profileThumb = user['profileImageURL']?.toString().trim() ?? '';

      final items = <VideoItem>[];

      final stream = user['stream'];
      if (stream is Map<String, dynamic>) {
        final rawTitle = stream['title']?.toString().trim() ?? '';
        final title = rawTitle.isNotEmpty
            ? 'LIVE: $rawTitle'
            : '$displayName — Live on Twitch';
        final rawThumb = (stream['previewImageURL']?.toString().trim() ?? '')
            .replaceAll('%{width}', '640')
            .replaceAll('%{height}', '360')
            .replaceAll('{width}', '640')
            .replaceAll('{height}', '360');
        final thumbUrl = rawThumb.isNotEmpty ? rawThumb : profileThumb;
        final createdAt = _parseFlexibleDate(stream['createdAt']?.toString()) ??
            DateTime.now().toUtc();
        final gameMap = stream['game'];
        final gameName = gameMap is Map<String, dynamic>
            ? (gameMap['name']?.toString().trim() ?? '')
            : '';
        final tags = gameName.isNotEmpty ? <String>[gameName] : const <String>[];

        items.add(
          VideoItem(
            id: 'twitch_live_$login',
            title: title,
            channelName: displayName,
            channelId: login,
            thumbnailUrl: thumbUrl,
            originalUrl: 'https://www.twitch.tv/$login',
            instanceHost: 'twitch.tv',
            publishedAt: createdAt,
            tags: tags,
            source: VideoPlatform.twitch,
          ),
        );
      }

      final videosMap = user['videos'];
      final edges = videosMap is Map<String, dynamic>
          ? (videosMap['edges'] as List<dynamic>? ?? const [])
          : const <dynamic>[];

      for (final edge in edges) {
        if (edge is! Map<String, dynamic>) continue;
        final node = edge['node'];
        if (node is! Map<String, dynamic>) continue;

        final vodId = node['id']?.toString().trim() ?? '';
        if (vodId.isEmpty) continue;

        final vodTitle = node['title']?.toString().trim();
        final cleanTitle = (vodTitle != null && vodTitle.isNotEmpty)
            ? vodTitle
            : '$displayName — Twitch VOD';
        final rawThumb =
            (node['previewThumbnailURL']?.toString().trim() ?? '')
                .replaceAll('%{width}', '640')
                .replaceAll('%{height}', '360')
                .replaceAll('{width}', '640')
                .replaceAll('{height}', '360');
        final thumbUrl = rawThumb.isNotEmpty ? rawThumb : profileThumb;
        final duration = _parseFlexibleDuration(node['lengthSeconds']);
        final publishedAt = _parseFlexibleDate(
          node['publishedAt']?.toString() ?? node['createdAt']?.toString(),
        );
        final gameMap = node['game'];
        final gameName = gameMap is Map<String, dynamic>
            ? (gameMap['name']?.toString().trim() ?? '')
            : '';
        final tags = gameName.isNotEmpty ? <String>[gameName] : const <String>[];

        final vodItem = VideoItem(
          id: 'twitch_vod_$vodId',
          title: cleanTitle,
          channelName: displayName,
          channelId: login,
          thumbnailUrl: thumbUrl,
          originalUrl: 'https://www.twitch.tv/videos/$vodId',
          instanceHost: 'twitch.tv',
          duration: duration,
          publishedAt: publishedAt,
          tags: tags,
          source: VideoPlatform.twitch,
        );
        if (!library.includeShorts && isShortVideo(vodItem)) continue;
        items.add(vodItem);
      }

      sortNewestFirst(items);
      return items.take(favoriteChannelUploadLimit).toList();
    } catch (_) {
      return const [];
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

  DateTime? _parseRelativeDateText(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final lower = raw.trim().toLowerCase();
    final now = DateTime.now().toUtc();
    if (lower.contains('just now') || lower.contains('today')) {
      return now;
    }
    if (lower.contains('yesterday')) {
      return now.subtract(const Duration(days: 1));
    }
    final match = RegExp(
      r'(\d+)\s*(second|sec|minute|min|hour|hr|day|week|wk|month|mo|year|yr)s?',
    ).firstMatch(lower);
    if (match == null) return null;
    final value = int.tryParse(match.group(1) ?? '');
    final unit = match.group(2) ?? '';
    if (value == null || value < 0) return null;

    if (unit.startsWith('sec')) {
      return now.subtract(Duration(seconds: value));
    }
    if (unit.startsWith('min')) {
      return now.subtract(Duration(minutes: value));
    }
    if (unit.startsWith('hour') || unit == 'hr') {
      return now.subtract(Duration(hours: value));
    }
    if (unit.startsWith('day')) {
      return now.subtract(Duration(days: value));
    }
    if (unit.startsWith('week') || unit == 'wk') {
      return now.subtract(Duration(days: value * 7));
    }
    if (unit.startsWith('month') || unit == 'mo') {
      return now.subtract(Duration(days: value * 30));
    }
    if (unit.startsWith('year') || unit == 'yr') {
      return now.subtract(Duration(days: value * 365));
    }
    return null;
  }

  DateTime? _parseFlexibleDate(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final direct = DateTime.tryParse(trimmed);
    if (direct != null) return direct.toUtc();
    final spaceIso = DateTime.tryParse(trimmed.replaceFirst(' ', 'T'));
    if (spaceIso != null) return spaceIso.toUtc();
    final yearOnly = RegExp(r'^(\d{4})$').firstMatch(trimmed);
    if (yearOnly != null) {
      final year = int.tryParse(yearOnly.group(1)!);
      if (year != null) return DateTime.utc(year, 1, 1);
    }
    return _parseRelativeDateText(trimmed);
  }

  Duration? _parseFlexibleDuration(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) {
      final sec = raw.round();
      return sec > 0 ? Duration(seconds: sec) : null;
    }
    final text = raw.toString().trim();
    if (text.isEmpty) return null;

    final asNum = double.tryParse(text);
    if (asNum != null) {
      final sec = asNum.round();
      return sec > 0 ? Duration(seconds: sec) : null;
    }

    // Handle HH:MM:SS or MM:SS
    final parts = text.split(':');
    if (parts.length == 2 || parts.length == 3) {
      final parsed = parts.map((p) => double.tryParse(p.trim())).toList();
      if (parsed.every((v) => v != null && v >= 0)) {
        int totalSec = 0;
        if (parsed.length == 3) {
          totalSec = (parsed[0]!.round() * 3600) +
              (parsed[1]!.round() * 60) +
              parsed[2]!.round();
        } else {
          totalSec = (parsed[0]!.round() * 60) + parsed[1]!.round();
        }
        return totalSec > 0 ? Duration(seconds: totalSec) : null;
      }
    }

    // Handle ISO-8601 durations like PT1H2M30S / PT4M12S / PT45S
    final isoMatch = RegExp(
      r'^PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$',
      caseSensitive: false,
    ).firstMatch(text);
    if (isoMatch != null &&
        (isoMatch.group(1) != null ||
            isoMatch.group(2) != null ||
            isoMatch.group(3) != null)) {
      final h = int.tryParse(isoMatch.group(1) ?? '0') ?? 0;
      final m = int.tryParse(isoMatch.group(2) ?? '0') ?? 0;
      final s = int.tryParse(isoMatch.group(3) ?? '0') ?? 0;
      final total = h * 3600 + m * 60 + s;
      return total > 0 ? Duration(seconds: total) : null;
    }

    // Handle "1h 23m 45s" / "45m" / "90 min"
    final hMatch = RegExp(r'(\d+)\s*h', caseSensitive: false).firstMatch(text);
    final mMatch =
        RegExp(r'(\d+)\s*(?:m|min)', caseSensitive: false).firstMatch(text);
    final sMatch =
        RegExp(r'(\d+)\s*(?:s|sec)', caseSensitive: false).firstMatch(text);
    if (hMatch != null || mMatch != null || sMatch != null) {
      final h = int.tryParse(hMatch?.group(1) ?? '0') ?? 0;
      final m = int.tryParse(mMatch?.group(1) ?? '0') ?? 0;
      final s = int.tryParse(sMatch?.group(1) ?? '0') ?? 0;
      final total = h * 3600 + m * 60 + s;
      return total > 0 ? Duration(seconds: total) : null;
    }

    return null;
  }

  List<String> _parseStringList(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (raw is String) {
      return raw
          .split(RegExp(r'[,;]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  /// Parses YouTube RSS [xml] for [channelId] into items. Marks Shorts by
  /// their /shorts/ link. Does not filter Shorts and imposes no per-channel
  /// limit, so callers (web API vs phone RSS) apply their own rules.
  List<VideoItem> _parseYouTubeRssItems(String xml, String channelId, {String channelName = ""}) {
    final results = <VideoItem>[];
    final entries = RegExp(r'<entry>([\s\S]*?)</entry>').allMatches(xml);
    for (final match in entries) {
      final block = match.group(1) ?? '';
      final videoId = RegExp(r'<yt:videoId>([^<]+)</yt:videoId>')
          .firstMatch(block)?.group(1)?.trim();
      if (videoId == null || videoId.isEmpty) continue;

      final rawTitle = RegExp(r'<title>([^<]+)</title>')
          .firstMatch(block)?.group(1);
      final title = rawTitle != null && rawTitle.trim().isNotEmpty
          ? _unescapeXml(rawTitle)
          : 'YouTube Video';

      final rawAuthor =
          RegExp(r'<author>[\s\S]*?<name>([^<]+)</name>')
              .firstMatch(block)?.group(1);
      final author = rawAuthor != null && rawAuthor.trim().isNotEmpty
          ? _unescapeXml(rawAuthor)
          : channelName.isNotEmpty ? channelName : channelId;

      final rawPublished = RegExp(r'<published>([^<]+)</published>')
              .firstMatch(block)?.group(1)?.trim() ??
          RegExp(r'<updated>([^<]+)</updated>')
              .firstMatch(block)?.group(1)?.trim();
      final publishedAt =
          rawPublished != null ? DateTime.tryParse(rawPublished)?.toUtc() : null;

      final rawDescription =
          RegExp(r'<media:description>([\s\S]*?)</media:description>')
              .firstMatch(block)?.group(1);
      final description =
          (rawDescription != null && rawDescription.trim().isNotEmpty)
              ? _unescapeXml(rawDescription)
              : null;

      final rawDuration = RegExp(r'duration="(\d+)"')
          .firstMatch(block)?.group(1);
      final duration = _parseFlexibleDuration(rawDuration);

      final rawThumb =
          RegExp(r'<media:thumbnail[^>]*url="([^"]+)"')
              .firstMatch(block)?.group(1)?.trim();
      final thumbUrl = (rawThumb != null && rawThumb.startsWith('http'))
          ? _unescapeXml(rawThumb)
          : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

      final rawLinkHref = RegExp(
        r'<link[^>]*href="([^"]+)"',
        caseSensitive: false,
      ).firstMatch(block)?.group(1)?.trim();
      final isRssShort =
          rawLinkHref != null && rawLinkHref.toLowerCase().contains('/shorts/');
      final originalUrl = isRssShort
          ? 'https://www.youtube.com/shorts/$videoId'
          : 'https://www.youtube.com/watch?v=$videoId';

      results.add(
        VideoItem(
          id: 'yt_$videoId',
          title: title,
          channelName: author,
          channelId: channelId,
          thumbnailUrl: thumbUrl,
          originalUrl: originalUrl,
          duration: duration,
          publishedAt: publishedAt,
          description: description,
          source: VideoPlatform.youtube,
          viewCount: _viewCount(
            RegExp(r'<media:statistics views="(\d+)')
                .firstMatch(block)?.group(1),
          ),
        ),
      );
    }
    return results;
  }

  /// One of YouTube's own lists for [channel]. Empty when it gives none.
  Future<List<VideoItem>> _fetchYouTubeRss(
    Map<String, String> list,
    FavoriteChannel channel,
  ) async {
    try {
      final res = await http.get(
        Uri.https('www.youtube.com', '/feeds/videos.xml', list),
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/atom+xml, application/xml, text/xml',
        },
      ).timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) return const [];
      return _parseYouTubeRssItems(
        res.body,
        channel.channelId.trim(),
        channelName: channel.name,
      );
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _fetchYouTubeChannelRss(
    FavoriteChannel channel,
  ) async {
    final channelId = channel.channelId.trim();
    if (channelId.isEmpty) return const [];

    try {
      // Also YouTube's list of normal videos only, as on the web: a channel
      // with many Shorts has no room for them in its first list. The Shorts
      // toggle does not change what is asked, only what is shown later.
      final lists = await Future.wait([
        _fetchYouTubeRss({'channel_id': channelId}, channel),
        if (_youTubeChannelIdRegex.hasMatch(channelId))
          _fetchYouTubeRss(
            {'playlist_id': 'UULF${channelId.substring(2)}'},
            channel,
          ),
      ]);
      final byId = <String, VideoItem>{};
      for (final item in lists.expand((list) => list)) {
        byId.putIfAbsent(item.id, () => item);
      }
      if (byId.isNotEmpty) {
        final results = byId.values.toList();
        sortNewestFirst(results);
        // Lengths are asked one by one, so only for those likely to be shown.
        final first = [
          ...results.where((item) => !isShortVideo(item)).take(6),
          if (library.includeShorts) ...results.where(isShortVideo).take(4),
        ];
        final withLength = {
          for (final item
              in await _backfillYouTubeRssDurations(first, channelId))
            item.id: item,
        };
        return [for (final item in results) withLength[item.id] ?? item];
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
          final publishedSec = raw['published'];
          final publishedAt = (publishedSec is num && publishedSec > 0)
              ? DateTime.fromMillisecondsSinceEpoch(
                  publishedSec.round() * 1000,
                  isUtc: true,
                )
              : _parseRelativeDateText(raw['publishedText']?.toString());
          final duration = _parseFlexibleDuration(raw['lengthSeconds']);
          final description = raw['description']?.toString().trim();
          final tags = _parseStringList(raw['keywords']);
          final thumb = _extractInvidiousThumb(raw, videoId);
          final candidate = VideoItem(
            id: 'yt_$videoId',
            title: title,
            channelName: author,
            channelId: channelId,
            thumbnailUrl: thumb,
            originalUrl: 'https://www.youtube.com/watch?v=$videoId',
            duration: duration,
            publishedAt: publishedAt,
            description: description,
            tags: tags,
            source: VideoPlatform.youtube,
          );
          results.add(candidate);
        }
        sortNewestFirst(results);
        return results.take(15).toList();
      } catch (_) {
        return const <VideoItem>[];
      }
    }).toList();

    return _firstNonEmpty(invFutures);
  }

  /// Backfills missing durationSeconds (and optional description/tags) for
  /// YouTube Atom RSS entries using Piped and Invidious metadata so starred
  /// YouTube channels display runtime pills and format tags.
  Future<List<VideoItem>> _backfillYouTubeRssDurations(
    List<VideoItem> rssItems,
    String channelId,
  ) async {
    final missingIds = <String>{};
    for (final item in rssItems) {
      if (item.durationSeconds <= 0) {
        final vid = item.id.startsWith('yt_') ? item.id.substring(3) : item.id;
        if (vid.isNotEmpty) missingIds.add(vid);
      }
    }
    if (missingIds.isEmpty) return rssItems;

    final metaByVideoId = <String,
        ({Duration? duration, String? description, List<String> tags})>{};

    // 1. Fast single-call channel lookup across Invidious & Piped mirrors.
    try {
      final channelMeta = await _firstNonEmptyMap([
        ..._invidiousInstances.take(2).map(
              (base) => _fetchInvidiousChannelVideoMetaMap(base, channelId),
            ),
        ..._pipedInstances.take(2).map(
              (base) => _fetchPipedChannelVideoMetaMap(base, channelId),
            ),
      ]).timeout(const Duration(seconds: 5), onTimeout: () => const {});
      metaByVideoId.addAll(channelMeta);
    } catch (_) {}

    // 2. Per-video fallback for any RSS item still missing durationSeconds.
    final stillMissing = missingIds.where((id) {
      final found = metaByVideoId[id];
      return found == null || (found.duration?.inSeconds ?? 0) <= 0;
    }).toList();

    if (stillMissing.isNotEmpty) {
      final fetchedEntries = await Future.wait(
        stillMissing.map((videoId) async {
          final meta = await _fetchSingleYouTubeVideoMeta(videoId);
          return MapEntry(videoId, meta);
        }),
      );
      for (final entry in fetchedEntries) {
        if (entry.value != null) {
          metaByVideoId[entry.key] = entry.value!;
        }
      }
    }

    return rssItems.map((item) {
      final vid = item.id.startsWith('yt_') ? item.id.substring(3) : item.id;
      final meta = metaByVideoId[vid];
      if (meta == null) return item;

      final mergedDuration =
          item.durationSeconds > 0 ? item.duration : meta.duration;
      final mergedDescription =
          (item.description != null && item.description!.trim().isNotEmpty)
              ? item.description
              : meta.description;
      final mergedTags = item.tags.isNotEmpty ? item.tags : meta.tags;

      return item.copyWith(
        duration: mergedDuration,
        description: mergedDescription,
        tags: mergedTags,
      );
    }).toList();
  }

  Future<
      Map<String,
          ({Duration? duration, String? description, List<String> tags})>>
      _firstNonEmptyMap(
    List<
            Future<
                Map<
                    String,
                    ({
                      Duration? duration,
                      String? description,
                      List<String> tags,
                    })>>>
        futures,
  ) {
    if (futures.isEmpty) return Future.value(const {});
    final completer = Completer<
        Map<String,
            ({Duration? duration, String? description, List<String> tags})>>();
    var remaining = futures.length;

    for (final future in futures) {
      future.then((map) {
        if (map.isNotEmpty && !completer.isCompleted) {
          completer.complete(map);
        } else {
          remaining--;
          if (remaining == 0 && !completer.isCompleted) {
            completer.complete(const {});
          }
        }
      }).catchError((_) {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          completer.complete(const {});
        }
      });
    }

    return completer.future;
  }

  Future<
      Map<String,
          ({Duration? duration, String? description, List<String> tags})>>
      _fetchInvidiousChannelVideoMetaMap(String base, String channelId) async {
    try {
      final uri = Uri.parse('$base/api/v1/channels/$channelId/videos');
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return const {};

      final decoded = jsonDecode(res.body);
      final list = decoded is List
          ? decoded
          : (decoded is Map<String, dynamic>
              ? (decoded['videos'] as List<dynamic>? ?? const [])
              : const []);

      final out = <String,
          ({Duration? duration, String? description, List<String> tags})>{};
      for (final raw in list) {
        if (raw is! Map<String, dynamic>) continue;
        final vid = raw['videoId']?.toString().trim() ?? '';
        if (vid.isEmpty) continue;
        final dur = _parseFlexibleDuration(raw['lengthSeconds']);
        if (dur == null || dur.inSeconds <= 0) continue;
        out[vid] = (
          duration: dur,
          description: raw['description']?.toString().trim(),
          tags: _parseStringList(raw['keywords']),
        );
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<
      Map<String,
          ({Duration? duration, String? description, List<String> tags})>>
      _fetchPipedChannelVideoMetaMap(String base, String channelId) async {
    try {
      final uri = Uri.parse('$base/channel/$channelId');
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return const {};

      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return const {};
      final list = decoded['relatedStreams'] as List<dynamic>? ?? const [];

      final out = <String,
          ({Duration? duration, String? description, List<String> tags})>{};
      for (final raw in list) {
        if (raw is! Map<String, dynamic>) continue;
        final urlPath = raw['url']?.toString() ?? '';
        final match = RegExp(r'[?&]v=([a-zA-Z0-9_-]{11})').firstMatch(urlPath);
        final vid = match?.group(1);
        if (vid == null || vid.isEmpty) continue;
        final dur = _parseFlexibleDuration(raw['duration']);
        if (dur == null || dur.inSeconds <= 0) continue;
        out[vid] = (
          duration: dur,
          description: raw['shortDescription']?.toString().trim(),
          tags: const <String>[],
        );
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  Future<({Duration? duration, String? description, List<String> tags})?>
      _fetchSingleYouTubeVideoMeta(String videoId) async {
    final completer = Completer<
        ({Duration? duration, String? description, List<String> tags})?>();

    final futures = <
        Future<
            ({Duration? duration, String? description, List<String> tags})?>>[
      ..._pipedInstances.take(2).map((base) async {
        try {
          final uri = Uri.parse('$base/streams/$videoId');
          final res = await http
              .get(uri, headers: _headers)
              .timeout(const Duration(seconds: 4));
          if (res.statusCode != 200) return null;
          final decoded = jsonDecode(res.body);
          if (decoded is! Map<String, dynamic>) return null;
          final dur = _parseFlexibleDuration(decoded['duration']);
          if (dur == null || dur.inSeconds <= 0) return null;
          return (
            duration: dur,
            description: decoded['description']?.toString().trim(),
            tags: const <String>[],
          );
        } catch (_) {
          return null;
        }
      }),
      ..._invidiousInstances.take(2).map((base) async {
        try {
          final uri = Uri.parse('$base/api/v1/videos/$videoId');
          final res = await http
              .get(uri, headers: _headers)
              .timeout(const Duration(seconds: 4));
          if (res.statusCode != 200) return null;
          final decoded = jsonDecode(res.body);
          if (decoded is! Map<String, dynamic>) return null;
          final dur = _parseFlexibleDuration(decoded['lengthSeconds']);
          if (dur == null || dur.inSeconds <= 0) return null;
          return (
            duration: dur,
            description: decoded['description']?.toString().trim(),
            tags: _parseStringList(decoded['keywords']),
          );
        } catch (_) {
          return null;
        }
      }),
      (() async {
        try {
          final uri = Uri.https(
            'www.youtube.com',
            '/watch',
            {'v': videoId},
          );
          final res = await http
              .get(
                uri,
                headers: const {
                  'User-Agent': _browserUserAgent,
                  'Accept': 'text/html',
                },
              )
              .timeout(const Duration(seconds: 4));
          if (res.statusCode != 200) return null;
          final match = RegExp(r'"lengthSeconds"\s*:\s*"(\d+)"')
              .firstMatch(res.body);
          var dur = _parseFlexibleDuration(match?.group(1));
          if (dur == null || dur.inSeconds <= 0) {
            final msMatch = RegExp(r'"approxDurationMs"\s*:\s*"(\d+)"')
                .firstMatch(res.body);
            final ms = int.tryParse(msMatch?.group(1) ?? '');
            if (ms != null && ms >= 1000) {
              dur = Duration(seconds: (ms / 1000).round());
            }
          }
          if (dur == null || dur.inSeconds <= 0) {
            final isoAttr = RegExp(
              r'itemprop="duration"\s+content="(PT[^"]+)"',
              caseSensitive: false,
            ).firstMatch(res.body);
            dur = _parseFlexibleDuration(isoAttr?.group(1));
          }
          if (dur == null || dur.inSeconds <= 0) return null;
          return (
            duration: dur,
            description: null,
            tags: const <String>[],
          );
        } catch (_) {
          return null;
        }
      })(),
    ];

    var remaining = futures.length;
    for (final future in futures) {
      future.then((value) {
        if (value != null && !completer.isCompleted) {
          completer.complete(value);
        } else {
          remaining--;
          if (remaining == 0 && !completer.isCompleted) {
            completer.complete(null);
          }
        }
      }).catchError((_) {
        remaining--;
        if (remaining == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      });
    }

    return completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () => null,
    );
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
      const fetchCount = 15;
      final uri = Uri.https(
        host,
        '/api/v1/video-channels/$handle/videos',
        {
          'count': '$fetchCount',
          'sort': '-publishedAt',
        },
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
          final enriched = parsed.copyWith(
            channelId: parsed.channelId ?? handle,
            instanceHost: parsed.instanceHost ?? host,
          );
          if (!library.includeShorts && isShortVideo(enriched)) continue;
          results.add(enriched);
        }
      }
      sortNewestFirst(results);
      return results;
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _fetchOdyseeChannelUploads(
    FavoriteChannel channel,
  ) async {
    final target = channel.channelId.trim().isNotEmpty
        ? channel.channelId.trim()
        : channel.name.trim();
    if (target.isEmpty) return const [];
    final fetchCount = 15;
    final items = await _odyseeProvider.fetchLatestForChannel(
      target,
      limit: fetchCount,
    );
    final eligible = library.includeShorts
        ? List<VideoItem>.from(items)
        : items.where((item) => !isShortVideo(item)).toList();
    sortNewestFirst(eligible);
    return eligible.toList();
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
      final fetchCount = 15;
      final uri = Uri.https(
        'archive.org',
        '/advancedsearch.php',
        <String, dynamic>{
          'q': 'creator:("$sanitized") AND mediatype:(movies)',
          'fl[]': <String>[
            'identifier',
            'title',
            'creator',
            'publicdate',
            'addeddate',
            'date',
            'year',
            'runtime',
            'description',
            'subject',
          ],
          'sort[]': 'addeddate desc',
          'rows': '$fetchCount',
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
        final rawDate = _firstString(raw['publicdate']) ??
            _firstString(raw['addeddate']) ??
            _firstString(raw['date']) ??
            _firstString(raw['year']);
        final duration = _parseFlexibleDuration(_firstString(raw['runtime']));
        final description = _firstString(raw['description']);
        final tags = _parseStringList(raw['subject']);

        final candidate = VideoItem(
          id: 'ia_$identifier',
          title: title,
          channelName: creator,
          channelId: channel.channelId,
          thumbnailUrl: 'https://archive.org/services/img/$identifier',
          originalUrl: 'https://archive.org/details/$identifier',
          instanceHost: 'archive.org',
          duration: duration,
          publishedAt: _parseFlexibleDate(rawDate),
          description: description,
          tags: tags,
          source: VideoPlatform.directStream,
        );
        if (!library.includeShorts && isShortVideo(candidate)) continue;
        results.add(candidate);
      }
      sortNewestFirst(results);
      return results.toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _firstNonEmpty(
    List<Future<List<VideoItem>>> futures, {
    Duration timeout = const Duration(seconds: 7),
  }) {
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

    return completer.future.timeout(
      timeout,
      onTimeout: () => const <VideoItem>[],
    );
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

  Future<List<VideoItem>> _fetchYouTubeFreshBrowse({
    required String fallbackQuery,
    int limit = providerPageLimit,
    int page = 1,
    bool Function(VideoItem item)? isNew,
  }) async {
    final safePage = page < 1 ? 1 : page;
    if (safePage == 1) {
      final trending = await _fetchYouTubeTrendingMirrors(limit: limit);
      if (trending.isNotEmpty) {
        _lastBrowseUsedYouTubeTrending = true;
        return trending;
      }
      _lastBrowseUsedYouTubeTrending = false;
      return _searchYouTubeMirrors(
        fallbackQuery,
        limit: limit,
        page: 1,
        sortByDate: true,
      );
    }

    final searchPage = _lastBrowseUsedYouTubeTrending ? safePage - 1 : safePage;
    return _searchYouTubeMirrors(
      fallbackQuery,
      limit: limit,
      page: searchPage < 1 ? 1 : searchPage,
      sortByDate: true,
      isNew: isNew,
    );
  }

  Future<List<VideoItem>> _fetchYouTubeTrendingMirrors({
    int limit = providerPageLimit,
  }) async {
    final batch = <Future<List<VideoItem>>>[
      ..._invidiousInstances.take(3).map(
            (b) => _queryInvidiousTrending(b, limit: limit),
          ),
      ..._pipedInstances.take(3).map(
            (b) => _queryPipedTrending(b, limit: limit),
          ),
    ];
    return _firstNonEmpty(batch);
  }

  Future<List<VideoItem>> _queryInvidiousTrending(
    String base, {
    int limit = providerPageLimit,
    String path = 'trending',
  }) async {
    try {
      final uri = Uri.parse('$base/api/v1/$path');
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return const [];
      final items = jsonDecode(res.body);
      if (items is! List) return const [];
      return _parseInvidiousVideoList(items, limit: limit);
    } catch (_) {
      return const [];
    }
  }

  Future<List<VideoItem>> _queryPipedTrending(
    String base, {
    int limit = providerPageLimit,
    String region = 'US',
  }) async {
    try {
      final uri = Uri.parse('$base/trending?region=$region');
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return const [];
      final items = jsonDecode(res.body);
      if (items is! List) return const [];
      return _parsePipedVideoList(items, limit: limit);
    } catch (_) {
      return const [];
    }
  }

  /// Searches YouTube through public mirrors. With [isNew], a mirror that
  /// returns only known videos counts as empty, so the other mirrors are tried.
  Future<List<VideoItem>> _searchYouTubeMirrors(
    String query, {
    int limit = providerPageLimit,
    int page = 1,
    bool sortByDate = false,
    bool Function(VideoItem item)? isNew,
  }) async {
    var repeated = const <VideoItem>[];
    void onAnswer() => health.answered('youtube');
    Future<List<VideoItem>> firstUseful(List<Future<List<VideoItem>>> batch) {
      return _firstNonEmpty([
        for (final future in batch)
          future.then((items) {
            if (isNew == null || items.any(isNew)) return items;
            if (items.isNotEmpty) repeated = items;
            return const <VideoItem>[];
          }),
      ]);
    }

    // 1. Race primary healthy Invidious and Piped mirrors in parallel
    final primaryBatch = <Future<List<VideoItem>>>[
      ..._invidiousInstances.take(3).map(
            (b) => _queryInvidiousMirror(
              b,
              query,
              limit: limit,
              page: page,
              sortByDate: sortByDate,
              onAnswer: onAnswer,
            ),
          ),
      ..._pipedInstances.take(3).map(
            (b) => _queryPipedMirror(
              b,
              query,
              limit: limit,
              page: page,
              onAnswer: onAnswer,
            ),
          ),
    ];
    final primaryResult = await firstUseful(primaryBatch);
    if (primaryResult.isNotEmpty) return primaryResult;

    // 2. Race remaining curated mirrors + dynamically discovered healthy Invidious mirrors
    final dynamicInvidious = await _fetchHealthyInvidiousMirrors();
    final fallbackBatch = <Future<List<VideoItem>>>[
      ..._invidiousInstances.skip(3).map(
            (b) => _queryInvidiousMirror(
              b,
              query,
              limit: limit,
              page: page,
              sortByDate: sortByDate,
              onAnswer: onAnswer,
            ),
          ),
      ..._pipedInstances.skip(3).map(
            (b) => _queryPipedMirror(
              b,
              query,
              limit: limit,
              page: page,
              onAnswer: onAnswer,
            ),
          ),
      ...dynamicInvidious.map(
            (b) => _queryInvidiousMirror(
              b,
              query,
              limit: limit,
              page: page,
              sortByDate: sortByDate,
              onAnswer: onAnswer,
            ),
          ),
    ];
    final fallbackResult = await firstUseful(fallbackBatch);
    if (fallbackResult.isEmpty && !health.hasAnswered('youtube')) {
      health.failed('youtube', 'no helper site answered');
    }
    // Every mirror repeats this page: return it so the caller moves past it.
    return fallbackResult.isNotEmpty ? fallbackResult : repeated;
  }

  String _pipedTokenKey(String base, String query, int page) =>
      '$base|${query.trim().toLowerCase()}|$page';

  static int? _viewCount(dynamic raw) {
    final views = raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}');
    return views == null || views < 0 ? null : views;
  }

  List<VideoItem> _parsePipedVideoList(
    List<dynamic> items, {
    required int limit,
  }) {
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

      final duration = _parseFlexibleDuration(raw['duration']);
      final uploadedRaw = raw['uploaded'];
      final publishedAt = (uploadedRaw is num && uploadedRaw > 0)
          ? DateTime.fromMillisecondsSinceEpoch(
              uploadedRaw < 100000000000
                  ? uploadedRaw.round() * 1000
                  : uploadedRaw.round(),
              isUtc: true,
            )
          : _parseRelativeDateText(raw['uploadedDate']?.toString());
      final description = raw['shortDescription']?.toString().trim();

      final isShort = raw['isShort'] == true;
      results.add(
        VideoItem(
          id: 'yt_$videoId',
          title: title,
          channelName: uploader,
          channelId: channelId,
          thumbnailUrl: thumb,
          originalUrl: isShort
              ? 'https://www.youtube.com/shorts/$videoId'
              : 'https://www.youtube.com/watch?v=$videoId',
          duration: duration,
          publishedAt: publishedAt,
          description: description,
          source: VideoPlatform.youtube,
          viewCount: _viewCount(raw['views']),
        ),
      );
      if (results.length >= limit) break;
    }
    return results;
  }

  Future<List<VideoItem>> _queryPipedMirror(
    String base,
    String query, {
    int limit = providerPageLimit,
    int page = 1,
    void Function()? onAnswer,
  }) async {
    final encoded = Uri.encodeQueryComponent(query);
    try {
      late final Uri uri;
      if (page <= 1) {
        uri = Uri.parse('$base/search?q=$encoded&filter=videos');
      } else {
        final token = _pipedNextPageTokens[_pipedTokenKey(base, query, page)];
        if (token == null || token.isEmpty) return const [];
        final encodedNext = Uri.encodeQueryComponent(token);
        uri = Uri.parse(
          '$base/nextpage/search?nextpage=$encodedNext&q=$encoded&filter=videos',
        );
      }

      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];

      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        if (decoded['items'] is List) onAnswer?.call();
        final nextPage = decoded['nextpage']?.toString().trim();
        if (nextPage != null && nextPage.isNotEmpty) {
          _pipedNextPageTokens[_pipedTokenKey(base, query, page + 1)] =
              nextPage;
        }
      }
      final items = decoded is Map<String, dynamic>
          ? (decoded['items'] as List<dynamic>? ?? const [])
          : const [];

      return _parsePipedVideoList(items, limit: limit);
    } catch (_) {
      return const [];
    }
  }

  List<VideoItem> _parseInvidiousVideoList(
    List<dynamic> items, {
    required int limit,
  }) {
    final results = <VideoItem>[];
    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final videoId = raw['videoId']?.toString().trim() ?? '';
      if (videoId.isEmpty) continue;

      final title = raw['title']?.toString().trim() ?? 'YouTube Video';
      final author = raw['author']?.toString().trim() ?? 'YouTube';
      final authorId = raw['authorId']?.toString().trim();
      final thumb = _extractInvidiousThumb(raw, videoId);
      final duration = _parseFlexibleDuration(raw['lengthSeconds']);
      final publishedSec = raw['published'];
      final publishedAt = (publishedSec is num && publishedSec > 0)
          ? DateTime.fromMillisecondsSinceEpoch(
              publishedSec.round() * 1000,
              isUtc: true,
            )
          : _parseRelativeDateText(raw['publishedText']?.toString());
      final description = raw['description']?.toString().trim();
      final tags = _parseStringList(raw['keywords']);

      results.add(
        VideoItem(
          id: 'yt_$videoId',
          title: title,
          channelName: author,
          channelId:
              (authorId != null && authorId.isNotEmpty) ? authorId : null,
          thumbnailUrl: thumb,
          originalUrl: 'https://www.youtube.com/watch?v=$videoId',
          duration: duration,
          publishedAt: publishedAt,
          description: description,
          tags: tags,
          source: VideoPlatform.youtube,
          viewCount: _viewCount(raw['viewCount']),
        ),
      );
      if (results.length >= limit) break;
    }
    return results;
  }

  Future<List<VideoItem>> _queryInvidiousMirror(
    String base,
    String query, {
    int limit = providerPageLimit,
    int page = 1,
    bool sortByDate = false,
    void Function()? onAnswer,
  }) async {
    final encoded = Uri.encodeQueryComponent(query);
    final safePage = page < 1 ? 1 : page;
    final sortSuffix = sortByDate ? '&sort_by=upload_date' : '';
    try {
      final uri = Uri.parse(
        '$base/api/v1/search?q=$encoded&type=video$sortSuffix&page=$safePage',
      );
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];

      final items = jsonDecode(res.body);
      if (items is! List) return const [];
      onAnswer?.call();

      return _parseInvidiousVideoList(items, limit: limit);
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
    List<String> hosts, {
    int limit = providerPageLimit,
    int page = 1,
  }) async {
    final results = <VideoItem>[];
    final seenUrls = <String>{};
    final safePage = page < 1 ? 1 : page;
    final startOffset = (safePage - 1) * limit;
    final trimmedQuery = query.trim();

    // 1. Query federated SepiaSearch index newest-first for full Fediverse coverage
    try {
      final sepiaParams = <String, String>{
        if (trimmedQuery.isNotEmpty) 'search': trimmedQuery,
        'sort': '-publishedAt',
        'count': '$limit',
        'start': '$startOffset',
      };
      final sepiaUri = Uri.https(
        'sepiasearch.org',
        '/api/v1/search/videos',
        sepiaParams,
      );
      final res = await http
          .get(sepiaUri, headers: _headers)
          .timeout(const Duration(seconds: 7));
      if (res.statusCode != 200) {
        health.failed('peertube', SourceHealth.reasonForStatus(res.statusCode));
      } else {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        health.answered('peertube');
        final data = decoded['data'] as List<dynamic>? ?? const [];
        for (final raw in data) {
          final item = _parsePeerTubeSearchItem(raw, fallbackHost: '');
          if (item != null && seenUrls.add(item.originalUrl)) {
            results.add(item);
          }
          if (results.length >= limit) return results;
        }
      }
    } catch (e) {
      health.failed('peertube', SourceHealth.reasonFor(e));
    }

    if (results.isNotEmpty) return results;

    // 2. Fallback to connected or default PeerTube instances in parallel
    final fallbackGroups = await Future.wait(
      hosts.take(3).map((rawHost) async {
        final host = rawHost
            .replaceFirst(RegExp(r'^https?://'), '')
            .replaceAll('/', '')
            .trim();
        if (host.isEmpty) return const <VideoItem>[];

        try {
          final uri = trimmedQuery.isNotEmpty
              ? Uri.https(
                  host,
                  '/api/v1/search/videos',
                  {
                    'search': trimmedQuery,
                    'sort': '-publishedAt',
                    'count': '$limit',
                    'start': '$startOffset',
                  },
                )
              : Uri.https(
                  host,
                  '/api/v1/videos',
                  {
                    'sort': '-publishedAt',
                    'count': '$limit',
                    'start': '$startOffset',
                  },
                );
          final res = await http
              .get(uri, headers: _headers)
              .timeout(const Duration(seconds: 6));
          if (res.statusCode != 200) return const <VideoItem>[];

          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          health.answered('peertube');
          final data = decoded['data'] as List<dynamic>? ?? const [];

          final hostItems = <VideoItem>[];
          for (final raw in data) {
            final item = _parsePeerTubeSearchItem(raw, fallbackHost: host);
            if (item != null) {
              hostItems.add(item);
            }
            if (hostItems.length >= limit) break;
          }
          return hostItems;
        } catch (_) {
          return const <VideoItem>[];
        }
      }),
    );

    var pass = 0;
    while (results.length < limit) {
      var emitted = false;
      for (final group in fallbackGroups) {
        if (pass < group.length) {
          final item = group[pass];
          emitted = true;
          if (seenUrls.add(item.originalUrl)) {
            results.add(item);
            if (results.length >= limit) return results;
          }
        }
      }
      if (!emitted) break;
      pass++;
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
    final publishedRaw = (raw['publishedAt'] ??
            raw['originallyPublishedAt'] ??
            raw['createdAt'])
        ?.toString()
        .trim();
    final duration = _parseFlexibleDuration(raw['duration']);
    final description =
        (raw['description'] ?? raw['truncatedDescription'])?.toString().trim();
    final tags = _parseStringList(raw['tags']);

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
      duration: duration,
      publishedAt: publishedRaw != null ? DateTime.tryParse(publishedRaw) : null,
      description: description,
      tags: tags,
      source: VideoPlatform.peertube,
      isAiDeclared: AiContentDetector.declaration(raw),
      viewCount: _viewCount(raw['views']),
    );
  }

  Future<List<VideoItem>> _searchInternetArchive(
    String query, {
    int rows = providerPageLimit,
    int page = 1,
    bool sortByNewest = false,
    List<String>? popularIn,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final trimmed = query.trim();
    final quotedPhrases =
        trimmed.isNotEmpty ? extractQuotedPhrases(trimmed) : const <String>[];
    final withoutQuotes = trimmed.replaceAll(_quotedPhraseRegex, ' ');
    final sanitizedRemainder = withoutQuotes
        .replaceAll(RegExp(r'[+\-&|!(){}\[\]^"“”~*?:\\/]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    final clauses = <String>[];
    for (final phrase in quotedPhrases) {
      final cleanPhrase = phrase
          .replaceAll(RegExp(r'[+\-&|!(){}\[\]^"“”~*?:\\/]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (cleanPhrase.isNotEmpty) {
        clauses.add('"$cleanPhrase"');
      }
    }
    if (sanitizedRemainder.isNotEmpty) {
      clauses.add('($sanitizedRemainder)');
    }

    final languages = [
      for (final code in popularIn ?? const <String>[])
        if (_archiveLanguages[code] case final names?) names,
    ];
    if (popularIn != null && popularIn.isNotEmpty && languages.isEmpty) {
      return const [];
    }
    final luceneQuery = popularIn != null
        ? [
            'mediatype:(movies)',
            if (languages.isNotEmpty) 'language:(${languages.join(' OR ')})',
            'NOT subject:(adult OR erotic OR erotica OR porn OR pornography '
                'OR xxx OR sex OR nudity)',
            'NOT creator:(alpha france)',
          ].join(' AND ')
        : clauses.isEmpty
        ? 'mediatype:(movies)'
        : '${clauses.join(' AND ')} AND mediatype:(movies)';

    // "week" is the number of views in the last week.
    final sortField = popularIn != null
        ? 'week desc'
        : (sortByNewest || clauses.isEmpty) ? 'addeddate desc' : 'downloads desc';

    try {
      final uri = Uri.https(
        'archive.org',
        '/advancedsearch.php',
        <String, dynamic>{
          'q': luceneQuery,
          'fl[]': <String>[
            'identifier',
            'title',
            'creator',
            'publicdate',
            'addeddate',
            'date',
            'year',
            'runtime',
            'description',
            'subject',
          ],
          'sort[]': sortField,
          'rows': '$rows',
          'page': '$safePage',
          'output': 'json',
        },
      );

      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) {
        health.failed('archive', SourceHealth.reasonForStatus(res.statusCode));
        return const [];
      }

      final decoded = jsonDecode(res.body);
      final response = decoded is Map<String, dynamic>
          ? decoded['response'] as Map<String, dynamic>?
          : null;
      if (response == null) {
        health.failed('archive', 'unexpected answer');
        return const [];
      }
      health.answered('archive');
      final docs = response['docs'] as List<dynamic>? ?? const [];

      final results = <VideoItem>[];
      for (final raw in docs) {
        if (raw is! Map<String, dynamic>) continue;
        final identifier = raw['identifier']?.toString().trim() ?? '';
        if (identifier.isEmpty) continue;

        final title = _firstString(raw['title']) ?? identifier;
        final creatorRaw = _firstString(raw['creator']);
        final creator = creatorRaw ?? 'Internet Archive';
        final rawDate = _firstString(raw['publicdate']) ??
            _firstString(raw['addeddate']) ??
            _firstString(raw['date']) ??
            _firstString(raw['year']);
        final duration = _parseFlexibleDuration(_firstString(raw['runtime']));
        final description = _firstString(raw['description']);
        final tags = _parseStringList(raw['subject']);

        results.add(
          VideoItem(
            id: 'ia_$identifier',
            title: title,
            channelName: creator,
            channelId: creatorRaw,
            thumbnailUrl: 'https://archive.org/services/img/$identifier',
            originalUrl: 'https://archive.org/details/$identifier',
            instanceHost: 'archive.org',
            duration: duration,
            publishedAt: _parseFlexibleDate(rawDate),
            description: description,
            tags: tags,
            source: VideoPlatform.directStream,
          ),
        );
        if (results.length >= rows) break;
      }
      return results;
    } catch (e) {
      health.failed('archive', SourceHealth.reasonFor(e));
      return const [];
    }
  }

  String? _firstString(dynamic value) {
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isNotEmpty ? trimmed : null;
    }
    if (value is num) {
      return value.toString();
    }
    if (value is List && value.isNotEmpty) {
      return _firstString(value.first);
    }
    return null;
  }

  static const Map<String, String> _newsPresetsByLang = {
    'en': 'CNN International BBC PBS world news',
    'fr': 'France 24 Arte Euronews actualités',
    'es': 'DW Español France 24 Español Euronews noticias',
    'de': 'DW Deutsch Tagesschau Arte Nachrichten',
    'pt': 'DW Brasil Euronews Português notícias',
    'it': 'Rai News Euronews Italiano notizie',
    'ja': 'NHK WORLD-JAPAN ANNnewsCH ニュース',
    'ko': 'Arirang News KBS News 뉴스',
    'ar': 'Al Jazeera France 24 Arabic أخبار',
    'hi': 'DD News WION समाचार',
    'zh': 'CNA DW Chinese 新闻',
  };

  static const Map<String, String> _newsBroadcastersByLang = {
    'en': 'CNN International BBC PBS',
    'fr': 'France 24 Arte Euronews',
    'es': 'DW Español France 24 Español',
    'de': 'DW Deutsch Tagesschau',
    'pt': 'DW Brasil Euronews Português',
    'it': 'Rai News Euronews Italiano',
    'ja': 'NHK WORLD-JAPAN',
    'ko': 'Arirang News KBS News',
    'ar': 'Al Jazeera France 24 Arabic',
    'hi': 'DD News WION',
    'zh': 'CNA DW Chinese',
  };

  static const Map<String, String> _sportsPresetsByLang = {
    'en': 'sports highlights',
    'fr': 'sport résumé',
    'es': 'deportes resumen',
    'de': 'sport highlights',
    'pt': 'esportes melhores momentos',
    'it': 'sport highlights',
    'ja': 'スポーツ ハイライト',
    'ko': '스포츠 하이라이트',
    'ar': 'ملخصات رياضية',
    'hi': 'स्पोर्ट्स हाइलाइट्स',
    'zh': '体育 集锦',
  };

  static const Map<String, String> _sciencePresetsByLang = {
    'en': 'science documentary',
    'fr': 'documentaire science',
    'es': 'documental ciencia',
    'de': 'wissenschaft dokumentation',
    'pt': 'documentário ciência',
    'it': 'documentario scienza',
    'ja': '科学 ドキュメンタリー',
    'ko': '과학 다큐멘터리',
    'ar': 'وثائقي علوم',
    'hi': 'विज्ञान डॉक्यूमेंट्री',
    'zh': '科学 纪录片',
  };

  static const Map<String, String> _trailerQueryByLang = {
    'en': 'official trailer 2026',
    'fr': 'bande annonce officielle 2026',
    'es': 'tráiler oficial 2026',
    'de': 'offizieller trailer 2026',
    'pt': 'trailer oficial 2026',
    'it': 'trailer ufficiale 2026',
    'ja': '公式トレーラー 2026',
    'ko': '공식 예고편 2026',
    'ar': 'إعلان رسمي 2026',
    'hi': 'आधिकारिक ट्रेलर 2026',
    'zh': '官方预告片 2026',
  };

  static const Map<String, List<String>> _rssFeedsByLang = {
    'fr': [
      'https://www.france24.com/fr/rss',
      'https://feeds.bbci.co.uk/news/world/rss.xml',
    ],
    'es': [
      'https://www.france24.com/es/rss',
      'https://feeds.bbci.co.uk/mundo/rss.xml',
    ],
    'de': [
      'https://rss.dw.com/xml/rss-de-all',
      'https://feeds.bbci.co.uk/news/world/rss.xml',
    ],
    'pt': [
      'https://feeds.bbci.co.uk/portuguese/rss.xml',
      'https://feeds.bbci.co.uk/news/world/rss.xml',
    ],
    'ar': [
      'https://www.france24.com/ar/rss',
      'https://feeds.bbci.co.uk/arabic/rss.xml',
    ],
    'en': [
      'https://feeds.bbci.co.uk/news/world/rss.xml',
      'https://rss.nytimes.com/services/xml/rss/nyt/World.xml',
    ],
  };

  Future<List<String>> _fetchRssBuzzKeywords(String lang) async {
    final feeds = _rssFeedsByLang[lang] ?? _rssFeedsByLang['en']!;
    final counts = <String, int>{};

    for (final feedUrl in feeds) {
      try {
        final res = await http
            .get(
              Uri.parse(feedUrl),
              headers: const {
                'User-Agent': _browserUserAgent,
                'Accept': 'application/rss+xml, application/xml, text/xml',
              },
            )
            .timeout(const Duration(seconds: 4));
        if (res.statusCode != 200 || res.body.trim().isEmpty) continue;

        final itemMatches = RegExp(
          r'<item[^>]*>([\s\S]*?)</item>',
          caseSensitive: false,
        ).allMatches(res.body);

        for (final itemMatch in itemMatches.take(15)) {
          final block = itemMatch.group(1) ?? '';
          final titleMatch = RegExp(
            r'<title[^>]*>(?:<!\[CDATA\[)?([\s\S]*?)(?:\]\]>)?</title>',
            caseSensitive: false,
          ).firstMatch(block);
          final rawTitle = _unescapeXml(titleMatch?.group(1) ?? '');
          if (rawTitle.isEmpty) continue;
          for (final token in _tokenizeRaw(rawTitle)) {
            if (token.length < 4 ||
                _stopWords.contains(token) ||
                _channelHintWords.contains(token) ||
                _isNoiseToken(token)) {
              continue;
            }
            counts[token] = (counts[token] ?? 0) + 1;
          }
        }
        if (counts.isNotEmpty) break;
      } catch (_) {}
    }

    if (counts.isEmpty) return const [];
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(2).map((e) => e.key).toList();
  }

  /// Builds the ordered 4-category cold-start query plan for [lang]:
  /// (a) News & World Events -> (b) Sports -> (c) Science/Docs -> (d) Trailers (LAST).
  static List<({String query, bool sortByDate})> buildColdStartQueryPlan({
    required String lang,
    required bool buzzSeedEnabled,
    List<String> buzzKeywords = const [],
  }) {
    final normalizedLang = lang.trim().toLowerCase();
    final effectiveLang = normalizedLang.isEmpty || normalizedLang == 'und'
        ? 'en'
        : normalizedLang;

    final newsPreset =
        _newsPresetsByLang[effectiveLang] ?? _newsPresetsByLang['en']!;
    String newsQuery = newsPreset;
    if (buzzSeedEnabled && buzzKeywords.isNotEmpty) {
      final broadcasters = _newsBroadcastersByLang[effectiveLang] ??
          _newsBroadcastersByLang['en']!;
      newsQuery = '$broadcasters ${buzzKeywords.join(' ')}';
    }

    final sportsQuery =
        _sportsPresetsByLang[effectiveLang] ?? _sportsPresetsByLang['en']!;
    final scienceQuery =
        _sciencePresetsByLang[effectiveLang] ?? _sciencePresetsByLang['en']!;
    final trailerQuery =
        _trailerQueryByLang[effectiveLang] ?? _trailerQueryByLang['en']!;

    return [
      (query: newsQuery, sortByDate: true),
      (query: sportsQuery, sortByDate: false),
      (query: scienceQuery, sortByDate: false),
      (query: trailerQuery, sortByDate: true),
    ];
  }

  Future<List<({String query, bool sortByDate})>> _buildColdStartQueries(
    String lang,
  ) async {
    final buzz = library.buzzSeedEnabled
        ? await _fetchRssBuzzKeywords(lang)
        : const <String>[];
    return buildColdStartQueryPlan(
      lang: lang,
      buzzSeedEnabled: library.buzzSeedEnabled,
      buzzKeywords: buzz,
    );
  }

  Future<List<VideoItem>> _fetchCategoryAcrossEnabledProviders({
    required String query,
    required String platformFilter,
    required List<String> connectedPeerTubeHosts,
    required int perProviderLimit,
    required int page,
    required bool sortByDate,
  }) async {
    final futures = <Future<List<VideoItem>>>[];

    if ((platformFilter == 'all' || platformFilter == 'youtube') &&
        library.isProviderEnabled('youtube')) {
      futures.add(
        _searchYouTubeMirrors(
          query,
          limit: perProviderLimit,
          page: page,
          sortByDate: sortByDate,
        ),
      );
    }
    if ((platformFilter == 'all' || platformFilter == 'peertube') &&
        library.isProviderEnabled('peertube')) {
      final hosts = connectedPeerTubeHosts.isNotEmpty
          ? connectedPeerTubeHosts
          : _defaultPeerTubeHosts;
      futures.add(
        _searchPeerTube(
          query,
          hosts,
          limit: perProviderLimit,
          page: page,
        ),
      );
    }
    if ((platformFilter == 'all' || platformFilter == 'odysee') &&
        library.isProviderEnabled('odysee')) {
      futures.add(
        _odyseeProvider.searchVideos(
          query,
          limit: perProviderLimit,
          page: page,
          holdNewUploads: true,
        ),
      );
    }
    if ((platformFilter == 'all' || platformFilter == 'archive') &&
        library.isProviderEnabled('archive')) {
      futures.add(
        _searchInternetArchive(
          query,
          rows: perProviderLimit,
          page: page,
          sortByNewest: sortByDate,
        ),
      );
    }

    if (futures.isEmpty) return const [];

    final groups = await Future.wait(
      futures.map(
        (f) => _guardProvider(() => f, timeout: const Duration(seconds: 10)),
      ),
    );

    final disliked = _dislikedFamilies();
    final items = <VideoItem>[];
    final seen = <String>{};
    for (final group in groups) {
      for (final item in group) {
        if (library.isBlockedVideo(item)) continue;
        if (_isLessened(item, disliked)) continue;
        if (!library.includeShorts && isShortVideo(item)) continue;
        if (seen.add(item.originalUrl)) {
          items.add(item);
        }
      }
    }

    sortNewestFirst(items);
    final capped = capPerChannelItems(
      items,
      library.favoriteChannels,
      maxPerChannel: favoriteChannelUploadLimit,
    );

    final interleaved = interleaveProviderBuckets(
      capped,
      maxConsecutivePerProvider: 2,
      dislikedTopics: library.dislikedTopics,
      favorites: library.favoriteChannels,
    );
    return interleaved;
  }

  /// Cold-start seed feed in strict category order:
  /// (a) News & World Events -> (b) Sports -> (c) Science / Docs -> (d) Trailers (LAST),
  /// rotated 2-by-2 across all enabled default providers without truncating at ~20 items.
  Future<List<VideoItem>> _fetchColdStartSeedFeed({
    required String platformFilter,
    required List<String> connectedPeerTubeHosts,
    int page = 1,
  }) async {
    final lang = resolvedDeviceLanguage();
    final categories = await _buildColdStartQueries(lang);

    final categoryResults = await Future.wait(
      categories.map(
        (cat) => _fetchCategoryAcrossEnabledProviders(
          query: cat.query,
          platformFilter: platformFilter,
          connectedPeerTubeHosts: connectedPeerTubeHosts,
          perProviderLimit: 8,
          page: page,
          sortByDate: cat.sortByDate,
        ),
      ),
    );

    final combined = <VideoItem>[];
    final seenUrls = <String>{};

    if (page <= 1) {
      // Showcase 2 items per enabled provider from each starter category first
      // (News -> Sports -> Science -> Trailers), then append remaining items
      // from each category in 2-by-2 provider rotation for a deep initial feed.
      for (final group in categoryResults) {
        final showcase = capPerProviderItems(
          group,
          maxPerProvider: favoriteChannelUploadLimit,
        );
        for (final item in showcase) {
          if (seenUrls.add(item.originalUrl)) {
            combined.add(item);
          }
        }
      }
    }

    for (final group in categoryResults) {
      for (final item in group) {
        if (seenUrls.add(item.originalUrl)) {
          combined.add(item);
        }
      }
    }

    final channelCapped = capPerChannelItems(
      combined,
      library.favoriteChannels,
      maxPerChannel: favoriteChannelUploadLimit,
    );
    if (platformFilter == 'all') {
      return enforceMaxConsecutivePerProvider(
        channelCapped,
        maxConsecutivePerProvider: 2,
      );
    }
    return channelCapped;
  }
}

/// Page position of one provider's browse list or search.
class _FeedCursor {
  int nextPage = 1;
  int misses = 0;

  /// Two misses in a row, so one network failure does not end a provider.
  bool get isDry => misses >= 2;

  void advance({required bool gotItems, required bool gotNewItems}) {
    if (gotItems) nextPage++;
    misses = gotNewItems ? 0 : misses + 1;
  }
}

/// The pages of a site's popular videos still to be read: first those in the
/// user's languages, then the site's general list. They are read in a random
/// order, so that a new Feed does not always start at the top of the list.
class _PopularPages {
  static const int _pagesInList = 10;

  /// The first pages, the most popular ones, are mixed among themselves.
  static const int _mixedPages = 5;

  final Random _random;

  /// YouTube and Twitch have one page only, without a language.
  final bool _hasOnePage;

  bool _isAnyLanguage = false;
  late List<int> _pages = _newPages();

  _PopularPages(this._random, {required bool hasOnePage})
      : _hasOnePage = hasOnePage;

  List<int> _newPages() => _hasOnePage
      ? [1]
      : [
          for (var p = 1; p <= _mixedPages; p++) p,
        ].followedByShuffled(_random, [
          for (var p = _mixedPages + 1; p <= _pagesInList; p++) p,
        ]);

  /// Up to [count] pages to read now, or none when both lists are done.
  List<({int page, bool anyLanguage})> take(int count) {
    if (_pages.isEmpty && !_isAnyLanguage && !_hasOnePage) {
      _isAnyLanguage = true;
      _pages = _newPages();
    }
    final taken = _pages.take(count).toList();
    _pages.removeRange(0, taken.length);
    return [for (final p in taken) (page: p, anyLanguage: _isAnyLanguage)];
  }

  /// An empty page is past the end of its list: later ones are empty too.
  void foundEmpty(({int page, bool anyLanguage}) request) {
    if (request.anyLanguage != _isAnyLanguage) return;
    _pages.removeWhere((p) => p > request.page);
  }
}

extension on List<int> {
  /// These in a random order, then [rest] as it is.
  List<int> followedByShuffled(Random random, List<int> rest) =>
      [...([...this]..shuffle(random)), ...rest];
}

/// Videos waiting for a place: new ones, then those an earlier Feed showed.
class _FeedPool {
  final List<VideoItem> fresh = [];
  final List<VideoItem> shown = [];

  /// Videos that only mention the topic, the last choice.
  final List<VideoItem> mentions = [];
}

/// The turn of one topic on one site: 2 cards.
class _TopicTurn {
  final FeedSubject subject;
  int left;

  _TopicTurn(this.subject, this.left);
}

/// One run of the "All" Feed. Every step is the same block: 2 cards of each
/// site, then 1 random popular card of each site. That is 2x2 + 4, or 2x2 + 5
/// when Twitch is on.
///
/// JP's rule, not to be changed: every site is treated the same and keeps its
/// places. They are filled from that site only: its ★ Favorites, then
/// bookmarks, "More My Kind" and history, then what comes closest to these,
/// then its popular videos. Each site goes through all of these at its own
/// pace, and never takes the places of another.
///
/// A site's own tab is the same Feed with that site alone: 2 cards, then 1
/// random, and repeat (JP, 2027-01-01: every tab proceeds from the main rule).
/// No Long Wait: waits for [all], but no longer than [soon] when what is there
/// is enough, and never longer than [late]. What is late goes on by itself.
Future<void> _waitEnough(
  Future<void> all,
  bool Function() isEnough, {
  Duration soon = const Duration(seconds: 3),
  Duration late = const Duration(seconds: 6),
}) async {
  const step = Duration(milliseconds: 250);
  var isDone = false;
  final done = all.then<void>(
    (_) => isDone = true,
    onError: (Object _) => isDone = true,
  );
  await done.timeout(soon, onTimeout: () {});
  for (var waited = soon;
      !isDone && waited < late && !isEnough();
      waited += step) {
    await done.timeout(step, onTimeout: () {});
  }
}

typedef _FavoriteCards = ({
  FavoriteChannel channel,
  VideoItem first,
  VideoItem? second,
  bool isQuiet,
});

class FeedCycleSession {
  static const int stepsPerPage = 2;

  /// A block of one site has 3 cards, so its page of 24 has 8 blocks.
  static const int stepsPerSitePage = 8;

  /// Searches on topics made ready together for the page of one site.
  static const int _topicsAhead = 5;
  static const int _cardsPerSite = 2;
  static const int _cardsPerTopic = 2;

  /// The ★ Favorites get 2 cards each while they fit in these places, and
  /// always at least 1.
  static const int favoritePlaces = 24;

  static const int _maxTopicAttempts = 12;
  static const int _maxFetchesPerTopic = 3;
  static const int _maxPassedPages = 2;

  /// How far to look for random videos not shown yet. After the first page,
  /// some are read together, and a slow site does not hold the Feed.
  static const int _maxPopularRounds = 10;
  static const int _popularPagesTogether = 3;
  static const Duration _popularTime = Duration(seconds: 10);

  /// Related subjects: 3 for each of the user's own, 2 cards in a block.
  static const int _maxRelated = 3;
  static const int _relatedCardsPerTopic = 2;
  static const int _topicsLearnedPerPage = 3;

  /// How long a whole page waits for related videos, and the first page for the
  /// tags, before popular videos take over. A slow site never holds the Feed.
  static const Duration _relatedWait = Duration(milliseconds: 2500);

  /// Sites whose videos carry the uploader's tags.
  static const List<String> _taggedSites = ['peertube', 'archive', 'odysee'];

  /// Tags made only of these say what kind of video it is, not its subject.
  static const Set<String> _formatWords = {
    'film', 'films', 'movie', 'movies', 'cinema', 'documentary', 'feature',
    'public', 'domain', 'classic', 'music', 'tv', 'television', 'color',
    'black', 'white', 'silent', 'home', 'english', 'french', 'spanish',
  };
  /// Random videos that are enough to go on while a site is still answering.
  static const int _minPopular = 6;
  static const List<String> _sites = [
    'youtube',
    'peertube',
    'odysee',
    'archive',
    'twitch',
  ];
  static const Map<String, String> _siteNames = {
    'youtube': 'YouTube',
    'peertube': 'PeerTube',
    'odysee': 'Odysee',
    'archive': 'Archive',
    'twitch': 'Twitch',
  };

  final LocalRecommendationService _service;

  /// The site of this Feed's tab, or null for "All".
  final String? site;
  final Set<String> _seenVideoIds;
  final List<String> _peerTubeHosts;
  final Future<List<VideoItem>> Function()? _fetchExtraTier2;
  final bool Function(VideoItem item)? _isAllowed;
  final int? Function(VideoItem item)? _lastShownAt;
  final int? Function(VideoItem item)? _randomShownAt;
  final Random _random;

  final List<VideoItem> _favorites = [];

  /// Second cards of favorites that did not fit, for when the order starts over.
  final List<VideoItem> _laterFavorites = [];
  final Set<String> _fetchedFavoriteIds = {};
  bool _hadFavorites = false;

  /// The cards of all favorites that have answered, and those that are late.
  final List<_FavoriteCards> _favoriteCards = [];
  List<VideoItem> _subscriptions = const [];
  final List<FavoriteChannel> _lateFavorites = [];

  /// How long a whole page waits for searches on the user's topics.
  static const Duration _topicWait = Duration(milliseconds: 2500);
  final Stopwatch _topicClock = Stopwatch();
  final Map<String, Future<void>> _refilling = {};

  List<FeedSubject> _subjects = const [];

  /// The topics still to come on each site, in order.
  final Map<String, List<_TopicTurn>> _turns = {};
  final Set<String> _sitesWithOrder = {};
  final Map<String, int> _historyCards = {};

  /// Of these, the new ones, and what the topic had given before this Feed.
  final Map<String, int> _newHistoryCards = {};
  final Map<String, int> _oldHistoryCards = {};

  /// Favorites that had their days, for the end of the random videos.
  final List<VideoItem> _passedFavorites = [];

  /// Searches, as `site|query`, of which all posts up to 1 year old are read.
  /// PeerTube and Odysee answer newest first: after an old post come only older
  /// ones, so nothing more is asked.
  final Set<String> _readToOldest = {};

  /// Site and topic pairs that have nothing.
  final Set<String> _emptyPairs = {};

  /// Tags of the videos about each of the user's topics, with the channels that
  /// use them: topic → tag → channels.
  final Map<String, Map<String, Set<String>>> _tags = {};
  final Map<String, int> _learnTries = {};
  final Map<String, int> _relatedGiven = {};
  final Set<String> _relatedBusy = {};
  final Set<String> _relatedEmpty = {};
  final Stopwatch _relatedClock = Stopwatch();

  /// Topic pages being read, so that none is asked for twice.
  final Map<String, Future<bool>> _topicLoading = {};

  final Map<String, _FeedPool> _pools = {};
  final Map<String, _FeedCursor> _cursors = {};
  final Set<String> _fetchedVideoIds = {};
  final Map<String, _PopularPages> _popularPages = {};
  final Set<String> _popularUrls = {};

  final Map<String, int> _channelCounts = {};
  final Map<String, List<({String site, int seconds})>> _titles = {};
  final Map<String, FeedReason> _reasons = {};
  String? _lastFavoriteUrl;
  bool _started = false;

  FeedCycleSession._(
    this._service, {
    required this.site,
    required Set<String> seenVideoIds,
    required List<String> peerTubeHosts,
    required Future<List<VideoItem>> Function()? fetchExtraTier2,
    required bool Function(VideoItem item)? isAllowed,
    required int? Function(VideoItem item)? lastShownAt,
    required int? Function(VideoItem item)? randomShownAt,
    required Random random,
  })  : _seenVideoIds = seenVideoIds,
        _peerTubeHosts = peerTubeHosts,
        _fetchExtraTier2 = fetchExtraTier2,
        _isAllowed = isAllowed,
        _lastShownAt = lastShownAt,
        _randomShownAt = randomShownAt,
        _random = random;

  LocalLibrary get _library => _service.library;

  Iterable<String> get _enabledSites => _sites.where(
        (s) => (site == null || s == site) && _library.isProviderEnabled(s),
      );

  int get _steps => site == null ? stepsPerPage : stepsPerSitePage;

  /// The random videos a site may need for a whole page: all its places.
  int get _popularForPage => (_cardsPerSite + 1) * _steps;

  FeedReason? reasonFor(VideoItem item) => _reasons[item.originalUrl];

  /// The card after which the user has seen all favorites, or null while some
  /// are still to come.
  String? get lastFavoriteUrl {
    if (!_hadFavorites || _lateFavorites.isNotEmpty) return null;
    final isEligible = _eligibilityCheck();
    final isMore = _favorites
        .followedBy(_laterFavorites)
        .any((v) => _isUsable(v, isEligible));
    return isMore ? null : _lastFavoriteUrl;
  }

  /// False once every site is out of videos.
  bool get hasMore {
    final isEligible = _eligibilityCheck();
    bool isAny(Iterable<VideoItem> items) =>
        items.any((v) => _isUsable(v, isEligible));
    return isAny(_favorites) ||
        isAny(_laterFavorites) ||
        _pools.values.any((p) => isAny(p.fresh) || isAny(p.shown) || isAny(p.mentions)) ||
        _enabledSites.any(
          (site) =>
              !_cursor('$site|').isDry ||
              _subjects.any((s) => _hasOpenSearch(site, s)),
        );
  }

  Future<List<VideoItem>> nextPage() async {
    _readTopics();
    _relatedClock
      ..stop()
      ..reset();
    _topicClock
      ..stop()
      ..reset();
    if (!_started) {
      _started = true;
      _learnFromBookmarks();
      await Future.wait([
        _loadFavorites(),
        _refillPopular(),
        _learnTags().timeout(_relatedWait, onTimeout: () {}),
      ]);
      _leaveToFavorites();
    } else {
      // Learned for a next block. This page does not wait for it.
      unawaited(_learnTags());
      await _refillPopular();
    }
    _askAhead();
    final page = <VideoItem>[];
    for (var step = 0; step < _steps; step++) {
      final cards = await _nextStep();
      if (cards.isEmpty) break;
      page.addAll(cards);
    }
    return page;
  }

  /// One site's page goes through many topics, one after the other. Their
  /// searches start together, so that the page does not wait for each in turn.
  void _askAhead() {
    final site = this.site;
    if (site == null) return;
    final isEligible = _eligibilityCheck();
    final places = _cardsPerSite * _steps -
        _favorites.where((v) => _isUsable(v, isEligible)).length;
    if (places <= 0) return;
    final next = <FeedSubject>{
      for (final turn in _turns[site] ?? const <_TopicTurn>[]) turn.subject,
      for (final tier in InterestTier.values)
        ..._subjects.where((s) => s.tier == tier),
    }.where((s) => _hasOpenSearch(site, s));
    final count = min(_topicsAhead, (places / _cardsPerTopic).ceil());
    for (final subject in next.take(count)) {
      unawaited(
        _fetchTopic(site, subject, _cardsPerTopic).catchError((Object _) {}),
      );
    }
  }

  Future<List<VideoItem>> _nextStep() async {
    final cards = <VideoItem>[];
    _takeFavorites(_favorites, cards);
    await _takeTopics(cards);
    await _takeRelated(cards);
    final sites = _enabledSites.toList();
    for (final site in sites) {
      _takePopular(site, _room(site, cards), cards);
    }

    final grid = [
      for (final site in sites) ...cards.where((v) => _siteOf(v) == site),
    ];
    for (final card in grid) {
      if (reasonFor(card)?.kind == FeedReasonKind.favorite) {
        _lastFavoriteUrl = card.originalUrl;
      }
    }
    final random = <VideoItem>[];
    for (final site in sites) {
      _takePopular(site, 1, random);
    }
    return [...grid, ...random];
  }

  /// How many of the places of [site] in the 2x2 are still empty.
  static int _room(String site, List<VideoItem> cards) =>
      _cardsPerSite - cards.where((v) => _siteOf(v) == site).length;

  static String _siteOf(VideoItem item) =>
      LocalRecommendationService._providerBucketKey(item);

  // ---------------------------------------------------------------- Favorites

  /// Each site's own favorites, in its own places.
  void _takeFavorites(List<VideoItem> queue, List<VideoItem> cards) {
    for (final site in _enabledSites) {
      _take(
        queue,
        _room(site, cards),
        cards,
        reason: (_) => const FeedReason(FeedReasonKind.favorite),
        where: (v) => _siteOf(v) == site,
      );
    }
  }

  /// Loads the favorites. Those that are late take the next favorite places
  /// when they answer: no channel holds the Feed.
  Future<void> _loadFavorites() async {
    final extra = _fetchExtraTier2;
    var isStarted = false;
    final followed = extra == null
        ? Future.value(const <VideoItem>[])
        : _service._guardProvider(extra, timeout: const Duration(seconds: 8));
    final hasFollowed = followed.then((items) {
      _subscriptions = items;
      if (isStarted && items.isNotEmpty) _arrangeLateFavorites();
    });
    final (cards, _) = await (
      _service._fetchFavoriteCards(
        site: site,
        isLate: _lateFavorites.add,
        onLate: (channel, cards) {
          _lateFavorites.remove(channel);
          if (cards != null) _favoriteCards.add(cards);
          // Also without videos: old posts may have waited for this answer.
          _arrangeLateFavorites();
        },
      ),
      hasFollowed.timeout(const Duration(seconds: 3), onTimeout: () {}),
    ).wait;
    _favoriteCards.addAll(cards);
    isStarted = true;
    _arrangeFavorites();
  }

  void _arrangeLateFavorites() {
    _arrangeFavorites();
    _leaveToFavorites();
  }

  /// Videos read before their channel's own cards were known leave the lists.
  void _leaveToFavorites() {
    for (final pool in _pools.values) {
      for (final list in [pool.fresh, pool.shown, pool.mentions]) {
        list.removeWhere(_hasOwnCards);
      }
    }
    for (final item in _passedFavorites) {
      _sendToEnd(_siteOf(item), [item]);
    }
  }

  /// Puts all the favorites that have answered in their order. Cards already
  /// shown in this Feed are skipped when they are taken.
  void _arrangeFavorites() {
    _favorites.clear();
    _laterFavorites.clear();
    _passedFavorites.clear();
    final isEligible = _eligibilityCheck();
    final answered = _favoriteCards.where((c) => isEligible(c.first)).toList();
    for (final c in answered) {
      _fetchedFavoriteIds.add(c.channel.id);
    }
    // No Old Posts: a channel comes back with its next post.
    final open = answered
        .where((c) => !LocalRecommendationService.isTooOld(c.first))
        .toList();
    bool isOlder(VideoItem v) => LocalRecommendationService._isOlderThan(
          LocalRecommendationService.freshPostWindow,
          v,
        );
    // Quiet channels last. Active channels sort by newest post first,
    // regardless of whether they were shown before, so a favorite's new
    // post stays first until watched. Quiet channels keep today's order:
    // not shown yet first, then newest first.
    int compare(
      ({VideoItem item, bool isQuiet}) a,
      ({VideoItem item, bool isQuiet}) b,
    ) {
      if (a.isQuiet != b.isQuiet) return a.isQuiet ? 1 : -1;
      if (!a.isQuiet) {
        // Both active: newest first, ignore last-shown.
        final aTime = a.item.publishedAt?.millisecondsSinceEpoch ?? 0;
        final bTime = b.item.publishedAt?.millisecondsSinceEpoch ?? 0;
        return bTime.compareTo(aTime);
      }
      // Both quiet: under 3 months first, then not shown yet, then newest.
      final aOlder = isOlder(a.item);
      if (aOlder != isOlder(b.item)) return aOlder ? 1 : -1;
      final aShown = _lastShownAt?.call(a.item) ?? 0;
      final bShown = _lastShownAt?.call(b.item) ?? 0;
      final byShown = aShown.compareTo(bShown);
      if (byShown != 0) return byShown;
      final aTime = a.item.publishedAt?.millisecondsSinceEpoch ?? 0;
      final bTime = b.item.publishedAt?.millisecondsSinceEpoch ?? 0;
      return bTime.compareTo(aTime);
    }

    // A card passed by for its 7 days makes room for the next favorite. The
    // channel comes first again with its next post.
    bool isInPlace(VideoItem item) {
      if (!_hasMadeRoom(item, FeedReasonKind.favorite)) return true;
      _passedFavorites.add(item);
      return false;
    }

    final firsts = [
      for (final c in open)
        if (isInPlace(c.first)) (item: c.first, isQuiet: c.isQuiet),
    ]..sort(compare);
    final seconds = [
      for (final c in open)
        if (c.second case final second?
            when isEligible(second) && isInPlace(second))
          second,
    ];
    LocalRecommendationService.sortNewestFirst(seconds);
    final room = max(0, favoritePlaces - firsts.length);
    final quietAt = firsts.indexWhere((f) => f.isQuiet);
    final split = quietAt < 0 ? firsts.length : quietAt;
    final active = firsts.sublist(0, split);
    // Late Favorites: while favorites of a site are late, its old posts wait,
    // so that new posts always come before them. On Archive, old is normal.
    final lateSites = {
      for (final c in _lateFavorites)
        LocalRecommendationService._siteOfFavorite(c),
    }..remove('archive');
    final quiet = firsts
        .sublist(split)
        .where((f) => !lateSites.contains(_siteOf(f.item)))
        .toList();
    _favorites
      ..addAll(active.map((f) => f.item))
      ..addAll(seconds.take(room))
      ..addAll(quiet.map((f) => f.item));
    _laterFavorites.addAll(seconds.skip(room));

    // Channels the user follows on a connected PeerTube account.
    final followed = _newItems(_subscriptions)
        .where((v) => !LocalRecommendationService.isTooOld(v) && isInPlace(v))
        .toList();
    LocalRecommendationService.sortNewestFirst(followed);
    _favorites.addAll(followed);
    _hadFavorites = _hadFavorites || _favorites.isNotEmpty;
  }

  // ------------------------------------------------------------------- Topics

  void _readTopics() {
    _subjects = _service.deriveInterests().subjects;
    final known = {for (final s in _subjects) s.key: s};
    for (final site in _turns.keys.toList()) {
      _turns[site] = [
        for (final turn in _turns[site]!)
          if (known[turn.subject.key] case final subject?)
            _TopicTurn(subject, turn.left),
      ];
    }
  }

  String _pairKey(String site, FeedSubject subject) => '$site|${subject.key}';

  bool _hasOpenSearch(String site, FeedSubject subject) =>
      !_emptyPairs.contains(_pairKey(site, subject)) &&
      !_isHistoryDone(subject) &&
      subject.queries.any((q) => !_cursor('$site|$q').isDry);

  /// A history topic gives 2 cards in a Feed.
  int _historyLeft(FeedSubject subject) =>
      _cardsPerTopic - (_historyCards[subject.key] ?? 0);

  /// How many of these may be new: 2 in all, also across refreshes. The same 2
  /// keep their places until they have had their days.
  int _newHistoryLeft(FeedSubject subject) {
    final before = _oldHistoryCards.putIfAbsent(
      subject.key,
      () => _library.historyCardsShown(subject.sources),
    );
    return max(
      0,
      _cardsPerTopic -
          max(
            before + (_newHistoryCards[subject.key] ?? 0),
            _library.historyCardsShown(subject.sources),
          ),
    );
  }

  static FeedReasonKind _kindOf(InterestTier tier) => switch (tier) {
        InterestTier.bookmark => FeedReasonKind.bookmark,
        InterestTier.boosted => FeedReasonKind.moreMyKind,
        InterestTier.history => FeedReasonKind.history,
      };

  // ---------------------------------------------------------------- Make Room

  /// Whether the user passed this card by for all the days it has as [kind].
  bool _hasMadeRoom(VideoItem item, FeedReasonKind kind) =>
      _library.hasMadeRoom(
        LocalRecommendationService.videoIdentityKeys(item),
        kind.daysInPlace,
      );

  /// The videos of [items] that may still have a place as [kind]. The others
  /// go to the end of the random videos of [site].
  List<VideoItem> _inPlace(
    String site,
    FeedReasonKind kind,
    List<VideoItem> items,
  ) {
    final passed = items.where((v) => _hasMadeRoom(v, kind)).toSet();
    if (passed.isEmpty) return items;
    _sendToEnd(site, passed);
    return items.where((v) => !passed.contains(v)).toList();
  }

  /// Nothing is lost: these come back when [site] has no other random video.
  void _sendToEnd(String site, Iterable<VideoItem> items) {
    final pool = _pool('$site|');
    final known = {
      for (final v in pool.shown)
        ...LocalRecommendationService.videoIdentityKeys(v),
    };
    for (final item in items) {
      final keys = LocalRecommendationService.videoIdentityKeys(item);
      if (keys.any(known.contains)) continue;
      known.addAll(keys);
      pool.shown.add(item);
    }
    _sortByLongestAgo(pool.shown);
  }

  void _sortByLongestAgo(List<VideoItem> items) {
    final times = {for (final v in items) v: _randomShownAt?.call(v) ?? 0};
    items.sort((a, b) => times[a]!.compareTo(times[b]!));
  }

  bool _isHistoryDone(FeedSubject subject) =>
      subject.tier == InterestTier.history && _historyLeft(subject) <= 0;

  /// Gives each topic its turn on [site]. When its order starts over, its
  /// favorites that still have a card come first.
  void _startOrder(String site, List<VideoItem> cards) {
    if (!_sitesWithOrder.add(site)) {
      _favorites.addAll(_laterFavorites.where((v) => _siteOf(v) == site));
      _laterFavorites.removeWhere((v) => _siteOf(v) == site);
      _takeFavorites(_favorites, cards);
    }
    final disliked = _service._dislikedFamilies();
    _turns[site] = [
      for (final tier in InterestTier.values)
        for (final subject in _subjects.where((s) => s.tier == tier))
          if (!_isHistoryDone(subject) &&
              !_emptyPairs.contains(_pairKey(site, subject)) &&
              // Topics of a family the user wants less of skip some turns.
              _random.nextInt(100) < disliked.keepPercentFor(subject.key))
            _TopicTurn(subject, _cardsPerTopic),
    ];
  }

  /// Fills the places of each site with its own next topics. One topic has 2
  /// cards at most in a block, so a site skips a topic that another site has
  /// just shown, and comes back to it in the next block.
  Future<void> _takeTopics(List<VideoItem> cards) async {
    final inBlock = <String, int>{};
    final startedNow = <String>{};
    // Sites whose search is late: their topic waits for a next block.
    final lateSites = <String>{};
    for (var attempt = 0; attempt < _maxTopicAttempts; attempt++) {
      final jobs = <({String site, _TopicTurn turn, int count})>[];
      final reserved = {...inBlock};
      for (final site in _enabledSites) {
        ({String site, _TopicTurn turn, int count})? next() {
          for (final turn in _turns[site] ?? const <_TopicTurn>[]) {
            final key = turn.subject.key;
            final count = [
              turn.left,
              _room(site, cards),
              _cardsPerTopic - (reserved[key] ?? 0),
              if (turn.subject.tier == InterestTier.history)
                _historyLeft(turn.subject),
            ].reduce(min);
            if (count > 0) return (site: site, turn: turn, count: count);
          }
          return null;
        }

        if (lateSites.contains(site) || _room(site, cards) <= 0) continue;
        var job = next();
        if (job == null &&
            (_turns[site] ?? const []).isEmpty &&
            startedNow.add(site)) {
          _startOrder(site, cards);
          if (_room(site, cards) <= 0) continue;
          job = next();
        }
        if (job == null) continue;
        jobs.add(job);
        reserved.update(
          job.turn.subject.key,
          (n) => n + job!.count,
          ifAbsent: () => job!.count,
        );
      }
      if (jobs.isEmpty) return;

      final answered = <String>{};
      final left = _topicWait - _topicClock.elapsed;
      _topicClock.start();
      await Future.wait([
        for (final j in jobs)
          _fetchTopic(j.site, j.turn.subject, j.count)
              .then((_) => answered.add(j.site)),
      ]).timeout(
        left > Duration.zero ? left : Duration.zero,
        onTimeout: () => const <bool>[],
      );
      _topicClock.stop();
      for (final (:site, :turn, :count) in jobs) {
        final subject = turn.subject;
        final pool = _pool(_pairKey(site, subject));
        FeedReason reason(VideoItem item) => FeedReason(
              _kindOf(subject.tier),
              detail: subject.queries.firstWhere(
                (q) => LocalRecommendationService.holdsAllWords(item, q),
                orElse: () => subject.key,
              ),
              sources: subject.tier == InterestTier.history
                  ? subject.sources
                  : const {},
            );
        bool isSite(VideoItem v) => _siteOf(v) == site;
        var taken = 0;
        var wanted = count;
        if (subject.tier == InterestTier.history) {
          // First the cards it gave before, which still have their places.
          bool isOld(VideoItem v) =>
              isSite(v) &&
              _library.wasGiven(LocalRecommendationService.videoIdentityKeys(v));
          for (final list in [pool.fresh, pool.shown, pool.mentions]) {
            taken += _take(list, count - taken, cards,
                reason: reason, where: isOld);
          }
          wanted = min(count, taken + _newHistoryLeft(subject));
        }
        final old = taken;
        // When the subject has no new video under 1 year left, the place goes
        // to another one, not to videos shown before.
        final isReadToOldest = subject.tier != InterestTier.history &&
            subject.queries.every((q) => _readToOldest.contains('$site|$q'));
        for (final list in [
          pool.fresh,
          if (!isReadToOldest) pool.shown,
          pool.mentions,
        ]) {
          taken += _take(list, wanted - taken, cards,
              reason: reason, where: isSite);
        }
        if (subject.tier == InterestTier.history) {
          _newHistoryCards.update(subject.key, (n) => n + taken - old,
              ifAbsent: () => taken - old);
        }
        inBlock.update(subject.key, (n) => n + taken, ifAbsent: () => taken);
        if (subject.tier == InterestTier.history) {
          _historyCards.update(subject.key, (n) => n + taken,
              ifAbsent: () => taken);
        }
        turn.left -= taken;
        if (taken < count && !answered.contains(site)) {
          lateSites.add(site);
          if (turn.left <= 0) _turns[site]!.remove(turn);
          continue;
        }
        if (taken == 0) _emptyPairs.add(_pairKey(site, subject));
        if (taken < count || turn.left <= 0) _turns[site]!.remove(turn);
      }
      for (final turns in _turns.values) {
        turns.removeWhere((t) => _isHistoryDone(t.subject));
      }
    }
  }

  Future<void> _fetchTopic(String site, FeedSubject subject, int count) async {
    final pool = _pool(_pairKey(site, subject));
    for (var i = 0; i < _maxFetchesPerTopic; i++) {
      final isEligible = _eligibilityCheck();
      if (pool.fresh.where((v) => _isUsable(v, isEligible)).length >= count) {
        return;
      }
      if (!await _fetchTopicPage(site, subject)) return;
    }
  }

  /// Gets one more page of a topic. False when the site has no more.
  Future<bool> _fetchTopicPage(String site, FeedSubject subject) {
    final key = _pairKey(site, subject);
    // Not `??=`: it is removed again when it is done.
    final running = _topicLoading[key];
    if (running != null) return running;
    // A block, not `=>`: `remove` returns this same Future, and whenComplete
    // would then wait for it, so for itself, forever.
    final page = _readTopicPage(site, subject).whenComplete(() {
      _topicLoading.remove(key);
    });
    return _topicLoading[key] = page;
  }

  /// Reads the next page too when the user has passed by all of this one, or
  /// when all of it is too old.
  Future<bool> _readTopicPage(String site, FeedSubject subject) async {
    for (var more = _maxPassedPages; more > 0; more--) {
      final found = await _readOneTopicPage(site, subject);
      if (found != null) return found;
    }
    return await _readOneTopicPage(site, subject) ?? true;
  }

  /// False when the site has no more, null when the user has passed by every
  /// video of the page, or when they are too old.
  Future<bool?> _readOneTopicPage(String site, FeedSubject subject) async {
    final pool = _pool(_pairKey(site, subject));
    final open = subject.queries
        .where((q) =>
            !_cursor('$site|$q').isDry && !_readToOldest.contains('$site|$q'))
        .toList()
      ..sort((a, b) =>
          _cursor('$site|$a').misses.compareTo(_cursor('$site|$b').misses));
    if (open.isEmpty) return false;
    final query = open.first;
    final items = await _fetchPage(site, query);
    if ((site == 'peertube' || site == 'odysee') &&
        items.any(LocalRecommendationService.isTooOld)) {
      _readToOldest.add('$site|$query');
    }
    final found = items
        .where((v) => LocalRecommendationService.holdsAllWords(v, query))
        .toList();
    final matching =
        found.where((v) => !LocalRecommendationService.isTooOld(v)).toList();
    // A video that names the topic in its title or tags is about it; one that
    // only mentions it in the description comes after.
    bool isAbout(VideoItem v) => LocalRecommendationService.holdsAllWords(
          v,
          query,
          withDescription: false,
        );
    final about = matching.where(isAbout).toList();
    _learn(subject, about);
    final kind = _kindOf(subject.tier);
    final aboutInPlace = _inPlace(site, kind, about);
    final mentions = _inPlace(
      site,
      kind,
      matching.where((v) => !isAbout(v)).toList(),
    );
    _store(pool, aboutInPlace);
    LocalRecommendationService.sortNewestFirst(mentions);
    pool.mentions.addAll(mentions);
    if (found.isNotEmpty && aboutInPlace.isEmpty && mentions.isEmpty) {
      return null;
    }
    return true;
  }

  // ------------------------------------------------------------------ Related

  /// The topics that may lead to related ones. Not history: a watched subject
  /// gives its 2 cards and is then forgotten.
  Iterable<FeedSubject> get _lastingTopics =>
      _subjects.where((s) => s.tier != InterestTier.history);

  static Set<String> _family(String phrase) =>
      WordFamily.wordsOf(LocalRecommendationService._plain(phrase));

  /// Keeps the tags of [videos], which are about [subject]. Only tags of 2 or 3
  /// words: a single word says too little, and words are never cut apart.
  void _learn(FeedSubject subject, Iterable<VideoItem> videos) {
    if (subject.tier == InterestTier.history) return;
    final own = subject.queries.map(_family).toList();
    final tags = _tags.putIfAbsent(subject.key, () => {});
    List<String> wordsOf(String text) =>
        _service._tokenizeRaw(LocalRecommendationService._plain(text));
    for (final video in videos) {
      final channel = wordsOf(video.channelName).join(' ');
      final isNamed =
          channel.isNotEmpty && channel != 'odysee' && channel != 'internet archive';
      for (final tag in video.tags) {
        final words = wordsOf(tag);
        if (words.length < 2 || words.length > 3) continue;
        if (words.any((w) =>
            LocalRecommendationService._stopWords.contains(w) ||
            _service._isNoiseToken(w))) {
          continue;
        }
        if (words.every(_formatWords.contains)) continue;
        final phrase = words.join(' ');
        if (phrase == channel) continue;
        final family = _family(phrase);
        // The topic itself, a part of it, or a longer name for it.
        if (family.length < 2 ||
            own.any((o) => o.containsAll(family) || family.containsAll(o))) {
          continue;
        }
        tags
            .putIfAbsent(phrase, () => {})
            .add(isNamed ? channel : video.originalUrl);
      }
    }
  }

  void _learnFromBookmarks() {
    for (final subject in _lastingTopics) {
      _learn(
        subject,
        _library.bookmarks.where(
          (v) => subject.queries.any(
            (q) => LocalRecommendationService.holdsAllWords(
              v,
              q,
              withDescription: false,
            ),
          ),
        ),
      );
    }
  }

  /// Reads one page of a few topics on the sites that have tags, each topic on
  /// another site. Its videos wait for the topic's own turn. A topic without
  /// tags is tried again on the next site, with the next page of the Feed.
  Future<void> _learnTags() async {
    final sites = _taggedSites.where(_library.isProviderEnabled).toList();
    if (sites.isEmpty) return;
    final jobs = <({String site, FeedSubject topic})>[];
    for (final (i, topic) in _lastingTopics.indexed) {
      if (jobs.length >= _topicsLearnedPerPage) break;
      final tries = _learnTries[topic.key] ?? 0;
      if (tries >= sites.length || (_tags[topic.key]?.isNotEmpty ?? false)) {
        continue;
      }
      _learnTries[topic.key] = tries + 1;
      jobs.add((site: sites[(i + tries) % sites.length], topic: topic));
    }
    await Future.wait([
      for (final (:site, :topic) in jobs)
        () async {
          try {
            await _fetchTopicPage(site, topic);
          } catch (_) {
            // The Feed goes on without these tags.
          }
        }(),
    ]);
  }

  /// The subjects closest to [subject]: tags that videos of 2 channels or more
  /// share, or that have a word in common with it.
  List<String> _relatedTo(FeedSubject subject) {
    final tags = _tags[subject.key];
    if (tags == null || tags.isEmpty) return const [];
    final own = {for (final q in subject.queries) ..._family(q)};
    final others = [
      for (final s in _subjects)
        for (final q in s.queries) _family(q),
    ];
    final disliked = _service._dislikedFamilies();
    final channels = {
      ..._service._collectTasteSuppressionSets().blockedChannelNames,
      for (final c in _library.favoriteChannels)
        LocalRecommendationService._normalizeChannelName(c.name),
    };
    final found = <({String phrase, int channels, bool shares, int order})>[];
    for (final (i, entry) in tags.entries.indexed) {
      final family = _family(entry.key);
      final shares = family.any(own.contains);
      if (entry.value.length < 2 && !shares) continue;
      if (disliked.strengthFor(entry.key) > 0) continue;
      if (channels.contains(
        LocalRecommendationService._normalizeChannelName(entry.key),
      )) {
        continue;
      }
      // Already one of the user's own topics.
      if (others.any((o) => o.length > 1 && family.containsAll(o))) continue;
      found.add((
        phrase: entry.key,
        channels: entry.value.length,
        shares: shares,
        order: i,
      ));
    }
    found.sort((a, b) {
      final byChannels = b.channels.compareTo(a.channels);
      if (byChannels != 0) return byChannels;
      if (a.shares != b.shares) return a.shares ? -1 : 1;
      return a.order.compareTo(b.order);
    });
    return [for (final f in found.take(_maxRelated)) f.phrase];
  }

  String _relatedKey(String site, String phrase) => '$site|~$phrase';

  /// The related subjects, each once, those shown least first and then in the
  /// order of the user's topics.
  List<({String topic, String phrase})> _relatedOrder() {
    final phrases = <String>{};
    final related = [
      for (final subject in _lastingTopics)
        for (final phrase in _relatedTo(subject))
          if (phrases.add(phrase)) (topic: subject.key, phrase: phrase),
    ];
    int given(String phrase) => _relatedGiven[phrase] ?? 0;
    final order = [for (final (i, r) in related.indexed) (i: i, r: r)]
      ..sort((a, b) {
        final byGiven = given(a.r.phrase).compareTo(given(b.r.phrase));
        return byGiven != 0 ? byGiven : a.i.compareTo(b.i);
      });
    return [for (final o in order) o.r];
  }

  /// Whether [site] can be asked for [phrase] now: one request at a time for a
  /// site, and never again for a subject it had nothing on.
  bool _canAsk(String site, String phrase) =>
      !_relatedBusy.contains(site) &&
      !_relatedEmpty.contains(_relatedKey(site, phrase)) &&
      !_cursor('$site|$phrase').isDry;

  /// Fills the places that a site's own topics left empty with that site's
  /// videos on related subjects. What is still empty after that is for its
  /// popular videos.
  Future<void> _takeRelated(List<VideoItem> cards) async {
    final sites = _enabledSites.where((s) => _room(s, cards) > 0).toList();
    if (sites.isEmpty) return;
    final order = _relatedOrder();
    if (order.isEmpty) return;

    // What each site should show now, so that a topic keeps to its 2 cards and
    // two sites do not both wait for the same one.
    final isEligible = _eligibilityCheck();
    final planned = <String, int>{};
    final requests = <Future<void>>[];
    for (final site in sites) {
      var need = _room(site, cards);
      for (final (:topic, :phrase) in order) {
        if (need <= 0) break;
        var count = min(need, _relatedCardsPerTopic - (planned[topic] ?? 0));
        if (count <= 0) continue;
        final pool = _pool(_relatedKey(site, phrase));
        int usable(List<VideoItem> list) =>
            list.where((v) => _isUsable(v, isEligible)).length;
        final waiting = usable(pool.fresh);
        if (waiting < count) {
          if (_canAsk(site, phrase)) {
            requests.add(_fetchRelated(site, phrase));
          } else {
            // Only what is there. The rest is for the next subject.
            count = min(count, waiting + usable(pool.shown));
            if (count <= 0) continue;
          }
        }
        planned.update(topic, (n) => n + count, ifAbsent: () => count);
        need -= count;
      }
    }
    await _waitForRelated(requests);

    final used = <String, int>{};
    for (final site in sites) {
      for (final (:topic, :phrase) in order) {
        final count = min(
          _room(site, cards),
          _relatedCardsPerTopic - (used[topic] ?? 0),
        );
        if (count <= 0) continue;
        final pool = _pool(_relatedKey(site, phrase));
        FeedReason reason(VideoItem _) =>
            FeedReason(FeedReasonKind.related, detail: topic);
        var taken = _take(pool.fresh, count, cards, reason: reason);
        taken += _take(pool.shown, count - taken, cards, reason: reason);
        if (taken == 0) continue;
        used.update(topic, (n) => n + taken, ifAbsent: () => taken);
        _relatedGiven.update(phrase, (n) => n + taken, ifAbsent: () => taken);
      }
    }
  }

  /// Waits for [requests], but no longer than what is left of [_relatedWait]
  /// for this page. A late answer waits in its pool for a next block.
  Future<void> _waitForRelated(List<Future<void>> requests) async {
    if (requests.isEmpty) return;
    final left = _relatedWait - _relatedClock.elapsed;
    if (left <= Duration.zero) return;
    _relatedClock.start();
    await Future.wait(requests)
        .timeout(left, onTimeout: () => const <void>[]);
    _relatedClock.stop();
  }

  Future<void> _fetchRelated(String site, String phrase) async {
    final key = _relatedKey(site, phrase);
    _relatedBusy.add(site);
    try {
      final items = await _fetchPage(site, phrase);
      final matching = _inPlace(
        site,
        FeedReasonKind.related,
        items
            .where((v) =>
                !LocalRecommendationService.isTooOld(v) &&
                LocalRecommendationService.holdsAllWords(
                  v,
                  phrase,
                  withDescription: false,
                ))
            .toList(),
      );
      if (matching.isEmpty) _relatedEmpty.add(key);
      _store(_pool(key), matching);
    } catch (_) {
      _relatedEmpty.add(key);
    } finally {
      _relatedBusy.remove(site);
    }
  }

  // ------------------------------------------------------------------ Popular

  /// Reads popular videos of every site. A site that is late goes on by itself,
  /// for a next block.
  Future<void> _refillPopular() {
    for (final site in _enabledSites) {
      if (_refilling.containsKey(site)) continue;
      _refilling[site] = _refillSite(site).whenComplete(() {
        _refilling.remove(site);
      });
    }
    return _waitEnough(
      Future.wait(_refilling.values.toList()),
      () {
        final isEligible = _eligibilityCheck();
        return _enabledSites.every((site) {
          if (!_refilling.containsKey(site)) return true;
          final pool = _pool('$site|');
          return pool.fresh
                  .followedBy(pool.shown)
                  .where((v) => _isUsable(v, isEligible))
                  .length >=
              (site == null ? _minPopular : stepsPerSitePage);
        });
      },
    );
  }

  Future<void> _refillSite(String site) async {
    final pool = _pool('$site|');
    // Without favorites and topics, popular videos fill the 2x2 too.
    final enough = this.site != null
        ? _popularForPage
        : _subjects.isEmpty && _library.favoriteChannels.isEmpty
            ? _minPopular * 2
            : _minPopular;
    final clock = Stopwatch()..start();
    for (var i = 0;
        i < _maxPopularRounds && clock.elapsed < _popularTime;
        i++) {
      final isEligible = _eligibilityCheck();
      if (_cursor('$site|').isDry ||
          pool.fresh.where((v) => _isUsable(v, isEligible)).length >=
              enough) {
        return;
      }
      final pages = _popularPages
          .putIfAbsent(
            site,
            () => _PopularPages(
              _random,
              hasOnePage: site == 'youtube' || site == 'twitch',
            ),
          )
          .take(i == 0 ? 1 : _popularPagesTogether);
      // Popular videos are all read: the site's newest ones.
      if (pages.isEmpty) {
        _storeRandom(pool, await _fetchPage(site, ''));
        continue;
      }
      await Future.wait([
        for (final request in pages)
          _fetchPopular(site, request).then((v) => _storeRandom(pool, v)),
      ]);
    }
  }

  Future<List<VideoItem>> _fetchPopular(
    String site,
    ({int page, bool anyLanguage}) request,
  ) async {
    final items = await _service._fetchPopularPage(
      site,
      request.page,
      anyLanguage: request.anyLanguage,
    );
    if (items.isEmpty) _popularPages[site]!.foundEmpty(request);
    final fresh = <VideoItem>[];
    for (final item in items) {
      final keys = LocalRecommendationService.videoIdentityKeys(item);
      // Also on a page read before.
      if (keys.any(_fetchedVideoIds.contains)) continue;
      _fetchedVideoIds.addAll(keys);
      _popularUrls.add(item.originalUrl);
      fresh.add(item);
    }
    return _newItems(fresh);
  }

  /// Random videos, those the user has already seen apart. They come back only
  /// when the site has nothing else, the one seen longest ago first.
  void _storeRandom(_FeedPool pool, List<VideoItem> items) {
    int? shownAt(VideoItem v) => _randomShownAt?.call(v);
    items.shuffle(_random);
    for (final item in items) {
      (shownAt(item) == null ? pool.fresh : pool.shown).add(item);
    }
    _sortByLongestAgo(pool.shown);
  }

  void _takePopular(String site, int count, List<VideoItem> cards) {
    if (count <= 0) return;
    FeedReason reason(VideoItem item) => _popularReason(site, item);
    final pool = _pool('$site|');
    final taken = _take(pool.fresh, count, cards, reason: reason);
    _take(pool.shown, count - taken, cards, reason: reason);
  }

  FeedReason _popularReason(String site, VideoItem item) => FeedReason(
        _popularUrls.contains(item.originalUrl)
            ? FeedReasonKind.popular
            : FeedReasonKind.fresh,
        detail: _siteNames[site]!,
      );

  // ---------------------------------------------------------- One Long Feed

  static const int _spareFavorites = 4;
  static const int _sparePopular = 8;

  /// Videos already read and not given yet. At the next opening they take the
  /// places of cards that left the last Feed, so that its blocks stay whole.
  List<({VideoItem video, FeedReason reason})> spareCards() {
    final isEligible = _eligibilityCheck();
    bool isFree(VideoItem v) =>
        _isUsable(v, isEligible) && !_isCopyFromOtherSite(v);
    return [
      for (final site in _enabledSites) ...[
        for (final v in _favorites
            .followedBy(_laterFavorites)
            .where((v) => _siteOf(v) == site && isFree(v))
            .take(_spareFavorites))
          (video: v, reason: const FeedReason(FeedReasonKind.favorite)),
        for (final v in _pool('$site|').fresh.where(isFree).take(_sparePopular))
          (video: v, reason: _popularReason(site, v)),
      ],
    ];
  }

  /// [page], the first one of this Feed, to go on below the cards [onScreen].
  /// A video that is there already leaves its place to another of its site.
  List<VideoItem> continueBelow(
    List<VideoItem> page,
    List<VideoItem> onScreen,
  ) {
    Set<String> keys(VideoItem v) =>
        LocalRecommendationService.videoIdentityKeys(v);
    final shown = {for (final v in onScreen) ...keys(v)};
    final given = {for (final v in page) ...keys(v)};
    _seenVideoIds.addAll(shown);
    for (final v in onScreen) {
      if (keys(v).any(given.contains)) continue;
      for (final key in LocalRecommendationService._normalizedChannelKeys(
        v,
        _library.favoriteChannels,
      )) {
        _channelCounts[key] = (_channelCounts[key] ?? 0) + 1;
      }
    }
    final isEligible = _eligibilityCheck();
    final cards = <VideoItem>[];
    for (final v in page) {
      if (isEligible(v) && !keys(v).any(shown.contains)) {
        cards.add(v);
        continue;
      }
      final site = _siteOf(v);
      var taken = 0;
      if (!(reasonFor(v)?.kind.isRandom ?? true)) {
        for (final queue in [_favorites, _laterFavorites]) {
          taken += _take(
            queue,
            1 - taken,
            cards,
            reason: (_) => const FeedReason(FeedReasonKind.favorite),
            where: (v) => _siteOf(v) == site,
          );
        }
      }
      _takePopular(site, 1 - taken, cards);
    }
    return cards;
  }

  // ------------------------------------------------------------------- Shared

  _FeedPool _pool(String key) => _pools.putIfAbsent(key, _FeedPool.new);

  _FeedCursor _cursor(String key) =>
      _cursors.putIfAbsent(key, _FeedCursor.new);

  /// The next page of a site for [query], or of its newest videos when empty.
  Future<List<VideoItem>> _fetchPage(String site, String query) async {
    final cursor = _cursor('$site|$query');
    bool isNew(VideoItem item) =>
        !LocalRecommendationService.videoIdentityKeys(item)
            .any(_fetchedVideoIds.contains);
    final items = await _service._fetchProviderPage(
      site,
      query: query,
      page: cursor.nextPage,
      peerTubeHosts: _peerTubeHosts,
      isNew: isNew,
    );
    var gotNewItems = false;
    for (final item in items) {
      if (isNew(item)) gotNewItems = true;
      _fetchedVideoIds
          .addAll(LocalRecommendationService.videoIdentityKeys(item));
    }
    cursor.advance(gotItems: items.isNotEmpty, gotNewItems: gotNewItems);
    return _newItems(items);
  }

  void _store(_FeedPool pool, List<VideoItem> items) {
    LocalRecommendationService.sortNewestFirst(items);
    for (final item in items) {
      final wasShown = _lastShownAt?.call(item) != null;
      (wasShown ? pool.shown : pool.fresh).add(item);
    }
  }

  /// Moves up to [count] videos from [queue] to [cards].
  int _take(
    List<VideoItem> queue,
    int count,
    List<VideoItem> cards, {
    required FeedReason Function(VideoItem item) reason,
    bool Function(VideoItem item)? where,
  }) {
    if (count <= 0) return 0;
    final isEligible = _eligibilityCheck();
    var taken = 0;
    var i = 0;
    while (taken < count && i < queue.length) {
      final item = queue[i];
      if (where != null && !where(item)) {
        i++;
        continue;
      }
      queue.removeAt(i);
      if (!_isUsable(item, isEligible) || _isCopyFromOtherSite(item)) continue;
      _seenVideoIds.addAll(LocalRecommendationService.videoIdentityKeys(item));
      for (final key in LocalRecommendationService._normalizedChannelKeys(
        item,
        _library.favoriteChannels,
      )) {
        _channelCounts[key] = (_channelCounts[key] ?? 0) + 1;
      }
      _titles.putIfAbsent(_titleKey(item), () => []).add(
        (site: _siteOf(item), seconds: item.durationSeconds),
      );
      _reasons[item.originalUrl] = reason(item);
      cards.add(item);
      taken++;
    }
    return taken;
  }

  static String _titleKey(VideoItem item) => item.title
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  /// Whether the same video already has a card from another site: the same
  /// title and almost the same length.
  bool _isCopyFromOtherSite(VideoItem item) {
    final title = _titleKey(item);
    if (title.length < 12 || item.durationSeconds <= 0) return false;
    return (_titles[title] ?? const []).any(
      (t) =>
          t.site != _siteOf(item) &&
          (t.seconds - item.durationSeconds).abs() <= 3,
    );
  }

  /// The user's current filters, applied the same way to every card.
  bool Function(VideoItem) _eligibilityCheck() {
    final disliked = _service._dislikedFamilies();
    final watched =
        _library.hideWatchedInFeed ? _library.watchedKeys : const <String>{};
    final notToday = _library.notTodayKeys();
    return (item) {
      final site = _siteOf(item);
      if (!_library.isProviderEnabled(site) || _library.isBlockedVideo(item)) {
        return false;
      }
      if (_service._isLessened(item, disliked)) return false;
      if (!_library.includeShorts &&
          LocalRecommendationService.isShortVideo(item)) {
        return false;
      }
      if (watched.isNotEmpty &&
          LocalLibrary.watchKeysFor(item).any(watched.contains)) {
        return false;
      }
      if (notToday.isNotEmpty &&
          LocalRecommendationService.videoIdentityKeys(item)
              .any(notToday.contains)) {
        return false;
      }
      return _isAllowed?.call(item) ?? true;
    };
  }

  /// Also keeps to 2 cards per channel in one Feed.
  bool _isUsable(VideoItem item, bool Function(VideoItem) isEligible) {
    return isEligible(item) &&
        !LocalRecommendationService.videoIdentityKeys(item)
            .any(_seenVideoIds.contains) &&
        !LocalRecommendationService._normalizedChannelKeys(
          item,
          _library.favoriteChannels,
        ).any(
          (k) =>
              (_channelCounts[k] ?? 0) >=
              LocalRecommendationService.favoriteChannelUploadLimit,
        );
  }

  /// Whether [item] is an upload of a ★ Favorite that already gives its cards.
  bool _hasOwnCards(VideoItem item) {
    final favorite = LocalRecommendationService._findMatchingFavoriteChannel(
      item,
      _library.favoriteChannels,
    );
    return favorite != null && _fetchedFavoriteIds.contains(favorite.id);
  }

  /// Drops filtered videos, and more uploads of a ★ Favorite, which has its own
  /// cards.
  List<VideoItem> _newItems(List<VideoItem> items) {
    final isEligible = _eligibilityCheck();
    return items
        .where((item) => !_hasOwnCards(item) && _isUsable(item, isEligible))
        .toList();
  }
}
