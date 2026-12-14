// ============================================================================
// TITLE: Usher Core Hardening — Universal Playback Restriction Overlay (Step 1 of 4)
// FILE: lib/ui/widgets/playback_restriction_overlay.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\playback_restriction_overlay.dart
//
// WHAT THIS FILE DOES:
// - Provides a single reusable dark overlay card for ALL streaming platforms
//   (YouTube, PeerTube, Dailymotion, Direct Streams, Archive.org, Twitch)
//   whenever a video is copyright-restricted, embed-disabled, geo-blocked,
//   private, or returns HTTP 401/403/451.
// - Copies the original link to the clipboard and opens it in the device's
//   external browser with one tap—zero Android OS settings required.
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