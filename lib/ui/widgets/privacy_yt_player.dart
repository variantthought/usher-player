import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

class PrivacyYtPlayer extends StatefulWidget {
  final String videoId;
  const PrivacyYtPlayer({super.key, required this.videoId});

  @override
  State<PrivacyYtPlayer> createState() => _PrivacyYtPlayerState();
}

class _PrivacyYtPlayerState extends State<PrivacyYtPlayer> {
  late final WebViewController _controller;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..loadHtmlString(
        _buildEmbedHtml(widget.videoId),
        baseUrl: 'https://www.youtube-nocookie.com',
      );
  }

  @override
  void didUpdateWidget(covariant PrivacyYtPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId) {
      _controller.loadHtmlString(
        _buildEmbedHtml(widget.videoId),
        baseUrl: 'https://www.youtube-nocookie.com',
      );
    }
  }

  String _buildEmbedHtml(String videoId) {
    return '''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>
* { margin: 0; padding: 0; box-sizing: border-box; }
html, body { width: 100%; height: 100%; background-color: #000; overflow: hidden; }
iframe { width: 100%; height: 100%; border: 0; }
</style>
</head>
<body>
<iframe
  src="https://www.youtube-nocookie.com/embed/$videoId?autoplay=1&rel=0&modestbranding=1&playsinline=1&origin=https://www.youtube-nocookie.com"
  referrerpolicy="strict-origin-when-cross-origin"
  allow="accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; picture-in-picture; fullscreen"
  allowfullscreen>
</iframe>
</body>
</html>
''';
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: WebViewWidget(controller: _controller),
    );
  }
}