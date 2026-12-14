// ============================================================================
// TITLE: Usher Core Hardening Hotfix — Step 1 of 4 (Privacy YouTube Player)
// FILE: lib/ui/widgets/privacy_yt_player.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\privacy_yt_player.dart
// NOTE: Replaces lib/ui/widgets/privacy_yt_player.dart to enforce Rule 0
//       (Zero-OS-Settings):
//       1. Pre-load WebView cookie, cache, and local storage wipe before
//          every video load (initState & didUpdateWidget) and on dispose().
//       2. Clean mobile Chrome User-Agent (stripping Android's "; wv)" flag)
//          to prevent poisoned YouTube anti-bot sessions.
//       3. Valid HTTPS origin/Referer (https://usherplayer.app) and external
//          navigation/pop-up lock.
// ============================================================================
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

class PrivacyYtPlayer extends StatefulWidget {
  final String videoId;

  const PrivacyYtPlayer({
    super.key,
    required this.videoId,
  });

  @override
  State<PrivacyYtPlayer> createState() => _PrivacyYtPlayerState();
}

class _PrivacyYtPlayerState extends State<PrivacyYtPlayer> {
  static const String _cleanMobileChromeUa =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_cleanMobileChromeUa)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _isLoading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _isLoading = false);
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            final isAllowed = host == 'usherplayer.app' ||
                host.endsWith('youtube-nocookie.com') ||
                host.endsWith('youtube.com') ||
                host.endsWith('googlevideo.com') ||
                host.endsWith('ytimg.com');
            return isAllowed
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      );

    _wipeAndLoad(widget.videoId);
  }

  @override
  void didUpdateWidget(covariant PrivacyYtPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId.trim() != widget.videoId.trim()) {
      _wipeAndLoad(widget.videoId);
    }
  }

  Future<void> _wipeStorage() async {
    try {
      await _cookieManager.clearCookies();
      await _controller.clearCache();
      await _controller.clearLocalStorage();
    } catch (_) {
      // Ignore storage-clear errors on uninitialized platform views
    }
  }

  Future<void> _wipeAndLoad(String rawVideoId) async {
    if (mounted) setState(() => _isLoading = true);
    await _wipeStorage();

    final cleanId = Uri.encodeComponent(rawVideoId.trim());
    final embedHtml = '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
  <meta name="referrer" content="strict-origin-when-cross-origin" />
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100%; height: 100%; background-color: #000000; overflow: hidden; }
    iframe { position: absolute; top: 0; left: 0; width: 100%; height: 100%; border: 0; }
  </style>
</head>
<body>
  <iframe
    src="https://www.youtube-nocookie.com/embed/$cleanId?autoplay=1&rel=0&modestbranding=1&playsinline=1"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
</body>
</html>
''';

    await _controller.loadHtmlString(
      embedHtml,
      baseUrl: 'https://usherplayer.app',
    );
  }

  @override
  void dispose() {
    _wipeStorage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        WebViewWidget(controller: _controller),
        if (_isLoading)
          const CircularProgressIndicator(color: Colors.amber),
      ],
    );
  }
}

// ============================================================================
// ENDING COMMENT — HOTFIX STEP 1 SAVE & NEXT STEP PROMPT
// FILE SAVED: lib/ui/widgets/privacy_yt_player.dart
//
// NEXT STEP (HOTFIX STEP 2 OF 4):
//   lib/router/player_router.dart (Clean URL extraction from multi-line share
//   text, stripping ?si= / ?is= tracking params, and /shorts/ + /live/ support)
//
// Reply "done" or "next" once lib/ui/widgets/privacy_yt_player.dart is saved.
// ============================================================================