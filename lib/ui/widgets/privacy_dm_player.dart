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

  bool _isLoading = true;
  bool _isRestricted = false;
  String _restrictionTitle = 'Playback Restricted by Source';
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
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true && mounted && !_isRestricted) {
              setState(() {
                _isLoading = false;
                _isRestricted = true;
                _restrictionTitle = 'Playback Restricted by Source';
                _restrictionMessage =
                    'Unable to load the Dailymotion player inside Usher (network or platform restriction). Tap Open in Browser to watch externally.';
              });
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

  void _handleBridgeMessage(String raw) {
    if (!mounted || _isRestricted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['event']?.toString() == 'restricted') {
        final reason = data['reason']?.toString().trim();
        setState(() {
          _isLoading = false;
          _isRestricted = true;
          _restrictionTitle = 'Playback Restricted by Source';
          _restrictionMessage = (reason != null && reason.isNotEmpty)
              ? reason
              : 'This Dailymotion video is geo-restricted or disabled for third-party playback. Tap Open in Browser to watch externally.';
        });
      }
    } catch (_) {}
  }

  Future<void> _injectRestrictionDetector() async {
    const js = r'''
      (function() {
        if (window.__usherDmHooked) return;
        window.__usherDmHooked = true;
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
            var code = String(payload.code || (payload.error && payload.error.code) || '').toUpperCase();
            var rawMsg = String(payload.message || (payload.error && payload.error.message) || '');
            var lower = rawMsg.toLowerCase();
            if (code === 'DM002' || code === 'DM004' || code === 'DM005' ||
                code === 'DM006' || code === 'DM007' || code === 'DM008' ||
                lower.indexOf('geo') !== -1 ||
                lower.indexOf('syndication') !== -1 ||
                lower.indexOf('not available in your country') !== -1 ||
                lower.indexOf('embed') !== -1) {
              notifyRestricted(rawMsg || 'This Dailymotion video is geo-restricted or disabled for third-party playback.');
            }
          } catch (_) {}
        });
        function scanDomForRestriction() {
          try {
            var text = (document.body && document.body.innerText) ? document.body.innerText.toLowerCase() : '';
            if (!text) return;
            if (text.indexOf('not available in your country') !== -1 ||
                text.indexOf('geographically restricted') !== -1 ||
                text.indexOf('geo-restricted') !== -1 ||
                text.indexOf('embedding disabled') !== -1 ||
                text.indexOf('cannot be embedded') !== -1 ||
                text.indexOf('syndication') !== -1 ||
                text.indexOf('this video is private') !== -1 ||
                text.indexOf('content has been deleted') !== -1) {
              notifyRestricted('This Dailymotion video is geo-restricted, private, or disabled for third-party playback.');
            }
          } catch (_) {}
        }
        setTimeout(scanDomForRestriction, 1800);
        setTimeout(scanDomForRestriction, 4000);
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
    final cleanId = rawVideoId.trim();
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
      });
    }

    await _clearSession();

    if (cleanId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _isRestricted = true;
        _restrictionMessage =
            'Invalid Dailymotion link format. Tap Open in Browser to view externally.';
      });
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

      if (res.statusCode == 404) {
        setState(() {
          _isLoading = false;
          _isRestricted = true;
          _restrictionTitle = 'Video Unavailable';
          _restrictionMessage =
              'This Dailymotion video has been deleted or is unavailable.';
        });
        return;
      }

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final allowEmbed = decoded['allow_embed'];
          final isPrivate = decoded['private'] == true;
          final status = decoded['status']?.toString().toLowerCase() ?? '';
          if (allowEmbed == false) {
            setState(() {
              _isLoading = false;
              _isRestricted = true;
              _restrictionTitle = 'Playback Restricted by Source';
              _restrictionMessage =
                  'The video owner disabled third-party syndication/embedding on Dailymotion. Tap Open in Browser to watch externally.';
            });
            return;
          }
          if (isPrivate || status == 'deleted' || status == 'rejected') {
            setState(() {
              _isLoading = false;
              _isRestricted = true;
              _restrictionTitle = 'Video Unavailable or Private';
              _restrictionMessage =
                  'This Dailymotion video is private or removed. Tap Open in Browser to view externally.';
            });
            return;
          }
        }
      }
    } catch (_) {}

    if (!mounted) return;

    final playerUri = Uri.https(
      'geo.dailymotion.com',
      '/player.html',
      {'video': cleanId},
    );
    await _controller.loadRequest(playerUri);
  }

  @override
  void dispose() {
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
              onDismiss: () {
                if (mounted) setState(() => _isRestricted = false);
              },
            ),
        ],
      ),
    );
  }
}
