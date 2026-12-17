import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Resolves a video thumbnail URL, ensuring Internet Archive items always use
/// a direct HTTPS `https://archive.org/services/img/<identifier>` URL.
String resolveThumbnailUrl(String? rawUrl, {String? originalUrl}) {
  final trimmed = rawUrl?.trim() ?? '';
  if (trimmed.isNotEmpty) {
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null) {
      final host = parsed.host.toLowerCase();
      if (host == 'archive.org' || host.endsWith('.archive.org')) {
        if (parsed.scheme == 'http' || !parsed.hasScheme) {
          return parsed.replace(scheme: 'https').toString();
        }
      }
    }
    return trimmed;
  }

  final orig = originalUrl?.trim() ?? '';
  final origUri = Uri.tryParse(orig);
  if (origUri != null) {
    final host = origUri.host.toLowerCase();
    if ((host == 'archive.org' || host.endsWith('.archive.org')) &&
        origUri.pathSegments.length >= 2 &&
        (origUri.pathSegments.first == 'details' ||
            origUri.pathSegments.first == 'embed') &&
        origUri.pathSegments[1].trim().isNotEmpty) {
      final identifier = Uri.encodeComponent(origUri.pathSegments[1].trim());
      return 'https://archive.org/services/img/$identifier';
    }
  }

  return '';
}

bool isArchiveOrgThumbnailUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  return host == 'archive.org' || host.endsWith('.archive.org');
}

/// Cross-platform network thumbnail that uses `WebHtmlElementStrategy.prefer`
/// for Archive.org images on Flutter Web so redirected `ia*.us.archive.org`
/// thumbnails render via native `<img>` without CanvasKit CORS failures.
class UsherNetworkThumbnail extends StatelessWidget {
  final String? thumbnailUrl;
  final String? originalUrl;
  final BoxFit fit;
  final Widget placeholder;

  const UsherNetworkThumbnail({
    super.key,
    required this.thumbnailUrl,
    this.originalUrl,
    this.fit = BoxFit.cover,
    required this.placeholder,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedUrl = resolveThumbnailUrl(
      thumbnailUrl,
      originalUrl: originalUrl,
    );
    if (resolvedUrl.isEmpty) {
      return placeholder;
    }

    final strategy = kIsWeb
        ? (isArchiveOrgThumbnailUrl(resolvedUrl)
            ? WebHtmlElementStrategy.prefer
            : WebHtmlElementStrategy.fallback)
        : WebHtmlElementStrategy.never;

    final image = Image.network(
      resolvedUrl,
      fit: fit,
      webHtmlElementStrategy: strategy,
      errorBuilder: (_, __, ___) => placeholder,
    );

    return kIsWeb ? IgnorePointer(child: image) : image;
  }
}
