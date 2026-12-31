import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../router/player_router.dart';
import '../services/source_health.dart';
import '../services/word_families.dart';
import '../models/video_item.dart';
import '../services/caption_language.dart';
import 'library_storage_stub.dart'
    if (dart.library.io) 'library_storage_io.dart'
    if (dart.library.js_interop) 'library_storage_web.dart'
    as platform_storage;
import 'library_last_feed.dart';
import 'library_last_position.dart';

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

  /// From version 4, "Hide Watched in Feed" is on by default.
  /// From version 5, Odysee is on by default on the web too.
  static const int _schemaVersion = 5;
  static const int _maxTopicEntries = 50;
  static const int _maxFeedMemoryEntries = 3000;
  static const int _maxRandomSeenEntries = 5000;

  /// The same 3 days as [FeedReasonKind.history] gives its cards.
  static const int _historyDays = 3;
  static const int _maxFeedDays = 10;
  static const int _maxHealthLines = 100;

  /// How long the "All" Feed remembers showing a video. Such a video is not
  /// hidden, it only comes after the ones not shown yet.
  static const Duration feedMemoryWindow = Duration(days: 30);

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

  /// Taps on "Less Like This" per disliked topic. A topic not listed has 1.
  final Map<String, int> _dislikeStrengths = {};
  List<BlockedChannel> _blockedChannels = [];
  Map<String, bool> _enabledProviders = _initialProviders();

  static Map<String, bool> _initialProviders() => Map.of(defaultEnabledProviders);

  /// "Source Health": one line per Feed load in which a source gave nothing,
  /// newest first. Stays on the device and out of the backup.
  List<String> _sourceHealthLog = [];
  bool _odyseeNoticeShown = false;
  String _defaultStartTab = startTabFeed;
  bool _includeShorts = true;
  bool _hideWatchedInFeed = true;
  bool _autoCaptionsEnabled = true;

  /// YouTube has captions of its own, so its choice is kept apart.
  bool _youTubeCaptionsEnabled = true;
  String? _captionLanguageOverride;
  bool _buzzSeedEnabled = true;
  bool _starterBannerDismissed = false;
  int _explicitInteractionCount = 0;

  /// Identity key of each video shown in the "All" Feed, with the time it was
  /// shown (milliseconds since epoch), oldest first.
  final Map<String, int> _feedMemory = {};

  /// Random videos the user has seen in the Feed, by identity key, with the
  /// time. Unlike [_feedMemory] it does not end after 30 days.
  final Map<String, int> _randomSeen = {};

  /// Cards of the user's preferences that he passed by: the number of days he
  /// did, and the last of these days.
  final Map<String, List<int>> _passed = {};

  /// The last days on which the user went through the Feed.
  final List<int> _feedDays = [];

  /// Today. Tests set another one.
  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  /// "Not Today": videos kept out of the Feed on [_notTodayDate] only.
  final Set<String> _notToday = {};
  String _notTodayDate = '';

  /// Videos the user tried and left: played for more than a minute, but less
  /// than half. Newest first.
  List<VideoItem> _notFinished = [];

  /// When a video was last watched or tried, by address (milliseconds).
  final Map<String, int> _playedAt = {};

  /// Feed cards already shown for the topic of a watched video, by address.
  final Map<String, int> _historyCards = {};
  Future<void>? _initFuture;

  /// The saved first page of the last web \"All\" Feed, shown at opening before
  /// the new Feed is ready. Web only; does nothing outside the web.
  final LastFeedStore _lastFeedStore;

  /// The saved play position for each video, in seconds. Web only; does nothing
  /// outside the web.
  final LastPositionStore _lastPositionStore;

  /// Creates the library. When [lastFeedStore] / [lastPositionStore] are omitted
  /// web-only stores are used; tests can inject fake stores.
  LocalLibrary({LastFeedStore? lastFeedStore, LastPositionStore? lastPositionStore})
      : _lastFeedStore = lastFeedStore ?? LastFeedStore(),
        _lastPositionStore = lastPositionStore ?? LastPositionStore();

  List<VideoItem> get bookmarks => List.unmodifiable(_bookmarks);
  List<VideoItem> get history => List.unmodifiable(_history);
  List<FavoriteChannel> get favoriteChannels =>
      List.unmodifiable(_favoriteChannels);
  List<String> get boostedTopics => List.unmodifiable(_boostedTopics);
  List<String> get dislikedTopics => List.unmodifiable(_dislikedTopics);
  int dislikeStrength(String topic) => _dislikeStrengths[topic] ?? 1;
  List<String> get sourceHealthLog => List.unmodifiable(_sourceHealthLog);
  bool get odyseeNoticeShown => _odyseeNoticeShown;
  List<BlockedChannel> get blockedChannels =>
      List.unmodifiable(_blockedChannels);
  Map<String, bool> get enabledProviders =>
      Map<String, bool>.unmodifiable(_enabledProviders);
  String get defaultStartTab => _defaultStartTab;
  bool get includeShorts => _includeShorts;
  bool get hideWatchedInFeed => _hideWatchedInFeed;
  bool get autoCaptionsEnabled => _autoCaptionsEnabled;

  /// Caption language code, or null to follow the device language.
  String? get captionLanguageOverride => _captionLanguageOverride;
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
    if (_autoCaptionsEnabled == enabled && _youTubeCaptionsEnabled == enabled) {
      return;
    }
    _autoCaptionsEnabled = enabled;
    _youTubeCaptionsEnabled = enabled;
    await _persist();
  }

  bool captionsEnabledFor({required bool youTube}) =>
      youTube ? _youTubeCaptionsEnabled : _autoCaptionsEnabled;

  /// The player's CC button: changes YouTube or all other sources.
  Future<void> setCaptionsEnabledFor(
    bool enabled, {
    required bool youTube,
  }) async {
    await init();
    if (captionsEnabledFor(youTube: youTube) == enabled) return;
    if (youTube) {
      _youTubeCaptionsEnabled = enabled;
    } else {
      _autoCaptionsEnabled = enabled;
    }
    await _persist();
  }

  Future<void> setCaptionLanguageOverride(String? languageCode) async {
    await init();
    final normalized = normalizeCaptionLanguage(languageCode);
    if (_captionLanguageOverride == normalized) return;
    _captionLanguageOverride = normalized;
    await _persist();
  }

  Future<void> setBuzzSeedEnabled(bool enabled) async {
    await init();
    if (_buzzSeedEnabled == enabled) return;
    _buzzSeedEnabled = enabled;
    await _persist();
  }

  Future<void> addSourceHealth(List<String> lines) async {
    if (lines.isEmpty) return;
    await init();
    _sourceHealthLog =
        [...lines, ..._sourceHealthLog].take(_maxHealthLines).toList();
    await _persist();
  }

  Future<void> clearSourceHealth() async {
    await init();
    _sourceHealthLog = [];
    await _persist();
  }

  Future<void> markOdyseeNoticeShown() async {
    await init();
    if (_odyseeNoticeShown) return;
    _odyseeNoticeShown = true;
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

  Future<void> init() => _initFuture ??= _load();

  Future<void> _load() async {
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
      _dislikeStrengths.clear();
      _blockedChannels = [];
      _enabledProviders = _initialProviders();
      _defaultStartTab = startTabFeed;
      _includeShorts = true;
      _hideWatchedInFeed = true;
      _autoCaptionsEnabled = true;
      _youTubeCaptionsEnabled = true;
      _captionLanguageOverride = null;
      _buzzSeedEnabled = true;
      _starterBannerDismissed = false;
      _explicitInteractionCount = 0;
      _feedMemory.clear();
      _randomSeen.clear();
      _passed.clear();
      _feedDays.clear();
      _notToday.clear();
      _notFinished = [];
      _playedAt.clear();
      _historyCards.clear();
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

  static Map<String, int> _parseNumbers(dynamic raw) => {
        if (raw is Map)
          for (final entry in raw.entries)
            if (entry.value is num)
              entry.key.toString(): (entry.value as num).toInt(),
      };

  Map<String, int> _parseStrengths(dynamic raw) => {
        if (raw is Map)
          for (final entry in raw.entries)
            if (entry.value is num)
              entry.key.toString().trim().toLowerCase(): (entry.value as num)
                  .toInt()
                  .clamp(1, DislikedFamilies.maxStrength),
      };

  /// The saved "Hide Watched in Feed" choice, or null when there is none.
  /// Before version 4 the switch was off by default, so an "off" saved then
  /// does not count as the user's choice.
  static bool? _savedHideWatched(Map<String, dynamic> saved) {
    final hide = saved['hideWatchedInFeed'];
    if (hide is! bool) return null;
    final version = saved['schemaVersion'];
    final isOldDefault = !hide && (version is! num || version < 4);
    return isOldDefault ? null : hide;
  }

  /// The saved switches of the video sources. Before version 5, Odysee was off
  /// by default on the hosted web player, so an "off" saved there does not
  /// count as the user's choice.
  @visibleForTesting
  static Map<String, bool> savedProviders(
    Map<dynamic, dynamic> providers,
    Map<String, dynamic> saved, {
    bool? onWeb,
  }) {
    final version = saved['schemaVersion'];
    final hasOldDefault =
        (onWeb ?? isHostedWeb) && (version is! num || version < 5);
    return {
      for (final entry in providers.entries)
        if (entry.key.toString().trim().toLowerCase() case final key
            when defaultEnabledProviders.containsKey(key) &&
                entry.value is bool)
          key: entry.value as bool || (key == 'odysee' && hasOldDefault),
    };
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
    _dislikeStrengths
      ..clear()
      ..addAll(_parseStrengths(decoded['dislikeStrengths']));

    _blockedChannels = rawBlocked
        .map((e) => BlockedChannel.fromJson(e as Map<String, dynamic>))
        .where((c) =>
            c.name.isNotEmpty ||
            (c.channelId != null && c.channelId!.isNotEmpty))
        .toList();

    _enabledProviders = _initialProviders();
    final rawProviders = decoded['enabledProviders'];
    if (rawProviders is Map) {
      _enabledProviders.addAll(savedProviders(rawProviders, decoded));
    }
    _sourceHealthLog = [
      for (final line in decoded['sourceHealth'] as List<dynamic>? ?? const [])
        line.toString(),
    ];
    _odyseeNoticeShown = decoded['odyseeNoticeShown'] as bool? ?? false;
    _defaultStartTab = _normalizeStartTab(decoded['defaultStartTab']?.toString());
    _includeShorts = decoded['includeShorts'] as bool? ?? true;
    _hideWatchedInFeed = _savedHideWatched(decoded) ?? true;
    _autoCaptionsEnabled = decoded['autoCaptionsEnabled'] as bool? ?? true;
    _youTubeCaptionsEnabled =
        decoded['youTubeCaptionsEnabled'] as bool? ?? _autoCaptionsEnabled;
    _captionLanguageOverride = normalizeCaptionLanguage(
      decoded['captionLanguageOverride']?.toString(),
    );
    _buzzSeedEnabled = decoded['buzzSeedEnabled'] as bool? ?? true;
    _starterBannerDismissed =
        decoded['starterBannerDismissed'] as bool? ?? false;
    final rawInteractionCount = decoded['explicitInteractionCount'];
    _explicitInteractionCount = rawInteractionCount is num
        ? rawInteractionCount.toInt().clamp(0, 1000000)
        : 0;

    _notToday.clear();
    final rawNotToday = decoded['notToday'];
    if (rawNotToday is Map && rawNotToday['videos'] is List) {
      _notTodayDate = rawNotToday['date']?.toString() ?? '';
      _notToday.addAll(
        (rawNotToday['videos'] as List).map((key) => key.toString()),
      );
    }

    _notFinished = [
      for (final raw in decoded['notFinished'] as List<dynamic>? ?? const [])
        VideoItem.fromJson(raw as Map<String, dynamic>),
    ];
    _playedAt
      ..clear()
      ..addAll(_parseNumbers(decoded['playedAt']));
    _historyCards
      ..clear()
      ..addAll(_parseNumbers(decoded['historyCards']));

    _feedMemory.clear();
    final rawFeedMemory = decoded['feedMemory'];
    if (rawFeedMemory is Map) {
      for (final entry in rawFeedMemory.entries) {
        final shownAt = entry.value;
        if (shownAt is num) {
          _feedMemory[entry.key.toString()] = shownAt.toInt();
        }
      }
    }

    // Saved by a version without this memory: what the Feed still knows.
    _randomSeen
      ..clear()
      ..addAll(
        decoded.containsKey('randomSeen')
            ? _parseNumbers(decoded['randomSeen'])
            : _feedMemory,
      );

    _passed.clear();
    final rawPassed = decoded['passed'];
    if (rawPassed is Map) {
      for (final MapEntry(:key, :value) in rawPassed.entries) {
        if (value case [final num days, final num last]) {
          _passed[key.toString()] = [days.toInt(), last.toInt()];
        }
      }
    }
    final rawDays = decoded['feedDays'];
    _feedDays
      ..clear()
      ..addAll([
        if (rawDays is List)
          for (final day in rawDays)
            if (day is num) day.toInt(),
      ]);
  }

  Future<void> _persist() async {
    final serialized = _serialize(includeFeedMemory: true);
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
    // Liking a family's words again ends its "Less Like This".
    final boostedWords = WordFamily.wordsOf(topics.join(' '));
    _dislikedTopics.removeWhere(
      (t) => t.contains(' ') && WordFamily(t).matches(boostedWords),
    );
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

  /// "Less Like This": lowers the word family made of [words]. When it shares at
  /// least two words with a family already lowered, that one is lowered further.
  Future<void> dislikeFamily(Iterable<String> words) async {
    await init();
    final topic = words
        .map((w) => w.trim().toLowerCase())
        .where((w) => w.length >= 2)
        .toSet()
        .join(' ');
    if (topic.isEmpty) return;
    final family = WordFamily(topic);

    final known = _dislikedTopics
        .where((t) =>
            t == topic || (t.contains(' ') && WordFamily(t).matches(family.words)))
        .firstOrNull;
    final saved = known ?? topic;
    if (known != null) {
      final strength = dislikeStrength(known) + 1;
      _dislikeStrengths[known] = strength > DislikedFamilies.maxStrength
          ? DislikedFamilies.maxStrength
          : strength;
    } else {
      _dislikeStrengths.remove(topic);
    }
    _dislikedTopics.remove(saved);
    _dislikedTopics.insert(0, saved);
    if (_dislikedTopics.length > _maxTopicEntries) {
      _dislikedTopics = _dislikedTopics.sublist(0, _maxTopicEntries);
    }

    // End "More My Kind" for the family, but not for one shared word.
    final boostedWords = WordFamily.wordsOf(_boostedTopics.join(' '));
    if (family.matches(boostedWords)) {
      _boostedTopics.removeWhere(
        (t) => WordFamily.wordsOf(t).every(family.words.contains),
      );
    }

    _explicitInteractionCount++;
    await _persist();
  }

  Future<void> removeDislikedTopic(String topic) async {
    await init();
    final clean = topic.trim().toLowerCase();
    if (_dislikedTopics.remove(clean)) {
      _dislikeStrengths.remove(clean);
      await _persist();
    }
  }

  /// Identity keys for [item], so one video matches across its URL variants
  /// (for example youtu.be and watch?v= links). Twitch channels have no keys:
  /// watching one live stream must not hide the channel's later streams.
  static Set<String> watchKeysFor(VideoItem item) {
    final keys = <String>{};
    for (final raw in [item.originalUrl, item.streamUrl ?? '']) {
      final route = PlayerRouter.parseUrl(raw);
      final url = route.originalUrl;
      if (url.isEmpty) continue;
      if (route.platform == VideoPlatform.twitch &&
          route.twitchType == TwitchRouteType.channel) {
        return const <String>{};
      }

      keys.add('url:$url');
      final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
      final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
      if (route.platform == VideoPlatform.youtube) {
        keys.add('youtube:${route.videoId}');
      } else if (route.platform == VideoPlatform.peertube) {
        keys.add('peertube:$host:${route.videoId}');
      } else if ((host == 'archive.org' || host.endsWith('.archive.org')) &&
          segments.length >= 2 &&
          const {'details', 'embed', 'download'}.contains(segments.first)) {
        keys.add('archive:${segments[1]}');
      }
    }
    return keys;
  }

  /// Identity keys of every watched video in [history], and of those the user
  /// tried and left.
  Set<String> get watchedKeys => {
        for (final item in history.followedBy(_notFinished))
          ...watchKeysFor(item),
      };

  bool isNotFinished(VideoItem item) => _notFinished
      .any((v) => v.originalUrl.trim() == item.originalUrl.trim());

  /// Watched videos and those tried and left, the latest first.
  List<VideoItem> get historyWithNotFinished {
    final watched = [...history];
    for (final item in _notFinished.reversed) {
      final at = _playedAt[item.originalUrl.trim()] ?? 0;
      final place = watched.indexWhere(
        (v) => (_playedAt[v.originalUrl.trim()] ?? 0) <= at,
      );
      watched.insert(place < 0 ? watched.length : place, item);
    }
    return watched;
  }

  /// Whether [item] was watched in the last 24 hours, when its topic may still
  /// bring cards.
  bool wasWatchedToday(VideoItem item, {DateTime? now}) {
    final at = _playedAt[item.originalUrl.trim()];
    if (at == null) return false;
    final age = (now ?? DateTime.now()).millisecondsSinceEpoch - at;
    return age < const Duration(hours: 24).inMilliseconds;
  }

  /// Whether the topic of a watched video may still bring cards: for 24 hours,
  /// then until the user has gone through the Feed on [_historyDays] other
  /// days. Days without Usher do not count.
  bool isHistoryOpen(VideoItem item) {
    if (wasWatchedToday(item, now: clock())) return true;
    final at = _playedAt[item.originalUrl.trim()];
    if (at == null || _feedDays.isEmpty) return false;
    final watched = _dayOf(DateTime.fromMillisecondsSinceEpoch(at));
    if (watched < _feedDays.first) return false;
    final today = _dayOf(clock());
    return _feedDays.where((d) => d > watched && d < today).length <
        _historyDays;
  }

  /// Cards already shown for a history topic. A newly watched video on the
  /// same topic starts again at 0.
  int historyCardsShown(Set<String> watchedUrls) => watchedUrls.isEmpty
      ? 0
      : watchedUrls
          .map((url) => _historyCards[url.trim()] ?? 0)
          .reduce((a, b) => a < b ? a : b);

  /// Counts a card shown for a history topic. Saved with [saveFeedMemory].
  void markHistoryCardShown(Set<String> watchedUrls) {
    for (final url in watchedUrls) {
      _historyCards.update(url.trim(), (n) => n + 1, ifAbsent: () => 1);
    }
  }

  /// Keeps a video the user played for more than a minute and left. It says
  /// nothing about the user's tastes.
  Future<void> recordNotFinished(VideoItem item) async {
    await init();
    final url = item.originalUrl.trim();
    _playedAt[url] = DateTime.now().millisecondsSinceEpoch;
    if (!history.any((v) => v.originalUrl.trim() == url)) {
      _notFinished
        ..removeWhere((v) => v.originalUrl.trim() == url)
        ..insert(0, item);
      if (_notFinished.length > _maxHistoryEntries) {
        _notFinished = _notFinished.sublist(0, _maxHistoryEntries);
      }
    }
    await _persist();
  }

  Future<void> recordWatch(VideoItem item) async {
    await init();
    _history
        .removeWhere((v) => v.originalUrl.trim() == item.originalUrl.trim());
    _history.insert(
      0,
      item.copyWith(isBookmarked: isBookmarked(item.originalUrl)),
    );
    if (_history.length > _maxHistoryEntries) {
      _history = _history.sublist(0, _maxHistoryEntries);
    }
    final url = item.originalUrl.trim();
    _notFinished.removeWhere((v) => v.originalUrl.trim() == url);
    _playedAt[url] = DateTime.now().millisecondsSinceEpoch;
    _historyCards.remove(url);
    final kept = {
      for (final v in _history.followedBy(_notFinished)) v.originalUrl.trim(),
    };
    _playedAt.removeWhere((key, _) => !kept.contains(key));
    _historyCards.removeWhere((key, _) => !kept.contains(key));
    _explicitInteractionCount++;
    await _persist();
  }

  /// Clears the watch history and the Feed's memory of shown videos.
  Future<void> clearHistory() async {
    await init();
    _history.clear();
    _notFinished = [];
    _playedAt.clear();
    _historyCards.clear();
    _feedMemory.clear();
    _randomSeen.clear();
    _passed.clear();
    _feedDays.clear();
    await clearLastFeed();
    await clearLastPosition();
    await _persist();
  }

  bool _isRecentlyShown(int? shownAt, DateTime now) =>
      shownAt != null &&
      now.millisecondsSinceEpoch - shownAt < feedMemoryWindow.inMilliseconds;

  /// When the "All" Feed last showed the video with these identity [keys]
  /// (milliseconds since epoch), or null if not within [feedMemoryWindow].
  int? lastShownInFeed(Set<String> keys, {DateTime? now}) {
    if (_feedMemory.isEmpty) return null;
    final time = now ?? DateTime.now();
    int? last;
    for (final key in keys) {
      final shownAt = _feedMemory[key];
      if (!_isRecentlyShown(shownAt, time)) continue;
      if (last == null || shownAt! > last) last = shownAt;
    }
    return last;
  }

  /// When the user saw this video as a random one, or any card of the "All"
  /// Feed in [feedMemoryWindow]. Null when neither.
  int? randomSeenAt(Set<String> keys, {DateTime? now}) {
    var last = lastShownInFeed(keys, now: now);
    for (final key in keys) {
      final seenAt = _randomSeen[key];
      if (seenAt != null && (last == null || seenAt > last)) last = seenAt;
    }
    return last;
  }

  /// Remembers that the user saw a random video, so that it does not come
  /// back. Saved with [saveFeedMemory].
  void markRandomSeen(Set<String> keys, {DateTime? now}) {
    final time = (now ?? DateTime.now()).millisecondsSinceEpoch;
    // A video ID covers all URL variants, so URLs are kept only without one.
    final ids = keys.where((k) => !k.startsWith('url:')).toList();
    for (final key in ids.isEmpty ? keys : ids) {
      _randomSeen.remove(key);
      _randomSeen[key] = time;
    }
  }

  /// The number of the day in the user's own time.
  static int _dayOf(DateTime time) =>
      DateTime.utc(time.year, time.month, time.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  List<int>? _passedEntry(Set<String> keys) {
    List<int>? found;
    for (final key in keys) {
      final entry = _passed[key];
      if (entry != null && (found == null || entry[0] > found[0])) {
        found = entry;
      }
    }
    return found;
  }

  void _setPassed(Set<String> keys, List<int> entry) {
    // A video ID covers all URL variants, so URLs are kept only without one.
    final ids = keys.where((k) => !k.startsWith('url:')).toList();
    for (final key in ids.isEmpty ? keys : ids) {
      // Again at the end: the oldest are the first to be forgotten.
      _passed.remove(key);
      _passed[key] = entry;
    }
  }

  /// The user saw this card of his preferences and scrolled on. Several times
  /// on one day count once. Saved with [saveFeedMemory].
  void markPassed(Set<String> keys) {
    if (keys.isEmpty) return;
    final today = _dayOf(clock());
    if (_feedDays.isEmpty || _feedDays.last < today) {
      _feedDays.add(today);
      if (_feedDays.length > _maxFeedDays) _feedDays.removeAt(0);
    }
    final entry = _passedEntry(keys);
    // Later than today: the clock went back, as when he travels west.
    if (entry != null && entry[0] > 0 && entry[1] >= today) return;
    _setPassed(keys, [(entry?[0] ?? 0) + 1, today]);
  }

  /// Whether this card has had its [days] and makes room for another. It keeps
  /// its place until the end of the last day.
  bool hasMadeRoom(Set<String> keys, int? days) {
    if (days == null || _passed.isEmpty) return false;
    final entry = _passedEntry(keys);
    if (entry == null) return false;
    final isToday = entry[1] >= _dayOf(clock());
    return entry[0] - (isToday && entry[0] > 0 ? 1 : 0) >= days;
  }

  /// The user chose this video after all, so its days start again.
  void forgetPassed(Set<String> keys) {
    if (_passedEntry(keys) == null) return;
    keys.forEach(_passed.remove);
    _setPassed(keys, [0, _dayOf(clock())]);
  }

  /// Remembers a card given for a history topic, which gives 2 in all. False
  /// when it was already given.
  bool noteHistoryCard(Set<String> keys) {
    if (_passedEntry(keys) != null) return false;
    _setPassed(keys, [0, _dayOf(clock())]);
    return true;
  }

  /// Whether this card had a place in an earlier Feed as a preference.
  bool wasGiven(Set<String> keys) => _passedEntry(keys) != null;

  bool wasShownInFeed(Set<String> keys, {DateTime? now}) =>
      lastShownInFeed(keys, now: now) != null;

  /// Remembers a shown video by its identity [keys]. Returns false when it was
  /// already remembered, at [since] or later when given. Call [saveFeedMemory]
  /// to keep it across restarts.
  bool markShownInFeed(Set<String> keys, {DateTime? now, DateTime? since}) {
    final time = now ?? DateTime.now();
    if (keys.isEmpty) return false;
    final last = lastShownInFeed(keys, now: time);
    if (last != null &&
        (since == null || last >= since.millisecondsSinceEpoch)) {
      return false;
    }
    // A video ID covers all URL variants, so URLs are kept only without one.
    final ids = keys.where((k) => !k.startsWith('url:')).toList();
    for (final key in ids.isEmpty ? keys : ids) {
      _feedMemory.remove(key);
      _feedMemory[key] = time.millisecondsSinceEpoch;
    }
    return true;
  }

  static String _dateOf(DateTime time) =>
      '${time.year}-${time.month}-${time.day}';

  /// Identity keys of the videos the user does not want in the Feed today.
  Set<String> notTodayKeys({DateTime? now}) =>
      _notTodayDate == _dateOf(now ?? DateTime.now())
          ? _notToday
          : const <String>{};

  /// Keeps the video with these identity [keys] out of the Feed until
  /// tomorrow. Says nothing about the user's tastes.
  Future<void> hideForToday(Set<String> keys, {DateTime? now}) async {
    await init();
    final today = _dateOf(now ?? DateTime.now());
    if (_notTodayDate != today) {
      _notToday.clear();
      _notTodayDate = today;
    }
    _notToday.addAll(keys);
    // Tomorrow it comes back as a video not shown yet.
    keys.forEach(_feedMemory.remove);
    await _persist();
  }

  Future<void> undoHideForToday(Set<String> keys) async {
    await init();
    _notToday.removeAll(keys);
    await _persist();
  }

  Future<void> saveFeedMemory() async {
    await init();
    final now = DateTime.now();
    _feedMemory.removeWhere((_, shownAt) => !_isRecentlyShown(shownAt, now));
    final excess = _feedMemory.length - _maxFeedMemoryEntries;
    if (excess > 0) {
      _feedMemory.keys.take(excess).toList().forEach(_feedMemory.remove);
    }
    final oldRandom = _randomSeen.length - _maxRandomSeenEntries;
    if (oldRandom > 0) {
      _randomSeen.keys.take(oldRandom).toList().forEach(_randomSeen.remove);
    }
    final oldPassed = _passed.length - _maxRandomSeenEntries;
    if (oldPassed > 0) {
      _passed.keys.take(oldPassed).toList().forEach(_passed.remove);
    }
    await _persist();
  }

  /// The saved first page of the last web \"All\" Feed, shown at opening before
  /// the new Feed is ready. Null when nothing was saved or the data is damaged.
  Future<LastFeedData?> readLastFeed() => _lastFeedStore.readLastFeed();

  /// Saves the first page of the \"All\" Feed each time a new one is ready.
  Future<void> writeLastFeed(LastFeedData data) =>
      _lastFeedStore.writeLastFeed(data);

  /// Erases the saved feed, used by clearHistory and a backup import.
  Future<void> clearLastFeed() => _lastFeedStore.clearLastFeed();

  /// The saved play position in seconds for [url], or null when none.
  Future<int?> readPosition(String url) => _lastPositionStore.readPosition(url);

  /// Saves the play position in seconds for [url], keeping at most 100 videos.
  Future<void> writePosition(String url, int seconds) =>
      _lastPositionStore.writePosition(url, seconds);

  /// Erases the saved position for [url] (video finished or watched to 95%).
  Future<void> erasePosition(String url) => _lastPositionStore.erasePosition(url);

  /// Erases every saved position (used by clearHistory and backup import).
  Future<void> clearLastPosition() => _lastPositionStore.clearAll();

  /// The user's backup. Leaves out the Feed's memory of shown videos.
  String exportToJsonString() => _serialize(includeFeedMemory: false);

  String _serialize({required bool includeFeedMemory}) {
    final payload = {
      'app': 'usher',
      'schemaVersion': _schemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'defaultStartTab': _defaultStartTab,
      'includeShorts': _includeShorts,
      'hideWatchedInFeed': _hideWatchedInFeed,
      'autoCaptionsEnabled': _autoCaptionsEnabled,
      'youTubeCaptionsEnabled': _youTubeCaptionsEnabled,
      'captionLanguageOverride': _captionLanguageOverride,
      'buzzSeedEnabled': _buzzSeedEnabled,
      'starterBannerDismissed': _starterBannerDismissed,
      'explicitInteractionCount': _explicitInteractionCount,
      'enabledProviders': _enabledProviders,
      'bookmarks': _bookmarks.map((v) => v.toJson()).toList(),
      'history': _history.map((v) => v.toJson()).toList(),
      'notFinished': _notFinished.map((v) => v.toJson()).toList(),
      'favoriteChannels': _favoriteChannels.map((c) => c.toJson()).toList(),
      'boostedTopics': _boostedTopics,
      'dislikedTopics': _dislikedTopics,
      'dislikeStrengths': {
        for (final topic in _dislikedTopics)
          if (dislikeStrength(topic) > 1) topic: dislikeStrength(topic),
      },
      'blockedChannels': _blockedChannels.map((c) => c.toJson()).toList(),
      if (includeFeedMemory) ...{
        'feedMemory': _feedMemory,
        'randomSeen': _randomSeen,
        'passed': _passed,
        'feedDays': _feedDays,
        'playedAt': _playedAt,
        'historyCards': _historyCards,
        if (_notToday.isNotEmpty)
          'notToday': {'date': _notTodayDate, 'videos': _notToday.toList()},
        'sourceHealth': _sourceHealthLog,
        'odyseeNoticeShown': _odyseeNoticeShown,
      },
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

    final incomingHideWatched = _savedHideWatched(decoded);
    if (incomingHideWatched != null) {
      _hideWatchedInFeed = incomingHideWatched;
    } else if (!merge) {
      _hideWatchedInFeed = true;
    }

    final incomingAutoCaptions = decoded['autoCaptionsEnabled'];
    if (incomingAutoCaptions is bool) {
      _autoCaptionsEnabled = incomingAutoCaptions;
      _youTubeCaptionsEnabled =
          decoded['youTubeCaptionsEnabled'] as bool? ?? incomingAutoCaptions;
    } else if (!merge) {
      _autoCaptionsEnabled = true;
      _youTubeCaptionsEnabled = true;
    }

    if (!merge || decoded.containsKey('captionLanguageOverride')) {
      _captionLanguageOverride = normalizeCaptionLanguage(
        decoded['captionLanguageOverride']?.toString(),
      );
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
        _enabledProviders = _initialProviders();
      }
      _enabledProviders.addAll(savedProviders(rawIncomingProviders, decoded));
    }

    if (!merge) _dislikeStrengths.clear();
    _parseStrengths(decoded['dislikeStrengths']).forEach((topic, strength) {
      if (strength > dislikeStrength(topic)) {
        _dislikeStrengths[topic] = strength;
      }
    });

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

    await clearLastFeed();
    await clearLastPosition();
    await _persist();
  }
}
