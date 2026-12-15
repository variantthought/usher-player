// ============================================================================
// FILE: lib/router/player_router.dart
// NOTE: Clean URL & ID Router:
//       1. Extracts the first clean https:// or http:// URL from multi-line
//          mobile share text and strips trailing punctuation.
//       2. Strips tracking query parameters (?si=, ?is=, ?feature=, etc.)
//          and normalizes watch?v=, youtu.be/, /shorts/, and /live/ into a
//          clean 11-character YouTube videoId.
//       3. Preserves PeerTube (/w/<id>, /videos/watch/<id>) and direct
//          .m3u8/.mp4/.webm/.mpd stream routing.
// ============================================================================
enum VideoPlatform {
  youtube,
  peertube,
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
  static String extractCleanUrl(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return '';

    final match = RegExp(r'https?:\/\/[^\s<>"{}|\\^`\[\]]+').firstMatch(trimmed);
    if (match == null) return trimmed;

    var url = match.group(0)!;
    // Strip trailing punctuation often attached by messaging/share text
    url = url.replaceAll(RegExp(r'[.,;:!?)\]]+$'), '');
    return url;
  }

  static String? extractYouTubeId(String rawInput) {
    final cleanUrl = extractCleanUrl(rawInput);
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null) return null;

    final host = uri.host.toLowerCase();
    String? candidate;

    if (host == 'youtu.be' || host.endsWith('.youtu.be')) {
      if (uri.pathSegments.isNotEmpty) {
        candidate = uri.pathSegments.first;
      }
    } else if (host.contains('youtube.com') || host.contains('youtube-nocookie.com')) {
      if (uri.pathSegments.contains('watch') || uri.queryParameters.containsKey('v')) {
        candidate = uri.queryParameters['v'];
      } else if (uri.pathSegments.length >= 2 &&
          (uri.pathSegments.first == 'shorts' ||
              uri.pathSegments.first == 'live' ||
              uri.pathSegments.first == 'embed' ||
              uri.pathSegments.first == 'v')) {
        candidate = uri.pathSegments[1];
      }
    }

    if (candidate == null || candidate.isEmpty) return null;
    // Strip any accidental query/fragment remnants
    candidate = candidate.split('?').first.split('&').first.split('#').first.trim();
    return candidate.isNotEmpty ? candidate : null;
  }

  static ParsedVideoRoute parseUrl(String rawInput) {
    final cleanUrl = extractCleanUrl(rawInput);
    final uri = Uri.tryParse(cleanUrl);

    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return ParsedVideoRoute(
        platform: VideoPlatform.unknown,
        originalUrl: cleanUrl,
        videoId: '',
      );
    }

    final host = uri.host.toLowerCase();

    // 1. YouTube (watch?v=, youtu.be/, /shorts/, /live/, /embed/)
    if (host == 'youtu.be' ||
        host.endsWith('.youtu.be') ||
        host.contains('youtube.com') ||
        host.contains('youtube-nocookie.com')) {
      final ytId = extractYouTubeId(cleanUrl);
      if (ytId != null && ytId.isNotEmpty) {
        return ParsedVideoRoute(
          platform: VideoPlatform.youtube,
          originalUrl: cleanUrl,
          videoId: ytId,
        );
      }
      return ParsedVideoRoute(
        platform: VideoPlatform.unknown,
        originalUrl: cleanUrl,
        videoId: '',
      );
    }

    // 2. Direct HLS (.m3u8) or MP4/WebM streams
    final lowerPath = uri.path.toLowerCase();
    if (lowerPath.endsWith('.m3u8') ||
        lowerPath.endsWith('.mp4') ||
        lowerPath.endsWith('.webm') ||
        lowerPath.endsWith('.mpd')) {
      return ParsedVideoRoute(
        platform: VideoPlatform.directStream,
        originalUrl: cleanUrl,
        videoId: cleanUrl,
      );
    }

    // 3. PeerTube (/w/<id> or /videos/watch/<id>)
    if (uri.pathSegments.length >= 2 && uri.pathSegments.first == 'w') {
      final ptId = uri.pathSegments[1].split('?').first.trim();
      if (ptId.isNotEmpty) {
        return ParsedVideoRoute(
          platform: VideoPlatform.peertube,
          originalUrl: cleanUrl,
          videoId: ptId,
          instanceHost: uri.host,
        );
      }
    }
    if (uri.pathSegments.length >= 3 &&
        uri.pathSegments[0] == 'videos' &&
        uri.pathSegments[1] == 'watch') {
      final ptId = uri.pathSegments[2].split('?').first.trim();
      if (ptId.isNotEmpty) {
        return ParsedVideoRoute(
          platform: VideoPlatform.peertube,
          originalUrl: cleanUrl,
          videoId: ptId,
          instanceHost: uri.host,
        );
      }
    }

    return ParsedVideoRoute(
      platform: VideoPlatform.unknown,
      originalUrl: cleanUrl,
      videoId: '',
    );
  }
}