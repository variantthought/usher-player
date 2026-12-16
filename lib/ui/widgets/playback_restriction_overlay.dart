import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'web_iframe_view.dart';

class PlaybackRestrictionOverlay extends StatelessWidget {
  static const MethodChannel _browserChannel =
      MethodChannel('com.usherplayer/browser');

  static const String defaultTitle = 'Content Blocked by Provider';

  final String externalUrl;
  final String title;
  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;

  const PlaybackRestrictionOverlay({
    super.key,
    required this.externalUrl,
    this.title = defaultTitle,
    this.message =
        'This video could not start inside Usher (third-party embed disabled, age-restricted, timed out, or region-locked). Tap Open in Browser to watch externally.',
    this.onRetry,
    this.onDismiss,
  });

  static Future<bool> openExternalUrl(
    BuildContext context,
    String rawUrl, {
    String? fallbackCopiedMessage,
  }) async {
    final cleanUrl = rawUrl.trim();
    if (cleanUrl.isEmpty) return false;

    await Clipboard.setData(ClipboardData(text: cleanUrl));

    bool launched = false;
    if (kIsWeb) {
      launched = openExternalUrlInBrowser(cleanUrl);
    } else {
      try {
        final result = await _browserChannel.invokeMethod<bool>(
          'openUrl',
          {'url': cleanUrl},
        );
        launched = result ?? false;
      } catch (_) {
        launched = false;
      }
    }

    if (!context.mounted || launched) return launched;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          fallbackCopiedMessage ??
              'Link copied to clipboard — paste in your browser to open externally.',
        ),
        duration: const Duration(seconds: 4),
      ),
    );
    return false;
  }

  Future<void> _openInExternalBrowser(BuildContext context) async {
    await openExternalUrl(
      context,
      externalUrl,
      fallbackCopiedMessage:
          'Link copied to clipboard — paste in your browser to watch externally.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: double.infinity,
      color: const Color(0xFF101010),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.block_rounded,
              color: Colors.amber,
              size: 28,
            ),
            const SizedBox(height: 6),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _openInExternalBrowser(context),
                  icon: const Icon(
                    Icons.open_in_browser,
                    size: 15,
                    color: Colors.amber,
                  ),
                  label: const Text(
                    'Open in Browser',
                    style: TextStyle(color: Colors.amber, fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.amber),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                  ),
                ),
                if (onRetry != null)
                  TextButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(
                      Icons.refresh,
                      size: 14,
                      color: Colors.white70,
                    ),
                    label: const Text(
                      'Retry',
                      style: TextStyle(color: Colors.white70, fontSize: 11.5),
                    ),
                  ),
                if (onDismiss != null)
                  TextButton(
                    onPressed: onDismiss,
                    child: const Text(
                      'Dismiss',
                      style: TextStyle(color: Colors.white54, fontSize: 11.5),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
