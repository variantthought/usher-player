// ============================================================================
// TITLE: Usher Core Hardening — Active IFrame Restriction Overlay + 16:9 Stage
// FILE: lib/ui/widgets/privacy_yt_player.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\privacy_yt_player.dart
//
// WHAT THIS FILE DOES:
// 1. Wraps the WebView in AspectRatio(16 / 9) so the URL bar and Play button
//    never get pushed off-screen.
// 2. Wipes WebView cookies, cache, and localStorage BEFORE every video load
//    (initState + didUpdateWidget) and on dispose() so one failed/restricted
//    link never poisons subsequent links.
// 3. Runs an active 400ms YouTube IFrame API 'listening' handshake so YouTube
//    sends onError (100, 101, 150, 152, 153) when a copyright holder or creator
//    blocks third-party playback, replacing the error with Usher's overlay card
//    and one-tap 'Open in Browser' fallback.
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
  static const MethodChannel _platformChannel =
      MethodChannel('com.usherplayer/browser');

  late final WebViewController _controller;
  final WebViewCookieManager _cookieManager = WebViewCookieManager();
  bool _isLoading = true;
  bool _isRestricted = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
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

  Future<void> _wipeStorage() async {
    try {
      await _cookieManager.clearCookies();
      await _controller.clearCache();
      await _controller.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _wipeAndLoad(String rawVideoId) async {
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
    src="https://www.youtube-nocookie.com/embed/$cleanId?autoplay=1&rel=0&modestbranding=1&playsinline=1&enablejsapi=1&origin=https%3A%2F%2Fusherplayer.app"
    referrerpolicy="strict-origin-when-cross-origin"
    allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; web-share"
    allowfullscreen>
  </iframe>
  <script>
    var handshakeTimer = null;
    var connected = false;

    function pingIframe() {
      if (connected) return;
      var frame = document.getElementById('ytFrame');
      if (frame && frame.contentWindow) {
        frame.contentWindow.postMessage(
          JSON.stringify({ event: 'listening', id: 1, channel: 'widget' }),
          '*'
        );
      }
    }

    window.addEventListener('message', function(event) {
      try {
        var data = typeof event.data === 'string' ? JSON.parse(event.data) : event.data;
        if (!data) return;
        if (data.event === 'onReady' || data.event === 'infoDelivery' || data.event === 'initialDelivery') {
          connected = true;
          if (handshakeTimer) clearInterval(handshakeTimer);
        }
        if (data.event === 'onError') {
          var code = Number(data.info);
          if (code === 100 || code === 101 || code === 150 || code === 152 || code === 153) {
            UsherEmbedChannel.postMessage('restricted');
          }
        }
      } catch (e) {}
    });

    handshakeTimer = setInterval(pingIframe, 400);
    setTimeout(function() { if (handshakeTimer) clearInterval(handshakeTimer); }, 15000);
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
    _wipeStorage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Stack(
        alignment: Alignment.center,
        children: [
          WebViewWidget(controller: _controller),
          if (_isLoading)
            const CircularProgressIndicator(color: Colors.amber),
          if (_isRestricted)
            Positioned.fill(
              child: Container(
                color: const Color(0xFF101010),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.copyright_rounded,
                      color: Colors.amber,
                      size: 28,
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Playback Restricted by Rights Holder',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'This video cannot play inside Usher because the copyright holder or creator disabled third-party playback.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _openInExternalBrowser,
                          icon: const Icon(
                            Icons.open_in_browser,
                            size: 15,
                            color: Colors.amber,
                          ),
                          label: const Text(
                            'Open in Browser',
                            style: TextStyle(color: Colors.amber, fontSize: 12),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Colors.amber),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            if (mounted) setState(() => _isRestricted = false);
                          },
                          child: const Text(
                            'Dismiss',
                            style: TextStyle(color: Colors.white54, fontSize: 11.5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================================
// TERMINAL PUSH COMMAND (RUN ONCE AFTER SAVING THIS FILE):
// git add lib/ui/widgets/privacy_yt_player.dart && git commit -m "Add active YouTube iframe restriction handshake" && git push
// ============================================================================