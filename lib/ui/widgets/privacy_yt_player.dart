// ============================================================================
// TITLE: Usher Core Hardening Polish — Restricted / Copyright Video Overlay
// FILE: lib/ui/widgets/privacy_yt_player.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\privacy_yt_player.dart
// ============================================================================
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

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
  static const String _cleanMobileChromeUa =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  static const MethodChannel _platformChannel =
      MethodChannel('com.usherplayer/browser');

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  bool _isLoading = true;
  bool _isRestricted = false;
  Timer? _restrictionCheckTimer;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_cleanMobileChromeUa)
      ..addJavaScriptChannel(
        'UsherEmbedChannel',
        onMessageReceived: (JavaScriptMessage message) {
          if (message.message == 'restricted' && mounted) {
            setState(() {
              _isLoading = false;
              _isRestricted = true;
            });
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) {
              setState(() {
                _isLoading = true;
                _isRestricted = false;
              });
            }
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _isLoading = false);
            _schedulePlaybackVerification();
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true && mounted) {
              setState(() {
                _isLoading = false;
                _isRestricted = true;
              });
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            final isAllowed = host == 'usherplayer.app' ||
                host.endsWith('youtube-nocookie.com') ||
                host.endsWith('youtube.com') ||
                host.endsWith('googlevideo.com') ||
                host.endsWith('ytimg.com');
            return isAllowed
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      );

    _wipeAndLoad(widget.videoId);
  }

  @override
  void didUpdateWidget(covariant PrivacyYtPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId.trim() != widget.videoId.trim()) {
      _wipeAndLoad(widget.videoId);
    }
  }

  void _schedulePlaybackVerification() {
    _restrictionCheckTimer?.cancel();
    _restrictionCheckTimer = Timer(const Duration(seconds: 4), () async {
      if (!mounted || _isRestricted) return;
      try {
        await _controller.runJavaScript('''
          (function() {
            var frame = document.getElementById('ytFrame');
            if (!frame || frame.clientHeight === 0) {
              UsherEmbedChannel.postMessage('restricted');
            }
          })();
        ''');
      } catch (_) {}
    });
  }

  Future<void> _wipeStorage() async {
    try {
      await _cookieManager.clearCookies();
      await _controller.clearCache();
      await _controller.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _wipeAndLoad(String rawVideoId) async {
    _restrictionCheckTimer?.cancel();
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
      });
    }
    await _wipeStorage();

    final cleanId = Uri.encodeComponent(rawVideoId.trim());
    final embedHtml = '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no" />
  <meta name="referrer" content="strict-origin-when-cross-origin" />
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100%; height: 100%; background-color: #000000; overflow: hidden; }
    iframe { position: absolute; top: 0; left: 0; width: 100%; height: 100%; border: 0; }
  </style>
</head>
<body>
  <iframe
    id="ytFrame"
    src="https://www.youtube-nocookie.com/embed/$cleanId?autoplay=1&rel=0&modestbranding=1&playsinline=1&enablejsapi=1"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
  <script>
    window.addEventListener('message', function(event) {
      try {
        var data = typeof event.data === 'string' ? JSON.parse(event.data) : event.data;
        if (data && data.event === 'onError') {
          if (data.info === 100 || data.info === 101 || data.info === 150) {
            UsherEmbedChannel.postMessage('restricted');
          }
        }
      } catch (e) {}
    });
    window.addEventListener('load', function() {
      var frame = document.getElementById('ytFrame');
      if (frame && frame.contentWindow) {
        frame.contentWindow.postMessage(JSON.stringify({ event: 'listening' }), '*');
      }
    });
  </script>
</body>
</html>
''';

    await _controller.loadHtmlString(
      embedHtml,
      baseUrl: 'https://usherplayer.app',
    );
  }

  Future<void> _openInExternalBrowser() async {
    final cleanId = Uri.encodeComponent(widget.videoId.trim());
    final watchUrl = 'https://www.youtube.com/watch?v=$cleanId';
    await Clipboard.setData(ClipboardData(text: watchUrl));
    try {
      await _platformChannel.invokeMethod('openUrl', {'url': watchUrl});
    } catch (_) {}

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'YouTube link copied to clipboard — paste in your browser to watch externally.',
        ),
        duration: Duration(seconds: 4),
      ),
    );
  }

  @override
  void dispose() {
    _restrictionCheckTimer?.cancel();
    _wipeStorage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        WebViewWidget(controller: _controller),
        if (_isLoading)
          const CircularProgressIndicator(color: Colors.amber),
        if (_isRestricted)
          Positioned.fill(
            child: Container(
              color: const Color(0xFF101010),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.copyright_rounded,
                      color: Colors.amber,
                      size: 32,
                    ),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Playback Restricted by Rights Holder',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'This video cannot play inside Usher because the copyright holder or creator disabled third-party playback.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    alignment: WrapAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _openInExternalBrowser,
                        icon: const Icon(
                          Icons.open_in_browser,
                          size: 16,
                          color: Colors.amber,
                        ),
                        label: const Text(
                          'Open in Browser',
                          style: TextStyle(color: Colors.amber, fontSize: 12.5),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Colors.amber),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          if (mounted) setState(() => _isRestricted = false);
                        },
                        child: const Text(
                          'Dismiss',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}