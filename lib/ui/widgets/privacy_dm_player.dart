import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'playback_restriction_overlay.dart';

class PrivacyDmPlayer extends StatefulWidget {
  final String videoId;
  final String? originalUrl;

  const PrivacyDmPlayer({
    super.key,
    required this.videoId,
    this.originalUrl,
  });

  @override
  State<PrivacyDmPlayer> createState() => _PrivacyDmPlayerState();
}

class _PrivacyDmPlayerState extends State<PrivacyDmPlayer> {
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const Duration _watchdogTimeout = Duration(seconds: 8);

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  Timer? _playbackWatchdog;

  bool _isLoading = true;
  bool _isRestricted = false;
  bool _hasStartedPlaying = false;
  static const String _restrictionOverlayTitle =
      'Playback Restricted by Source';

  String _restrictionTitle = _restrictionOverlayTitle;
  String _restrictionMessage =
      'This Dailymotion video could not play inside Usher (geo-restricted, embed disabled, or timed out). Tap Open in Browser to watch externally.';

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_chromeMobileUserAgent)
      ..addJavaScriptChannel(
        'UsherDmBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          _handleBridgeMessage(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            _injectPlaybackAndRestrictionDetector();
          },
          onHttpError: (HttpResponseError error) {
            final status = error.response?.statusCode ?? 0;
            final reqUri = error.request?.uri;
            final isMainPlayer = reqUri == null ||
                reqUri.host.toLowerCase() == 'geo.dailymotion.com' ||
                reqUri.path.contains('player.html');
            if (status >= 400 && isMainPlayer) {
              _triggerRestriction(
                'Dailymotion returned HTTP $status for this embedded player. Tap Open in Browser to watch externally.',
              );
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true) {
              _triggerRestriction(
                'Unable to load the Dailymotion player inside Usher (network or platform restriction). Tap Open in Browser to watch externally.',
              );
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            if (request.url == 'about:blank' ||
                host == 'dailymotion.com' ||
                host.endsWith('.dailymotion.com') ||
                host == 'dmcdn.net' ||
                host.endsWith('.dmcdn.net') ||
                host == 'dmxleo.com' ||
                host.endsWith('.dmxleo.com')) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );

    _loadPlayer(widget.videoId);
  }

  @override
  void didUpdateWidget(covariant PrivacyDmPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId.trim() != widget.videoId.trim()) {
      _loadPlayer(widget.videoId);
    }
  }

  void _triggerRestriction(String message) {
    _playbackWatchdog?.cancel();
    if (!mounted || _isRestricted) return;
    setState(() {
      _isLoading = false;
      _isRestricted = true;
      _restrictionTitle = _restrictionOverlayTitle;
      _restrictionMessage = message;
    });
  }

  void _startPlaybackWatchdog() {
    _playbackWatchdog?.cancel();
    _playbackWatchdog = Timer(_watchdogTimeout, () {
      if (!mounted || _hasStartedPlaying || _isRestricted) return;
      _triggerRestriction(
        'Dailymotion playback did not start within 8 seconds (geo-blocked, embed disabled, or unavailable). Tap Open in Browser to watch externally.',
      );
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';
      if (event == 'playing') {
        _hasStartedPlaying = true;
        _playbackWatchdog?.cancel();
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
              : 'This Dailymotion video is geo-restricted or disabled for third-party playback. Tap Open in Browser to watch externally.',
        );
      }
    } catch (_) {}
  }

  Future<void> _injectPlaybackAndRestrictionDetector() async {
    const js = r'''
      (function() {
        if (window.__usherDmHooked) return;
        window.__usherDmHooked = true;
        var notifiedPlaying = false;
        function notifyPlaying() {
          if (notifiedPlaying || !window.UsherDmBridge) return;
          notifiedPlaying = true;
          try {
            window.UsherDmBridge.postMessage(JSON.stringify({ event: 'playing' }));
          } catch (_) {}
        }
        function notifyRestricted(reason) {
          if (!window.UsherDmBridge) return;
          try {
            window.UsherDmBridge.postMessage(JSON.stringify({
              event: 'restricted',
              reason: reason
            }));
          } catch (_) {}
        }
        function collectVideos(root, out) {
          if (!root || !root.querySelectorAll) return;
          var list = root.querySelectorAll('video');
          for (var i = 0; i < list.length; i++) out.push(list[i]);
          var all = root.querySelectorAll('*');
          for (var j = 0; j < all.length; j++) {
            if (all[j].shadowRoot) {
              collectVideos(all[j].shadowRoot, out);
            }
          }
        }
        window.addEventListener('message', function(ev) {
          try {
            var payload = typeof ev.data === 'string' ? JSON.parse(ev.data) : ev.data;
            if (!payload || typeof payload !== 'object') return;
            var evName = String(payload.event || payload.type || '').toLowerCase();
            if (evName === 'video_start' ||
                evName === 'playing' ||
                evName === 'start' ||
                evName === 'ad_start' ||
                (evName === 'timeupdate' && Number(payload.time || payload.videoTime || 0) > 0)) {
              notifyPlaying();
              return;
            }
            var code = String(payload.code || (payload.error && payload.error.code) || '').toUpperCase();
            var rawMsg = String(payload.message || (payload.error && payload.error.message) || '');
            var lower = rawMsg.toLowerCase();
            if (code === 'DM001' || code === 'DM002' || code === 'DM003' ||
                code === 'DM004' || code === 'DM005' || code === 'DM006' ||
                code === 'DM007' || code === 'DM008' || code === 'DM009' ||
                evName === 'error' ||
                evName === 'playback_error' ||
                lower.indexOf('geo') !== -1 ||
                lower.indexOf('syndication') !== -1 ||
                lower.indexOf('not available in your country') !== -1 ||
                lower.indexOf('embed') !== -1 ||
                lower.indexOf('blocked') !== -1 ||
                lower.indexOf('forbidden') !== -1) {
              notifyRestricted(rawMsg || 'This Dailymotion video is geo-restricted or disabled for third-party playback.');
            }
          } catch (_) {}
        });
        function scanVideosAndDom() {
          try {
            var text = (document.body && document.body.innerText) ? document.body.innerText.toLowerCase() : '';
            if (text && (
                text.indexOf('not available in your country') !== -1 ||
                text.indexOf('geographically restricted') !== -1 ||
                text.indexOf('geo-restricted') !== -1 ||
                text.indexOf('embedding disabled') !== -1 ||
                text.indexOf('cannot be embedded') !== -1 ||
                text.indexOf('syndication') !== -1 ||
                text.indexOf('this video is private') !== -1 ||
                text.indexOf('content has been deleted') !== -1 ||
                text.indexOf('content is not available') !== -1 ||
                text.indexOf('video unavailable') !== -1 ||
                text.indexOf('playback error') !== -1 ||
                text.indexOf('access denied') !== -1)) {
              notifyRestricted('This Dailymotion video is geo-restricted, private, or disabled for third-party playback.');
              return;
            }
            var videos = [];
            collectVideos(document, videos);
            for (var i = 0; i < videos.length; i++) {
              var v = videos[i];
              if (!v.__usherBound) {
                v.__usherBound = true;
                v.addEventListener('error', function() {
                  notifyRestricted('Dailymotion stream failed to play inside Usher. Tap Open in Browser to watch externally.');
                });
                v.addEventListener('playing', notifyPlaying);
                v.addEventListener('timeupdate', function() {
                  if (this.currentTime > 0) notifyPlaying();
                });
              }
              if (v.error) {
                notifyRestricted('Dailymotion stream failed to play inside Usher. Tap Open in Browser to watch externally.');
                return;
              }
              if (v.currentTime > 0 || (!v.paused && v.readyState >= 2)) {
                notifyPlaying();
                return;
              }
            }
          } catch (_) {}
        }
        setTimeout(scanVideosAndDom, 1000);
        setTimeout(scanVideosAndDom, 2500);
        setTimeout(scanVideosAndDom, 4500);
        setTimeout(scanVideosAndDom, 6500);
      })();
    ''';
    try {
      await _controller.runJavaScript(js);
    } catch (_) {}
  }

  Future<void> _clearSession() async {
    try {
      await _cookieManager.clearCookies();
      await _controller.clearCache();
      await _controller.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _loadPlayer(String rawVideoId) async {
    _playbackWatchdog?.cancel();
    final cleanId = rawVideoId.trim();
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
        _hasStartedPlaying = false;
      });
    }

    await _clearSession();

    if (!mounted) return;

    if (cleanId.isEmpty) {
      _triggerRestriction(
        'Invalid Dailymotion link format. Tap Open in Browser to view externally.',
      );
      return;
    }

    _startPlaybackWatchdog();

    final playerUri = Uri.https(
      'geo.dailymotion.com',
      '/player.html',
      {'video': cleanId},
    );
    await _controller.loadRequest(playerUri);
  }

  @override
  void dispose() {
    _playbackWatchdog?.cancel();
    _clearSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final watchUrl = (widget.originalUrl != null &&
            widget.originalUrl!.trim().isNotEmpty)
        ? widget.originalUrl!.trim()
        : 'https://www.dailymotion.com/video/${Uri.encodeComponent(widget.videoId.trim())}';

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
              title: _restrictionTitle,
              message: _restrictionMessage,
              onRetry: () => _loadPlayer(widget.videoId),
            ),
        ],
      ),
    );
  }
}
