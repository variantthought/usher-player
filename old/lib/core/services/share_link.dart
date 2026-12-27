import '../../router/player_router.dart';
import 'info_texts.dart';

/// Links that open one exact video in Usher Web:
/// `<Usher Web address>?watch=<the video's own address>`.
class ShareLink {
  ShareLink._();

  static const String webAppUrl =
      'https://variantthought.github.io/usher-player/app/';
  static const String _param = 'watch';

  /// [webApp] is the address Usher Web runs at, when it is running there.
  static String forVideo(String videoUrl, {Uri? webApp}) {
    final base = webApp ?? Uri.parse(webAppUrl);
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: appPath(base),
      queryParameters: {_param: videoUrl.trim()},
    ).toString();
  }

  /// The path of Usher Web itself, also when it was opened on a page such as
  /// `/app/help/`.
  static String appPath(Uri address) {
    final page = InfoPage.fromAddress(address);
    if (page == null) return address.path;
    return address.path.replaceFirst(RegExp('${page.path}/?\$'), '');
  }

  /// The video a link made by [forVideo] points to, or null for any other
  /// address. Anyone can write such a link, so only videos Usher can play pass.
  static String? videoIn(Uri? link) {
    if (link == null || !link.hasScheme || !link.hasAuthority) return null;
    final String? video;
    try {
      video = link.queryParameters[_param]?.trim();
    } catch (_) {
      return null;
    }
    if (video == null || !canShare(video)) return null;
    return video;
  }

  static bool canShare(String videoUrl) {
    final uri = Uri.tryParse(videoUrl.trim());
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      return false;
    }
    final host = uri.host.toLowerCase();
    final isArchive = (host == 'archive.org' || host.endsWith('.archive.org')) &&
        uri.pathSegments.length >= 2 &&
        (uri.pathSegments.first == 'details' ||
            uri.pathSegments.first == 'embed');
    return isArchive ||
        PlayerRouter.parseUrl(videoUrl).platform != VideoPlatform.unknown;
  }
}
