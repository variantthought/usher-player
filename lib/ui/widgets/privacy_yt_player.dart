// ============================================================================
// TITLE: Usher Missing File 3 of 4 — Privacy-Enhanced YouTube Embed Player
// FILE: lib/ui/widgets/privacy_yt_player.dart
// SAVE NOTE AS: lib/ui/widgets/privacy_yt_player.dart
//
// WHAT THIS FILE IS ABOUT (SUMMARY FOR YOUR NOTEBOOK):
// - Isolated WebView widget for playing YouTube videos without Google tracking.
// - Embeds https://www.youtube-nocookie.com/embed/<videoId> with autoplay,
//   modest branding, inline playback, and rel=0 (no algorithmic feed traps).
// - Imported by UnifiedPlayerScreen whenever PlayerRouter detects a YouTube
//   URL (youtube.com/watch?v=, youtu.be/, or youtube.com/shorts/).
// ============================================================================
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
      ..loadHtmlString(_buildEmbedHtml(widget.videoId));
  }

  @override
  void didUpdateWidget(covariant PrivacyYtPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId != widget.videoId) {
      _controller.loadHtmlString(_buildEmbedHtml(widget.videoId));
    }
  }

  String _buildEmbedHtml(String videoId) {
    return '''
<!DOCTYPE html>
<html>
<head>
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: 100%; height: 100%; background-color: #000; overflow: hidden; }
    iframe { width: 100%; height: 100%; border: 0; }
  </style>
</head>
<body>
  <iframe
    src="https://www.youtube-nocookie.com/embed/$videoId?autoplay=1&rel=0&modestbranding=1&playsinline=1"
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

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & LAST MISSING FILE
// SAVE NOTE AS: lib/ui/widgets/privacy_yt_player.dart
// DEPENDENCIES: webview_flutter: ^4.7.0 (already in your merged pubspec.yaml)
// NEXT MISSING FILE (4 OF 4 — FINAL FILE): lib/ui/screens/unified_player_screen.dart
// Reply "next" when ready for Missing File 4 of 4.
// ============================================================================


