import 'dart:async';
import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'android_webview_config.dart';
import 'playback_restriction_overlay.dart';
import 'web_iframe_view.dart';

class PrivacyYtPlayer extends StatefulWidget {
  final String videoId;
  final BoxFit fit;
  final bool autoCaptions;
  final void Function({
    required bool isPlaying,
    Duration? position,
    Duration? duration,
    bool isLive,
  })? onPlaybackStateChanged;
  final VoidCallback? onPlaybackStopped;

  const PrivacyYtPlayer({
    super.key,
    required this.videoId,
    this.fit = BoxFit.contain,
    this.autoCaptions = true,
    this.onPlaybackStateChanged,
    this.onPlaybackStopped,
  });

  /// Builds YouTube embed query parameters for phone-language Auto-CC
  /// (Milestone CC 0.0.3). Returns empty string when [autoCaptions] is false.
  static String buildCaptionQueryParams({
    required bool autoCaptions,
    String? languageCode,
  }) {
    if (!autoCaptions) return '';
    var lang =
        (languageCode ?? PlatformDispatcher.instance.locale.languageCode)
            .trim()
            .toLowerCase();
    if (lang.isEmpty || lang == 'und') lang = 'en';
    final enc = Uri.encodeComponent(lang);
    return '&cc_load_policy=1&hl=$enc&cc_lang_pref=$enc';
  }

  @override
  State<PrivacyYtPlayer> createState() => PrivacyYtPlayerState();
}

class PrivacyYtPlayerState extends State<PrivacyYtPlayer> {
  static const String _appOrigin = 'https://usherplayer.app';
  static const Duration _startupWatchdogTimeout = Duration(seconds: 15);
  static const Set<int> _restrictionErrorCodes = {100, 101, 150, 152, 153};
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N981U) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  WebViewController? _controller;
  WebViewCookieManager? _cookieManager;
  Timer? _playbackWatchdog;
  GlobalKey<WebIframeViewState> _webIframeKey = GlobalKey<WebIframeViewState>();

  int _loadGeneration = 0;
  bool _isChecking = true;
  bool _isRestricted = false;
  bool _isBuffering = false;
  bool _hasStartedPlaying = false;
  bool _isActivelyPlaying = false;
  Duration? _latestPosition;
  Duration? _latestDuration;
  bool _isLiveStream = false;
  Timer? _webHandshakeTimer1;
  Timer? _webHandshakeTimer2;
  String _restrictionMessage =
      'This YouTube video cannot play inside Usher because the creator, copyright holder, or region restricted third-party playback.';

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      _isChecking = false;
      if (widget.videoId.trim().isEmpty) {
        _isRestricted = true;
        _restrictionMessage =
            'Invalid or unsupported YouTube link format. Tap Open in Browser to view externally.';
      }
      return;
    }

    _cookieManager = WebViewCookieManager();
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
            if (error.isForMainFrame == true && !_isBuffering) {
              _triggerRestriction(
                'Unable to load YouTube player inside Usher (network or platform restriction). Tap Open in Browser to watch externally.',
              );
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

    configureAndroidWebView(_controller!);

    _verifyAndLoad(widget.videoId);
  }

  /// Resumes or replays the loaded YouTube stream in one tap (or reloads if restricted).
  Future<void> playOrReplay() async {
    if (kIsWeb) {
      if (!mounted) return;
      final cleanId = widget.videoId.trim();
      if (cleanId.isEmpty) {
        setState(() => _isRestricted = true);
        return;
      }
      if (!_isRestricted && _webIframeKey.currentState != null) {
        final sent = _webIframeKey.currentState!.postMessage(
          '{"event":"command","func":"playVideo","args":""}',
        );
        if (sent) return;
      }
      setState(() {
        _isRestricted = false;
        _webIframeKey = GlobalKey<WebIframeViewState>();
      });
      return;
    }
    if (_isRestricted || _controller == null) {
      await _verifyAndLoad(widget.videoId);
      return;
    }
    const js = r'''
      (function() {
        var frame = document.getElementById('usher-yt-frame');
        if (!frame || !frame.contentWindow) return;
        try {
          frame.contentWindow.postMessage(
            JSON.stringify({ event: 'command', func: 'playVideo', args: [], id: 1, channel: 'widget' }),
            'https://www.youtube-nocookie.com'
          );
        } catch (e) {}
      })();
    ''';
    try {
      await _controller!.runJavaScript(js);
    } catch (_) {
      await _verifyAndLoad(widget.videoId);
    }
  }

  Future<void> _applyMobileFitMode() async {
    if (kIsWeb || _controller == null) return;
    final isCover = widget.fit == BoxFit.cover;
    final js = isCover
        ? r'''
            (function() {
              var f = document.getElementById('usher-yt-frame');
              if (f) {
                f.style.objectFit = 'cover';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'scale(1.34)';
              }
            })();
          '''
        : r'''
            (function() {
              var f = document.getElementById('usher-yt-frame');
              if (f) {
                f.style.objectFit = 'contain';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'none';
              }
            })();
          ''';
    try {
      await _controller!.runJavaScript(js);
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant PrivacyYtPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId.trim() != widget.videoId.trim() ||
        oldWidget.autoCaptions != widget.autoCaptions) {
      _resetPlaybackTrackingState();
      if (kIsWeb) {
        final cleanId = widget.videoId.trim();
        setState(() {
          _isChecking = false;
          _isRestricted = cleanId.isEmpty;
          _webIframeKey = GlobalKey<WebIframeViewState>();
        });
      } else {
        _verifyAndLoad(widget.videoId);
      }
    } else if (oldWidget.fit != widget.fit && !kIsWeb) {
      _applyMobileFitMode();
    }
  }

  void _cancelWatchdog() {
    _playbackWatchdog?.cancel();
    _playbackWatchdog = null;
    _webHandshakeTimer1?.cancel();
    _webHandshakeTimer1 = null;
    _webHandshakeTimer2?.cancel();
    _webHandshakeTimer2 = null;
  }

  void _resetPlaybackTrackingState({bool notifyStopped = true}) {
    _isActivelyPlaying = false;
    _latestPosition = null;
    _latestDuration = null;
    _isLiveStream = false;
    if (notifyStopped) {
      widget.onPlaybackStopped?.call();
    }
  }

  void _triggerRestriction(String message) {
    _cancelWatchdog();
    _isActivelyPlaying = false;
    widget.onPlaybackStopped?.call();
    if (!mounted || _isRestricted || _isBuffering) return;
    setState(() {
      _isChecking = false;
      _isRestricted = true;
      _restrictionMessage = message;
    });
  }

  void _startPlaybackWatchdog() {
    _cancelWatchdog();
    if (!mounted || _hasStartedPlaying || _isBuffering || _isRestricted) return;
    _playbackWatchdog = Timer(_startupWatchdogTimeout, () {
      if (!mounted || _hasStartedPlaying || _isBuffering || _isRestricted) {
        return;
      }
      _triggerRestriction(
        'This video could not start inside Usher (third-party embed disabled, age-restricted, timed out, or region-locked). Tap Open in Browser to watch externally.',
      );
    });
  }

  void _applyPlayerStateAndProgress({
    int? stateCode,
    double? currentTimeSec,
    double? durationSec,
    bool? isLive,
  }) {
    if (isLive != null) {
      _isLiveStream = isLive;
    }
    if (durationSec != null && durationSec.isFinite && durationSec > 0) {
      _latestDuration = Duration(milliseconds: (durationSec * 1000).round());
    }
    if (currentTimeSec != null &&
        currentTimeSec.isFinite &&
        currentTimeSec >= 0) {
      _latestPosition = Duration(milliseconds: (currentTimeSec * 1000).round());
    }

    if (stateCode != null) {
      if (stateCode == 3) {
        // BUFFERING: cancel watchdog, pause active view timer while buffering.
        _cancelWatchdog();
        _isBuffering = true;
        _hasStartedPlaying = true;
        _isActivelyPlaying = false;
        if (_isRestricted || _isChecking) {
          setState(() {
            _isRestricted = false;
            _isChecking = false;
          });
        }
      } else if (stateCode == 1) {
        // PLAYING: real active playback has begun.
        _cancelWatchdog();
        _isBuffering = false;
        _hasStartedPlaying = true;
        _isActivelyPlaying = true;
        if (_isRestricted || _isChecking) {
          setState(() {
            _isRestricted = false;
            _isChecking = false;
          });
        }
      } else {
        _isBuffering = false;
        _isActivelyPlaying = false;
        if (stateCode == 0 &&
            _hasStartedPlaying &&
            _latestDuration != null &&
            _latestDuration! > Duration.zero) {
          _latestPosition = _latestDuration;
        }
      }
    }

    if (_isRestricted) return;
    widget.onPlaybackStateChanged?.call(
      isPlaying: _isActivelyPlaying,
      position: _latestPosition,
      duration: _latestDuration,
      isLive: _isLiveStream,
    );
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';

      if (event == 'state' || event == 'info') {
        final rawState = data['state'];
        final stateCode = rawState is num
            ? rawState.toInt()
            : int.tryParse(rawState?.toString() ?? '');
        final rawCurrent = data['currentTime'];
        final currentSec = rawCurrent is num
            ? rawCurrent.toDouble()
            : double.tryParse(rawCurrent?.toString() ?? '');
        final rawDur = data['duration'];
        final durSec = rawDur is num
            ? rawDur.toDouble()
            : double.tryParse(rawDur?.toString() ?? '');
        final rawLive = data['isLive'];
        final isLive = rawLive is bool ? rawLive : null;
        _applyPlayerStateAndProgress(
          stateCode: stateCode,
          currentTimeSec: currentSec,
          durationSec: durSec,
          isLive: isLive,
        );
        return;
      }

      if (event == 'error') {
        _isActivelyPlaying = false;
        widget.onPlaybackStopped?.call();
        final code = int.tryParse(data['code']?.toString() ?? '');
        if (code == null || !_restrictionErrorCodes.contains(code)) {
          return;
        }
        final message = (code == 100)
            ? 'This video is private, removed, or unavailable. Tap Open in Browser to check externally.'
            : 'The video owner or copyright holder disabled third-party playback for this video (Code $code). Tap Open in Browser to watch externally.';
        _triggerRestriction(message);
      }
    } catch (_) {}
  }

  void _sendWebIframeHandshake() {
    if (!kIsWeb || !mounted) return;
    final iframe = _webIframeKey.currentState;
    if (iframe == null) return;
    const origin = 'https://www.youtube-nocookie.com';
    iframe.postMessage(
      '{"event":"listening","id":1,"channel":"widget"}',
      targetOrigin: origin,
    );
    iframe.postMessage(
      '{"event":"command","func":"addEventListener","args":["onStateChange"],"id":1,"channel":"widget"}',
      targetOrigin: origin,
    );
    iframe.postMessage(
      '{"event":"command","func":"addEventListener","args":["onError"],"id":1,"channel":"widget"}',
      targetOrigin: origin,
    );
  }

  void _onWebIframeLoaded() {
    _sendWebIframeHandshake();
    _webHandshakeTimer1?.cancel();
    _webHandshakeTimer2?.cancel();
    _webHandshakeTimer1 =
        Timer(const Duration(milliseconds: 450), _sendWebIframeHandshake);
    _webHandshakeTimer2 =
        Timer(const Duration(milliseconds: 1400), _sendWebIframeHandshake);
  }

  void _handleWebIframeMessage(String origin, String rawData) {
    if (!mounted || !origin.toLowerCase().contains('youtube')) return;
    try {
      final payload = jsonDecode(rawData);
      if (payload is! Map<String, dynamic>) return;
      final ev = payload['event']?.toString() ?? '';
      if (ev == 'onError') {
        _handleBridgeMessage(
          jsonEncode({'event': 'error', 'code': payload['info']}),
        );
      } else if (ev == 'onStateChange') {
        _handleBridgeMessage(
          jsonEncode({'event': 'state', 'state': payload['info']}),
        );
      } else if ((ev == 'infoDelivery' || ev == 'initialDelivery') &&
          payload['info'] is Map) {
        final info = payload['info'] as Map;
        final videoData = info['videoData'];
        _handleBridgeMessage(
          jsonEncode({
            'event': 'info',
            if (info['playerState'] != null) 'state': info['playerState'],
            if (info['currentTime'] is num) 'currentTime': info['currentTime'],
            if (info['duration'] is num) 'duration': info['duration'],
            if (videoData is Map && videoData['isLive'] is bool)
              'isLive': videoData['isLive'],
          }),
        );
      }
    } catch (_) {}
  }

  /// Wipes cookies, WebView cache, and localStorage before every new video load
  /// (invoked via [_verifyAndLoad] in both [initState] and [didUpdateWidget])
  /// as well as on [dispose].
  Future<void> _wipeCookiesAndCacheBeforeLoad() async {
    if (kIsWeb) return;
    final cookieManager = _cookieManager ??= WebViewCookieManager();
    try {
      await cookieManager.clearCookies();
    } catch (_) {}
    final controller = _controller;
    if (controller != null) {
      try {
        await controller.clearCache();
      } catch (_) {}
      try {
        await controller.clearLocalStorage();
      } catch (_) {}
    }
  }

  Future<void> _verifyAndLoad(String rawVideoId) async {
    _resetPlaybackTrackingState();
    if (kIsWeb) {
      final cleanId = rawVideoId.trim();
      if (mounted) {
        setState(() {
          _isChecking = false;
          _isRestricted = cleanId.isEmpty;
          _webIframeKey = GlobalKey<WebIframeViewState>();
        });
      }
      return;
    }
    final generation = ++_loadGeneration;
    _cancelWatchdog();
    final cleanId = rawVideoId.trim();
    if (mounted) {
      setState(() {
        _isChecking = true;
        _isRestricted = false;
        _isBuffering = false;
        _hasStartedPlaying = false;
      });
    }

    await _wipeCookiesAndCacheBeforeLoad();
    if (!mounted || generation != _loadGeneration) return;

    if (cleanId.isEmpty) {
      _triggerRestriction(
        'Invalid or unsupported YouTube link format. Tap Open in Browser to view externally.',
      );
      return;
    }

    setState(() => _isChecking = false);

    await _controller?.loadHtmlString(
      _buildEmbedHtml(cleanId),
      baseUrl: _appOrigin,
    );
    if (!mounted || generation != _loadGeneration) return;

    _startPlaybackWatchdog();
  }

  String _captionParams() =>
      PrivacyYtPlayer.buildCaptionQueryParams(autoCaptions: widget.autoCaptions);

  String _buildEmbedHtml(String videoId) {
    final encodedId = Uri.encodeComponent(videoId.trim());
    final initialFitCss = widget.fit == BoxFit.cover
        ? 'object-fit: cover; transform-origin: center center; transform: scale(1.34);'
        : 'object-fit: contain; transform-origin: center center; transform: none;';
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
    id="usher-yt-frame"
    src="https://www.youtube-nocookie.com/embed/$encodedId?autoplay=1&enablejsapi=1&playsinline=1&rel=0&modestbranding=1&origin=$_appOrigin${_captionParams()}"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
  <script>
    (function() {
      var frame = document.getElementById('usher-yt-frame');
      function sendHandshake(triggerPlay) {
        if (!frame || !frame.contentWindow) return;
        try {
          frame.contentWindow.postMessage(
            JSON.stringify({ event: 'listening', id: 1, channel: 'widget' }),
            'https://www.youtube-nocookie.com'
          );
          frame.contentWindow.postMessage(
            JSON.stringify({ event: 'command', func: 'addEventListener', args: ['onStateChange'], id: 1, channel: 'widget' }),
            'https://www.youtube-nocookie.com'
          );
          frame.contentWindow.postMessage(
            JSON.stringify({ event: 'command', func: 'addEventListener', args: ['onError'], id: 1, channel: 'widget' }),
            'https://www.youtube-nocookie.com'
          );
          if (triggerPlay) {
            frame.contentWindow.postMessage(
              JSON.stringify({ event: 'command', func: 'playVideo', args: [], id: 1, channel: 'widget' }),
              'https://www.youtube-nocookie.com'
            );
          }
        } catch (e) {}
      }
      frame.addEventListener('load', function() {
        sendHandshake(true);
        setTimeout(function() { sendHandshake(true); }, 350);
        setTimeout(function() { sendHandshake(false); }, 1200);
        setTimeout(function() { sendHandshake(false); }, 2500);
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
          } else if ((payload.event === 'infoDelivery' || payload.event === 'initialDelivery') &&
              payload.info) {
            var msg = { event: 'info' };
            var hasField = false;
            if (typeof payload.info.playerState !== 'undefined') {
              msg.state = payload.info.playerState;
              hasField = true;
            }
            if (typeof payload.info.currentTime === 'number' && isFinite(payload.info.currentTime)) {
              msg.currentTime = payload.info.currentTime;
              hasField = true;
            }
            if (typeof payload.info.duration === 'number' && isFinite(payload.info.duration)) {
              msg.duration = payload.info.duration;
              hasField = true;
            }
            if (payload.info.videoData && typeof payload.info.videoData.isLive === 'boolean') {
              msg.isLive = payload.info.videoData.isLive;
              hasField = true;
            }
            if (hasField) {
              window.UsherYtBridge.postMessage(JSON.stringify(msg));
            }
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
    _cancelWatchdog();
    _isActivelyPlaying = false;
    if (!kIsWeb) {
      (_cookieManager ?? WebViewCookieManager()).clearCookies();
      _controller?.clearCache();
      _controller?.clearLocalStorage();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cleanId = widget.videoId.trim();
    final encodedId = Uri.encodeComponent(cleanId);
    final watchUrl = 'https://www.youtube.com/watch?v=$encodedId';

    if (kIsWeb) {
      final embedUrl =
          'https://www.youtube-nocookie.com/embed/$encodedId?autoplay=1&enablejsapi=1&playsinline=1&rel=0${_captionParams()}';
      return Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(color: Color(0xFF000000)),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (!_isRestricted && cleanId.isNotEmpty)
              WebIframeView(
                key: _webIframeKey,
                src: embedUrl,
                title: 'YouTube video player',
                allow:
                    'accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share',
                referrerPolicy: 'strict-origin-when-cross-origin',
                fit: widget.fit,
                onLoad: _onWebIframeLoaded,
                onMessage: _handleWebIframeMessage,
              ),
            if (_isRestricted || cleanId.isEmpty)
              PlaybackRestrictionOverlay(
                externalUrl: watchUrl,
                title: PlaybackRestrictionOverlay.defaultTitle,
                message: _restrictionMessage,
                onRetry: () => _verifyAndLoad(widget.videoId),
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
          if (_isChecking && !_isRestricted)
            Container(
              color: const Color(0xFF000000),
              alignment: Alignment.center,
              child: const CircularProgressIndicator(color: Colors.amber),
            ),
          if (_isRestricted && !_isBuffering)
            PlaybackRestrictionOverlay(
              externalUrl: watchUrl,
              title: PlaybackRestrictionOverlay.defaultTitle,
              message: _restrictionMessage,
              onRetry: () => _verifyAndLoad(widget.videoId),
            ),
        ],
      ),
    );
  }
}
