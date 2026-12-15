// ============================================================================
// TITLE: Usher Phase 2 Step 4B — Unified VideoItem Data Model
// FILE: lib/core/models/video_item.dart
// SAVE NOTE AS: lib/core/models/video_item.dart
//
// WHAT THIS FILE IS ABOUT (SUMMARY FOR YOUR NOTEBOOK):
// - Central, platform-agnostic data model representing any video across
//   YouTube, PeerTube, Dailymotion, and direct HLS (.m3u8) / MP4 streams.
// - Includes JSON serialization (`toJson` / `fromJson`) for local bookmarks and
//   watch history persistence (`local_library.dart`), plus dedicated API
//   parsers (`fromPeerTubeJson` and `fromDailymotionJson`) that normalize
//   thumbnails, channel metadata, durations, and direct stream URLs.
// - Required by: local_library.dart, peertube_provider.dart,
//   dailymotion_provider.dart, library_screen.dart,
//   subscriptions_feed_screen.dart, and usher_home_shell.dart.
// ============================================================================
import '../../router/player_router.dart';

class VideoItem {
  final String id;
  final String title;
  final String channelName;
  final String? channelId;
  final VideoPlatform source;
  final String originalUrl;
  final String? streamUrl;
  final String? thumbnailUrl;
  final String? instanceHost;
  final Duration? duration;
  final DateTime? publishedAt;
  final String? description;
  final List<String> tags;
  final bool isBookmarked;

  const VideoItem({
    required this.id,
    required this.title,
    required this.channelName,
    this.channelId,
    required this.source,
    required this.originalUrl,
    this.streamUrl,
    this.thumbnailUrl,
    this.instanceHost,
    this.duration,
    this.publishedAt,
    this.description,
    this.tags = const [],
    this.isBookmarked = false,
  });

  VideoItem copyWith({
    String? id,
    String? title,
    String? channelName,
    String? channelId,
    VideoPlatform? source,
    String? originalUrl,
    String? streamUrl,
    String? thumbnailUrl,
    String? instanceHost,
    Duration? duration,
    DateTime? publishedAt,
    String? description,
    List<String>? tags,
    bool? isBookmarked,
  }) {
    return VideoItem(
      id: id ?? this.id,
      title: title ?? this.title,
      channelName: channelName ?? this.channelName,
      channelId: channelId ?? this.channelId,
      source: source ?? this.source,
      originalUrl: originalUrl ?? this.originalUrl,
      streamUrl: streamUrl ?? this.streamUrl,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
      instanceHost: instanceHost ?? this.instanceHost,
      duration: duration ?? this.duration,
      publishedAt: publishedAt ?? this.publishedAt,
      description: description ?? this.description,
      tags: tags ?? this.tags,
      isBookmarked: isBookmarked ?? this.isBookmarked,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'channelName': channelName,
      'channelId': channelId,
      'source': source.name,
      'originalUrl': originalUrl,
      'streamUrl': streamUrl,
      'thumbnailUrl': thumbnailUrl,
      'instanceHost': instanceHost,
      'durationSeconds': duration?.inSeconds,
      'publishedAt': publishedAt?.toIso8601String(),
      'description': description,
      'tags': tags,
      'isBookmarked': isBookmarked,
    };
  }

  factory VideoItem.fromJson(Map<String, dynamic> json) {
    final sourceName = json['source'] as String? ?? 'unknown';
    final platform = VideoPlatform.values.firstWhere(
      (e) => e.name == sourceName,
      orElse: () => VideoPlatform.unknown,
    );

    final durationSeconds = json['durationSeconds'] as int?;
    final publishedRaw = json['publishedAt'] as String?;

    return VideoItem(
      id: json['id'] as String? ?? '',
      title: json['title'] as String? ?? 'Untitled Video',
      channelName: json['channelName'] as String? ?? 'Unknown Channel',
      channelId: json['channelId'] as String?,
      source: platform,
      originalUrl: json['originalUrl'] as String? ?? '',
      streamUrl: json['streamUrl'] as String?,
      thumbnailUrl: json['thumbnailUrl'] as String?,
      instanceHost: json['instanceHost'] as String?,
      duration:
          durationSeconds != null ? Duration(seconds: durationSeconds) : null,
      publishedAt:
          publishedRaw != null ? DateTime.tryParse(publishedRaw) : null,
      description: json['description'] as String?,
      tags: (json['tags'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      isBookmarked: json['isBookmarked'] as bool? ?? false,
    );
  }

  factory VideoItem.fromPeerTubeJson(
    Map<String, dynamic> json, {
    required String instanceHost,
  }) {
    final uuid = (json['uuid'] ?? json['shortUUID'] ?? '').toString();
    final channel = json['channel'] as Map<String, dynamic>?;
    final account = json['account'] as Map<String, dynamic>?;

    final rawThumb =
        (json['thumbnailPath'] ?? json['previewPath']) as String?;
    final fullThumbUrl = (rawThumb != null && rawThumb.isNotEmpty)
        ? (rawThumb.startsWith('http')
            ? rawThumb
            : 'https://$instanceHost$rawThumb')
        : null;

    String? resolvedStream;
    final streamingPlaylists = json['streamingPlaylists'] as List<dynamic>?;
    if (streamingPlaylists != null && streamingPlaylists.isNotEmpty) {
      resolvedStream =
          streamingPlaylists.first['playlistUrl'] as String?;
    }
    if (resolvedStream == null) {
      final files = json['files'] as List<dynamic>?;
      if (files != null && files.isNotEmpty) {
        resolvedStream = files.first['fileUrl'] as String?;
      }
    }

    final durationSec = json['duration'] as int?;
    final publishedRaw = json['publishedAt'] as String?;
    final rawTags = json['tags'] as List<dynamic>?;

    return VideoItem(
      id: uuid,
      title: json['name'] as String? ?? 'Untitled PeerTube Video',
      channelName: (channel?['displayName'] ??
              account?['displayName'] ??
              channel?['name'] ??
              'PeerTube Creator')
          .toString(),
      channelId: channel?['uuid']?.toString(),
      source: VideoPlatform.peertube,
      originalUrl:
          (json['url'] as String?) ?? 'https://$instanceHost/w/$uuid',
      streamUrl: resolvedStream,
      thumbnailUrl: fullThumbUrl,
      instanceHost: instanceHost,
      duration: durationSec != null ? Duration(seconds: durationSec) : null,
      publishedAt:
          publishedRaw != null ? DateTime.tryParse(publishedRaw) : null,
      description: json['description'] as String?,
      tags: rawTags?.map((e) => e.toString()).toList() ?? const [],
    );
  }

  factory VideoItem.fromDailymotionJson(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString();
    final durationSec = json['duration'] as int?;
    final createdTime = json['created_time'] as int?;
    final rawTags = json['tags'] as List<dynamic>?;

    return VideoItem(
      id: id,
      title: json['title'] as String? ?? 'Untitled Dailymotion Video',
      channelName: (json['owner.screenname'] ??
              json['owner.username'] ??
              'Dailymotion Creator')
          .toString(),
      channelId: json['owner']?.toString(),
      source: VideoPlatform.dailymotion,
      originalUrl:
          (json['url'] as String?) ?? 'https://www.dailymotion.com/video/$id',
      thumbnailUrl: (json['thumbnail_720_url'] ??
              json['thumbnail_480_url'] ??
              json['thumbnail_url']) as String?,
      duration: durationSec != null ? Duration(seconds: durationSec) : null,
      publishedAt: createdTime != null
          ? DateTime.fromMillisecondsSinceEpoch(createdTime * 1000, isUtc: true)
          : null,
      description: json['description'] as String?,
      tags: rawTags?.map((e) => e.toString()).toList() ?? const [],
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is VideoItem &&
        other.id == id &&
        other.source == source &&
        other.instanceHost == instanceHost;
  }

  @override
  int get hashCode => Object.hash(id, source, instanceHost);
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS, SUMMARY & VERIFICATION
// SAVE NOTE AS: lib/core/models/video_item.dart
// ABOUT:        Core VideoItem model used across local storage, PeerTube,
//               Dailymotion, and all UI feed/library screens.
// DEPENDENCIES: Imports VideoPlatform from lib/router/player_router.dart.
// VERIFY:       flutter analyze lib/core/models/video_item.dart
// ============================================================================



