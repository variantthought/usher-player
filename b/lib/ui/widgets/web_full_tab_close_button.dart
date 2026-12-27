import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'web_iframe_view.dart';

/// Shows a compact "Close Tab" action pill in the AppBar when running on Web
/// in Full Tab mode (`?mode=tab`). Renders nothing on Android/mobile or in the
/// extension toolbar popup.
class WebFullTabCloseButton extends StatelessWidget {
  const WebFullTabCloseButton({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb || !isFullTabWebMode()) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Center(
        child: OutlinedButton.icon(
          onPressed: closeCurrentBrowserTab,
          icon: const Icon(Icons.close, size: 15, color: Colors.amber),
          label: const Text(
            'Close Tab',
            style: TextStyle(
              color: Colors.amber,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          style: OutlinedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            backgroundColor: const Color(0xFF121212),
            side: BorderSide(color: Colors.amber.withValues(alpha: 0.55)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      ),
    );
  }
}
