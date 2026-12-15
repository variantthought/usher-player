import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../../router/player_router.dart';
import '../models/video_item.dart';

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

class LocalLibrary {
  static const String _fileName = 'usher_local_library.json';
  static const int _maxHistoryEntries = 200;

  List<VideoItem> _bookmarks = [];
  List<VideoItem> _history = [];
  List<FavoriteChannel> _favoriteChannels = [];
  bool _loaded = false;

  List<VideoItem> get bookmarks => List.unmodifiable(_bookmarks);
  List<VideoItem> get history => List.unmodifiable(_history);
  List<FavoriteChannel> get favoriteChannels =>
      List.unmodifiable(_favoriteChannels);

  Future<File> _resolveLibraryFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<void> init() async {
    if (_loaded) return;
    try {
      final file = await _resolveLibraryFile();
      if (await file.exists()) {
        final raw = await file.readAsString();
        if (raw.isNotEmpty) {
          _hydrateFromJson(raw);
        }
      }
    } catch (_) {
      _bookmarks = [];
      _history = [];
      _favoriteChannels = [];
    } finally {
      _loaded = true;
    }
  }

  void _hydrateFromJson(String rawJson) {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final rawBookmarks = decoded['bookmarks'] as List<dynamic>? ?? const [];
    final rawHistory = decoded['history'] as List<dynamic>? ?? const [];
    final rawFavorites =
        decoded['favoriteChannels'] as List<dynamic>? ?? const [];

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
  }

  Future<void> _persist() async {
    final file = await _resolveLibraryFile();
    await file.writeAsString(exportToJsonString(), flush: true);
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

  bool _matchesChannel(
    FavoriteChannel saved, {
    required VideoPlatform platform,
    String? channelId,
    String? channelName,
    String? instanceHost,
  }) {
    if (saved.platform != platform) return false;

    final targetHost = instanceHost?.trim().toLowerCase() ?? '';
    final savedHost = saved.instanceHost?.trim().toLowerCase() ?? '';
    if (platform == VideoPlatform.peertube &&
        targetHost.isNotEmpty &&
        savedHost.isNotEmpty &&
        targetHost != savedHost) {
      return false;
    }

    final targetId = channelId?.trim().toLowerCase() ?? '';
    if (targetId.isNotEmpty && saved.channelId.trim().toLowerCase() == targetId) {
      return true;
    }

    final targetName = channelName?.trim().toLowerCase() ?? '';
    if (targetName.isNotEmpty &&
        saved.name.trim().toLowerCase() == targetName) {
      return true;
    }

    return false;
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

    _favoriteChannels.insert(0, channel);
    await _persist();
    return true;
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
      'schemaVersion': 2,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'bookmarks': _bookmarks.map((v) => v.toJson()).toList(),
      'history': _history.map((v) => v.toJson()).toList(),
      'favoriteChannels': _favoriteChannels.map((c) => c.toJson()).toList(),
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

    if (!merge) {
      _bookmarks = incomingBookmarks;
      _history = incomingHistory.take(_maxHistoryEntries).toList();
      _favoriteChannels = incomingFavorites;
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
    }

    await _persist();
  }
}
