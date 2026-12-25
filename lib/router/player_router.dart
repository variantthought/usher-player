// ============================================================================
// FILE: lib/router/player_router.dart
// NOTE: Clean URL & ID Router:
//       1. Extracts the first clean https://, http://, or lbry:// URL from
//          multi-line mobile share text and strips trailing punctuation.
//       2. Strips tracking query parameters (?si=, ?is=, ?feature=, ?r=, etc.)
//          and normalizes watch?v=, youtu.be/, /shorts/, and /live/ into a
//          clean 11-character YouTube videoId.
//       3. Supports PeerTube (/w/<id>, /videos/watch/<id>), Odysee/LBRY
//          (odysee.com/@<ch>/<name>:<id>, odysee.com/<name>:<id>,
//          odysee.com/$/embed/<name>/<id>, lbry://...), and direct
//          .m3u8/.mp4/.webm/.mpd stream routing.
// ============================================================================
enum VideoPlatform {
  youtube,
  peertube,
  odysee,
  twitch,
  directStream,
  unknown,
}

enum TwitchRouteType {
  channel,
  video,
  clip,
}

class ParsedVideoRoute {
  final VideoPlatform platform;
  final String originalUrl;
  final String videoId;
  final String? instanceHost;
  final String? claimName;
  final String? claimId;
  final TwitchRouteType? twitchType;

  const ParsedVideoRoute({
    required this.platform,
    required this.originalUrl,
    required this.videoId,
    this.instanceHost,
    this.claimName,
    this.claimId,
    this.twitchType,
  });
}

class PlayerRouter {
  static String extractCleanUrl(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return '';

    final match = RegExp(
      r'(?:https?|lbry):\/\/[^\s<>"{}|\\^`\[\]]+',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (match == null) return trimmed;

    var url = match.group(0)!;
    // Strip trailing punctuation often attached by messaging/share text
    url = url.replaceAll(RegExp(r'[.,;:!?)\]]+$'), '');
    return url;
  }

  static String buildOdyseeCanonicalUrl(String claimName, String claimId) {
    return 'https://odysee.com/${claimName.trim()}:${claimId.trim()}';
  }

  static String buildOdyseeEmbedUrl(String claimName, String claimId) {
    final encodedName = Uri.encodeComponent(claimName.trim());
    final encodedId = Uri.encodeComponent(claimId.trim());
    // Odysee needs name:id. With name/id it shows the title but never plays.
    return 'https://odysee.com/\$/embed/$encodedName:$encodedId';
  }

  static ({String claimName, String claimId})? _splitClaimSegment(
    String rawSegment,
  ) {
    String decoded;
    try {
      decoded = Uri.decodeComponent(rawSegment);
    } catch (_) {
      decoded = rawSegment;
    }
    final cleaned = decoded.split('?').first.trim();
    if (cleaned.isEmpty || cleaned.startsWith('@')) return null;

    final sepIndex = cleaned.lastIndexOf(RegExp(r'[:#]'));
    if (sepIndex <= 0 || sepIndex >= cleaned.length - 1) return null;

    final claimName = cleaned.substring(0, sepIndex).trim();
    final claimId = cleaned.substring(sepIndex + 1).trim();
    if (claimName.isEmpty || claimId.isEmpty) return null;
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(claimId)) return null;

    return (claimName: claimName, claimId: claimId);
  }

  static ({String claimName, String claimId})? extractOdyseeClaim(
    String rawInput,
  ) {
    final cleanUrl = extractCleanUrl(rawInput);
    if (cleanUrl.isEmpty) return null;

    // Handle lbry:// URLs directly because '#' separates claim names & IDs
    // (not a standard web fragment).
    if (cleanUrl.toLowerCase().startsWith('lbry://')) {
      final withoutScheme = cleanUrl.substring('lbry://'.length);
      final withoutQuery = withoutScheme.split('?').first.trim();
      final segments = withoutQuery
          .split('/')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      if (segments.isEmpty) return null;

      if (segments.first.startsWith('@')) {
        if (segments.length < 2) return null;
        return _splitClaimSegment(segments[1]);
      }
      return _splitClaimSegment(segments.first);
    }

    final uri = Uri.tryParse(cleanUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;

    final host = uri.host.toLowerCase();
    if (host != 'odysee.com' && !host.endsWith('.odysee.com')) {
      return null;
    }

    final segments =
        uri.pathSegments.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return null;

    // 1. https://odysee.com/$/embed/<claimName>/<claimId>
    //    (also supports /$/embed/@<channel>/<claimName>/<claimId> and /$/embed/<claimName>:<claimId>)
    if (segments.length >= 3 &&
        segments[0] == r'$' &&
        segments[1].toLowerCase() == 'embed') {
      final rest = segments.sublist(2);
      if (rest.length >= 3 && rest[0].startsWith('@')) {
        final name = rest[1].trim();
        final id = rest[2].split('?').first.trim();
        if (name.isNotEmpty &&
            id.isNotEmpty &&
            RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) {
          return (claimName: name, claimId: id);
        }
      } else if (rest.length >= 2) {
        final name = rest[0].trim();
        final id = rest[1].split('?').first.trim();
        if (name.isNotEmpty &&
            !name.startsWith('@') &&
            id.isNotEmpty &&
            RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(id)) {
          return (claimName: name, claimId: id);
        }
      } else if (rest.length == 1) {
        return _splitClaimSegment(rest[0]);
      }
      return null;
    }

    // Ignore other internal Odysee routes like /$/download/... or /$/search
    if (segments.first == r'$') return null;

    // 2. https://odysee.com/@<channel>/<claimName>:<claimId>
    if (segments.first.startsWith('@')) {
      if (segments.length < 2) return null;
      return _splitClaimSegment(segments[1]);
    }

    // 3. https://odysee.com/<claimName>:<claimId>
    return _splitClaimSegment(segments.first);
  }

  static const Set<String> _reservedTwitchPaths = {
    'directory',
    'downloads',
    'jobs',
    'p',
    'products',
    'search',
    'settings',
    'subscriptions',
    'turbo',
    'wallet',
    'inventory',
    'drops',
    'login',
    'signup',
    'videos',
    'clip',
    'clips',
    'embed',
    'popout',
    'moderator',
    'u',
  };

  static ({TwitchRouteType type, String id, String canonicalUrl})?
      extractTwitchRoute(String rawInput) {
    final cleanUrl = extractCleanUrl(rawInput);
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;

    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    // 1. clips.twitch.tv/<clipSlug> or clips.twitch.tv/embed?clip=<clipSlug>
    if (host == 'clips.twitch.tv') {
      String? slug;
      if (segments.isNotEmpty && segments.first.toLowerCase() == 'embed') {
        slug = uri.queryParameters['clip']?.trim();
      } else if (segments.isNotEmpty) {
        slug = segments.first.split('?').first.split('#').first.trim();
      }
      if (slug != null &&
          slug.isNotEmpty &&
          RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(slug)) {
        return (
          type: TwitchRouteType.clip,
          id: slug,
          canonicalUrl: 'https://clips.twitch.tv/$slug',
        );
      }
      return null;
    }

    // 2. player.twitch.tv/?channel=<ch> or ?video=<id>
    if (host == 'player.twitch.tv') {
      final ch = uri.queryParameters['channel']?.trim().toLowerCase() ?? '';
      if (ch.isNotEmpty && RegExp(r'^[a-z0-9_]+$').hasMatch(ch)) {
        return (
          type: TwitchRouteType.channel,
          id: ch,
          canonicalUrl: 'https://www.twitch.tv/$ch',
        );
      }
      final vid = (uri.queryParameters['video'] ?? '')
          .replaceFirst(RegExp(r'^v', caseSensitive: false), '')
          .trim();
      if (vid.isNotEmpty && RegExp(r'^\d+$').hasMatch(vid)) {
        return (
          type: TwitchRouteType.video,
          id: vid,
          canonicalUrl: 'https://www.twitch.tv/videos/$vid',
        );
      }
      return null;
    }

    // 3. twitch.tv / www.twitch.tv / m.twitch.tv
    if (host == 'twitch.tv' ||
        host == 'www.twitch.tv' ||
        host == 'm.twitch.tv') {
      if (segments.isEmpty) return null;

      // /videos/<videoId>
      if (segments.length >= 2 && segments[0].toLowerCase() == 'videos') {
        final rawId = segments[1].split('?').first.split('#').first.trim();
        final videoId =
            rawId.replaceFirst(RegExp(r'^v', caseSensitive: false), '').trim();
        if (videoId.isNotEmpty && RegExp(r'^\d+$').hasMatch(videoId)) {
          return (
            type: TwitchRouteType.video,
            id: videoId,
            canonicalUrl: 'https://www.twitch.tv/videos/$videoId',
          );
        }
        return null;
      }

      // /<channel>/clip/<clipSlug>
      if (segments.length >= 3 && segments[1].toLowerCase() == 'clip') {
        final slug = segments[2].split('?').first.split('#').first.trim();
        if (slug.isNotEmpty && RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(slug)) {
          return (
            type: TwitchRouteType.clip,
            id: slug,
            canonicalUrl: 'https://clips.twitch.tv/$slug',
          );
        }
        return null;
      }

      // /<channel>
      final channel =
          segments[0].split('?').first.split('#').first.trim().toLowerCase();
      if (channel.isNotEmpty &&
          !_reservedTwitchPaths.contains(channel) &&
          RegExp(r'^[a-z0-9_]{2,32}$').hasMatch(channel)) {
        return (
          type: TwitchRouteType.channel,
          id: channel,
          canonicalUrl: 'https://www.twitch.tv/$channel',
        );
      }
    }

    return null;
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
    } else if (host.contains('youtube.com') ||
        host.contains('youtube-nocookie.com')) {
      if (uri.pathSegments.contains('watch') ||
          uri.queryParameters.containsKey('v')) {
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
    candidate =
        candidate.split('?').first.split('&').first.split('#').first.trim();
    return candidate.isNotEmpty ? candidate : null;
  }

  static ParsedVideoRoute parseUrl(String rawInput) {
    final cleanUrl = extractCleanUrl(rawInput);
    if (cleanUrl.isEmpty) {
      return const ParsedVideoRoute(
        platform: VideoPlatform.unknown,
        originalUrl: '',
        videoId: '',
      );
    }

    // 1. Odysee / LBRY (check before standard Uri host check because lbry://
    //    handles '#' claim separators and '@' handles specially)
    final odyseeClaim = extractOdyseeClaim(cleanUrl);
    if (odyseeClaim != null) {
      final canonicalUrl = buildOdyseeCanonicalUrl(
        odyseeClaim.claimName,
        odyseeClaim.claimId,
      );
      return ParsedVideoRoute(
        platform: VideoPlatform.odysee,
        originalUrl: canonicalUrl,
        videoId: '${odyseeClaim.claimName}:${odyseeClaim.claimId}',
        instanceHost: 'odysee.com',
        claimName: odyseeClaim.claimName,
        claimId: odyseeClaim.claimId,
      );
    }

    final uri = Uri.tryParse(cleanUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return ParsedVideoRoute(
        platform: VideoPlatform.unknown,
        originalUrl: cleanUrl,
        videoId: '',
      );
    }

    final host = uri.host.toLowerCase();

    // 2. Twitch (twitch.tv/<channel>, m.twitch.tv/<channel>, /videos/<id>, clips.twitch.tv/<slug>)
    final twitchRoute = extractTwitchRoute(cleanUrl);
    if (twitchRoute != null) {
      return ParsedVideoRoute(
        platform: VideoPlatform.twitch,
        originalUrl: twitchRoute.canonicalUrl,
        videoId: twitchRoute.id,
        instanceHost: 'twitch.tv',
        twitchType: twitchRoute.type,
      );
    }

    // 3. YouTube (watch?v=, youtu.be/, /shorts/, /live/, /embed/)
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

    // 3. Direct HLS (.m3u8) or MP4/WebM streams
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

    // 4. PeerTube (/w/<id> or /videos/watch/<id>)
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
