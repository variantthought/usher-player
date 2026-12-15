import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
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

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  Timer? _loadWatchdog;

  bool _isLoading = true;
  bool _isRestricted = false;
  bool _isPlayerReady = false;
  String _restrictionTitle = PlaybackRestrictionOverlay.defaultTitle;
  String _restrictionMessage =
      'This Dailymotion video is geo-restricted or disabled for third-party playback. Tap Open in Browser to watch externally.';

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
            _injectRestrictionDetector();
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
                host == 'geo.dailymotion.com' ||
                host.endsWith('.dailymotion.com') ||
                host == 'dailymotion.com' ||
                host.endsWith('.dmcdn.net') ||
                host == 'dmcdn.net') {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );

    _verifyAndLoad(widget.videoId);
  }

  @override
  void didUpdateWidget(covariant PrivacyDmPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId.trim() != widget.videoId.trim()) {
      _verifyAndLoad(widget.videoId);
    }
  }

  void _triggerRestriction(String message) {
    _loadWatchdog?.cancel();
    if (!mounted || _isRestricted) return;
    setState(() {
      _isLoading = false;
      _isRestricted = true;
      _restrictionTitle = PlaybackRestrictionOverlay.defaultTitle;
      _restrictionMessage = message;
    });
  }

  void _startLoadWatchdog() {
    _loadWatchdog?.cancel();
    _loadWatchdog = Timer(const Duration(seconds: 10), () {
      if (!mounted || _isPlayerReady || _isRestricted) return;
      _triggerRestriction(
        'Dailymotion playback timed out or was blocked inside Usher. Tap Open in Browser to watch externally.',
      );
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';
      if (event == 'ready') {
        _isPlayerReady = true;
        _loadWatchdog?.cancel();
        if (_isLoading) {
          setState(() => _isLoading = false);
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

  Future<void> _injectRestrictionDetector() async {
    const js = r'''
      (function() {
        if (window.__usherDmHooked) return;
        window.__usherDmHooked = true;
        var notifiedReady = false;
        function notifyReady() {
          if (notifiedReady || !window.UsherDmBridge) return;
          notifiedReady = true;
          try {
            window.UsherDmBridge.postMessage(JSON.stringify({ event: 'ready' }));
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
        window.addEventListener('message', function(ev) {
          try {
            var payload = typeof ev.data === 'string' ? JSON.parse(ev.data) : ev.data;
            if (!payload || typeof payload !== 'object') return;
            var evName = String(payload.event || payload.type || '').toLowerCase();
            if (evName === 'apiready' || evName === 'playback_ready' ||
                evName === 'video_start' || evName === 'playing' ||
                evName === 'start' || evName === 'ad_start') {
              notifyReady();
            }
            var code = String(payload.code || (payload.error && payload.error.code) || '').toUpperCase();
            var rawMsg = String(payload.message || (payload.error && payload.error.message) || '');
            var lower = rawMsg.toLowerCase();
            if (code === 'DM001' || code === 'DM002' || code === 'DM003' ||
                code === 'DM004' || code === 'DM005' || code === 'DM006' ||
                code === 'DM007' || code === 'DM008' || code === 'DM009' ||
                evName === 'error' ||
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
        function attachVideoErrorHooks() {
          try {
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
              var v = videos[i];
              if (!v.__usherBound) {
                v.__usherBound = true;
                v.addEventListener('error', function() {
                  notifyRestricted('Dailymotion stream failed to play inside Usher. Tap Open in Browser to watch externally.');
                });
                v.addEventListener('loadeddata', notifyReady);
                v.addEventListener('playing', notifyReady);
              }
              if (v.readyState >= 1 || (v.videoWidth > 0 && v.videoHeight > 0)) {
                notifyReady();
              }
            }
          } catch (_) {}
        }
        function scanDomForRestriction(isFinalCheck) {
          try {
            attachVideoErrorHooks();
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
            var mediaEl = document.querySelector('video, iframe, [class*="player"], [id*="player"]');
            if (mediaEl) {
              var rect = mediaEl.getBoundingClientRect();
              if (rect && rect.width > 40 && rect.height > 40) {
                notifyReady();
                return;
              }
            }
            if (isFinalCheck && !notifiedReady) {
              notifyRestricted('Dailymotion player failed to initialize inside Usher. Tap Open in Browser to watch externally.');
            }
          } catch (_) {}
        }
        setTimeout(function() { scanDomForRestriction(false); }, 1500);
        setTimeout(function() { scanDomForRestriction(false); }, 4000);
        setTimeout(function() { scanDomForRestriction(true); }, 7500);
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

  Future<void> _verifyAndLoad(String rawVideoId) async {
    _loadWatchdog?.cancel();
    final cleanId = rawVideoId.trim();
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
        _isPlayerReady = false;
      });
    }

    await _clearSession();

    if (cleanId.isEmpty) {
      _triggerRestriction(
        'Invalid Dailymotion link format. Tap Open in Browser to view externally.',
      );
      return;
    }

    // Light public API check ONLY for explicit syndication/privacy/deletion errors.
    // Network failures or non-explicit responses fall straight through to the player.
    try {
      final infoUri = Uri.https(
        'api.dailymotion.com',
        '/video/$cleanId',
        {'fields': 'id,status,allow_embed,private'},
      );
      final res = await http.get(
        infoUri,
        headers: const {
          'User-Agent': _chromeMobileUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 5));

      if (!mounted) return;

      if (res.statusCode == 404 || res.statusCode == 403) {
        _triggerRestriction(
          'This Dailymotion video is unavailable, geo-blocked, or deleted. Tap Open in Browser to check externally.',
        );
        return;
      }

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final allowEmbed = decoded['allow_embed'];
          final isPrivate = decoded['private'] == true;
          final status = decoded['status']?.toString().toLowerCase() ?? '';
          if (allowEmbed == false) {
            _triggerRestriction(
              'The video owner disabled third-party syndication/embedding on Dailymotion. Tap Open in Browser to watch externally.',
            );
            return;
          }
          if (isPrivate || status == 'deleted' || status == 'rejected') {
            _triggerRestriction(
              'This Dailymotion video is private or removed. Tap Open in Browser to view externally.',
            );
            return;
          }
        }
      }
    } catch (_) {}

    if (!mounted) return;

    _startLoadWatchdog();

    final playerUri = Uri.https(
      'geo.dailymotion.com',
      '/player.html',
      {'video': cleanId},
    );
    await _controller.loadRequest(playerUri);
  }

  @override
  void dispose() {
    _loadWatchdog?.cancel();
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
              onRetry: () => _verifyAndLoad(widget.videoId),
            ),
        ],
      ),
    );
  }
}
