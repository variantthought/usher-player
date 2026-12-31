import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/services/real_view_tracker.dart';
import '../../router/player_router.dart';
import 'android_webview_config.dart';
import 'playback_restriction_overlay.dart';
import 'fit_mode.dart';
import 'web_iframe_view.dart';

class PrivacyTwitchPlayer extends StatefulWidget {
  final TwitchRouteType routeType;
  final String mediaId;
  final String originalUrl;
  final FitMode fit;
  final PlaybackProgressCallback? onPlaybackProgress;

  const PrivacyTwitchPlayer({
    super.key,
    required this.routeType,
    required this.mediaId,
    required this.originalUrl,
    this.fit = FitMode.fit,
    this.onPlaybackProgress,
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

  WebViewController? _controller;
  WebViewCookieManager? _cookieManager;
  Timer? _loadWatchdog;
  Timer? _liveProgressTimer;

  int _loadGeneration = 0;
  int _webReloadNonce = 0;
  bool _isLoading = true;
  bool _isRestricted = false;
  bool _isFrameLoaded = false;
  String _restrictionMessage =
      'This Twitch stream, VOD, or clip could not play inside Usher. Tap Open in Browser to watch externally.';

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _isLoading = false;
      if (widget.mediaId.trim().isEmpty) {
        _isRestricted = true;
        _restrictionMessage =
            'Invalid Twitch link format. Tap Open in Browser to watch externally.';
      }
      return;
    }

    _cookieManager = WebViewCookieManager();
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

    configureAndroidWebView(_controller!);

    _loadEmbed();
  }

  Future<void> _applyMobileFitMode() async {
    if (kIsWeb || _controller == null) return;
    final js = switch (widget.fit) {
      FitMode.fit => r'''
            (function() {
              var f = document.getElementById('usher-twitch-frame');
              if (f) {
                f.style.objectFit = 'contain';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'none';
              }
            })();
          ''',
      FitMode.zoom => r'''
            (function() {
              var f = document.getElementById('usher-twitch-frame');
              if (f) {
                f.style.objectFit = 'cover';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'scale(1.11)';
              }
            })();
          ''',
      FitMode.fill => r'''
            (function() {
              var f = document.getElementById('usher-twitch-frame');
              if (f) {
                f.style.objectFit = 'cover';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'scale(1.34)';
              }
            })();
          ''',
    };
    try {
      await _controller?.runJavaScript(js);
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant PrivacyTwitchPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.routeType != widget.routeType ||
        oldWidget.mediaId.trim() != widget.mediaId.trim()) {
      _stopLiveProgress();
      if (kIsWeb) {
        setState(() {
          _isLoading = false;
          _isRestricted = widget.mediaId.trim().isEmpty;
          _webReloadNonce++;
        });
      } else {
        _loadEmbed();
      }
    } else if (oldWidget.fit != widget.fit && !kIsWeb) {
      _applyMobileFitMode();
    }
  }

  void _cancelWatchdog() {
    _loadWatchdog?.cancel();
    _loadWatchdog = null;
  }

  void _stopLiveProgress() {
    _liveProgressTimer?.cancel();
    _liveProgressTimer = null;
  }

  /// Reports playback from the state messages the Twitch player posts to its
  /// parent page. Loading the embed alone never counts as playback. Clips post
  /// no state, so they report nothing.
  void _handlePlayerMessage(dynamic message) {
    if (message is! Map || message['params'] is! Map) return;
    final params = message['params'] as Map;
    final playback = params['playback']?.toString().toLowerCase();
    if (playback == null) return;
    final isPlaying = playback == 'playing';

    if (widget.routeType == TwitchRouteType.channel) {
      _reportLiveProgress(isPlaying: isPlaying);
      return;
    }
    widget.onPlaybackProgress?.call(
      PlaybackProgress(
        isPlaying: isPlaying,
        position: PlaybackProgress.parseSeconds(params['currentTime']),
        duration: PlaybackProgress.parseSeconds(params['duration']),
      ),
    );
  }

  /// Live streams have no usable position, so a timer samples the playing time.
  void _reportLiveProgress({required bool isPlaying}) {
    widget.onPlaybackProgress?.call(
      PlaybackProgress(isPlaying: isPlaying, isLive: true),
    );
    if (!isPlaying) {
      _stopLiveProgress();
      return;
    }
    _liveProgressTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      widget.onPlaybackProgress?.call(
        const PlaybackProgress(isPlaying: true, isLive: true),
      );
    });
  }

  void _handleWebIframeMessage(String origin, String data) {
    if (!mounted || origin != 'https://player.twitch.tv') return;
    try {
      _handlePlayerMessage(jsonDecode(data));
    } catch (_) {}
  }

  void _triggerRestriction(String message) {
    _cancelWatchdog();
    _stopLiveProgress();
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
      if (event == 'player') {
        _handlePlayerMessage(data['message']);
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

  String _buildEmbedSrc(
    TwitchRouteType type,
    String cleanId, {
    String parentHost = _parentHost,
  }) {
    final encoded = Uri.encodeQueryComponent(cleanId);
    final encodedParent = Uri.encodeQueryComponent(parentHost);
    switch (type) {
      case TwitchRouteType.channel:
        return 'https://player.twitch.tv/?channel=$encoded&parent=$encodedParent&autoplay=true&muted=false';
      case TwitchRouteType.video:
        return 'https://player.twitch.tv/?video=$encoded&parent=$encodedParent&autoplay=true&muted=false';
      case TwitchRouteType.clip:
        return 'https://clips.twitch.tv/embed?clip=$encoded&parent=$encodedParent&autoplay=true&muted=false';
    }
  }

  String _buildEmbedHtml(String iframeSrc) {
    final escapedSrc = iframeSrc
        .replaceAll('&', '&amp;')
        .replaceAll('"', '&quot;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
    final initialFitCss = switch (widget.fit) {
      FitMode.fit =>
        'object-fit: contain; transform-origin: center center; transform: none;',
      FitMode.zoom =>
        'object-fit: cover; transform-origin: center center; transform: scale(1.11);',
      FitMode.fill =>
        'object-fit: cover; transform-origin: center center; transform: scale(1.34);',
    };
    return '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <meta name="referrer" content="strict-origin-when-cross-origin">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100%; height: 100%; background-color: #000000; overflow: hidden; }
    iframe { width: 100%; height: 100%; border: 0; display: block; background-color: #000000; $initialFitCss }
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
      window.addEventListener('message', function(event) {
        if (event.origin !== 'https://player.twitch.tv') return;
        try {
          var message = typeof event.data === 'string' ? JSON.parse(event.data) : event.data;
          if (!message || !message.params || typeof message.params.playback === 'undefined') return;
          post({
            event: 'player',
            message: {
              params: {
                playback: message.params.playback,
                currentTime: message.params.currentTime,
                duration: message.params.duration
              }
            }
          });
        } catch (_) {}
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
    if (kIsWeb) return;
    try {
      await _cookieManager?.clearCookies();
    } catch (_) {}
    try {
      await _controller?.clearCache();
    } catch (_) {}
    try {
      await _controller?.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _loadEmbed() async {
    if (kIsWeb) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRestricted = widget.mediaId.trim().isEmpty;
          _webReloadNonce++;
        });
      }
      return;
    }
    final generation = ++_loadGeneration;
    _cancelWatchdog();
    _stopLiveProgress();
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
    await _controller?.loadHtmlString(
      _buildEmbedHtml(iframeSrc),
      baseUrl: _baseUrl,
    );
  }

  @override
  void dispose() {
    _cancelWatchdog();
    _stopLiveProgress();
    if (!kIsWeb) {
      _cookieManager?.clearCookies();
      _controller?.clearCache();
      _controller?.clearLocalStorage();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cleanId = widget.mediaId.trim();
    final watchUrl = widget.originalUrl.trim().isNotEmpty
        ? widget.originalUrl.trim()
        : 'https://www.twitch.tv/${Uri.encodeComponent(cleanId)}';

    if (kIsWeb) {
      final host = Uri.base.host.trim();
      final effectiveParent = host.isNotEmpty ? host : _parentHost;
      final iframeSrc = cleanId.isNotEmpty
          ? _buildEmbedSrc(
              widget.routeType,
              cleanId,
              parentHost: effectiveParent,
            )
          : '';
      return Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(color: Color(0xFF000000)),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cleanId.isNotEmpty && !_isRestricted)
              WebIframeView(
                key: ValueKey(
                  'twitch_${widget.routeType.name}_${cleanId}_$_webReloadNonce',
                ),
                src: iframeSrc,
                title: 'Twitch video player',
                allow: 'autoplay; fullscreen; picture-in-picture; encrypted-media',
                fit: widget.fit,
                onMessage: _handleWebIframeMessage,
              ),
            if (cleanId.isEmpty || _isRestricted)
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

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(color: Color(0xFF000000)),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_controller != null) WebViewWidget(controller: _controller!),
          if (_isLoading && !_isRestricted)
            Container(
              color: const Color(0xFF000000),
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
