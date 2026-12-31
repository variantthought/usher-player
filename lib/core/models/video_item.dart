import '../../router/player_router.dart';
import '../services/ai_content_detector.dart';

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
  final bool isPossibleAi;

  /// Views when the video was fetched, if the site tells. Not saved.
  final int? viewCount;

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
    this.isPossibleAi = false,
    this.viewCount,
  });

  int get durationSeconds => duration?.inSeconds ?? 0;

  /// Strips raw URLs from video titles for clean card display.
  static String sanitizeTitle(String rawTitle, {String? fallbackChannel}) {
    var cleaned = rawTitle
        .replaceAll(RegExp(r'https?:\/\/\S+', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\bwww\.\S+', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    cleaned = cleaned
        .replaceAll(RegExp(r'^[\|\-–—•:\s]+|[\|\-–—•:\s]+$'), '')
        .trim();
    if (cleaned.isNotEmpty) return cleaned;
    final channel = fallbackChannel?.trim() ?? '';
    return channel.isNotEmpty ? '$channel Video' : 'Untitled Video';
  }

  String get displayTitle =>
      sanitizeTitle(title, fallbackChannel: channelName);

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
    bool? isPossibleAi,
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
      isPossibleAi: isPossibleAi ?? this.isPossibleAi,
      viewCount: viewCount,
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
      'isPossibleAi': isPossibleAi,
    };
  }

  factory VideoItem.fromJson(Map<String, dynamic> json) {
    final sourceName = json['source'] as String? ?? 'unknown';
    final platform = VideoPlatform.values.firstWhere(
      (e) => e.name == sourceName,
      orElse: () => VideoPlatform.unknown,
    );

    final durationRaw = json['durationSeconds'];
    final durationSeconds = durationRaw is num ? durationRaw.round() : null;
    final publishedRaw = json['publishedAt']?.toString();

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
      isPossibleAi: json['isPossibleAi'] as bool? ?? false,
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

    final durationRaw = json['duration'];
    final durationSec = durationRaw is num ? durationRaw.round() : null;
    final publishedRaw = (json['publishedAt'] ??
            json['originallyPublishedAt'] ??
            json['createdAt'])
        ?.toString();
    final rawTags = json['tags'] as List<dynamic>?;
    final parsedTags = rawTags?.map((e) => e.toString()).toList() ?? const [];
    final title = json['name'] as String? ?? 'Untitled PeerTube Video';
    final channelName = (channel?['displayName'] ??
            account?['displayName'] ??
            channel?['name'] ??
            'PeerTube Creator')
        .toString();
    final description =
        (json['description'] ?? json['truncatedDescription']) as String?;

    final possibleAi = AiContentDetector.isPossibleAiMetadata(
      title: title,
      description: description,
      tags: parsedTags,
      peerTubeAiFlag: AiContentDetector.hasPeerTubeAiUsage(json),
    );

    return VideoItem(
      id: uuid,
      title: title,
      channelName: channelName,
      channelId: channel?['uuid']?.toString(),
      source: VideoPlatform.peertube,
      originalUrl:
          (json['url'] as String?) ?? 'https://$instanceHost/w/$uuid',
      streamUrl: resolvedStream,
      thumbnailUrl: fullThumbUrl,
      instanceHost: instanceHost,
      duration: (durationSec != null && durationSec > 0)
          ? Duration(seconds: durationSec)
          : null,
      publishedAt:
          publishedRaw != null ? DateTime.tryParse(publishedRaw) : null,
      description: description,
      tags: parsedTags,
      isPossibleAi: possibleAi,
    );
  }

  factory VideoItem.fromOdyseeJson(Map<String, dynamic> json) {
    final claimName = (json['name'] ?? '').toString().trim();
    final claimId = (json['claim_id'] ?? '').toString().trim();
    final value = json['value'] as Map<String, dynamic>? ?? const {};
    final signingChannel =
        json['signing_channel'] as Map<String, dynamic>? ?? const {};
    final signingChannelValue =
        signingChannel['value'] as Map<String, dynamic>? ?? const {};
    final meta = json['meta'] as Map<String, dynamic>? ?? const {};

    final rawTitle = value['title']?.toString().trim();
    final title = (rawTitle != null && rawTitle.isNotEmpty)
        ? rawTitle
        : (claimName.isNotEmpty ? claimName : 'Untitled Odysee Video');

    final rawChannelTitle = signingChannelValue['title']?.toString().trim();
    final rawChannelHandle = signingChannel['name']?.toString().trim();
    final channelName = (rawChannelTitle != null && rawChannelTitle.isNotEmpty)
        ? rawChannelTitle
        : ((rawChannelHandle != null && rawChannelHandle.isNotEmpty)
            ? rawChannelHandle
            : 'Odysee');

    final rawChannelClaimId = signingChannel['claim_id']?.toString().trim();
    final channelId =
        (rawChannelClaimId != null && rawChannelClaimId.isNotEmpty)
            ? rawChannelClaimId
            : ((rawChannelHandle != null && rawChannelHandle.isNotEmpty)
                ? rawChannelHandle
                : null);

    int? parseEpochSeconds(dynamic raw) {
      if (raw == null) return null;
      if (raw is num) return raw.round();
      final text = raw.toString().trim();
      if (text.isEmpty) return null;
      return int.tryParse(text) ?? double.tryParse(text)?.round();
    }

    final releaseSec = parseEpochSeconds(value['release_time']) ??
        parseEpochSeconds(json['timestamp']) ??
        parseEpochSeconds(meta['creation_timestamp']);
    final publishedAt = (releaseSec != null && releaseSec > 0)
        ? DateTime.fromMillisecondsSinceEpoch(
            releaseSec > 100000000000 ? releaseSec : releaseSec * 1000,
            isUtc: true,
          )
        : null;

    final videoMap = value['video'] as Map<String, dynamic>?;
    final durationSec = parseEpochSeconds(videoMap?['duration']);
    final duration = (durationSec != null && durationSec > 0)
        ? Duration(seconds: durationSec)
        : null;

    final thumbMap = value['thumbnail'] as Map<String, dynamic>?;
    final rawThumb = thumbMap?['url']?.toString().trim();
    final thumbnailUrl =
        (rawThumb != null && rawThumb.isNotEmpty) ? rawThumb : null;

    final rawDescription = value['description']?.toString().trim();
    final description = (rawDescription != null && rawDescription.isNotEmpty)
        ? rawDescription
        : null;

    final rawTags = value['tags'] as List<dynamic>?;
    final parsedTags = rawTags
            ?.map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList() ??
        const <String>[];

    final originalUrl = (claimName.isNotEmpty && claimId.isNotEmpty)
        ? PlayerRouter.buildOdyseeCanonicalUrl(claimName, claimId)
        : '';
    final embedUrl = (claimName.isNotEmpty && claimId.isNotEmpty)
        ? PlayerRouter.buildOdyseeEmbedUrl(claimName, claimId)
        : null;

    final possibleAi = AiContentDetector.isPossibleAiMetadata(
      title: title,
      description: description,
      tags: parsedTags,
    );

    return VideoItem(
      id: claimId.isNotEmpty ? 'odysee_$claimId' : 'odysee_$claimName',
      title: title,
      channelName: channelName,
      channelId: channelId,
      source: VideoPlatform.odysee,
      originalUrl: originalUrl,
      streamUrl: embedUrl,
      thumbnailUrl: thumbnailUrl,
      instanceHost: 'odysee.com',
      duration: duration,
      publishedAt: publishedAt,
      description: description,
      tags: parsedTags,
      isPossibleAi: possibleAi,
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
