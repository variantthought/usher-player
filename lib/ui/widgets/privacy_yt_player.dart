import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/services/caption_language.dart';
import '../../core/services/playback_remote.dart';
import '../../core/services/real_view_tracker.dart';
import 'android_webview_config.dart';
import 'playback_restriction_overlay.dart';
import 'fit_mode.dart';
import 'web_iframe_view.dart';

class PrivacyYtPlayer extends StatefulWidget {
  final String videoId;
  final FitMode fit;
  final bool autoCaptions;

  /// Caption language code, or null to follow the device language.
  final String? captionLanguage;
  final PlaybackProgressCallback? onPlaybackProgress;

  /// Web build: lets the yellow button pause the video and go on.
  final PlaybackRemote? remote;

  const PrivacyYtPlayer({
    super.key,
    required this.videoId,
    this.fit = FitMode.fit,
    this.autoCaptions = true,
    this.captionLanguage,
    this.startAtSeconds = 0,
    this.onPlaybackProgress,
    this.remote,
  });

  final int startAtSeconds;

  /// Builds YouTube embed query parameters for phone-language Auto-CC
  /// (Milestone CC 0.0.3). Returns empty string when [autoCaptions] is false.
  static String buildCaptionQueryParams({
    required bool autoCaptions,
    String? languageCode,
  }) {
    if (!autoCaptions) return '';
    final lang = resolveCaptionLanguage(languageCode);
    return '&cc_load_policy=1&hl=$lang&cc_lang_pref=$lang';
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
  bool _isPlayingNow = false;
  bool _isWaitingNow = false;
  bool _isLive = false;

  /// Where the video was, so changing the captions does not restart it.
  Duration _lastPosition = Duration.zero;
  int _startAtSeconds = 0;
  final Set<String> _webCaptionEvents = <String>{};

  /// Caption part of the web player's address, kept from the last load so that
  /// turning the captions off does not reload the video.
  late String _webCaptionParams = _captionParams();
  String _restrictionMessage =
      'This YouTube video cannot play inside Usher because the creator, copyright holder, or region restricted third-party playback.';

  @override
  void initState() {
    super.initState();
    _startAtSeconds = widget.startAtSeconds;
    _lastPosition = Duration(seconds: widget.startAtSeconds);
    if (kIsWeb) {
      widget.remote?.attach(this, _obeyButton);
      _isChecking = false;
      _requestWebPlayerUpdates();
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

  bool _obeyButton(bool play) {
    if (!mounted || _isRestricted || !_hasWebAnswer) return false;
    _sendWebCommand(play ? 'playVideo' : 'pauseVideo', const []);
    return true;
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
        _requestWebPlayerUpdates();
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
    final js = switch (widget.fit) {
      FitMode.fit => r'''
            (function() {
              var f = document.getElementById('usher-yt-frame');
              if (f) {
                f.style.objectFit = 'contain';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'none';
              }
            })();
          ''',
      FitMode.zoom => r'''
            (function() {
              var f = document.getElementById('usher-yt-frame');
              if (f) {
                f.style.objectFit = 'cover';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'scale(1.11)';
              }
            })();
          ''',
      FitMode.fill => r'''
            (function() {
              var f = document.getElementById('usher-yt-frame');
              if (f) {
                f.style.objectFit = 'cover';
                f.style.transformOrigin = 'center center';
                f.style.transform = 'scale(1.34)';
              }
            })();
          ''',
    };
    try {
      await _controller!.runJavaScript(js);
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant PrivacyYtPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId.trim() == widget.videoId.trim() &&
        oldWidget.autoCaptions &&
        !widget.autoCaptions) {
      // YouTube remembers that captions were shown, so it has to be told to
      // hide them. This works while the video keeps playing.
      _hideCaptions();
      if (oldWidget.fit != widget.fit && !kIsWeb) _applyMobileFitMode();
    } else if (oldWidget.videoId.trim() != widget.videoId.trim() ||
        oldWidget.autoCaptions != widget.autoCaptions ||
        oldWidget.captionLanguage != widget.captionLanguage) {
      final isSameVideo = oldWidget.videoId.trim() == widget.videoId.trim();
      _startAtSeconds = isSameVideo && !_isLive ? _lastPosition.inSeconds : 0;
      if (!isSameVideo) _lastPosition = Duration.zero;
      if (kIsWeb) {
        final cleanId = widget.videoId.trim();
        setState(() {
          _webCaptionParams = _captionParams();
          _isChecking = false;
          _isRestricted = cleanId.isEmpty;
          _webIframeKey = GlobalKey<WebIframeViewState>();
          _requestWebPlayerUpdates();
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
  }

  void _triggerRestriction(String message) {
    _cancelWatchdog();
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

  /// Reports playback from a YouTube `info` payload. YouTube sends only the
  /// fields that changed, so the last player state is kept between payloads.
  void _reportPlayerInfo(dynamic info) {
    if (info is! Map) return;
    final state = int.tryParse(info['playerState']?.toString() ?? '');
    if (state != null) {
      _isPlayingNow = state == 1;
      _isWaitingNow = state == 3;
    }
    final videoData = info['videoData'];
    if (videoData is Map && videoData['isLive'] is bool) {
      _isLive = videoData['isLive'] as bool;
    }
    if (state == null && info['currentTime'] == null) return;
    final position = PlaybackProgress.parseSeconds(info['currentTime']);
    if (position != null && position > Duration.zero) _lastPosition = position;
    widget.onPlaybackProgress?.call(
      PlaybackProgress(
        isPlaying: _isPlayingNow,
        position: position,
        duration: PlaybackProgress.parseSeconds(info['duration']),
        isLive: _isLive,
        isWaiting: _isWaitingNow,
      ),
    );
  }

  /// Web build: whether YouTube's player has answered. Until it does, Usher
  /// cannot know if the video plays.
  bool get hasWebAnswer => _hasWebAnswer;
  bool _hasWebAnswer = false;
  int _webRequestRun = 0;

  /// Web build: asks the YouTube iframe to send playback updates, again and
  /// again until it answers. It ignores questions asked before it is ready.
  Future<void> _requestWebPlayerUpdates() async {
    final run = ++_webRequestRun;
    _hasWebAnswer = false;
    _webCaptionEvents.clear();
    for (var tries = 0; tries < 240; tries++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted || run != _webRequestRun || _hasWebAnswer) return;
      _webIframeKey.currentState?.postMessage(
        '{"event":"listening","id":1,"channel":"widget"}',
        targetOrigin: 'https://www.youtube-nocookie.com',
      );
    }
  }

  void _sendWebCommand(String func, List<Object> args) {
    _webIframeKey.currentState?.postMessage(
      jsonEncode({
        'event': 'command',
        'func': func,
        'args': args,
        'id': 1,
        'channel': 'widget',
      }),
      targetOrigin: 'https://www.youtube-nocookie.com',
    );
  }

  /// Web build: selects the caption track, or none when captions are off, once
  /// when the player is ready and once more when YouTube has loaded its
  /// captions module.
  void _selectWebCaptionTrack(String event) {
    if (!_webCaptionEvents.add(event)) return;
    _sendWebCaptionTrack();
  }

  void _sendWebCaptionTrack() {
    final lang = _captionTrackLanguage;
    _sendWebCommand('setOption', [
      'captions',
      'track',
      <String, String>{if (lang != null) 'languageCode': lang},
    ]);
    if (lang == null) _sendWebCommand('unloadModule', ['captions']);
  }

  /// Hides the captions of the video that is playing.
  Future<void> _hideCaptions() async {
    if (kIsWeb) {
      // Asked more than once: YouTube can bring the captions back.
      for (final delayMs in const [0, 400, 1200]) {
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        if (!mounted || widget.autoCaptions) return;
        _sendWebCaptionTrack();
      }
      return;
    }
    try {
      await _controller?.runJavaScript(
        'if (window.usherHideCaptions) window.usherHideCaptions();',
      );
    } catch (_) {}
  }

  void _handleWebIframeMessage(String origin, String data) {
    if (!mounted || origin != 'https://www.youtube-nocookie.com') return;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map) return;
      final event = decoded['event'];
      if (!_hasWebAnswer) {
        _hasWebAnswer = true;
        _sendWebCommand('addEventListener', ['onApiChange']);
      }
      if (event == 'onReady' || event == 'onApiChange') {
        _selectWebCaptionTrack(event as String);
      } else if (event == 'onStateChange') {
        _reportPlayerInfo({'playerState': decoded['info']});
      } else {
        _reportPlayerInfo(decoded['info']);
      }
    } catch (_) {}
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';

      if (event == 'info') {
        _reportPlayerInfo(data['info']);
        return;
      }

      if (event == 'state') {
        final stateCode = int.tryParse(data['state']?.toString() ?? '');
        if (stateCode == 3) {
          // BUFFERING: cancel watchdog immediately and suppress restriction overlay.
          _cancelWatchdog();
          _isBuffering = true;
          _hasStartedPlaying = true;
          if (_isRestricted || _isChecking) {
            setState(() {
              _isRestricted = false;
              _isChecking = false;
            });
          }
        } else if (stateCode == 1) {
          // PLAYING: cancel watchdog immediately and clear any restriction overlay.
          _cancelWatchdog();
          _isBuffering = false;
          _hasStartedPlaying = true;
          if (_isRestricted || _isChecking) {
            setState(() {
              _isRestricted = false;
              _isChecking = false;
            });
          }
        } else if (stateCode != null) {
          _isBuffering = false;
        }
        return;
      }

      if (event == 'error') {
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
    if (kIsWeb) {
      final cleanId = rawVideoId.trim();
      if (mounted) {
        setState(() {
          _webCaptionParams = _captionParams();
          _isChecking = false;
          _isRestricted = cleanId.isEmpty;
          _webIframeKey = GlobalKey<WebIframeViewState>();
          _requestWebPlayerUpdates();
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

  String _startParam() => _startAtSeconds > 0 ? '&start=$_startAtSeconds' : '';

  String _captionParams() =>
      PrivacyYtPlayer.buildCaptionQueryParams(
        autoCaptions: widget.autoCaptions,
        languageCode: widget.captionLanguage,
      );

  /// Language to select in the player, or null when auto captions are off.
  String? get _captionTrackLanguage => widget.autoCaptions
      ? resolveCaptionLanguage(widget.captionLanguage)
      : null;

  String _buildEmbedHtml(String videoId) {
    final captionLangJs = jsonEncode(_captionTrackLanguage);
    final encodedId = Uri.encodeComponent(videoId.trim());
    final initialFitCss = switch (widget.fit) {
      FitMode.fit => 'object-fit: contain; transform-origin: center center; transform: none;',
      FitMode.zoom => 'object-fit: cover; transform-origin: center center; transform: scale(1.11);',
      FitMode.fill => 'object-fit: cover; transform-origin: center center; transform: scale(1.34);',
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
    id="usher-yt-frame"
    src="https://www.youtube-nocookie.com/embed/$encodedId?autoplay=1&enablejsapi=1&playsinline=1&rel=0&modestbranding=1&origin=$_appOrigin${_captionParams()}${_startParam()}"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
  <script>
    (function() {
      var frame = document.getElementById('usher-yt-frame');
      var captionLang = $captionLangJs;
      var captionEvents = {};
      function sendCaptionTrack() {
        frame.contentWindow.postMessage(
          JSON.stringify({ event: 'command', func: 'setOption', args: ['captions', 'track', captionLang ? { languageCode: captionLang } : {}], id: 1, channel: 'widget' }),
          'https://www.youtube-nocookie.com'
        );
        if (captionLang) return;
        frame.contentWindow.postMessage(
          JSON.stringify({ event: 'command', func: 'unloadModule', args: ['captions'], id: 1, channel: 'widget' }),
          'https://www.youtube-nocookie.com'
        );
      }
      // Selects the caption track, or none when captions are off, once when the
      // player is ready and once more when YouTube has loaded its captions
      // module.
      function selectCaptionTrack(eventName) {
        if (captionEvents[eventName]) return;
        captionEvents[eventName] = true;
        sendCaptionTrack();
      }
      window.usherHideCaptions = function() {
        captionLang = null;
        // Asked more than once: YouTube can bring the captions back.
        [0, 400, 1600].forEach(function(delay) { setTimeout(sendCaptionTrack, delay); });
      };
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
          frame.contentWindow.postMessage(
            JSON.stringify({ event: 'command', func: 'addEventListener', args: ['onApiChange'], id: 1, channel: 'widget' }),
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
      function postInfo(info) {
        if (!info || (typeof info.playerState === 'undefined' && typeof info.currentTime === 'undefined')) return;
        window.UsherYtBridge.postMessage(JSON.stringify({
          event: 'info',
          info: {
            playerState: info.playerState,
            currentTime: info.currentTime,
            duration: info.duration,
            videoData: info.videoData ? { isLive: info.videoData.isLive } : undefined
          }
        }));
      }
      window.addEventListener('message', function(event) {
        if (!event.data) return;
        try {
          var payload = typeof event.data === 'string' ? JSON.parse(event.data) : event.data;
          if (!payload || !window.UsherYtBridge) return;
          if (payload.event === 'onReady' || payload.event === 'onApiChange') {
            selectCaptionTrack(payload.event);
            return;
          }
          if (payload.event === 'onStateChange') {
            postInfo({ playerState: payload.info });
          } else if (payload.event === 'infoDelivery' || payload.event === 'initialDelivery') {
            postInfo(payload.info);
          }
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
              payload.info &&
              typeof payload.info.playerState !== 'undefined') {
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
    widget.remote?.detach(this);
    _cancelWatchdog();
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
          'https://www.youtube-nocookie.com/embed/$encodedId?autoplay=1&enablejsapi=1&playsinline=1&rel=0$_webCaptionParams${_startParam()}';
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
                onLoad: () {
                  if (!_hasWebAnswer) _requestWebPlayerUpdates();
                },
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
