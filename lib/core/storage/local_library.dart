import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../router/player_router.dart';
import '../models/video_item.dart';
import 'library_storage_stub.dart'
    if (dart.library.io) 'library_storage_io.dart'
    if (dart.library.js_interop) 'library_storage_web.dart'
    as platform_storage;

class FavoriteChannel {
  final String id;
  final String name;
  final String channelId;
  final VideoPlatform platform;
  final String? instanceHost;

  const FavoriteChannel({
    required this.id,
    required this.name,
    required this.channelId,
    required this.platform,
    this.instanceHost,
  });

  static String buildId({
    required VideoPlatform platform,
    required String channelId,
    String? instanceHost,
  }) {
    final host = instanceHost?.trim().toLowerCase() ?? '';
    final cleanChannelId = channelId.trim();
    return host.isNotEmpty
        ? '${platform.name}_${host}_$cleanChannelId'
        : '${platform.name}_$cleanChannelId';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'channelId': channelId,
        'platform': platform.name,
        'instanceHost': instanceHost,
      };

  factory FavoriteChannel.fromJson(Map<String, dynamic> json) {
    final platformName = json['platform'] as String? ?? 'unknown';
    final platform = VideoPlatform.values.firstWhere(
      (e) => e.name == platformName,
      orElse: () => VideoPlatform.unknown,
    );
    final channelId = (json['channelId'] as String? ?? '').trim();
    final rawHost = (json['instanceHost'] as String?)?.trim();
    final instanceHost =
        (rawHost != null && rawHost.isNotEmpty) ? rawHost : null;
    final rawId = (json['id'] as String? ?? '').trim();

    return FavoriteChannel(
      id: rawId.isNotEmpty
          ? rawId
          : buildId(
              platform: platform,
              channelId: channelId,
              instanceHost: instanceHost,
            ),
      name: (json['name'] as String? ?? 'Channel').trim(),
      channelId: channelId,
      platform: platform,
      instanceHost: instanceHost,
    );
  }
}

class BlockedChannel {
  final String id;
  final String name;
  final String? channelId;
  final VideoPlatform platform;
  final String? instanceHost;

  const BlockedChannel({
    required this.id,
    required this.name,
    this.channelId,
    required this.platform,
    this.instanceHost,
  });

  static String buildId({
    required VideoPlatform platform,
    String? channelId,
    required String name,
    String? instanceHost,
  }) {
    final host = instanceHost?.trim().toLowerCase() ?? '';
    final cleanId = channelId?.trim().toLowerCase() ?? '';
    final keyPart = cleanId.isNotEmpty ? cleanId : name.trim().toLowerCase();
    return host.isNotEmpty
        ? '${platform.name}_${host}_$keyPart'
        : '${platform.name}_$keyPart';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'channelId': channelId,
        'platform': platform.name,
        'instanceHost': instanceHost,
      };

  factory BlockedChannel.fromJson(Map<String, dynamic> json) {
    final platformName = json['platform'] as String? ?? 'unknown';
    final platform = VideoPlatform.values.firstWhere(
      (e) => e.name == platformName,
      orElse: () => VideoPlatform.unknown,
    );
    final rawChannelId = (json['channelId'] as String?)?.trim();
    final channelId =
        (rawChannelId != null && rawChannelId.isNotEmpty) ? rawChannelId : null;
    final name = (json['name'] as String? ?? channelId ?? 'Channel').trim();
    final rawHost = (json['instanceHost'] as String?)?.trim();
    final instanceHost =
        (rawHost != null && rawHost.isNotEmpty) ? rawHost : null;
    final rawId = (json['id'] as String? ?? '').trim();

    return BlockedChannel(
      id: rawId.isNotEmpty
          ? rawId
          : buildId(
              platform: platform,
              channelId: channelId,
              name: name,
              instanceHost: instanceHost,
            ),
      name: name,
      channelId: channelId,
      platform: platform,
      instanceHost: instanceHost,
    );
  }
}

class LocalLibrary {
  static const int _maxHistoryEntries = 200;
  static const int _maxTopicEntries = 50;

  static const String startTabFeed = 'feed';
  static const String startTabPlayer = 'player';

  static const Map<String, bool> defaultEnabledProviders = {
    'youtube': true,
    'peertube': true,
    'odysee': true,
    'archive': true,
    'twitch': false,
  };

  List<VideoItem> _bookmarks = [];
  List<VideoItem> _history = [];
  List<FavoriteChannel> _favoriteChannels = [];
  List<String> _boostedTopics = [];
  List<String> _dislikedTopics = [];
  List<BlockedChannel> _blockedChannels = [];
  Map<String, bool> _enabledProviders = Map<String, bool>.from(
    defaultEnabledProviders,
  );
  String _defaultStartTab = startTabFeed;
  bool _includeShorts = true;
  bool _hideWatchedInFeed = true;
  bool _autoCaptionsEnabled = true;
  bool _buzzSeedEnabled = true;
  bool _starterBannerDismissed = false;
  int _explicitInteractionCount = 0;
  bool _loaded = false;

  List<VideoItem> get bookmarks => List.unmodifiable(_bookmarks);
  List<VideoItem> get history => List.unmodifiable(_history);
  List<FavoriteChannel> get favoriteChannels =>
      List.unmodifiable(_favoriteChannels);
  List<String> get boostedTopics => List.unmodifiable(_boostedTopics);
  List<String> get dislikedTopics => List.unmodifiable(_dislikedTopics);
  List<BlockedChannel> get blockedChannels =>
      List.unmodifiable(_blockedChannels);
  Map<String, bool> get enabledProviders =>
      Map<String, bool>.unmodifiable(_enabledProviders);
  String get defaultStartTab => _defaultStartTab;
  bool get includeShorts => _includeShorts;
  bool get hideWatchedInFeed => _hideWatchedInFeed;
  bool get autoCaptionsEnabled => _autoCaptionsEnabled;
  bool get buzzSeedEnabled => _buzzSeedEnabled;
  bool get starterBannerDismissed => _starterBannerDismissed;
  int get explicitInteractionCount => _explicitInteractionCount;

  /// Returns total explicit taste/playback interactions, falling back to
  /// existing library counts for profiles created before this counter existed.
  int get effectiveInteractionCount {
    final derived = _history.length +
        _bookmarks.length +
        _favoriteChannels.length +
        _blockedChannels.length +
        (_boostedTopics.isNotEmpty ? 1 : 0) +
        (_dislikedTopics.isNotEmpty ? 1 : 0);
    return _explicitInteractionCount > derived
        ? _explicitInteractionCount
        : derived;
  }

  Future<void> setAutoCaptionsEnabled(bool enabled) async {
    await init();
    if (_autoCaptionsEnabled == enabled) return;
    _autoCaptionsEnabled = enabled;
    await _persist();
  }

  Future<void> setBuzzSeedEnabled(bool enabled) async {
    await init();
    if (_buzzSeedEnabled == enabled) return;
    _buzzSeedEnabled = enabled;
    await _persist();
  }

  Future<void> dismissStarterBanner() async {
    await init();
    if (_starterBannerDismissed) return;
    _starterBannerDismissed = true;
    await _persist();
  }

  Future<void> setIncludeShorts(bool include) async {
    await init();
    if (_includeShorts == include) return;
    _includeShorts = include;
    await _persist();
  }

  Future<void> setHideWatchedInFeed(bool hide) async {
    await init();
    if (_hideWatchedInFeed == hide) return;
    _hideWatchedInFeed = hide;
    await _persist();
  }

  bool isProviderEnabled(String providerKey) {
    final key = providerKey.trim().toLowerCase();
    if (!defaultEnabledProviders.containsKey(key)) return false;
    return _enabledProviders[key] ?? defaultEnabledProviders[key] ?? false;
  }

  Future<void> setProviderEnabled(String providerKey, bool enabled) async {
    await init();
    final key = providerKey.trim().toLowerCase();
    if (!defaultEnabledProviders.containsKey(key)) return;
    if (_enabledProviders[key] == enabled) return;
    _enabledProviders[key] = enabled;
    await _persist();
  }

  String? _webMemorySnapshot;

  Future<void> init() async {
    if (_loaded) return;
    try {
      final raw = kIsWeb
          ? (await platform_storage.readLibraryJson() ?? _webMemorySnapshot)
          : await platform_storage.readLibraryJson();
      if (raw != null && raw.isNotEmpty) {
        _hydrateFromJson(raw);
      }
    } catch (_) {
      _bookmarks = [];
      _history = [];
      _favoriteChannels = [];
      _boostedTopics = [];
      _dislikedTopics = [];
      _blockedChannels = [];
      _enabledProviders = Map<String, bool>.from(defaultEnabledProviders);
      _defaultStartTab = startTabFeed;
      _includeShorts = true;
      _hideWatchedInFeed = true;
      _autoCaptionsEnabled = true;
      _buzzSeedEnabled = true;
      _starterBannerDismissed = false;
      _explicitInteractionCount = 0;
    } finally {
      _loaded = true;
    }
  }

  String _normalizeStartTab(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    return normalized == startTabPlayer ? startTabPlayer : startTabFeed;
  }

  List<String> _parseTopics(dynamic raw) {
    final result = <String>[];
    final seen = <String>{};
    Iterable<dynamic> source = const [];
    if (raw is List) {
      source = raw;
    } else if (raw is Map) {
      source = raw.keys;
    }
    for (final entry in source) {
      final clean = entry.toString().trim().toLowerCase();
      if (clean.length >= 2 && seen.add(clean)) {
        result.add(clean);
      }
      if (result.length >= _maxTopicEntries) break;
    }
    return result;
  }

  void _hydrateFromJson(String rawJson) {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final rawBookmarks = decoded['bookmarks'] as List<dynamic>? ?? const [];
    final rawHistory = decoded['history'] as List<dynamic>? ?? const [];
    final rawFavorites =
        decoded['favoriteChannels'] as List<dynamic>? ?? const [];
    final rawBlocked =
        decoded['blockedChannels'] as List<dynamic>? ?? const [];

    _bookmarks = rawBookmarks
        .map((e) => VideoItem.fromJson(e as Map<String, dynamic>)
            .copyWith(isBookmarked: true))
        .toList();

    _history = rawHistory
        .map((e) => VideoItem.fromJson(e as Map<String, dynamic>))
        .toList();

    _favoriteChannels = rawFavorites
        .map((e) => FavoriteChannel.fromJson(e as Map<String, dynamic>))
        .where((c) => c.channelId.isNotEmpty)
        .toList();

    _boostedTopics = _parseTopics(decoded['boostedTopics']);
    _dislikedTopics = _parseTopics(decoded['dislikedTopics']);

    _blockedChannels = rawBlocked
        .map((e) => BlockedChannel.fromJson(e as Map<String, dynamic>))
        .where((c) =>
            c.name.isNotEmpty ||
            (c.channelId != null && c.channelId!.isNotEmpty))
        .toList();

    _enabledProviders = Map<String, bool>.from(defaultEnabledProviders);
    final rawProviders = decoded['enabledProviders'];
    if (rawProviders is Map) {
      for (final entry in rawProviders.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        if (defaultEnabledProviders.containsKey(key) && entry.value is bool) {
          _enabledProviders[key] = entry.value as bool;
        }
      }
    }

    _defaultStartTab = _normalizeStartTab(decoded['defaultStartTab']?.toString());
    _includeShorts = decoded['includeShorts'] as bool? ?? true;
    _hideWatchedInFeed = decoded['hideWatchedInFeed'] as bool? ?? true;
    _autoCaptionsEnabled = decoded['autoCaptionsEnabled'] as bool? ?? true;
    _buzzSeedEnabled = decoded['buzzSeedEnabled'] as bool? ?? true;
    _starterBannerDismissed =
        decoded['starterBannerDismissed'] as bool? ?? false;
    final rawInteractionCount = decoded['explicitInteractionCount'];
    _explicitInteractionCount = rawInteractionCount is num
        ? rawInteractionCount.toInt().clamp(0, 1000000)
        : 0;
  }

  Future<void> _persist() async {
    final serialized = exportToJsonString();
    if (kIsWeb) {
      _webMemorySnapshot = serialized;
    }
    try {
      await platform_storage.writeLibraryJson(serialized);
    } catch (_) {
      if (!kIsWeb) rethrow;
    }
  }

  Future<void> setDefaultStartTab(String tab) async {
    await init();
    final normalized = _normalizeStartTab(tab);
    if (_defaultStartTab == normalized) return;
    _defaultStartTab = normalized;
    await _persist();
  }

  bool isBookmarked(String url) {
    final target = url.trim();
    if (target.isEmpty) return false;
    return _bookmarks.any((v) => v.originalUrl.trim() == target);
  }

  Future<void> addBookmark(VideoItem item) async {
    await init();
    _bookmarks
        .removeWhere((v) => v.originalUrl.trim() == item.originalUrl.trim());
    _bookmarks.insert(0, item.copyWith(isBookmarked: true));
    _explicitInteractionCount++;
    await _persist();
  }

  Future<void> removeBookmark(String url) async {
    await init();
    final target = url.trim();
    _bookmarks.removeWhere((v) => v.originalUrl.trim() == target);
    await _persist();
  }

  Future<void> toggleBookmark(VideoItem item) async {
    await init();
    if (isBookmarked(item.originalUrl)) {
      await removeBookmark(item.originalUrl);
    } else {
      await addBookmark(item);
    }
  }

  bool _matchesChannelFields({
    required VideoPlatform savedPlatform,
    required String? savedChannelId,
    required String savedName,
    required String? savedInstanceHost,
    required VideoPlatform platform,
    String? channelId,
    String? channelName,
    String? instanceHost,
  }) {
    if (savedPlatform != platform) return false;

    final targetHost = instanceHost?.trim().toLowerCase() ?? '';
    final savedHost = savedInstanceHost?.trim().toLowerCase() ?? '';
    if (platform == VideoPlatform.peertube &&
        targetHost.isNotEmpty &&
        savedHost.isNotEmpty &&
        targetHost != savedHost) {
      return false;
    }

    final targetId = channelId?.trim().toLowerCase() ?? '';
    final cleanSavedId = savedChannelId?.trim().toLowerCase() ?? '';
    if (targetId.isNotEmpty &&
        cleanSavedId.isNotEmpty &&
        cleanSavedId == targetId) {
      return true;
    }

    final targetName = channelName?.trim().toLowerCase() ?? '';
    if (targetName.isNotEmpty &&
        savedName.trim().toLowerCase() == targetName) {
      return true;
    }

    return false;
  }

  bool _matchesChannel(
    FavoriteChannel saved, {
    required VideoPlatform platform,
    String? channelId,
    String? channelName,
    String? instanceHost,
  }) {
    return _matchesChannelFields(
      savedPlatform: saved.platform,
      savedChannelId: saved.channelId,
      savedName: saved.name,
      savedInstanceHost: saved.instanceHost,
      platform: platform,
      channelId: channelId,
      channelName: channelName,
      instanceHost: instanceHost,
    );
  }

  bool isFavoriteChannel({
    required VideoPlatform platform,
    String? channelId,
    String? channelName,
    String? instanceHost,
  }) {
    final hasId = channelId != null && channelId.trim().isNotEmpty;
    final hasName = channelName != null && channelName.trim().isNotEmpty;
    if (!hasId && !hasName) return false;

    return _favoriteChannels.any(
      (c) => _matchesChannel(
        c,
        platform: platform,
        channelId: channelId,
        channelName: channelName,
        instanceHost: instanceHost,
      ),
    );
  }

  bool isFavoriteVideo(VideoItem item) {
    return isFavoriteChannel(
      platform: item.source,
      channelId: item.channelId,
      channelName: item.channelName,
      instanceHost: item.instanceHost,
    );
  }

  Future<bool> toggleFavoriteChannel(FavoriteChannel channel) async {
    await init();
    final existingIndex = _favoriteChannels.indexWhere(
      (c) =>
          c.id == channel.id ||
          _matchesChannel(
            c,
            platform: channel.platform,
            channelId: channel.channelId,
            channelName: channel.name,
            instanceHost: channel.instanceHost,
          ),
    );

    if (existingIndex != -1) {
      _favoriteChannels.removeAt(existingIndex);
      await _persist();
      return false;
    }

    // If the user explicitly stars a previously blocked channel, unblock it.
    _blockedChannels.removeWhere(
      (b) => _matchesChannelFields(
        savedPlatform: b.platform,
        savedChannelId: b.channelId,
        savedName: b.name,
        savedInstanceHost: b.instanceHost,
        platform: channel.platform,
        channelId: channel.channelId,
        channelName: channel.name,
        instanceHost: channel.instanceHost,
      ),
    );

    _favoriteChannels.insert(0, channel);
    _explicitInteractionCount++;
    await _persist();
    return true;
  }

  bool isBlockedChannel({
    required VideoPlatform platform,
    String? channelId,
    String? channelName,
    String? instanceHost,
  }) {
    final hasId = channelId != null && channelId.trim().isNotEmpty;
    final hasName = channelName != null && channelName.trim().isNotEmpty;
    if (!hasId && !hasName) return false;

    return _blockedChannels.any(
      (b) => _matchesChannelFields(
        savedPlatform: b.platform,
        savedChannelId: b.channelId,
        savedName: b.name,
        savedInstanceHost: b.instanceHost,
        platform: platform,
        channelId: channelId,
        channelName: channelName,
        instanceHost: instanceHost,
      ),
    );
  }

  bool isBlockedVideo(VideoItem item) {
    return isBlockedChannel(
      platform: item.source,
      channelId: item.channelId,
      channelName: item.channelName,
      instanceHost: item.instanceHost,
    );
  }

  /// Blocks a channel and removes it from starred favoriteChannels.
  Future<void> blockChannel(BlockedChannel channel) async {
    await init();
    _blockedChannels.removeWhere(
      (b) =>
          b.id == channel.id ||
          _matchesChannelFields(
            savedPlatform: b.platform,
            savedChannelId: b.channelId,
            savedName: b.name,
            savedInstanceHost: b.instanceHost,
            platform: channel.platform,
            channelId: channel.channelId,
            channelName: channel.name,
            instanceHost: channel.instanceHost,
          ),
    );
    _blockedChannels.insert(0, channel);

    // Blocking a channel also removes it from starred favoriteChannels.
    _favoriteChannels.removeWhere(
      (f) => _matchesChannel(
        f,
        platform: channel.platform,
        channelId: channel.channelId,
        channelName: channel.name,
        instanceHost: channel.instanceHost,
      ),
    );

    _explicitInteractionCount++;
    await _persist();
  }

  Future<void> blockChannelFromVideo(VideoItem item) async {
    final name = item.channelName.trim().isNotEmpty
        ? item.channelName.trim()
        : (item.channelId?.trim() ?? 'Unknown Channel');
    final blocked = BlockedChannel(
      id: BlockedChannel.buildId(
        platform: item.source,
        channelId: item.channelId,
        name: name,
        instanceHost: item.instanceHost,
      ),
      name: name,
      channelId: item.channelId,
      platform: item.source,
      instanceHost: item.instanceHost,
    );
    await blockChannel(blocked);
  }

  Future<void> unblockChannel(String blockedId) async {
    await init();
    _blockedChannels.removeWhere((b) => b.id == blockedId);
    await _persist();
  }

  Future<void> boostTopics(Iterable<String> topics) async {
    await init();
    var changed = false;
    for (final raw in topics) {
      final clean = raw.trim().toLowerCase();
      if (clean.length < 2) continue;
      _dislikedTopics.remove(clean);
      _boostedTopics.remove(clean);
      _boostedTopics.insert(0, clean);
      changed = true;
    }
    if (!changed) return;
    if (_boostedTopics.length > _maxTopicEntries) {
      _boostedTopics = _boostedTopics.sublist(0, _maxTopicEntries);
    }
    _explicitInteractionCount++;
    await _persist();
  }

  Future<void> removeBoostedTopic(String topic) async {
    await init();
    final clean = topic.trim().toLowerCase();
    if (_boostedTopics.remove(clean)) {
      await _persist();
    }
  }

  Future<void> dislikeTopics(Iterable<String> topics) async {
    await init();
    var changed = false;
    for (final raw in topics) {
      final clean = raw.trim().toLowerCase();
      if (clean.length < 2) continue;
      _boostedTopics.remove(clean);
      _dislikedTopics.remove(clean);
      _dislikedTopics.insert(0, clean);
      changed = true;
    }
    if (!changed) return;
    if (_dislikedTopics.length > _maxTopicEntries) {
      _dislikedTopics = _dislikedTopics.sublist(0, _maxTopicEntries);
    }
    _explicitInteractionCount++;
    await _persist();
  }

  Future<void> removeDislikedTopic(String topic) async {
    await init();
    final clean = topic.trim().toLowerCase();
    if (_dislikedTopics.remove(clean)) {
      await _persist();
    }
  }

  /// Extracts normalized cross-format watch identity keys (canonical video IDs
  /// and normalized URLs) so watched items match reliably across mirror/share
  /// URLs and Feed cards.
  static Set<String> extractCanonicalWatchKeys(VideoItem item) {
    final keys = <String>{};
    final rawUrl = item.originalUrl.trim();
    final cleanUrl = PlayerRouter.extractCleanUrl(rawUrl).trim();
    if (cleanUrl.isNotEmpty) {
      keys.add('url:$cleanUrl');
    }

    // 1. YouTube videoId (case-sensitive 11-char ID)
    final ytId = PlayerRouter.extractYouTubeId(cleanUrl);
    if (ytId != null && ytId.isNotEmpty) {
      keys.add('yt:$ytId');
    } else if (item.source == VideoPlatform.youtube) {
      final rawId = item.id.trim();
      if (rawId.startsWith('yt_') && rawId.length > 3) {
        keys.add('yt:${rawId.substring(3)}');
      } else if (rawId.startsWith('youtube_') && rawId.length > 8) {
        keys.add('yt:${rawId.substring(8)}');
      }
    }

    // 2. Odysee claim
    final odyseeClaim = PlayerRouter.extractOdyseeClaim(cleanUrl);
    if (odyseeClaim != null) {
      final cName = odyseeClaim.claimName.trim().toLowerCase();
      final cId = odyseeClaim.claimId.trim().toLowerCase();
      keys.add('od:$cName:$cId');
      if (cId.length >= 6) {
        keys.add('od_prefix:$cName:${cId.substring(0, 6)}');
      }
    }
    if (item.source == VideoPlatform.odysee &&
        item.id.trim().toLowerCase().startsWith('odysee_')) {
      final claimId = item.id.trim().substring(7).toLowerCase();
      if (claimId.isNotEmpty) {
        keys.add('od_id:$claimId');
      }
    }

    // 3. Internet Archive identifier
    final uri = Uri.tryParse(cleanUrl);
    if (uri != null) {
      final host = uri.host.toLowerCase();
      final segs = uri.pathSegments;
      if ((host == 'archive.org' || host.endsWith('.archive.org')) &&
          segs.length >= 2) {
        if (segs.first == 'details' ||
            segs.first == 'embed' ||
            segs.first == 'download') {
          final iaId = segs[1].trim().toLowerCase();
          if (iaId.isNotEmpty) keys.add('ia:$iaId');
        } else {
          final itemsIdx = segs.indexOf('items');
          if (itemsIdx != -1 && itemsIdx + 1 < segs.length) {
            final iaId = segs[itemsIdx + 1].trim().toLowerCase();
            if (iaId.isNotEmpty) keys.add('ia:$iaId');
          }
        }
      }
    }
    if (item.id.trim().toLowerCase().startsWith('ia_')) {
      final iaId = item.id.trim().substring(3).toLowerCase();
      if (iaId.isNotEmpty) keys.add('ia:$iaId');
    }

    // 4. PeerTube UUID / host+videoId
    final parsedRoute =
        cleanUrl.isNotEmpty ? PlayerRouter.parseUrl(cleanUrl) : null;
    if (parsedRoute != null &&
        parsedRoute.platform == VideoPlatform.peertube &&
        parsedRoute.videoId.trim().isNotEmpty) {
      final ptVid = parsedRoute.videoId.trim().toLowerCase();
      final ptHost = (parsedRoute.instanceHost ?? item.instanceHost ?? '')
          .trim()
          .toLowerCase();
      keys.add('pt_vid:$ptVid');
      if (ptHost.isNotEmpty) {
        keys.add('pt:$ptHost:$ptVid');
      }
    } else if (item.source == VideoPlatform.peertube) {
      final rawId = item.id.trim().toLowerCase();
      final ptHost = (item.instanceHost ?? '').trim().toLowerCase();
      if (ptHost.isNotEmpty && rawId.startsWith('pt_${ptHost}_')) {
        final uuid = rawId.substring('pt_${ptHost}_'.length);
        if (uuid.isNotEmpty) {
          keys.add('pt_vid:$uuid');
          keys.add('pt:$ptHost:$uuid');
        }
      } else if (rawId.isNotEmpty) {
        keys.add('pt_vid:$rawId');
      }
    }

    // 5. Twitch channel / VOD / clip
    if (parsedRoute != null &&
        parsedRoute.platform == VideoPlatform.twitch &&
        parsedRoute.videoId.trim().isNotEmpty) {
      final twType = (parsedRoute.twitchType ?? TwitchRouteType.channel).name;
      keys.add('tw:$twType:${parsedRoute.videoId.trim().toLowerCase()}');
    }

    return keys;
  }

  /// Returns true if [item] matches any watched entry in [history].
  bool isWatchedVideo(VideoItem item) {
    if (_history.isEmpty) return false;
    final targetKeys = extractCanonicalWatchKeys(item);
    if (targetKeys.isEmpty) return false;
    for (final watched in _history) {
      final watchedKeys = extractCanonicalWatchKeys(watched);
      if (watchedKeys.any(targetKeys.contains)) {
        return true;
      }
    }
    return false;
  }

  Future<void> recordWatch(VideoItem item) async {
    await init();
    final incomingKeys = extractCanonicalWatchKeys(item);
    _history.removeWhere((v) {
      if (v.originalUrl.trim() == item.originalUrl.trim()) return true;
      if (incomingKeys.isEmpty) return false;
      return extractCanonicalWatchKeys(v).any(incomingKeys.contains);
    });
    _history.insert(
      0,
      item.copyWith(isBookmarked: isBookmarked(item.originalUrl)),
    );
    if (_history.length > _maxHistoryEntries) {
      _history = _history.sublist(0, _maxHistoryEntries);
    }
    _explicitInteractionCount++;
    await _persist();
  }

  Future<void> clearHistory() async {
    await init();
    _history.clear();
    await _persist();
  }

  String exportToJsonString() {
    final payload = {
      'app': 'usher',
      'schemaVersion': 3,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'defaultStartTab': _defaultStartTab,
      'includeShorts': _includeShorts,
      'hideWatchedInFeed': _hideWatchedInFeed,
      'autoCaptionsEnabled': _autoCaptionsEnabled,
      'buzzSeedEnabled': _buzzSeedEnabled,
      'starterBannerDismissed': _starterBannerDismissed,
      'explicitInteractionCount': _explicitInteractionCount,
      'enabledProviders': _enabledProviders,
      'bookmarks': _bookmarks.map((v) => v.toJson()).toList(),
      'history': _history.map((v) => v.toJson()).toList(),
      'favoriteChannels': _favoriteChannels.map((c) => c.toJson()).toList(),
      'boostedTopics': _boostedTopics,
      'dislikedTopics': _dislikedTopics,
      'blockedChannels': _blockedChannels.map((c) => c.toJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  Future<void> importFromJsonString(
    String rawJson, {
    bool merge = true,
  }) async {
    await init();
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final incomingBookmarks =
        (decoded['bookmarks'] as List<dynamic>? ?? const [])
            .map((e) => VideoItem.fromJson(e as Map<String, dynamic>)
                .copyWith(isBookmarked: true))
            .toList();
    final incomingHistory = (decoded['history'] as List<dynamic>? ?? const [])
        .map((e) => VideoItem.fromJson(e as Map<String, dynamic>))
        .toList();
    final incomingFavorites =
        (decoded['favoriteChannels'] as List<dynamic>? ?? const [])
            .map((e) => FavoriteChannel.fromJson(e as Map<String, dynamic>))
            .where((c) => c.channelId.isNotEmpty)
            .toList();
    final incomingBoosted = _parseTopics(decoded['boostedTopics']);
    final incomingDisliked = _parseTopics(decoded['dislikedTopics']);
    final incomingBlocked =
        (decoded['blockedChannels'] as List<dynamic>? ?? const [])
            .map((e) => BlockedChannel.fromJson(e as Map<String, dynamic>))
            .where((c) =>
                c.name.isNotEmpty ||
                (c.channelId != null && c.channelId!.isNotEmpty))
            .toList();
    final incomingStartTab = decoded['defaultStartTab']?.toString();

    if (incomingStartTab != null && incomingStartTab.trim().isNotEmpty) {
      _defaultStartTab = _normalizeStartTab(incomingStartTab);
    }

    final incomingIncludeShorts = decoded['includeShorts'];
    if (incomingIncludeShorts is bool) {
      _includeShorts = incomingIncludeShorts;
    } else if (!merge) {
      _includeShorts = true;
    }

    final incomingHideWatched = decoded['hideWatchedInFeed'];
    if (incomingHideWatched is bool) {
      _hideWatchedInFeed = incomingHideWatched;
    } else if (!merge) {
      _hideWatchedInFeed = true;
    }

    final incomingAutoCaptions = decoded['autoCaptionsEnabled'];
    if (incomingAutoCaptions is bool) {
      _autoCaptionsEnabled = incomingAutoCaptions;
    } else if (!merge) {
      _autoCaptionsEnabled = true;
    }

    final incomingBuzzSeed = decoded['buzzSeedEnabled'];
    if (incomingBuzzSeed is bool) {
      _buzzSeedEnabled = incomingBuzzSeed;
    } else if (!merge) {
      _buzzSeedEnabled = true;
    }

    final incomingBannerDismissed = decoded['starterBannerDismissed'];
    if (incomingBannerDismissed is bool) {
      _starterBannerDismissed = merge
          ? (_starterBannerDismissed || incomingBannerDismissed)
          : incomingBannerDismissed;
    } else if (!merge) {
      _starterBannerDismissed = false;
    }

    final incomingInteractionCount = decoded['explicitInteractionCount'];
    if (incomingInteractionCount is num) {
      final count = incomingInteractionCount.toInt().clamp(0, 1000000);
      _explicitInteractionCount = merge
          ? (_explicitInteractionCount > count
              ? _explicitInteractionCount
              : count)
          : count;
    } else if (!merge) {
      _explicitInteractionCount = 0;
    }

    final rawIncomingProviders = decoded['enabledProviders'];
    if (rawIncomingProviders is Map) {
      if (!merge) {
        _enabledProviders = Map<String, bool>.from(defaultEnabledProviders);
      }
      for (final entry in rawIncomingProviders.entries) {
        final key = entry.key.toString().trim().toLowerCase();
        if (defaultEnabledProviders.containsKey(key) && entry.value is bool) {
          _enabledProviders[key] = entry.value as bool;
        }
      }
    }

    if (!merge) {
      _bookmarks = incomingBookmarks;
      _history = incomingHistory.take(_maxHistoryEntries).toList();
      _favoriteChannels = incomingFavorites;
      _boostedTopics = incomingBoosted;
      _dislikedTopics = incomingDisliked;
      _blockedChannels = incomingBlocked;
    } else {
      for (final item in incomingBookmarks.reversed) {
        if (!isBookmarked(item.originalUrl)) {
          _bookmarks.insert(0, item);
        }
      }
      for (final item in incomingHistory.reversed) {
        _history.removeWhere(
          (v) => v.originalUrl.trim() == item.originalUrl.trim(),
        );
        _history.insert(0, item);
      }
      if (_history.length > _maxHistoryEntries) {
        _history = _history.sublist(0, _maxHistoryEntries);
      }
      for (final channel in incomingFavorites.reversed) {
        if (!isFavoriteChannel(
          platform: channel.platform,
          channelId: channel.channelId,
          channelName: channel.name,
          instanceHost: channel.instanceHost,
        )) {
          _favoriteChannels.insert(0, channel);
        }
      }
      for (final topic in incomingBoosted.reversed) {
        _dislikedTopics.remove(topic);
        _boostedTopics.remove(topic);
        _boostedTopics.insert(0, topic);
      }
      if (_boostedTopics.length > _maxTopicEntries) {
        _boostedTopics = _boostedTopics.sublist(0, _maxTopicEntries);
      }
      for (final topic in incomingDisliked.reversed) {
        if (!_boostedTopics.contains(topic)) {
          _dislikedTopics.remove(topic);
          _dislikedTopics.insert(0, topic);
        }
      }
      if (_dislikedTopics.length > _maxTopicEntries) {
        _dislikedTopics = _dislikedTopics.sublist(0, _maxTopicEntries);
      }
      for (final blocked in incomingBlocked.reversed) {
        if (!isBlockedChannel(
          platform: blocked.platform,
          channelId: blocked.channelId,
          channelName: blocked.name,
          instanceHost: blocked.instanceHost,
        )) {
          _blockedChannels.insert(0, blocked);
        }
      }
    }

    // Ensure blocked channels are never present in favoriteChannels.
    _favoriteChannels.removeWhere(
      (f) => isBlockedChannel(
        platform: f.platform,
        channelId: f.channelId,
        channelName: f.name,
        instanceHost: f.instanceHost,
      ),
    );

    await _persist();
  }
}
