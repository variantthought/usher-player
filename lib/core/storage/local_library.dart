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
import '../services/feed_reason.dart';
import 'feed_records.dart';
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

  static const int _maxHealthLines = 100;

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

  /// What the Feed remembers of each video, watched subject and channel.
  final FeedRecords records = FeedRecords();

  /// The time now. Tests set another one.
  DateTime Function() clock = DateTime.now;

  /// Videos the user tried and left: played for more than a minute, but less
  /// than half. Newest first.
  List<VideoItem> _notFinished = [];

  /// When a video was last watched or tried, by address (milliseconds).
  final Map<String, int> _playedAt = {};

  Future<void>? _initFuture;

  /// The cards that wait for the next opening of the Feed.
  Future<List<FeedCard>> readLastFeed() => _lastFeedStore.readLastFeed();

  Future<void> writeLastFeed(List<FeedCard> cards) =>
      _lastFeedStore.writeLastFeed(cards);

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
        'feedRecords': records.toJson(),
        'playedAt': _playedAt,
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

    _markWatched();
    await clearLastFeed();
    await clearLastPosition();
    await _persist();
  }
}
