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
    if (normalizedFilter == 'twitch' && !_shouldFetchFavoriteTwitch) {
      return const <VideoItem>[];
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
    ];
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

  /// Builds up to [cycles] repeats of the "All" Feed pattern:
  /// - Block A: up to [blockAPerProvider] cards per provider in turn
  ///   (YouTube, PeerTube, Odysee, Archive), from [blockA].
  /// - Block B: 1 card per provider in the same order, from [interest].
  ///
  /// Both take a list of sources in priority order, each holding a queue per
  /// provider. A source is used only when the provider's earlier ones are empty.
  /// Used cards leave the pools and are recorded in [seenVideoIds] and
  /// [channelCounts], so later pages continue without repeats. A provider with
  /// nothing left is skipped; no other provider takes its place.
  static List<VideoItem> composeFeedCycles({
    required List<Map<String, List<VideoItem>>> blockA,
    required List<Map<String, List<VideoItem>>> interest,
    required Set<String> seenVideoIds,
    required Map<String, int> channelCounts,
    required int cycles,
    List<FavoriteChannel> favorites = const [],
    int blockAPerProvider = 2,
    int maxPerChannel = favoriteChannelUploadLimit,
    bool Function(VideoItem item)? isEligible,
    FeedBalance? balance,
    Map<String, List<VideoItem>> boosted = const {},
  }) {
    final output = <VideoItem>[];

    int takeFrom(
      List<Map<String, List<VideoItem>>> sources,
      String provider,
      int count, {
      required bool isInterest,
    }) {
      var taken = 0;
      for (final (index, source) in sources.indexed) {
        // ★ Favorite channels lead Block A and are not limited by subject.
        final isLimited = balance != null && (isInterest || index > 0);
        final queue = source[provider] ?? <VideoItem>[];
        var i = 0;
        while (taken < count && i < queue.length) {
          final item = queue[i];
          final ids = videoIdentityKeys(item);
          final channels = _normalizedChannelKeys(item, favorites);
          if ((isEligible != null && !isEligible(item)) ||
              ids.any(seenVideoIds.contains) ||
              channels.any((k) => (channelCounts[k] ?? 0) >= maxPerChannel)) {
            queue.removeAt(i);
            continue;
          }
          if (isLimited && !balance.hasRoomFor(item, isInterest: isInterest)) {
            // Its subject had its share; the video waits for a later round.
            i++;
            continue;
          }
          queue.removeAt(i);
          seenVideoIds.addAll(ids);
          for (final k in channels) {
            channelCounts[k] = (channelCounts[k] ?? 0) + 1;
          }
          if (isLimited) balance.count(item, isInterest: isInterest);
          output.add(item);
          taken++;
        }
        if (taken >= count) break;
      }
      return taken;
    }

    for (var cycle = 0; cycle < cycles; cycle++) {
      final before = output.length;
      balance?.startRound();
      for (final provider in _providerRotationOrder) {
        takeFrom(blockA, provider, blockAPerProvider, isInterest: false);
      }
      for (final provider in _providerRotationOrder) {
        if ((balance?.needsBoosted ?? false) &&
            takeFrom([boosted], provider, 1, isInterest: true) > 0) {
          continue;
        }
        takeFrom(interest, provider, 1, isInterest: true);
      }
      if (output.length == before) break;
    }
    return output;
  }

  /// Starts a new personalized "All" Feed. Call [FeedCycleSession.nextPage] for
  /// the first page and for each Load More.
  ///
  /// [lastShownAt] tells when an earlier Feed showed a video, or null. That
  /// never hides a video: it only comes after the ones not shown yet.
  FeedCycleSession startFeedCycle({
    required Set<String> seenVideoIds,
    List<String> connectedPeerTubeHosts = const [],
    Future<List<VideoItem>> Function()? fetchExtraTier2,
    bool Function(VideoItem item)? isAllowed,
    int? Function(VideoItem item)? lastShownAt,
    Random? random,
  }) {
    _pipedNextPageTokens.clear();
    _lastBrowseUsedYouTubeTrending = false;
    return FeedCycleSession._(
      this,
      seenVideoIds: seenVideoIds,
      peerTubeHosts: connectedPeerTubeHosts.isNotEmpty
          ? connectedPeerTubeHosts
          : _defaultPeerTubeHosts,
      fetchExtraTier2: fetchExtraTier2,
      isAllowed: isAllowed,
      lastShownAt: lastShownAt,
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
    required String youTubeFallbackQuery,
    required List<String> peerTubeHosts,
    required bool Function(VideoItem item) isNew,
  }) {
    const limit = providerPageLimit;
    final isNewOnLaterPage = page > 1 ? isNew : null;
    return _guardProvider(() {
      switch (provider) {
        case 'youtube':
          return _youTubeWithRssFallback(
            () => query.isEmpty
                ? _fetchYouTubeFreshBrowse(
                    fallbackQuery: youTubeFallbackQuery,
                    limit: limit,
                    page: page,
                    isNew: isNewOnLaterPage,
                  )
                : _searchYouTubeMirrors(
                    query,
                    limit: limit,
                    page: page,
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
        ? Future.value(const <VideoItem>[])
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
        : merged;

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

    final tier2Future = _fetchFavoriteChannelUploads(normalizedFilter);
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

    final fetched = await Future.wait<List<VideoItem>>([
      tier2Future,
      extraTier2Future,
      tier3Future,
      tier4Future,
      tier5Future,
    ]);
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

  /// The user's subjects for the "All" Feed, in the order they are served:
  /// bookmarks, "👍 More My Kind", then watched videos. A subject watched only
  /// once is a hint.
  FeedInterests deriveInterests() {
    final suppression = _collectTasteSuppressionSets();
    final interests = FeedInterests();

    List<String> tokensOf(VideoItem item, {bool withTags = true}) {
      final channelTokens = <String>{
        ...suppression.blockedChannelTokens,
        ..._tokenizeRaw(item.channelName),
        for (final fav in library.favoriteChannels) ...{
          ..._tokenizeRaw(fav.name),
          ..._tokenizeRaw(fav.channelId),
        },
      };
      return _extractSubjectTokens(
        title: [item.title.trim(), if (withTags) ...item.tags].join(' '),
        channelName: item.channelName,
        globalChannelTokens: channelTokens,
      )
          .where((t) =>
              !suppression.dislikedPhrases.contains(t) &&
              !suppression.dislikedTokens.contains(t) &&
              !suppression.blockedChannelNames.contains(t))
          .toSet()
          .toList();
    }

    bool isUsable(VideoItem item) {
      final title = item.title.trim();
      return title.isNotEmpty &&
          !title.startsWith('http') &&
          !_placeholderTitleRegex.hasMatch(title) &&
          !library.isBlockedVideo(item);
    }

    // The two words of a video that say most: shared with the user's other
    // videos first, then those the uploader also gave as tags.
    List<String> phraseOf(VideoItem item, Map<String, int> shared) {
      final tags = WordFamily.wordsOf(item.tags.join(' '));
      final words = tokensOf(item, withTags: false);
      int rank(String w) =>
          (shared[w] ?? 0) * 2 + (tags.contains(w) ? 1 : 0);
      final best = [...words]..sort((a, b) {
          final byRank = rank(b).compareTo(rank(a));
          return byRank != 0
              ? byRank
              : words.indexOf(a).compareTo(words.indexOf(b));
        });
      final chosen = best.take(2).toSet();
      return words.where(chosen.contains).toList();
    }

    Map<String, int> countWords(Iterable<VideoItem> items) {
      final counts = <String, int>{};
      for (final item in items) {
        for (final word in tokensOf(item)) {
          counts[word] = (counts[word] ?? 0) + 1;
        }
      }
      return counts;
    }

    final bookmarks = library.bookmarks.where(isUsable).take(12).toList();
    final bookmarkWords = countWords(bookmarks);
    for (final item in bookmarks) {
      interests.add(phraseOf(item, bookmarkWords), InterestTier.bookmark);
    }

    final favoriteTokens = <String>{
      ...suppression.blockedChannelTokens,
      for (final fav in library.favoriteChannels) ...{
        ..._tokenizeRaw(fav.name),
        ..._tokenizeRaw(fav.channelId),
      },
    };
    for (final words in _cleanBoostedTopics(suppression, favoriteTokens)) {
      interests.add(words.take(3).toList(), InterestTier.boosted);
    }

    final watched = library.history.where(isUsable).take(15).toList();
    final watchedWords = countWords(watched);
    final repeated = watchedWords.entries.where((e) => e.value >= 2).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final repeatedWords = {for (final e in repeated) e.key};
    final wordsPerVideo = [for (final item in watched) tokensOf(item)];
    for (final entry in repeated.take(4)) {
      // With the word it comes with most: "iran war" and not only "war".
      final together = <String, int>{};
      for (final words in wordsPerVideo.where((w) => w.contains(entry.key))) {
        for (final other in words) {
          if (other != entry.key && repeatedWords.contains(other)) {
            together[other] = (together[other] ?? 0) + 1;
          }
        }
      }
      final partners = together.entries.where((e) => e.value >= 2).toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      interests.add(
        [entry.key, if (partners.isNotEmpty) partners.first.key],
        InterestTier.history,
      );
    }
    for (final item in watched.take(5)) {
      final words = tokensOf(item, withTags: false);
      if (words.any(repeatedWords.contains)) continue;
      interests.add(
        phraseOf(item, const {}),
        InterestTier.history,
        isHint: true,
        relatedWords: words.take(4),
      );
    }

    interests.addSingleWords();
    return interests;
  }

  /// What YouTube is asked for as "new things" when its trending list does not
  /// answer. Not a subject of the user, which has its own place.
  static String _newThingsQuery() =>
      _sciencePresetsByLang[resolvedDeviceLanguage()] ??
      _defaultFallbackQuery;

  /// The searches of [deriveInterests] with their place: 0 for bookmarks, 1 for
  /// boosted topics, 2 for watched videos.
  Map<String, int> deriveInterestTiers() => {
        for (final entry in deriveInterests().queries.entries)
          entry.key: entry.value.tier.index,
      };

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
      final videos = library.includeShorts
          ? decoded
          : decoded.where((v) => v is Map && v['isShort'] != true).toList();
      return _parsePipedVideoList(videos, limit: videos.length);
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
    String normalizedFilter,
  ) async {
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

    final fromHelperSites = needsHelperForYouTubeChannels
        ? _fetchYouTubeUploadsFromHelperSites(
            favorites.where(_isYouTubeChannel).toList(),
          )
        : Future.value(const <String, List<VideoItem>>{});
    final perChannelLists = await Future.wait(
      favorites.map(
        (c) => _guardProvider(
          () async => needsHelperForYouTubeChannels && _isYouTubeChannel(c)
              ? (await fromHelperSites)[c.channelId.trim()] ??
                  await _searchYouTubeChannelByName(c)
              : await _fetchUploadsForChannel(c),
          timeout: const Duration(seconds: 12),
        ),
      ),
    );

    final disliked = _dislikedFamilies();
    final allUploads = <VideoItem>[];
    final seenUrls = <String>{};
    for (final list in perChannelLists) {
      // Watched and "Not Today" videos leave their place to the channel's next.
      final eligible = filterWatched(list, library).where((item) {
        if (library.isBlockedVideo(item)) return false;
        if (_isLessened(item, disliked)) return false;
        if (!library.includeShorts && isShortVideo(item)) return false;
        return true;
      }).toList();
      final selected = selectChannelUploadsWithQuietFallback(eligible);
      for (final item in selected) {
        if (seenUrls.add(item.originalUrl)) {
          allUploads.add(item);
        }
      }
    }

    sortNewestFirst(allUploads);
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
            isPossibleAi: AiContentDetector.isPossibleAiMetadata(
              title: rawTitle,
              tags: tags,
            ),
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
          isPossibleAi: AiContentDetector.isPossibleAiMetadata(
            title: cleanTitle,
            tags: tags,
          ),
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
                  ?.trim() ??
              RegExp(r'<updated>([^<]+)</updated>')
                  .firstMatch(block)
                  ?.group(1)
                  ?.trim();
          final publishedAt =
              rawPublished != null ? DateTime.tryParse(rawPublished)?.toUtc() : null;

          final rawDescription =
              RegExp(r'<media:description>([\s\S]*?)</media:description>')
                  .firstMatch(block)
                  ?.group(1);
          final description =
              (rawDescription != null && rawDescription.trim().isNotEmpty)
                  ? _unescapeXml(rawDescription)
                  : null;

          final rawDuration = RegExp(r'duration="(\d+)"')
              .firstMatch(block)
              ?.group(1);
          final duration = _parseFlexibleDuration(rawDuration);

          final rawThumb =
              RegExp(r'<media:thumbnail[^>]*url="([^"]+)"')
                  .firstMatch(block)
                  ?.group(1)
                  ?.trim();
          final thumbUrl = (rawThumb != null && rawThumb.startsWith('http'))
              ? _unescapeXml(rawThumb)
              : 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';

          final possibleAi = AiContentDetector.isPossibleAiMetadata(
            title: title,
            description: description,
          );

          final rawLinkHref = RegExp(
            r'<link[^>]*href="([^"]+)"',
            caseSensitive: false,
          ).firstMatch(block)?.group(1)?.trim();
          final isRssShort =
              rawLinkHref != null && rawLinkHref.toLowerCase().contains('/shorts/');
          if (!library.includeShorts && isRssShort) {
            continue;
          }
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
              isPossibleAi: possibleAi,
            ),
          );
        }

        if (results.isNotEmpty) {
          sortNewestFirst(results);
          final candidateCount = library.includeShorts ? 4 : 6;
          final candidates = results.take(candidateCount).toList();
          final backfilled =
              await _backfillYouTubeRssDurations(candidates, channelId);
          return library.includeShorts
              ? backfilled
              : backfilled.where((item) => !isShortVideo(item)).toList();
        }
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
          final possibleAi = AiContentDetector.isPossibleAiMetadata(
            title: title,
            description: description,
            tags: tags,
          );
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
            isPossibleAi: possibleAi,
          );
          if (!library.includeShorts && isShortVideo(candidate)) continue;
          results.add(candidate);
        }
        sortNewestFirst(results);
        return results.take(6).toList();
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
      final mergedAi = item.isPossibleAi ||
          AiContentDetector.isPossibleAiMetadata(
            title: item.title,
            description: mergedDescription,
            tags: mergedTags,
          );

      return item.copyWith(
        duration: mergedDuration,
        description: mergedDescription,
        tags: mergedTags,
        isPossibleAi: mergedAi,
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
      final fetchCount = library.includeShorts ? 4 : 8;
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
      return results.take(6).toList();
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
    final fetchCount = library.includeShorts ? 4 : 8;
    final items = await _odyseeProvider.fetchLatestForChannel(
      target,
      limit: fetchCount,
    );
    final eligible = library.includeShorts
        ? List<VideoItem>.from(items)
        : items.where((item) => !isShortVideo(item)).toList();
    sortNewestFirst(eligible);
    return eligible.take(6).toList();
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
      final fetchCount = library.includeShorts ? 4 : 8;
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
        final possibleAi = AiContentDetector.isPossibleAiMetadata(
          title: title,
          description: description,
          tags: tags,
        );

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
          isPossibleAi: possibleAi,
        );
        if (!library.includeShorts && isShortVideo(candidate)) continue;
        results.add(candidate);
      }
      sortNewestFirst(results);
      return results.take(6).toList();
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
  }) async {
    try {
      final uri = Uri.parse('$base/api/v1/trending');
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
  }) async {
    try {
      final uri = Uri.parse('$base/trending?region=US');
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
      final possibleAi = AiContentDetector.isPossibleAiMetadata(
        title: title,
        description: description,
      );

      results.add(
        VideoItem(
          id: 'yt_$videoId',
          title: title,
          channelName: uploader,
          channelId: channelId,
          thumbnailUrl: thumb,
          originalUrl: 'https://www.youtube.com/watch?v=$videoId',
          duration: duration,
          publishedAt: publishedAt,
          description: description,
          source: VideoPlatform.youtube,
          isPossibleAi: possibleAi,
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
      final possibleAi = AiContentDetector.isPossibleAiMetadata(
        title: title,
        description: description,
        tags: tags,
      );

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
          isPossibleAi: possibleAi,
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

    final possibleAi = AiContentDetector.isPossibleAiMetadata(
      title: title,
      description: description,
      tags: tags,
      peerTubeAiFlag: AiContentDetector.hasPeerTubeAiUsage(raw),
    );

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
      isPossibleAi: possibleAi,
    );
  }

  Future<List<VideoItem>> _searchInternetArchive(
    String query, {
    int rows = providerPageLimit,
    int page = 1,
    bool sortByNewest = false,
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

    final luceneQuery = clauses.isEmpty
        ? 'mediatype:(movies)'
        : '${clauses.join(' AND ')} AND mediatype:(movies)';

    final sortField =
        (sortByNewest || clauses.isEmpty) ? 'addeddate desc' : 'downloads desc';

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
        final possibleAi = AiContentDetector.isPossibleAiMetadata(
          title: title,
          description: description,
          tags: tags,
        );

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
            isPossibleAi: possibleAi,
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
  int _misses = 0;

  /// Two misses in a row, so one network failure does not end a provider.
  bool get isDry => _misses >= 2;

  void advance({required bool gotItems, required bool gotNewItems}) {
    if (gotItems) nextPage++;
    _misses = gotNewItems ? 0 : _misses + 1;
  }
}

/// One run of the personalized "All" Feed. Keeps each provider's page cursors
/// and unused videos between Load More pages.
class FeedCycleSession {
  /// 2 cycles of 12 cards.
  static const int cyclesPerPage = 2;

  // Extra rounds reach past pages whose videos were all shown on earlier days.
  static const int _maxFetchRounds = 4;
  static const int _queriesPerRound = 2;
  static const int _blockACardsPerPage = 4;
  // One page uses up to 6 per provider (4 in Block A and 2 in Block B); the
  // spare covers cards dropped by the channel cap.
  static const int _minPool = 10;
  static const List<String> _browseProviders = [
    'youtube',
    'peertube',
    'odysee',
    'archive',
  ];

  final LocalRecommendationService _service;
  final Set<String> _seenVideoIds;
  final List<String> _peerTubeHosts;
  final Future<List<VideoItem>> Function()? _fetchExtraTier2;
  final bool Function(VideoItem item)? _isAllowed;
  final int? Function(VideoItem item)? _lastShownAt;
  final Random _random;
  final String _youTubeFallbackQuery;

  /// ★ Favorite uploads, then connected PeerTube subscriptions.
  final Map<String, List<VideoItem>> _favorites = {};

  /// Topic videos by priority: boosted topics, bookmarks, habits.
  final List<Map<String, List<VideoItem>>> _topicTiers = [{}, {}, {}];
  final Map<String, List<VideoItem>> _discovery = {};

  // Shuffled copies for Block B. A video used by one block is marked as seen,
  // so the other block skips it.
  final Map<String, List<VideoItem>> _randomTopics = {};
  final Map<String, List<VideoItem>> _randomDiscovery = {};

  /// Videos an earlier Feed showed, used when a provider has nothing newer.
  /// ★ Favorites are never put here.
  final Map<String, List<VideoItem>> _shownBefore = {};

  final Map<String, int> _channelCounts = {};
  final Set<String> _fetchedFavoriteIds = {};
  final Set<String> _fetchedVideoIds = {};
  final Map<String, _FeedCursor> _cursors = {};
  final Map<String, int> _queryTurns = {};
  final List<String> _interestQueries = [];
  final Map<String, FeedSubject> _querySubjects = {};
  final Map<String, FeedSubject> _foundWith = {};
  List<FeedSubject> _subjects = const [];
  bool _started = false;

  FeedCycleSession._(
    this._service, {
    required Set<String> seenVideoIds,
    required List<String> peerTubeHosts,
    required Future<List<VideoItem>> Function()? fetchExtraTier2,
    required bool Function(VideoItem item)? isAllowed,
    required int? Function(VideoItem item)? lastShownAt,
    required Random random,
  })  : _seenVideoIds = seenVideoIds,
        _peerTubeHosts = peerTubeHosts,
        _fetchExtraTier2 = fetchExtraTier2,
        _isAllowed = isAllowed,
        _lastShownAt = lastShownAt,
        _random = random,
        _youTubeFallbackQuery = LocalRecommendationService._newThingsQuery();

  LocalLibrary get _library => _service.library;

  /// False once every provider is out of videos.
  bool get hasMore =>
      _blockASources.any(_hasCards) ||
      _enabledProviders.any(
        (p) => !_cursor(p, '').isDry || _openQueries(p).isNotEmpty,
      );

  List<Map<String, List<VideoItem>>> get _blockASources =>
      [_favorites, ..._topicTiers, _discovery, _shownBefore];

  Iterable<String> get _enabledProviders =>
      _browseProviders.where(_library.isProviderEnabled);

  Future<List<VideoItem>> nextPage() async {
    _syncInterestQueries();
    if (!_started) {
      _started = true;
      final favorites = _loadFavorites();
      // Fetched alongside favorites, but added after them.
      await _refill(after: favorites);
    } else {
      await _refill();
    }

    final isEligible = _eligibilityCheck();
    return LocalRecommendationService.composeFeedCycles(
      blockA: _blockASources,
      interest: [_randomTopics, _randomDiscovery, _shownBefore],
      seenVideoIds: _seenVideoIds,
      channelCounts: _channelCounts,
      cycles: _cyclesForPage(),
      favorites: _library.favoriteChannels,
      isEligible: isEligible,
      balance: FeedBalance(subjects: _subjects, foundWith: _foundWith),
      boosted: _topicTiers[InterestTier.boosted.index],
    );
  }

  /// More cycles when a source does not answer, so the others keep the page
  /// about as long as usual.
  int _cyclesForPage() {
    final enabled = _enabledProviders.toList();
    final failures = _service.health.failures;
    final working = enabled.where((p) => !failures.containsKey(p)).length;
    if (working == 0 || working == enabled.length) return cyclesPerPage;
    return min((cyclesPerPage * enabled.length / working).ceil(), 6);
  }

  bool _hasCards(Map<String, List<VideoItem>> pools) {
    final isEligible = _eligibilityCheck();
    return pools.values.any((pool) => pool.any((v) => _isUsable(v, isEligible)));
  }

  /// The user's current filters, applied the same way to both blocks.
  bool Function(VideoItem) _eligibilityCheck() {
    final disliked = _service._dislikedFamilies();
    final watched =
        _library.hideWatchedInFeed ? _library.watchedKeys : const <String>{};
    final notToday = _library.notTodayKeys();
    return (item) {
      final provider = LocalRecommendationService._providerBucketKey(item);
      final isProviderOn = provider == 'twitch'
          ? _service._shouldFetchFavoriteTwitch
          : _library.isProviderEnabled(provider);
      if (!isProviderOn || _library.isBlockedVideo(item)) return false;
      if (_service._isLessened(item, disliked)) {
        return false;
      }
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

  /// Adds topics the user liked or watched since the last page.
  void _syncInterestQueries() {
    final interests = _service.deriveInterests();
    _subjects = interests.subjects;
    _querySubjects.addAll(interests.queries);
    final added =
        interests.queries.keys.where((q) => !_interestQueries.contains(q)).toList();
    final phrases = added.where((q) => q.contains(' ')).toList()
      ..shuffle(_random);
    final words = added.where((q) => !q.contains(' ')).toList()
      ..shuffle(_random);
    _interestQueries.addAll([...phrases, ...words]);
  }

  _FeedCursor _cursor(String provider, String query) =>
      _cursors.putIfAbsent('$provider|$query', _FeedCursor.new);

  List<String> _openQueries(String provider) => [
        for (final q in _interestQueries)
          if (!_cursor(provider, q).isDry) q,
      ];

  Future<void> _loadFavorites() async {
    final extra = _fetchExtraTier2;
    final results = await Future.wait([
      _service._fetchFavoriteChannelUploads('all'),
      if (extra != null)
        _service._guardProvider(extra, timeout: const Duration(seconds: 8)),
    ]);

    final favorites = _library.favoriteChannels;
    final isEligible = _eligibilityCheck();
    final byProvider = <String, List<VideoItem>>{};
    for (final item in results.first.where(isEligible)) {
      final match = LocalRecommendationService._findMatchingFavoriteChannel(
        item,
        favorites,
      );
      if (match != null) _fetchedFavoriteIds.add(match.id);
      byProvider
          .putIfAbsent(
            LocalRecommendationService._providerBucketKey(item),
            () => <VideoItem>[],
          )
          .add(item);
    }
    byProvider.forEach((provider, items) {
      _pool(_favorites, provider).addAll(
        _notShownFirst(
          LocalRecommendationService._roundRobinFavoriteChannels(
            items,
            favorites,
          ),
        ),
      );
    });

    // Subscriptions of connected PeerTube accounts follow the ★ Favorites.
    for (final group in results.skip(1)) {
      final items = _newDiscoveryItems(group);
      LocalRecommendationService.sortNewestFirst(items);
      _pool(_favorites, 'peertube').addAll(_notShownFirst(items));
    }
  }

  /// Videos no earlier Feed showed, then the others, longest ago first, so
  /// every favorite gets its turn and none disappears.
  List<VideoItem> _notShownFirst(List<VideoItem> items) {
    final fresh = <VideoItem>[];
    final shown = <({VideoItem item, int at, int place})>[];
    for (final (place, item) in items.indexed) {
      final at = _lastShownAt?.call(item);
      if (at == null) {
        fresh.add(item);
      } else {
        shown.add((item: item, at: at, place: place));
      }
    }
    shown.sort((a, b) {
      final byTime = a.at.compareTo(b.at);
      return byTime != 0 ? byTime : a.place.compareTo(b.place);
    });
    return [...fresh, for (final s in shown) s.item];
  }

  List<VideoItem> _pool(Map<String, List<VideoItem>> pools, String provider) =>
      pools.putIfAbsent(provider, () => <VideoItem>[]);

  /// Drops filtered videos, and more uploads of a ★ Favorite whose latest
  /// (2, or 1 for a quiet channel) were already picked.
  List<VideoItem> _newDiscoveryItems(List<VideoItem> items) {
    final isEligible = _eligibilityCheck();
    return items.where((item) {
      final favorite = LocalRecommendationService._findMatchingFavoriteChannel(
        item,
        _library.favoriteChannels,
      );
      if (favorite != null && _fetchedFavoriteIds.contains(favorite.id)) {
        return false;
      }
      return _isUsable(item, isEligible);
    }).toList();
  }

  Future<void> _refill({Future<void>? after}) async {
    for (var round = 0; round < _maxFetchRounds; round++) {
      final isEligible = _eligibilityCheck();
      int usable(Map<String, List<VideoItem>> pools, String provider) =>
          _pool(pools, provider).where((v) => _isUsable(v, isEligible)).length;

      final requests = <({String provider, String query})>[];
      for (final provider in _enabledProviders) {
        final topics = usable(_randomTopics, provider);
        // Always at hand, because one subject may not fill the page.
        final needsDiscovery = usable(_randomDiscovery, provider) < _minPool;
        if (needsDiscovery && !_cursor(provider, '').isDry) {
          requests.add((provider: provider, query: ''));
        }

        // Also search when Block A would reach a lower tier although a higher
        // one still has pages left.
        if (_openQueries(provider).isEmpty) continue;
        final openTier = _highestOpenTier(provider);
        var ready = usable(_favorites, provider);
        for (final tier in _topicTiers.take((openTier ?? -1) + 1)) {
          ready += usable(tier, provider);
        }
        if (topics < _minPool ||
            (openTier != null && ready < _blockACardsPerPage)) {
          for (final query in _nextQueries(provider)) {
            requests.add((provider: provider, query: query));
          }
        }
      }

      final pages = await Future.wait([
        for (final r in requests)
          _service._fetchProviderPage(
            r.provider,
            query: r.query,
            page: _cursor(r.provider, r.query).nextPage,
            youTubeFallbackQuery: _youTubeFallbackQuery,
            peerTubeHosts: _peerTubeHosts,
            isNew: (item) => !LocalRecommendationService.videoIdentityKeys(item)
                .any(_fetchedVideoIds.contains),
          ),
      ]);
      if (round == 0) await after;
      if (requests.isEmpty) return;

      final topicBatches = <String, List<VideoItem>>{};
      for (var i = 0; i < requests.length; i++) {
        final (:provider, :query) = requests[i];
        final page = pages[i];
        var gotNewItems = false;
        for (final item in page) {
          final ids = LocalRecommendationService.videoIdentityKeys(item);
          if (!ids.any(_fetchedVideoIds.contains)) gotNewItems = true;
          _fetchedVideoIds.addAll(ids);
        }
        _cursor(provider, query).advance(
          gotItems: page.isNotEmpty,
          gotNewItems: gotNewItems,
        );

        final items = <VideoItem>[];
        for (final item in _newDiscoveryItems(page)) {
          final wasShown = _lastShownAt?.call(item) != null;
          (wasShown ? _pool(_shownBefore, provider) : items).add(item);
        }
        LocalRecommendationService.sortNewestFirst(items);
        if (query.isEmpty) {
          _pool(_discovery, provider).addAll(items);
          _pool(_randomDiscovery, provider).addAll([...items]..shuffle(_random));
        } else {
          final subject = _querySubjects[query]!;
          for (final item in page) {
            _foundWith.putIfAbsent(item.originalUrl, () => subject);
          }
          if (!subject.isHint) {
            _pool(_topicTiers[subject.tier.index], provider).addAll(items);
          }
          _pool(topicBatches, provider).addAll(items);
        }
      }

      // Random order, with recent uploads ahead of older ones.
      topicBatches.forEach((provider, items) {
        if (items.isEmpty) return;
        final recent = LocalRecommendationService.filterRecentUploads(items)
          ..shuffle(_random);
        final recentUrls = {for (final v in recent) v.originalUrl};
        final older = items
            .where((v) => !recentUrls.contains(v.originalUrl))
            .toList()
          ..shuffle(_random);
        _pool(_randomTopics, provider).addAll([...recent, ...older]);
      });
    }
  }

  /// Leaves out hints, which never enter Block A.
  int? _highestOpenTier(String provider) {
    final tiers = [
      for (final q in _openQueries(provider))
        if (!_querySubjects[q]!.isHint) _querySubjects[q]!.tier.index,
    ];
    return tiers.isEmpty ? null : tiers.reduce(min);
  }

  /// The provider's next topics: one from its highest open tier for Block A and
  /// one from the rest for variety, both rotating. Topics of a disliked word
  /// family skip some of their turns.
  List<String> _nextQueries(String provider) {
    final disliked = _service._dislikedFamilies();
    return _rotatedQueries(provider)
        .where((q) => _random.nextInt(100) < disliked.keepPercentFor(q))
        .toList();
  }

  List<String> _rotatedQueries(String provider) {
    final open = _openQueries(provider);
    if (open.length <= _queriesPerRound) return open;
    // Each provider starts with another subject.
    final turn =
        _queryTurns[provider] ?? _browseProviders.indexOf(provider);
    _queryTurns[provider] = turn + 1;
    final tier = _highestOpenTier(provider);
    final top = open.where((q) {
      final subject = _querySubjects[q]!;
      return !subject.isHint && subject.tier.index == tier;
    }).toList();
    final first = (top.isEmpty ? open : top)[
        turn % (top.isEmpty ? open : top).length];
    final others = open.where((q) => q != first).toList();
    return [first, others[turn % others.length]];
  }
}
