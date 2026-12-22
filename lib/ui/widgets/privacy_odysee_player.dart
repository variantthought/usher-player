import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../router/player_router.dart';
import 'android_webview_config.dart';
import 'playback_restriction_overlay.dart';
import 'web_iframe_view.dart';

class PrivacyOdyseePlayer extends StatefulWidget {
  final String claimName;
  final String claimId;
  final String originalUrl;
  final BoxFit fit;
  final void Function({
    required bool isPlaying,
    Duration? position,
    Duration? duration,
  })? onPlaybackStateChanged;
  final VoidCallback? onPlaybackStopped;

  const PrivacyOdyseePlayer({
    super.key,
    required this.claimName,
    required this.claimId,
    required this.originalUrl,
    this.fit = BoxFit.contain,
    this.onPlaybackStateChanged,
    this.onPlaybackStopped,
  });

  @override
  State<PrivacyOdyseePlayer> createState() => _PrivacyOdyseePlayerState();
}

class _PrivacyOdyseePlayerState extends State<PrivacyOdyseePlayer> {
  static const Duration _loadWatchdogTimeout = Duration(seconds: 10);
  static const Duration _webRestrictionTimeout = Duration(seconds: 6);
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  WebViewController? _controller;
  WebViewCookieManager? _cookieManager;
  Timer? _loadWatchdog;
  Timer? _webWatchdog;

  int _loadGeneration = 0;
  int _webReloadNonce = 0;
  bool _isLoading = true;
  bool _isRestricted = false;
  bool _isBuffering = false;
  bool _isPlayerReady = false;
  bool _hasWebPlaybackStarted = false;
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
      } else {
        _startWebWatchdog();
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
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            _injectPlaybackDetector();
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true && !_isBuffering) {
              _triggerRestriction(
                'Unable to load Odysee player inside Usher (network or provider restriction). Tap Open in Browser to watch externally.',
              );
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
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
    final fitValue = widget.fit == BoxFit.cover ? 'cover' : 'contain';
    final js = '''
      (function() {
        try {
          var style = document.getElementById('usher-fit-style');
          if (!style) {
            style = document.createElement('style');
            style.id = 'usher-fit-style';
            if (document.head) document.head.appendChild(style);
          }
          style.textContent = 'html, body { margin: 0 !important; padding: 0 !important; width: 100% !important; height: 100% !important; background: #000000 !important; overflow: hidden !important; } video { object-fit: $fitValue !important; background: #000000 !important; }';
        } catch (_) {}
      })();
    ''';
    try {
      await _controller?.runJavaScript(js);
    } catch (_) {}
  }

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
          _hasWebPlaybackStarted = false;
          _restrictionMessage = invalid
              ? PlaybackRestrictionOverlay.extensionRestrictionMessage
              : _restrictionMessage;
          _webReloadNonce++;
        });
        if (!invalid) {
          _startWebWatchdog();
        } else {
          _webWatchdog?.cancel();
        }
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

  void _startWebWatchdog() {
    _webWatchdog?.cancel();
    _hasWebPlaybackStarted = false;
    _webWatchdog = Timer(_webRestrictionTimeout, () {
      if (!mounted || _hasWebPlaybackStarted || _isRestricted) return;
      _triggerRestriction(PlaybackRestrictionOverlay.extensionRestrictionMessage);
    });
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
    if (PlaybackRestrictionOverlay.isWebEmbedPlaybackAdvancingMessage(data)) {
      _hasWebPlaybackStarted = true;
      _webWatchdog?.cancel();
      widget.onPlaybackStateChanged?.call(isPlaying: true);
    }
  }

  void _triggerRestriction(String message) {
    _cancelWatchdog();
    widget.onPlaybackStopped?.call();
    if (!mounted || _isRestricted || _isBuffering) return;
    setState(() {
      _isLoading = false;
      _isRestricted = true;
      _restrictionMessage = message;
    });
  }

  void _startLoadWatchdog() {
    _cancelWatchdog();
    if (!mounted || _isPlayerReady || _isBuffering || _isRestricted) return;
    _loadWatchdog = Timer(_loadWatchdogTimeout, () {
      if (!mounted || _isPlayerReady || _isBuffering || _isRestricted) return;
      _triggerRestriction(
        'Odysee embedded playback timed out or was blocked. Tap Open in Browser to watch externally.',
      );
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';

      if (event == 'buffering') {
        _cancelWatchdog();
        _isBuffering = true;
        _isPlayerReady = true;
        widget.onPlaybackStateChanged?.call(isPlaying: false);
        if (_isLoading || _isRestricted) {
          setState(() {
            _isLoading = false;
            _isRestricted = false;
          });
        }
        return;
      }

      if (event == 'playing') {
        _cancelWatchdog();
        _isBuffering = false;
        _isPlayerReady = true;
        widget.onPlaybackStateChanged?.call(isPlaying: true);
        if (_isLoading || _isRestricted) {
          setState(() {
            _isLoading = false;
            _isRestricted = false;
          });
        }
        return;
      }

      if (event == 'paused') {
        _isBuffering = false;
        widget.onPlaybackStateChanged?.call(isPlaying: false);
        return;
      }

      if (event == 'progress') {
        final isPlaying = data['isPlaying'] == true;
        final rawPos = data['currentTime'];
        final rawDur = data['duration'];
        final posSec = rawPos is num ? rawPos.toDouble() : null;
        final durSec = rawDur is num ? rawDur.toDouble() : null;
        widget.onPlaybackStateChanged?.call(
          isPlaying: isPlaying,
          position: (posSec != null && posSec.isFinite && posSec >= 0)
              ? Duration(milliseconds: (posSec * 1000).round())
              : null,
          duration: (durSec != null && durSec.isFinite && durSec > 0)
              ? Duration(milliseconds: (durSec * 1000).round())
              : null,
        );
        return;
      }

      if (event == 'ready') {
        _cancelWatchdog();
        _isBuffering = false;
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

  Future<void> _injectPlaybackDetector() async {
    const js = r'''
      (function() {
        try {
          var style = document.createElement('style');
          style.textContent = 'html, body { margin: 0 !important; padding: 0 !important; width: 100% !important; height: 100% !important; background: #000 !important; overflow: hidden !important; }';
          if (document.head) document.head.appendChild(style);
        } catch (_) {}
        if (window.__usherOdyseeHooked) return;
        window.__usherOdyseeHooked = true;
        var notifiedReady = false;
        function post(obj) {
          if (!window.UsherOdyseeBridge) return;
          try {
            window.UsherOdyseeBridge.postMessage(JSON.stringify(obj));
          } catch (_) {}
        }
        function notifyReady() {
          if (notifiedReady) return;
          notifiedReady = true;
          post({ event: 'ready' });
        }
        function scanOdyseeDom(isFinalCheck) {
          try {
            var text = (document.body && document.body.innerText) ? document.body.innerText.toLowerCase() : '';
            if (text && (
                text.indexOf('nothing here') !== -1 ||
                text.indexOf('claim not found') !== -1 ||
                text.indexOf('content is unavailable') !== -1 ||
                text.indexOf('video is unavailable') !== -1 ||
                text.indexOf('cannot be embedded') !== -1 ||
                text.indexOf('removed due to a dmca') !== -1 ||
                text.indexOf('content blocked') !== -1)) {
              post({
                event: 'restricted',
                reason: 'This Odysee video is unavailable or restricted for embedded playback. Tap Open in Browser to watch externally.'
              });
              return;
            }
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
              var v = videos[i];
              if (!v.__usherBound) {
                v.__usherBound = true;
                var emitProgress = function() {
                  var dur = (typeof v.duration === 'number' && isFinite(v.duration) && v.duration > 0) ? v.duration : 0;
                  var cur = (typeof v.currentTime === 'number' && isFinite(v.currentTime) && v.currentTime >= 0) ? v.currentTime : 0;
                  post({
                    event: 'progress',
                    isPlaying: !v.paused && !v.ended && v.readyState >= 2,
                    currentTime: v.ended && dur > 0 ? dur : cur,
                    duration: dur
                  });
                };
                v.addEventListener('waiting', function() {
                  post({ event: 'buffering' });
                });
                v.addEventListener('pause', emitProgress);
                v.addEventListener('ended', emitProgress);
                v.addEventListener('timeupdate', emitProgress);
                v.addEventListener('loadstart', notifyReady);
                v.addEventListener('loadedmetadata', notifyReady);
                v.addEventListener('loadeddata', notifyReady);
                v.addEventListener('canplay', notifyReady);
                v.addEventListener('playing', function() {
                  post({ event: 'playing' });
                  emitProgress();
                });
              }
              if (v.readyState >= 1 || (v.videoWidth > 0 && v.videoHeight > 0)) {
                if (v.paused) {
                  try { v.play(); } catch (_) {}
                }
                notifyReady();
                return;
              }
            }
            var playerRoot = document.querySelector('video, .video-js, .vjs-tech, .file-viewer');
            if (playerRoot) {
              var rect = playerRoot.getBoundingClientRect();
              if (rect && rect.width > 40 && rect.height > 40) {
                notifyReady();
                return;
              }
            }
            if (isFinalCheck && !notifiedReady) {
              post({
                event: 'restricted',
                reason: 'Odysee player could not initialize inside Usher. Tap Open in Browser to watch externally.'
              });
            }
          } catch (_) {}
        }
        setTimeout(function() { scanOdyseeDom(false); }, 1200);
        setTimeout(function() { scanOdyseeDom(false); }, 3500);
        setTimeout(function() { scanOdyseeDom(true); }, 7500);
      })();
    ''';
    try {
      await _controller?.runJavaScript(js);
      await _applyMobileFitStyle();
    } catch (_) {}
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
          _hasWebPlaybackStarted = false;
          _restrictionMessage = invalid
              ? PlaybackRestrictionOverlay.extensionRestrictionMessage
              : _restrictionMessage;
          _webReloadNonce++;
        });
      }
      if (!invalid) {
        _startWebWatchdog();
      } else {
        _webWatchdog?.cancel();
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
        _isBuffering = false;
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

    await _controller?.loadRequest(uri);
    if (!mounted || generation != _loadGeneration) return;

    _startLoadWatchdog();
  }

  @override
  void dispose() {
    _cancelWatchdog();
    _webWatchdog?.cancel();
    if (!kIsWeb) {
      _cookieManager?.clearCookies();
      _controller?.clearCache();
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
            Container(
              color: const Color(0xFF000000),
              alignment: Alignment.center,
              child: const CircularProgressIndicator(color: Colors.amber),
            ),
          if (_isRestricted && !_isBuffering)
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
