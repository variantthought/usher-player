// ============================================================================
// TITLE: Usher Core Hardening — Universal Playback Restriction Overlay (Syntax Fix)
// FILE: lib/ui/widgets/playback_restriction_overlay.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\playback_restriction_overlay.dart
//
// WHAT THIS FIXES:
// - Fixes the missing semicolon / stray block at line 121 in
//   playback_restriction_overlay.dart so flutter build apk --debug compiles
//   cleanly on the first run.
// ============================================================================
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PlaybackRestrictionOverlay extends StatelessWidget {
  final String externalUrl;
  final String title;
  final String message;
  final VoidCallback? onDismiss;

  static const MethodChannel _platformChannel =
      MethodChannel('com.usherplayer/browser');

  const PlaybackRestrictionOverlay({
    super.key,
    required this.externalUrl,
    this.title = 'Playback Restricted by Source',
    this.message =
        'This video cannot play inside Usher because the rights holder, platform, or region restricted third-party playback.',
    this.onDismiss,
  });

  Future<void> _openInExternalBrowser(BuildContext context) async {
    final cleanUrl = externalUrl.trim();
    if (cleanUrl.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: cleanUrl));
      try {
        await _platformChannel.invokeMethod('openUrl', {'url': cleanUrl});
      } catch (_) {}
    }

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Link copied to clipboard — paste in your browser to watch externally.',
        ),
        duration: Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF101010),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.copyright_rounded,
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
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 11.5,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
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
    );
  }
}

// ============================================================================
// NEXT STEP:
// 1. Replace C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\playback_restriction_overlay.dart
//    with this exact code (Ctrl + A, Ctrl + V, Ctrl + S).
// 2. Run in Git Bash (~/Desktop/usher-player):
//    git add lib/ui/widgets/playback_restriction_overlay.dart && git commit -m "Fix syntax in playback_restriction_overlay.dart" && git push
// ============================================================================