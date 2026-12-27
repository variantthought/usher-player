import 'package:http/http.dart' as http;

/// Internet Archive films can be very slow to start. These rules tell a slow
/// answer from a refusal, so only a refusal is called "blocked".
class ArchivePatience {
  ArchivePatience._();

  /// How long the film itself is waited for before trying another way.
  static const Duration filmWait = Duration(seconds: 90);

  /// How long Archive's own player is waited for after that.
  static const Duration sitePlayerWait = Duration(seconds: 60);

  static const String slowNotice = 'Archive is slow, still loading';
  static const String tooSlowTitle = 'Archive is too slow right now';
  static const String tooSlowMessage =
      'The film has not started yet. Keep waiting, or open it in your browser.';
  static const String failedTitle = 'This film could not play';

  static bool isArchiveUrl(String url) {
    final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
    return host == 'archive.org' || host.endsWith('.archive.org');
  }

  static bool isRefusal(int? status) =>
      status == 401 || status == 403 || status == 451;

  /// Trying again cannot help: the file is gone, or it arrives but fails.
  static bool isHopeless(int? status, {required int failures}) =>
      status == 404 ||
      status == 410 ||
      (status != null && status < 400 && failures >= 3);

  /// The answer Archive gives for the film, or null when none comes in time.
  static Future<int?> statusOf(Uri film, {http.Client? client}) async {
    final own = client ?? http.Client();
    try {
      final request = http.Request('GET', film)
        ..headers['Range'] = 'bytes=0-0';
      final response =
          await own.send(request).timeout(const Duration(seconds: 20));
      return response.statusCode;
    } catch (_) {
      return null;
    } finally {
      if (client == null) own.close();
    }
  }

  /// The film's own page, for "Open in Browser".
  static String pageFor(String url) {
    final segments = Uri.tryParse(url)?.pathSegments ?? const <String>[];
    return segments.length >= 2 &&
            const {'details', 'embed', 'download'}.contains(segments.first)
        ? 'https://archive.org/details/${Uri.encodeComponent(segments[1])}'
        : url;
  }
}

/// Archive refused the film.
class ArchiveRefusedException implements Exception {}

/// The film is gone or damaged.
class ArchiveFailedException implements Exception {}
