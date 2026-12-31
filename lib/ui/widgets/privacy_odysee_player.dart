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

class PrivacyOdyseePlayer extends StatefulWidget {
  final String claimName;
  final String claimId;
  final String originalUrl;
  final FitMode fit;
  final PlaybackProgressCallback? onPlaybackProgress;

  const PrivacyOdyseePlayer({
    super.key,
    required this.claimName,
    required this.claimId,
    required this.originalUrl,
    this.fit = FitMode.fit,
    this.onPlaybackProgress,
  });

  @override
  State<PrivacyOdyseePlayer> createState() => _PrivacyOdyseePlayerState();
}

class _PrivacyOdyseePlayerState extends State<PrivacyOdyseePlayer> {
  // A video uploaded minutes ago can take half a minute to start on Odysee.
  static const Duration _loadWatchdogTimeout = Duration(seconds: 75);
  static const String _odyseeOrigin = 'https://odysee.com/';
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  WebViewController? _controller;
  WebViewCookieManager? _cookieManager;
  Timer? _loadWatchdog;

  int _loadGeneration = 0;
  int _webReloadNonce = 0;
  bool _isLoading = true;
  bool _isRestricted = false;
  bool _isPlayerReady = false;
  String _restrictionMessage =
      'This Odysee video could not start inside Usher. Tap Open in Browser to watch externally.';

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _isLoading = false;
      if (widget.claimName.trim().isEmpty || widget.claimId.trim().isEmpty) {
        _isRestricted = true;
        _restrictionMessage =
            PlaybackRestrictionOverlay.extensionRestrictionMessage;
      }
      return;
    }

    _cookieManager = WebViewCookieManager();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_chromeMobileUserAgent)
      ..addJavaScriptChannel(
        'UsherOdyseeBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          _handleBridgeMessage(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true) {
              _triggerRestriction(
                'Unable to load Odysee player inside Usher (network or provider restriction). Tap Open in Browser to watch externally.',
              );
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            // The page itself never leaves the player: a tap on the video's
            // title would open the full Odysee site, with its privacy notice.
            if (request.isMainFrame) {
              return request.url == 'about:blank' || request.url == _odyseeOrigin
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            }
            if (request.url == 'about:blank' ||
                host == 'odysee.com' ||
                host.endsWith('.odysee.com') ||
                host == 'lbry.tv' ||
                host.endsWith('.lbry.tv')) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );

    configureAndroidWebView(_controller!);

    _loadEmbed();
  }

  Future<void> _applyMobileFitStyle() async {
    if (kIsWeb || _controller == null) return;
    try {
      await _controller?.runJavaScript(
        "window.usherSetFit && window.usherSetFit('$_fitValue');",
      );
    } catch (_) {}
  }

  String get _fitValue => switch (widget.fit) {
    FitMode.fit => 'contain',
    FitMode.zoom => 'zoom-contain',
    FitMode.fill => 'cover',
  };

  @override
  void didUpdateWidget(covariant PrivacyOdyseePlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.claimName.trim() != widget.claimName.trim() ||
        oldWidget.claimId.trim() != widget.claimId.trim()) {
      if (kIsWeb) {
        final invalid = widget.claimName.trim().isEmpty ||
            widget.claimId.trim().isEmpty;
        setState(() {
          _isLoading = false;
          _isRestricted = invalid;
          _restrictionMessage = invalid
              ? PlaybackRestrictionOverlay.extensionRestrictionMessage
              : _restrictionMessage;
          _webReloadNonce++;
        });
      } else {
        _loadEmbed();
      }
    } else if (oldWidget.fit != widget.fit && !kIsWeb) {
      _applyMobileFitStyle();
    }
  }

  void _cancelWatchdog() {
    _loadWatchdog?.cancel();
    _loadWatchdog = null;
  }

  void _handleWebIframeError() {
    _triggerRestriction(PlaybackRestrictionOverlay.extensionRestrictionMessage);
  }

  void _handleWebIframeMessage(String origin, String data) {
    if (!mounted || _isRestricted) return;
    if (PlaybackRestrictionOverlay.isWebEmbedErrorMessage(data)) {
      _triggerRestriction(
        PlaybackRestrictionOverlay.extensionRestrictionMessage,
      );
      return;
    }
    final progress = PlaybackProgress.tryParseEmbedMessage(data);
    if (progress != null) widget.onPlaybackProgress?.call(progress);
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
    if (!mounted || _isPlayerReady || _isRestricted) return;
    _loadWatchdog = Timer(_loadWatchdogTimeout, () {
      if (!mounted || _isPlayerReady || _isRestricted) return;
      _triggerRestriction(
        'Odysee is not sending this video yet. Tap Retry, or Open in Browser.',
      );
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';

      if (event == 'progress') {
        widget.onPlaybackProgress?.call(PlaybackProgress.fromBridge(data));
        return;
      }

      if (event == 'ready') {
        _cancelWatchdog();
        _isPlayerReady = true;
        if (_isLoading || _isRestricted) {
          setState(() {
            _isLoading = false;
            _isRestricted = false;
          });
        }
        return;
      }

      if (event == 'restricted') {
        final reason = data['reason']?.toString().trim();
        _triggerRestriction(
          (reason != null && reason.isNotEmpty)
              ? reason
              : 'This Odysee video is unavailable or restricted for embedded playback. Tap Open in Browser to watch externally.',
        );
      }
    } catch (_) {}
  }

  /// A page of ours that holds Odysee's player in a frame. Odysee shows its
  /// privacy notice only when its player is opened as a page of its own.
  /// Loaded under Odysee's address, so it may follow the video in the frame.
  static String _buildHostHtml(String embedUrl, {String fit = 'contain'}) {
    final src = const HtmlEscape(HtmlEscapeMode.attribute).convert(embedUrl);
    return _hostHtml.replaceFirst('%SRC%', src).replaceFirst('%FIT%', fit);
  }

  static const String _hostHtml = r'''
<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<style>
  html, body { margin: 0; padding: 0; width: 100%; height: 100%; background: #000; overflow: hidden; }
  iframe { display: block; width: 100%; height: 100%; border: 0; background: #000; }
</style>
</head>
<body>
<iframe id="player" src="%SRC%" allow="autoplay; fullscreen; encrypted-media; picture-in-picture" allowfullscreen></iframe>
<script>
(function() {
  var frame = document.getElementById('player');
  var fit = '%FIT%';
  var isReady = false;
  var isOver = false;
  var lastSentAt = 0;
  var goneChecks = 0;
  var gone = ['nothing here', 'no content found', 'claim not found', 'content is unavailable',
    'video is unavailable', 'cannot be embedded', 'removed due to a dmca', 'content blocked'];

  function post(message) {
    try { window.UsherOdyseeBridge.postMessage(JSON.stringify(message)); } catch (_) {}
  }
  function ready() {
    if (isReady) return;
    isReady = true;
    post({ event: 'ready' });
  }
  function onMedia(e) {
    var v = e.target;
    if (!v || typeof v.currentTime !== 'number') return;
    // Only a picture on screen counts, not a player still waiting for one.
    if (e.type === 'loadeddata' || e.type === 'playing' || v.currentTime > 0) {
      if (v.readyState >= 2) ready();
    }
    if (e.type === 'loadeddata') return;
    var now = Date.now();
    if (e.type === 'timeupdate' && now - lastSentAt < 900) return;
    lastSentAt = now;
    post({
      event: 'progress',
      isPlaying: !v.paused && !v.ended,
      currentTime: v.currentTime,
      duration: isFinite(v.duration) && v.duration > 0 ? v.duration : null,
      isLive: v.duration === Infinity
    });
  }
  function applyFit(doc) {
    var style = doc.getElementById('usher-fit-style');
    if (!style) {
      style = doc.createElement('style');
      style.id = 'usher-fit-style';
      (doc.head || doc.documentElement).appendChild(style);
    }
    var css;
    if (fit === 'zoom-contain') {
      css = 'object-fit: contain !important; transform: scale(1.11) !important; transform-origin: center center !important;';
    } else {
      css = 'object-fit: ' + fit + ' !important;';
    }
    style.textContent = 'video { ' + css + ' }';
  }
  window.usherSetFit = function(value) {
    fit = value;
    try { applyFit(frame.contentDocument); } catch (_) {}
  };
  function check() {
    if (isOver) return;
    var doc = null;
    try { doc = frame.contentDocument; } catch (_) {}
    if (!doc || !doc.documentElement || doc.URL === 'about:blank') return;
    if (!doc.__usherHooked) {
      doc.__usherHooked = true;
      ['loadeddata', 'playing', 'pause', 'seeked', 'ended', 'timeupdate'].forEach(function(type) {
        doc.addEventListener(type, onMedia, true);
      });
      applyFit(doc);
    }
    if (isReady) return;
    var videos = doc.querySelectorAll('video');
    for (var i = 0; i < videos.length; i++) {
      if (videos[i].readyState >= 2) { ready(); return; }
    }
    if (videos.length) return;
    var text = doc.body ? (doc.body.innerText || '').toLowerCase() : '';
    for (var j = 0; j < gone.length; j++) {
      if (text.indexOf(gone[j]) !== -1) {
        // Must stay for 3 seconds: it can flash by while the page loads.
        if (++goneChecks < 6) return;
        isOver = true;
        post({
          event: 'restricted',
          reason: 'This Odysee video is unavailable or restricted for embedded playback. Tap Open in Browser to watch externally.'
        });
        return;
      }
    }
    goneChecks = 0;
  }
  setInterval(check, 500);
  frame.addEventListener('load', function() {
    var doc = null;
    try { doc = frame.contentDocument; } catch (_) {}
    // The video cannot be followed here, so leave Odysee's player uncovered.
    if (!doc) ready();
    check();
  });
})();
</script>
</body>
</html>
''';

  /// Forgets cookies and saved data. Odysee's own program files stay cached:
  /// they hold nothing about the user, and make the next video start sooner.
  Future<void> _clearSessionStorage() async {
    if (kIsWeb) return;
    try {
      await _cookieManager?.clearCookies();
    } catch (_) {}
    try {
      await _controller?.clearLocalStorage();
    } catch (_) {}
  }

  /// Appends `autoplay=1` to the embed URL when missing.
  static String _withAutoplay(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.queryParameters.containsKey('autoplay')) return url;
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      'autoplay': '1',
    }).toString();
  }

  Future<void> _loadEmbed() async {
    if (kIsWeb) {
      final invalid = widget.claimName.trim().isEmpty ||
          widget.claimId.trim().isEmpty;
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRestricted = invalid;
          _restrictionMessage = invalid
              ? PlaybackRestrictionOverlay.extensionRestrictionMessage
              : _restrictionMessage;
          _webReloadNonce++;
        });
      }
      return;
    }
    final generation = ++_loadGeneration;
    _cancelWatchdog();
    final cleanName = widget.claimName.trim();
    final cleanId = widget.claimId.trim();

    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
        _isPlayerReady = false;
      });
    }

    await _clearSessionStorage();
    if (!mounted || generation != _loadGeneration) return;

    if (cleanName.isEmpty || cleanId.isEmpty) {
      _triggerRestriction(
        'Invalid Odysee video link format. Tap Open in Browser to watch externally.',
      );
      return;
    }

    final embedUrl = _withAutoplay(
      PlayerRouter.buildOdyseeEmbedUrl(cleanName, cleanId),
    );
    final uri = Uri.tryParse(embedUrl);
    if (uri == null || !uri.hasScheme) {
      _triggerRestriction(
        'Invalid Odysee embed URL. Tap Open in Browser to watch externally.',
      );
      return;
    }

    await _controller?.loadHtmlString(
      _buildHostHtml(embedUrl, fit: _fitValue),
      baseUrl: _odyseeOrigin,
    );
    if (!mounted || generation != _loadGeneration) return;

    _startLoadWatchdog();
  }

  @override
  void dispose() {
    _cancelWatchdog();
    if (!kIsWeb) {
      _cookieManager?.clearCookies();
      _controller?.clearLocalStorage();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fallbackUrl = widget.originalUrl.trim().isNotEmpty
        ? widget.originalUrl.trim()
        : PlayerRouter.buildOdyseeCanonicalUrl(
            widget.claimName,
            widget.claimId,
          );

    if (kIsWeb) {
      final cleanName = widget.claimName.trim();
      final cleanId = widget.claimId.trim();
      final valid = cleanName.isNotEmpty && cleanId.isNotEmpty;
      final embedUrl =
          valid ? _withAutoplay(PlayerRouter.buildOdyseeEmbedUrl(cleanName, cleanId)) : '';
      return Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(color: Color(0xFF000000)),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (valid && !_isRestricted)
              WebIframeView(
                key: ValueKey('odysee_${cleanName}_${cleanId}_$_webReloadNonce'),
                src: embedUrl,
                title: 'Odysee video player',
                fit: widget.fit,
                onError: _handleWebIframeError,
                onMessage: _handleWebIframeMessage,
              ),
            if (!valid || _isRestricted)
              PlaybackRestrictionOverlay(
                externalUrl: fallbackUrl,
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
            const IgnorePointer(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Colors.amber),
                    SizedBox(height: 12),
                    Text(
                      'Waiting for Odysee...',
                      style: TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          if (_isRestricted)
            PlaybackRestrictionOverlay(
              externalUrl: fallbackUrl,
              title: PlaybackRestrictionOverlay.defaultTitle,
              message: _restrictionMessage,
              onRetry: _loadEmbed,
            ),
        ],
      ),
    );
  }
}
