import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_android/webview_flutter_android.dart';
import '../../router/player_router.dart';
import 'playback_restriction_overlay.dart';

class PrivacyTwitchPlayer extends StatefulWidget {
  final TwitchRouteType routeType;
  final String mediaId;
  final String originalUrl;

  const PrivacyTwitchPlayer({
    super.key,
    required this.routeType,
    required this.mediaId,
    required this.originalUrl,
  });

  @override
  State<PrivacyTwitchPlayer> createState() => _PrivacyTwitchPlayerState();
}

class _PrivacyTwitchPlayerState extends State<PrivacyTwitchPlayer> {
  static const String _parentHost = 'usherplayer.app';
  static const String _baseUrl = 'https://usherplayer.app';
  static const Duration _loadWatchdogTimeout = Duration(seconds: 10);
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  Timer? _loadWatchdog;

  int _loadGeneration = 0;
  bool _isLoading = true;
  bool _isRestricted = false;
  bool _isFrameLoaded = false;
  String _restrictionMessage =
      'This Twitch stream, VOD, or clip could not play inside Usher. Tap Open in Browser to watch externally.';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_chromeMobileUserAgent)
      ..addJavaScriptChannel(
        'UsherTwitchBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          _handleBridgeMessage(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _isLoading = false);
          },
          onHttpError: (HttpResponseError error) {
            final status = error.response?.statusCode ?? 0;
            final reqUri = error.request?.uri;
            final host = reqUri?.host.toLowerCase() ?? '';
            final isEmbedFrame = reqUri == null ||
                host == 'player.twitch.tv' ||
                host == 'clips.twitch.tv';
            if (status >= 400 && isEmbedFrame) {
              _triggerRestriction(
                'Twitch returned HTTP $status for this embedded video. Tap Open in Browser to watch externally.',
              );
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true) {
              _triggerRestriction(
                'Unable to load the Twitch player inside Usher (network or provider restriction). Tap Open in Browser to watch externally.',
              );
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            if (request.url == 'about:blank' ||
                host == _parentHost ||
                host.endsWith('.$_parentHost') ||
                host == 'twitch.tv' ||
                host.endsWith('.twitch.tv') ||
                host == 'ttvnw.net' ||
                host.endsWith('.ttvnw.net') ||
                host == 'jtvnw.net' ||
                host.endsWith('.jtvnw.net') ||
                host == 'twitchcdn.net' ||
                host.endsWith('.twitchcdn.net') ||
                host == 'twitchsvc.net' ||
                host.endsWith('.twitchsvc.net')) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );

    final platformController = _controller.platform;
    if (platformController is AndroidWebViewController) {
      platformController.setMediaPlaybackRequiresUserGesture(false);
    }

    _loadEmbed();
  }

  @override
  void didUpdateWidget(covariant PrivacyTwitchPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeType != widget.routeType ||
        oldWidget.mediaId.trim() != widget.mediaId.trim()) {
      _loadEmbed();
    }
  }

  void _cancelWatchdog() {
    _loadWatchdog?.cancel();
    _loadWatchdog = null;
  }

  void _triggerRestriction(String message) {
    _cancelWatchdog();
    if (!mounted || _isRestricted) return;
    setState(() {
      _isLoading = false;
      _isRestricted = true;
      _restrictionMessage = message;
    });
  }

  void _startLoadWatchdog() {
    _cancelWatchdog();
    _loadWatchdog = Timer(_loadWatchdogTimeout, () {
      if (!mounted || _isFrameLoaded || _isRestricted) return;
      _triggerRestriction(
        'Twitch embedded playback timed out or was blocked. Tap Open in Browser to watch externally.',
      );
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';
      if (event == 'loaded') {
        _isFrameLoaded = true;
        _cancelWatchdog();
        if (_isLoading) {
          setState(() => _isLoading = false);
        }
        return;
      }
      if (event == 'error') {
        final reason = data['reason']?.toString().trim();
        _triggerRestriction(
          (reason != null && reason.isNotEmpty)
              ? reason
              : 'This Twitch stream, VOD, or clip could not play inside Usher. Tap Open in Browser to watch externally.',
        );
      }
    } catch (_) {}
  }

  String _buildEmbedSrc(TwitchRouteType type, String cleanId) {
    final encoded = Uri.encodeQueryComponent(cleanId);
    switch (type) {
      case TwitchRouteType.channel:
        return 'https://player.twitch.tv/?channel=$encoded&parent=$_parentHost&autoplay=true&muted=false';
      case TwitchRouteType.video:
        return 'https://player.twitch.tv/?video=$encoded&parent=$_parentHost&autoplay=true&muted=false';
      case TwitchRouteType.clip:
        return 'https://clips.twitch.tv/embed?clip=$encoded&parent=$_parentHost&autoplay=true&muted=false';
    }
  }

  String _buildEmbedHtml(String iframeSrc) {
    final escapedSrc = iframeSrc
        .replaceAll('&', '&amp;')
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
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
    id="usher-twitch-frame"
    src="$escapedSrc"
    allow="autoplay; fullscreen; picture-in-picture; encrypted-media"
    allowfullscreen>
  </iframe>
  <script>
    (function() {
      var frame = document.getElementById('usher-twitch-frame');
      function post(obj) {
        if (!window.UsherTwitchBridge) return;
        try {
          window.UsherTwitchBridge.postMessage(JSON.stringify(obj));
        } catch (_) {}
      }
      if (!frame) {
        post({ event: 'error', reason: 'Twitch embed container failed to mount.' });
        return;
      }
      frame.addEventListener('load', function() {
        post({ event: 'loaded' });
      });
      frame.addEventListener('error', function() {
        post({ event: 'error', reason: 'Twitch embed failed to load inside Usher. Tap Open in Browser to watch externally.' });
      });
    })();
  </script>
</body>
</html>
''';
  }

  Future<void> _clearSessionStorage() async {
    try {
      await _cookieManager.clearCookies();
    } catch (_) {}
    try {
      await _controller.clearCache();
    } catch (_) {}
    try {
      await _controller.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _loadEmbed() async {
    final generation = ++_loadGeneration;
    _cancelWatchdog();
    final cleanId = widget.mediaId.trim();

    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
        _isFrameLoaded = false;
      });
    }

    await _clearSessionStorage();
    if (!mounted || generation != _loadGeneration) return;

    if (cleanId.isEmpty) {
      _triggerRestriction(
        'Invalid Twitch link format. Tap Open in Browser to watch externally.',
      );
      return;
    }

    _startLoadWatchdog();

    final iframeSrc = _buildEmbedSrc(widget.routeType, cleanId);
    await _controller.loadHtmlString(
      _buildEmbedHtml(iframeSrc),
      baseUrl: _baseUrl,
    );
  }

  @override
  void dispose() {
    _cancelWatchdog();
    _cookieManager.clearCookies();
    _controller.clearCache();
    _controller.clearLocalStorage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final watchUrl = widget.originalUrl.trim().isNotEmpty
        ? widget.originalUrl.trim()
        : 'https://www.twitch.tv/${Uri.encodeComponent(widget.mediaId.trim())}';

    return Container(
      width: double.infinity,
      height: double.infinity,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          WebViewWidget(controller: _controller),
          if (_isLoading && !_isRestricted)
            Container(
              color: Colors.black,
              alignment: Alignment.center,
              child: const CircularProgressIndicator(color: Colors.amber),
            ),
          if (_isRestricted)
            PlaybackRestrictionOverlay(
              externalUrl: watchUrl,
              title: PlaybackRestrictionOverlay.defaultTitle,
              message: _restrictionMessage,
              onRetry: _loadEmbed,
            ),
        ],
      ),
    );
  }
}
