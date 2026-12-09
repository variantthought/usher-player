// ============================================================================
// TITLE: Usher Missing File 2 of 4 — Unified Video Link Router
// FILE: lib/router/player_router.dart
// SAVE NOTE AS: lib/router/player_router.dart
//
// WHAT THIS FILE IS ABOUT (SUMMARY FOR YOUR NOTEBOOK):
// - Core URL parser and platform router used across Usher.
// - Defines the VideoPlatform enum (youtube, peertube, dailymotion,
//   directStream, unknown) imported by video_item.dart and all UI screens.
// - Automatically inspects incoming links and routes YouTube URLs (standard,
//   youtu.be, and Shorts) to PrivacyYtPlayer while sending PeerTube,
//   Dailymotion, and direct .m3u8/.mp4 links to NativeStreamPlayer.
// ============================================================================
enum VideoPlatform {
  youtube,
  peertube,
  dailymotion,
  directStream,
  unknown,
}

class ParsedVideoRoute {
  final VideoPlatform platform;
  final String originalUrl;
  final String videoId;
  final String? instanceHost;

  const ParsedVideoRoute({
    required this.platform,
    required this.originalUrl,
    required this.videoId,
    this.instanceHost,
  });
}

class PlayerRouter {
  static ParsedVideoRoute parseUrl(String rawInput) {
    final trimmed = rawInput.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme) {
      return ParsedVideoRoute(
        platform: VideoPlatform.unknown,
        originalUrl: trimmed,
        videoId: '',
      );
    }

    final host = uri.host.toLowerCase();

    // 1. YouTube (standard, short, mobile, shorts)
    if (host.contains('youtube.com') || host.contains('youtu.be')) {
      String id = '';
      if (host.contains('youtu.be')) {
        id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '';
      } else if (uri.pathSegments.contains('shorts') &&
          uri.pathSegments.length >= 2) {
        id = uri.pathSegments[1];
      } else {
        id = uri.queryParameters['v'] ?? '';
      }
      return ParsedVideoRoute(
        platform: id.isNotEmpty ? VideoPlatform.youtube : VideoPlatform.unknown,
        originalUrl: trimmed,
        videoId: id,
      );
    }

    // 2. Dailymotion (dailymotion.com/video/<id> or dai.ly/<id>)
    if (host.contains('dailymotion.com') || host.contains('dai.ly')) {
      String id = '';
      if (host.contains('dai.ly')) {
        id = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '';
      } else if (uri.pathSegments.contains('video') &&
          uri.pathSegments.length >= 2) {
        id = uri.pathSegments[1].split('_').first;
      }
      return ParsedVideoRoute(
        platform:
            id.isNotEmpty ? VideoPlatform.dailymotion : VideoPlatform.unknown,
        originalUrl: trimmed,
        videoId: id,
      );
    }

    // 3. Direct HLS/MP4 Stream URL
    if (uri.path.endsWith('.m3u8') || uri.path.endsWith('.mp4')) {
      return ParsedVideoRoute(
        platform: VideoPlatform.directStream,
        originalUrl: trimmed,
        videoId: trimmed,
      );
    }

    // 4. PeerTube Federated Instances (/w/<id> or /videos/watch/<id>)
    if (uri.pathSegments.length >= 2 && uri.pathSegments[0] == 'w') {
      return ParsedVideoRoute(
        platform: VideoPlatform.peertube,
        originalUrl: trimmed,
        videoId: uri.pathSegments[1],
        instanceHost: uri.host,
      );
    }
    if (uri.pathSegments.length >= 3 &&
        uri.pathSegments[0] == 'videos' &&
        uri.pathSegments[1] == 'watch') {
      return ParsedVideoRoute(
        platform: VideoPlatform.peertube,
        originalUrl: trimmed,
        videoId: uri.pathSegments[2],
        instanceHost: uri.host,
      );
    }

    return ParsedVideoRoute(
      platform: VideoPlatform.unknown,
      originalUrl: trimmed,
      videoId: '',
    );
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT MISSING FILE
// SAVE NOTE AS: lib/router/player_router.dart
// NEXT MISSING FILE (3 OF 4): lib/ui/widgets/privacy_yt_player.dart
// Reply "next" when ready for Missing File 3 of 4.
// ============================================================================


