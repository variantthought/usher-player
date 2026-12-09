// ============================================================================
// TITLE: Usher Missing File 4 of 4 (FINAL) — Unified Player Screen
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE NOTE AS: lib/ui/screens/unified_player_screen.dart
//
// WHAT THIS FILE IS ABOUT (SUMMARY FOR YOUR NOTEBOOK):
// - Final missing file (4 of 4) required by usher_home_shell.dart.
// - Provides the URL input bar, resolves PeerTube and Dailymotion APIs into
//   direct HLS (.m3u8) / MP4 stream URLs, and switches between PrivacyYtPlayer
//   (for YouTube) and NativeStreamPlayer (for PeerTube, Dailymotion, and
//   direct streams).
// ============================================================================
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../router/player_router.dart';
import '../widgets/native_stream_player.dart';
import '../widgets/privacy_yt_player.dart';

class UnifiedPlayerScreen extends StatefulWidget {
  final String? initialUrl;

  const UnifiedPlayerScreen({super.key, this.initialUrl});

  @override
  State<UnifiedPlayerScreen> createState() => _UnifiedPlayerScreenState();
}

class _UnifiedPlayerScreenState extends State<UnifiedPlayerScreen> {
  final TextEditingController _urlController = TextEditingController();
  ParsedVideoRoute? _activeRoute;
  String? _resolvedStreamUrl;
  bool _isResolving = false;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    if (widget.initialUrl != null && widget.initialUrl!.isNotEmpty) {
      _urlController.text = widget.initialUrl!;
      _loadUrl(widget.initialUrl!);
    }
  }

  @override
  void didUpdateWidget(covariant UnifiedPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialUrl != null &&
        widget.initialUrl != oldWidget.initialUrl &&
        widget.initialUrl!.isNotEmpty) {
      _urlController.text = widget.initialUrl!;
      _loadUrl(widget.initialUrl!);
    }
  }

  Future<void> _loadUrl(String input) async {
    final route = PlayerRouter.parseUrl(input);
    setState(() {
      _activeRoute = route;
      _resolvedStreamUrl = null;
      _statusMessage = null;
    });

    switch (route.platform) {
      case VideoPlatform.youtube:
        // Handled directly by PrivacyYtPlayer
        break;

      case VideoPlatform.directStream:
        setState(() => _resolvedStreamUrl = route.originalUrl);
        break;

      case VideoPlatform.peertube:
        await _resolvePeerTubeStream(route.instanceHost!, route.videoId);
        break;

      case VideoPlatform.dailymotion:
        await _resolveDailymotionStream(route.videoId);
        break;

      case VideoPlatform.unknown:
        setState(() {
          _statusMessage =
              'Unsupported URL. Paste a YouTube, PeerTube, Dailymotion, or .m3u8/.mp4 link.';
        });
        break;
    }
  }

  Future<void> _resolvePeerTubeStream(String host, String videoId) async {
    setState(() => _isResolving = true);
    try {
      final apiUri = Uri.https(host, '/api/v1/videos/$videoId');
      final res = await http.get(apiUri);
      if (res.statusCode != 200) {
        throw Exception('PeerTube API returned ${res.statusCode}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final streamingPlaylists = data['streamingPlaylists'] as List<dynamic>?;
      if (streamingPlaylists != null && streamingPlaylists.isNotEmpty) {
        final playlistUrl = streamingPlaylists.first['playlistUrl'] as String?;
        if (playlistUrl != null) {
          setState(() => _resolvedStreamUrl = playlistUrl);
          return;
        }
      }
      final files = data['files'] as List<dynamic>?;
      if (files != null && files.isNotEmpty) {
        setState(() => _resolvedStreamUrl = files.first['fileUrl'] as String?);
        return;
      }
      throw Exception('No playable stream found on PeerTube instance.');
    } catch (e) {
      setState(() => _statusMessage = 'PeerTube error: $e');
    } finally {
      if (mounted) setState(() => _isResolving = false);
    }
  }

  Future<void> _resolveDailymotionStream(String videoId) async {
    setState(() => _isResolving = true);
    try {
      final metaUri = Uri.parse(
        'https://www.dailymotion.com/player/metadata/video/$videoId',
      );
      final res = await http.get(metaUri);
      if (res.statusCode != 200) {
        throw Exception('Dailymotion metadata returned ${res.statusCode}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final qualities = data['qualities'] as Map<String, dynamic>?;
      final autoList = qualities?['auto'] as List<dynamic>?;
      if (autoList != null && autoList.isNotEmpty) {
        setState(() => _resolvedStreamUrl = autoList.first['url'] as String?);
        return;
      }
      throw Exception('No HLS stream available for this Dailymotion video.');
    } catch (e) {
      setState(() => _statusMessage = 'Dailymotion error: $e');
    } finally {
      if (mounted) setState(() => _isResolving = false);
    }
  }

  Widget _buildPlayerStage() {
    if (_isResolving) {
      return const AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: Colors.black,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    if (_activeRoute?.platform == VideoPlatform.youtube) {
      return PrivacyYtPlayer(
        key: ValueKey(_activeRoute!.videoId),
        videoId: _activeRoute!.videoId,
      );
    }

    if (_resolvedStreamUrl != null) {
      return NativeStreamPlayer(
        key: ValueKey(_resolvedStreamUrl!),
        streamUrl: _resolvedStreamUrl!,
      );
    }

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        color: Colors.black,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: Text(
          _statusMessage ?? 'Paste or share a video link to begin.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70, fontSize: 15),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: const Text('Usher'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Column(
        children: [
          _buildPlayerStage(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _urlController,
                    style: const TextStyle(color: Colors.white),
                    decoration: InputDecoration(
                      hintText: 'YouTube, PeerTube, or Dailymotion URL...',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF1E1E1E),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onSubmitted: _loadUrl,
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () => _loadUrl(_urlController.text),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 16,
                    ),
                  ),
                  child: const Text('Play'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & COMPLETE PROJECT STATUS
// SAVE NOTE AS: lib/ui/screens/unified_player_screen.dart
//
// ALL 16 PROJECT FILES ARE NOW SAVED & ACCOUNTED FOR!
// Once you save this file in your "Usher player" folder, you have 100% of
// the code needed to compile Usher on your laptop and install the APK on your
// Samsung Galaxy Note 20:
//   flutter pub get
//   flutter analyze
//   flutter build apk --debug
// ============================================================================


