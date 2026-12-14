// ============================================================================
// TITLE: Usher Core Hardening Polish — Restricted / Copyright Video Overlay
// FILE: lib/ui/widgets/privacy_yt_player.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\privacy_yt_player.dart
// NOTE: Replaces lib/ui/widgets/privacy_yt_player.dart to add an in-app
//       copyright / third-party playback restriction overlay with an
//       "Open in Browser" escape button while preserving:
//       1. Pre-load WebView cookie, cache, and local storage wipe (Rule 0).
//       2. Clean mobile Chrome User-Agent (stripping Android's "; wv)" flag).
//       3. Valid HTTPS origin/Referer (https://usherplayer.app) and external
//          navigation lock.
// ============================================================================
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

  static const MethodChannel _platformChannel =
      MethodChannel('com.usherplayer/browser');

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  bool _isLoading = true;
  bool _isRestricted = false;
  Timer? _restrictionCheckTimer;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_cleanMobileChromeUa)
      ..addJavaScriptChannel(
        'UsherEmbedChannel',
        onMessageReceived: (JavaScriptMessage message) {
          if (message.message == 'restricted' && mounted) {
            setState(() {
              _isLoading = false;
              _isRestricted = true;
            });
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) {
              setState(() {
                _isLoading = true;
                _isRestricted = false;
              });
            }
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _isLoading = false);
            _schedulePlaybackVerification();
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true && mounted) {
              setState(() {
                _isLoading = false;
                _isRestricted = true;
              });
            }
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

  void _schedulePlaybackVerification() {
    _restrictionCheckTimer?.cancel();
    _restrictionCheckTimer = Timer(const Duration(seconds: 4), () async {
      if (!mounted || _isRestricted) return;
      try {
        await _controller.runJavaScript('''
          (function() {
            var frame = document.getElementById('ytFrame');
            if (!frame || frame.clientHeight === 0) {
              UsherEmbedChannel.postMessage('restricted');
            }
          })();
        ''');
      } catch (_) {}
    });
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
    _restrictionCheckTimer?.cancel();
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
      });
    }
    await _