// ============================================================================
// TITLE: Usher Core Hardening — Privacy YouTube Player with 5-Second Playback Watchdog
// FILE: lib/ui/widgets/privacy_yt_player.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\privacy_yt_player.dart
//
// INSTRUCTIONS:
// 1. Open C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\privacy_yt_player.dart in Notepad.
// 2. Press Ctrl + A (Select All), press Delete (so the window is blank),
//    press Ctrl + V to paste this block, and press Ctrl + S to save.
// 3. Run in Git Bash (~/Desktop/usher-player):
//    git add lib/ui/widgets/privacy_yt_player.dart && git commit -m "Enforce 5s watchdog overlay in privacy_yt_player.dart" && git push
// ============================================================================
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import 'playback_restriction_overlay.dart';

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
  static const String _appOrigin = 'https://usherplayer.app';
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N981U) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  Timer? _playbackWatchdog;

  bool _isChecking = true;
  bool _isRestricted = false;
  bool _hasStartedPlaying = false;
  String _restrictionTitle = 'Playback Restricted by Source';
  String _restrictionMessage =
      'This YouTube video cannot play inside Usher because the creator, copyright holder, or region restricted third-party playback.';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_chromeMobileUserAgent)
      ..addJavaScriptChannel(
        'UsherYtBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          _handleBridgeMessage(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true && mounted && !_isRestricted) {
              _playbackWatchdog?.cancel();
              setState(() {
                _isChecking = false;
                _isRestricted = true;
                _restrictionMessage =
                    'Unable to load YouTube player inside Usher (network or platform restriction).';
              });
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            if (request.url == 'about:blank' ||
                host.endsWith('usherplayer.app') ||
                host.endsWith('youtube-nocookie.com') ||
                host.endsWith('youtube.com') ||
                host.endsWith('ytimg.com') ||
                host.endsWith('googlevideo.com') ||
                host.endsWith('ggpht.com')) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );

    _verifyAndLoad(widget.videoId);
  }

  @override
  void didUpdateWidget(covariant PrivacyYtPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId.trim() != widget.videoId.trim()) {
      _verifyAndLoad(widget.videoId);
    }
  }

  void _startPlaybackWatchdog() {
    _playbackWatchdog?.cancel();
    _playbackWatchdog = Timer(const Duration(seconds: 5), () {
      if (!mounted || _hasStartedPlaying || _isRestricted) return;
      setState(() {
        _isChecking = false;
        _isRestricted = true;
        _restrictionTitle = 'Playback Restricted by Source';
        _restrictionMessage =
            'This video could not start inside Usher (third-party embed disabled, age-restricted, or region-locked). Tap Open in Browser to watch externally.';
      });
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';

      if (event == 'state') {
        final stateCode = int.tryParse(data['state']?.toString() ?? '');
        if (stateCode == 1 || stateCode == 3) {
          _hasStartedPlaying = true;
          _playbackWatchdog?.cancel();
          if (_isRestricted) {
            setState(() => _isRestricted = false);
          }
        }
        return;
      }

      if (event == 'error') {
        _playbackWatchdog?.cancel();
        final code = data['code']?.toString() ?? '';
        setState(() {
          _isChecking = false;
          _isRestricted = true;
          _restrictionTitle = 'Playback Restricted by Source';
          _restrictionMessage = (code == '101' || code == '150')
              ? 'The video owner or copyright holder disabled third-party playback for this video.'
              : (code == '100')
                  ? 'This video is private, removed, or unavailable.'
                  : 'YouTube restricted embedded playback (Code $code). Tap Open in Browser to watch externally.';
        });
      }
    } catch (_) {}
  }

  Future<void> _verifyAndLoad(String rawVideoId) async {
    _playbackWatchdog?.cancel();
    final cleanId = rawVideoId.trim();
    if (mounted) {
      setState(() {
        _isChecking = true;
        _isRestricted = false;
        _hasStartedPlaying = false;
      });
    }

    try {
      await _cookieManager.clearCookies();
      await _controller.clearCache();
      await _controller.clearLocalStorage();
    } catch (_) {}

    if (cleanId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isChecking = false;
        _isRestricted = true;
        _restrictionMessage =
            'Invalid or unsupported YouTube link format. Tap Open in Browser to view externally.';
      });
      return;
    }

    try {
      final watchUrl = 'https://www.youtube.com/watch?v=$cleanId';
      final oembedUri = Uri.https(
        'www.youtube.com',
        '/oembed',
        {'url': watchUrl, 'format': 'json'},
      );
      final res = await http.get(
        oembedUri,
        headers: {'User-Agent': _chromeMobileUserAgent},
      ).timeout(const Duration(seconds: 5));

      if (!mounted) return;

      if (res.statusCode == 401 || res.statusCode == 403) {
        setState(() {
          _isChecking = false;
          _isRestricted = true;
          _restrictionTitle = 'Playback Restricted by Source';
          _restrictionMessage =
              'The creator or copyright holder disabled third-party playback for this video.';
        });
        return;
      }

      if (res.statusCode == 404 || res.statusCode == 400) {
        setState(() {
          _isChecking = false;
          _isRestricted = true;
          _restrictionTitle = 'Video Unavailable or Restricted';
          _restrictionMessage =
              'This video is private, age-restricted, deleted, or blocked from external players.';
        });
        return;
      }
    } catch (_) {}

    if (!mounted) return;
    setState(() => _isChecking = false);

    _startPlaybackWatchdog();

    await _controller.loadHtmlString(
      _buildEmbedHtml(cleanId),
      baseUrl: _appOrigin,
    );
  }

  String _buildEmbedHtml(String videoId) {
    final encodedId = Uri.encodeComponent(videoId.trim());
    return '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100%; height: 100%; background-color: #000; overflow: hidden; }
    iframe { width: 100%; height: 100%; border: 0; display: block; }
  </style>
</head>
<body>
  <iframe
    id="usher-yt-frame"
    src="https://www.youtube-nocookie.com/embed/$encodedId?autoplay=1&rel=0&modestbranding=1&playsinline=1&enablejsapi=1&origin=$_appOrigin"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen"
    allowfullscreen>
  </iframe>
  <script>
    (function() {
      var frame = document.getElementById('usher-yt-frame');
      function sendHandshake() {
        if (!frame || !frame.contentWindow) return;
        try {
          frame.contentWindow.postMessage(
            JSON.stringify({ event: 'listening', id: 1 }),
            'https://www.youtube-nocookie.com'
          );
        } catch (e) {}
      }
      frame.addEventListener('load', function() {
        sendHandshake();
        setTimeout(sendHandshake, 400);
        setTimeout(sendHandshake, 1200);
      });
      window.addEventListener('message', function(event) {
        if (!event.data) return;
        try {
          var payload = typeof event.data === 'string' ? JSON.parse(event.data) : event.data;
          if (!payload || !window.UsherYtBridge) return;
          if (payload.event === 'onError') {
            window.UsherYtBridge.postMessage(JSON.stringify({
              event: 'error',
              code: payload.info
            }));
          } else if (payload.event === 'onStateChange') {
            window.UsherYtBridge.postMessage(JSON.stringify({
              event: 'state',
              state: payload.info
            }));
          } else if (payload.event === 'infoDelivery' && payload.info && typeof payload.info.playerState !== 'undefined') {
            window.UsherYtBridge.postMessage(JSON.stringify({
              event: 'state',
              state: payload.info.playerState
            }));
          }
        } catch (err) {}
      });
    })();
  </script>
</body>
</html>
''';
  }

  @override
  void dispose() {
    _playbackWatchdog?.cancel();
    _cookieManager.clearCookies();
    _controller.clearCache();
    _controller.clearLocalStorage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final watchUrl =
        'https://www.youtube.com/watch?v=${Uri.encodeComponent(widget.videoId.trim())}';

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        width: double.infinity,
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            WebViewWidget(controller: _controller),
            if (_isChecking)
              Container(
                color: Colors.black,
                alignment: Alignment.center,
                child: const CircularProgressIndicator(color: Colors.amber),
              ),
            if (_isRestricted)
              PlaybackRestrictionOverlay(
                externalUrl: watchUrl,
                title: _restrictionTitle,
                message: _restrictionMessage,
                onDismiss: () {
                  if (mounted) setState(() => _isRestricted = false);
                },
              ),
          ],
        ),
      ),
    );
  }
}