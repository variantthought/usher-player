import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'web_iframe_view.dart';

/// Sent up the tree when a "cannot play" message is on screen.
class PlaybackBlockedNotification extends Notification {}

/// Sent up the tree when the user chooses to keep waiting for a slow video.
class PlaybackKeepWaitingNotification extends Notification {}

class PlaybackRestrictionOverlay extends StatelessWidget {
  static const MethodChannel _browserChannel =
      MethodChannel('com.usherplayer/browser');

  static const String defaultTitle = 'Content Blocked by Provider';
  static const String extensionRestrictionMessage =
      'This video cannot be loaded in the extension due to provider restrictions.';

  /// Live Caption is found there on most phones. No app can turn it on itself.
  static Future<void> openAccessibilitySettings() async {
    try {
      await _browserChannel.invokeMethod<bool>('openAccessibilitySettings');
    } catch (_) {}
  }

  static bool isWebEmbedErrorMessage(String data) {
    final lower = data.toLowerCase();
    if (lower.contains('102630') ||
        lower.contains('no playable sources') ||
        lower.contains('error loading player') ||
        lower.contains('error loading media') ||
        lower.contains('setuperror') ||
        lower.contains('playbackerror') ||
        lower.contains('mediaerror') ||
        lower.contains('access-restricted-item') ||
        lower.contains('borrow unavailable')) {
      return true;
    }
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) {
        final ev = (decoded['event'] ?? decoded['type'] ?? decoded['method'] ?? '')
            .toString()
            .toLowerCase();
        if (ev == 'error' ||
            ev == 'setuperror' ||
            ev == 'mediaerror' ||
            ev == 'restricted') {
          return true;
        }
        final code = (decoded['code'] ?? decoded['errorCode'] ?? '').toString();
        if (code == '102630') return true;
      }
    } catch (_) {}
    return false;
  }

  static bool isWebEmbedPlaybackAdvancingMessage(String data) {
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) {
        final ev = (decoded['event'] ?? decoded['type'] ?? decoded['method'] ?? '')
            .toString()
            .toLowerCase();
        if (ev == 'playing' || ev == 'firstframe') return true;
        if (ev == 'play' && decoded['paused'] != true) return true;
        if (ev == 'time' || ev == 'timeupdate' || ev == 'progress') {
          final rawPos =
              decoded['position'] ?? decoded['currentTime'] ?? decoded['time'];
          final pos = rawPos is num
              ? rawPos.toDouble()
              : double.tryParse(rawPos?.toString() ?? '');
          if (pos != null && pos > 0) return true;
        }
      }
    } catch (_) {}
    return false;
  }

  final String externalUrl;
  final String title;
  final String message;
  final VoidCallback? onRetry;
  final VoidCallback? onDismiss;

  /// Given when the video is only slow: adds "Keep waiting".
  final VoidCallback? onKeepWaiting;

  const PlaybackRestrictionOverlay({
    super.key,
    required this.externalUrl,
    this.title = defaultTitle,
    this.message =
        'This video could not start inside Usher (third-party embed disabled, age-restricted, timed out, or region-locked). Tap Open in Browser to watch externally.',
    this.onRetry,
    this.onDismiss,
    this.onKeepWaiting,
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) PlaybackBlockedNotification().dispatch(context);
    });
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
            Icon(
              title == defaultTitle
                  ? Icons.block_rounded
                  : Icons.hourglass_empty_rounded,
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
                if (onKeepWaiting != null)
                  ElevatedButton(
                    onPressed: () {
                      PlaybackKeepWaitingNotification().dispatch(context);
                      onKeepWaiting!();
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.amber,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                    ),
                    child: const Text(
                      'Keep waiting',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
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
