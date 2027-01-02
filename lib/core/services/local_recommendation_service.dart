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
import 'feed_engine.dart';
import 'feed_subjects.dart';
import 'word_families.dart';

/// Asks the sites for videos: for a search, for Twitch's own tab, and for the
/// Feed, which [FeedEngine] makes.
class LocalRecommendationService implements FeedSource {
  static const int favoriteChannelUploadLimit = 2;
  static const int quietChannelUploadLimit = 1;
  static const Duration recentUploadWindow = Duration(days: 14);

  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const String _twitchGqlEndpoint = 'https://gql.twitch.tv/gql';
  static const String _twitchGqlClientId = 'kimne78kx3ncx6brgo4mv6wki5h1ko';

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

  static String resolvedDeviceLanguage() {
    final code = PlatformDispatcher.instance.locale.languageCode
        .trim()
        .toLowerCase();
    if (code.isEmpty || code == 'und') return 'en';
    return code;
  }

  /// The results of a search, or Twitch's own tab. Every other list is a Feed:
  /// see [startFeedCycle].
  Future<List<VideoItem>> fetchFeed({
    String? query,
    String platformFilter = 'all',
    List<String> connectedPeerTubeHosts = const [],
    int page = 1,
  }) async {
    final safePage = page < 1 ? 1 : page;
    if (safePage == 1) {
      _pipedNextPageTokens.clear();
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

    // Every Feed without a search is a [FeedCycleSession].
    if (!hasExplicitQuery) return const <VideoItem>[];
    return _fetchExplicitSearchFeed(
      query: query.trim(),
      normalizedFilter: normalizedFilter,
      connectedPeerTubeHosts: connectedPeerTubeHosts,
      page: safePage,
    );
  }

  /// Twitch's own tab: the starred channels first, then the most watched live
  /// streams of the moment, so it is never empty for lack of a star.
  Future<List<VideoItem>> _fetchTwitchBrowse() async {
    final (favorites, popular) = await (
      _guardProvider(() => _fetchFavoriteUploads('twitch')),
      _guardProvider(_fetchTwitchPopular),
    ).wait;
    final disliked = _dislikedFamilies();
    final seenUrls = <String>{};
    return [
      for (final item in [...favorites, ...popular]
          .where((v) => !library.isHiddenInFeed(v)))
        if (!library.isBlockedVideo(item) &&
            !_isLessened(item, disliked) &&
            seenUrls.add(item.originalUrl))
          item,
    ];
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
          );

    final shouldCheckFavorites = page == 1 &&
        library.favoriteChannels.isNotEmpty &&
        (normalizedFilter == 'twitch' ||
            library.favoriteChannels.any(
              (c) => _channelMatchesFilter(c, normalizedFilter),
            ));
    final favoriteFuture = shouldCheckFavorites
        ? _guardProvider(() => _fetchFavoriteUploads(normalizedFilter))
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

  DislikedFamilies _dislikedFamilies() => DislikedFamilies(
        library.dislikedTopics,
        strengthOf: library.dislikeStrength,
      );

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

  Future<List<VideoItem>> _searchEnabledProvidersForQuery({
    required String upstreamQuery,
    required String rawQuery,
    required String normalizedFilter,
    required List<String> connectedPeerTubeHosts,
    required int limit,
    required int page,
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
          holdNewUploads: false,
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
          sortByNewest: false,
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
      for (final item in group) {
        if (library.isBlockedVideo(item)) continue;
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

  /// The uploads of the favorites of a site, one channel after the other as
  /// they answer. All are asked at once: a slow one never holds the others.
  @override
  Future<void> favorites(
    String site,
    void Function(FavoriteChannel channel, List<VideoItem> uploads) onAnswer,
  ) async {
    final seenTwitchSlugs = <String>{};
    final channels = <FavoriteChannel>[];
    for (final channel in library.favoriteChannels) {
      if (!_channelMatchesFilter(channel, site)) continue;
      if (channel.platform == VideoPlatform.twitch) {
        final slug = channel.channelId.trim().toLowerCase();
        if (slug.isEmpty || !seenTwitchSlugs.add(slug)) continue;
      }
      channels.add(channel);
    }
    if (channels.isEmpty) return;

    final webYouTube = needsHelperForYouTubeChannels
        ? channels.where(_isYouTubeChannel).toList()
        : const <FavoriteChannel>[];
    final youTube = _startYouTubeApi(webYouTube);
    final helperSites = _fetchYouTubeUploadsFromHelperSites(webYouTube);
    await Future.wait([
      for (final c in channels)
        (needsHelperForYouTubeChannels && _isYouTubeChannel(c)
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
                  ))
            .then((uploads) => onAnswer(c, uploads)),
    ]);
  }

  /// The latest uploads of the favorites, for a search and for Twitch's tab.
  Future<List<VideoItem>> _fetchFavoriteUploads(String filter) async {
    final found = <VideoItem>[];
    final seenUrls = <String>{};
    final disliked = _dislikedFamilies();
    await favorites(filter, (_, uploads) {
      final open = uploads
          .where((v) =>
              !library.isHiddenInFeed(v) &&
              !library.isBlockedVideo(v) &&
              !_isLessened(v, disliked) &&
              (library.includeShorts || !isShortVideo(v)))
          .toList();
      for (final v in selectChannelUploadsWithQuietFallback(open)) {
        if (seenUrls.add(v.originalUrl)) found.add(v);
      }
    });
    sortNewestFirst(found);
    return found;
  }

  // -------------------------------------------------------------- For the Feed

  /// The PeerTube sites to search.
  List<String> peerTubeHosts = const [];

  /// Gives the videos of the channels followed on a connected PeerTube account.
  Future<List<VideoItem>> Function()? fetchFollowed;

  /// Videos already given for a search, so that YouTube tries other helper
  /// sites when a later page only repeats.
  final Map<String, Set<String>> _givenFor = {};

  List<String> get _hosts =>
      peerTubeHosts.isNotEmpty ? peerTubeHosts : _defaultPeerTubeHosts;

  @override
  Future<List<VideoItem>> followed() async {
    final fetch = fetchFollowed;
    if (fetch == null) return const [];
    return _guardProvider(fetch, timeout: const Duration(seconds: 8));
  }

  @override
  Future<List<VideoItem>> search(String site, String query, int page) =>
      _searchSite(site, query, page, newestFirst: false);

  Future<List<VideoItem>> _searchSite(
    String site,
    String query,
    int page, {
    required bool newestFirst,
  }) {
    const limit = providerPageLimit;
    return _guardProvider(() async {
      switch (site) {
        case 'youtube':
          final given = _givenFor.putIfAbsent(query, () => {});
          final found = await _searchYouTubeMirrors(
            query,
            limit: limit,
            page: page,
            sortByDate: newestFirst,
            isNew: page > 1 ? (v) => !given.contains(v.originalUrl) : null,
          );
          given.addAll(found.map((v) => v.originalUrl));
          return found;
        case 'peertube':
          return _searchPeerTube(query, _hosts, limit: limit, page: page);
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
          return const [];
      }
    }, source: site == 'youtube' ? 'youtube' : null);
  }

  /// The popular videos of one site: in the user's languages, or with
  /// [anyLanguage] the site's general list. YouTube and Twitch have one page,
  /// without a language.
  @override
  Future<List<VideoItem>> popular(
    String site,
    int page, {
    required bool anyLanguage,
  }) {
    final languages = anyLanguage ? const <String>[] : _languages();
    return _guardProvider(() async {
      switch (site) {
        case 'youtube':
          return _fetchYouTubePopular();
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
          return _fetchTwitchPopular();
        default:
          return const [];
      }
    });
  }

  /// YouTube has no list of its newest videos for a helper site: the starter
  /// subjects take turns, in the user's language.
  @override
  Future<List<VideoItem>> newest(String site, int page) => site == 'youtube'
      ? starter(site, (page - 1) % 4, (page - 1) ~/ 4 + 1)
      : _searchSite(site, '', page, newestFirst: true);

  Future<List<({String query, bool sortByDate})>>? _starterPlan;

  @override
  Future<List<VideoItem>> starter(String site, int subject, int page) async {
    final plan = await (_starterPlan ??=
        _buildColdStartQueries(resolvedDeviceLanguage()));
    final (:query, sortByDate: newestFirst) = plan[subject];
    return _searchSite(site, query, page, newestFirst: newestFirst);
  }

  /// The topic "👍 More My Kind" saves for a video: 2 or 3 words that stay
  /// together, or nothing when its title says too little.
  String extractTopicPhraseForVideo(VideoItem item) => SubjectFinder.find(
        item.title,
        tags: item.tags,
        channel: item.channelName,
        repeated:
            library.records.repeatedWords(FeedEngine.channelKey(item)),
        language: resolvedDeviceLanguage(),
      ).join(' ');

  /// The subject words of a video that "Less Like This" lowers as one family.
  List<String> extractWordFamilyForVideo(VideoItem item) =>
      SubjectFinder.wordsOf(
        item.title,
        channel: item.channelName,
        repeated:
            library.records.repeatedWords(FeedEngine.channelKey(item)),
        language: resolvedDeviceLanguage(),
      );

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
        final results = _parseYouTubeRssItems(res.body, channelId, channelName: channel.name);
        if (results.isNotEmpty) {
          sortNewestFirst(results);
          final candidateCount = library.includeShorts ? 4 : 6;
          final preFiltered = library.includeShorts
              ? results
              : results.where((item) => !isShortVideo(item)).toList();
          final candidates = preFiltered.take(candidateCount).toList();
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
    'en': 'official trailer',
    'fr': 'bande annonce officielle',
    'es': 'tráiler oficial',
    'de': 'offizieller trailer',
    'pt': 'trailer oficial',
    'it': 'trailer ufficiale',
    'ja': '公式トレーラー',
    'ko': '공식 예고편',
    'ar': 'إعلان رسمي',
    'hi': 'आधिकारिक ट्रेलर',
    'zh': '官方预告片',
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
        '${_trailerQueryByLang[effectiveLang] ?? _trailerQueryByLang['en']!} '
        '${DateTime.now().year}';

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

}
