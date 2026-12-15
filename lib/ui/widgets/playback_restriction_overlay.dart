// ============================================================================
// TITLE: Usher Core Hardening — Justify Restriction Message Text (lib/ui/widgets/playback_restriction_overlay.dart)
// FILE: lib/ui/widgets/playback_restriction_overlay.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\playback_restriction_overlay.dart
//
// WHAT THIS UPDATES:
// - Changes `textAlign: TextAlign.center` to `textAlign: TextAlign.justify` on
//   the restriction message (`This video could not start inside Usher ...
//   Tap Open in Browser to watch externally.`) inside PlaybackRestrictionOverlay
//   while keeping `url_launcher` (`LaunchMode.externalApplication`) intact.
// ============================================================================
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class PlaybackRestrictionOverlay extends StatelessWidget {
  final String externalUrl;
  final String title;
  final String message;
  final VoidCallback? onDismiss;

  const PlaybackRestrictionOverlay({
    super.key,
    required this.externalUrl,
    this.title = 'Playback Restricted by Source',
    this.message =
        'This video could not start inside Usher (third-party embed disabled, age-restricted, or region-locked). Tap Open in Browser to watch externally.',
    this.onDismiss,
  });

  Future<void> _openInExternalBrowser(BuildContext context) async {
    final cleanUrl = externalUrl.trim();
    if (cleanUrl.isEmpty) return;

    await Clipboard.setData(ClipboardData(text: cleanUrl));

    bool launched = false;
    final uri = Uri.tryParse(cleanUrl);
    if (uri != null) {
      try {
        launched = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {
        launched = false;
      }
    }

    if (!context.mounted || launched) return;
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
            textAlign: TextAlign.justify,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 11.5,
              height: 1.35,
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
// 1. Replace and save C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\playback_restriction_overlay.dart (Ctrl + A, Ctrl + V, Ctrl + S).
// 2. Include lib/ui/widgets/playback_restriction_overlay.dart when you push your pending Phase 4 + Phase 6 files:
//    git add lib/ui/widgets/playback_restriction_overlay.dart lib/core/services/local_recommendation_service.dart lib/ui/screens/subscriptions_feed_screen.dart lib/ui/screens/unified_player_screen.dart lib/ui/screens/usher_home_shell.dart && git commit -m "Justify restriction message & complete Phase 4 + Phase 6" && git push
// ============================================================================