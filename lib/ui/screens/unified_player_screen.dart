// ============================================================================
// TITLE: Usher Core Hardening — Locked 16:9 Stage & Aligned URL Bar (Clean Complete File)
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart
//
// INSTRUCTIONS:
// 1. Open C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart in Notepad.
// 2. Press Ctrl + A (Select All), press Delete/Backspace so the file is 100% empty,
//    then press Ctrl + V to paste this exact block, and press Ctrl + S to save.
// 3. Push to GitHub:
//    git add lib/ui/screens/unified_player_screen.dart && git commit -m "Clean complete unified_player_screen.dart" && git push
// ============================================================================
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../router/player_router.dart';
import '../widgets/native_stream_player.dart';
import '../widgets/playback_restriction_overlay.dart';
import '../widgets/privacy_yt_player.dart';

class UnifiedPlayerScreen extends StatefulWidget {
  final String? initialUrl;

  const UnifiedPlayerScreen({
    super.key,
    this.initialUrl,
  });

  @override
  State<UnifiedPlayerScreen> createState() => _UnifiedPlayerScreenState();
}

class _UnifiedPlayerScreenState extends State<UnifiedPlayerScreen> {
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N981U) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  late final TextEditingController _urlController;
  ParsedVideoRoute? _activeRoute;
  String? _resolvedNativeStreamUrl;
  String? _resolvedReferer;
  bool _isResolving = false;
  bool _isRestricted = false;
  String _restrictionMessage =
      'This video cannot play inside Usher because the rights holder, platform, or region restricted third-party playback.';

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
    if (widget.initialUrl != null && widget.initialUrl!.trim().isNotEmpty) {
      _loadInputUrl(widget.initialUrl!);
    }
  }

  @override
  void didUpdateWidget(covariant UnifiedPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.initialUrl?.trim();
    if (incoming != null &&
        incoming.isNotEmpty &&
        incoming != oldWidget.initialUrl?.trim()) {
      _urlController.text = incoming;
      _loadInputUrl(incoming);
    }
  }

  Future<void> _pasteFromClipboardAndPlay() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    final text = clip?.text?.trim() ?? '';
    if (text.isEmpty) return;
    setState(() {
      _urlController.text = text;
    });
    await _loadInputUrl(text);
  }

  Future<void> _loadInputUrl(String rawUrl) async {
    final cleanedInput = rawUrl.trim();
    if (cleanedInput.isEmpty) return;

    FocusScope.of(context).unfocus();
    final route = PlayerRouter.parseUrl(cleanedInput);

    setState(() {
      _activeRoute = route;
      _resolvedNativeStreamUrl = null;
      _resolvedReferer = null;
      _isResolving = false;
      _isRestricted = false;
    });

    if (route.platform == VideoPlatform.directStream) {
      setState(() {
        _resolvedNativeStreamUrl = route.originalUrl;
        _resolvedReferer = Uri.tryParse(route.originalUrl)?.origin;
      });
      return;
    }

    if (route.platform == VideoPlatform.peertube) {
      await _resolvePeerTubeStream(route);
      return;
    }

    if (route.platform == VideoPlatform.dailymotion) {
      await _resolveDailymotionStream(route);
      return;
    }

    if (route.platform == VideoPlatform.unknown) {
      setState(() {
        _isRestricted = true;
        _restrictionMessage =
            'Unsupported or restricted link format. Open in your browser to view externally.';
      });
    }
  }

  Future<void> _resolvePeerTubeStream(ParsedVideoRoute route) async {
    setState(() => _isResolving = true);
    try {
      final sourceUri = Uri.parse(route.originalUrl);
      final apiUri = Uri.https(
        sourceUri.host,
        '/api/v1/videos/${route.videoId}',
      );
      final response = await http.get(
        apiUri,
        headers: {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 401 ||
          response.statusCode == 403 ||
          response.statusCode == 451) {
        if (!mounted) return;
        setState(() {
          _isResolving = false;
          _isRestricted = true;
          _restrictionMessage =
              'PeerTube instance denied access (private, age-restricted, or blocked by rights holder).';
        });
        return;
      }

      if (response.statusCode != 200) {
        if (!mounted) return;
        setState(() {
          _isResolving = false;
          _isRestricted = true;
          _restrictionMessage =
              'PeerTube video unavailable inside Usher (HTTP ${response.statusCode}).';
        });
        return;
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      String? streamUrl;

      final streamingPlaylists = data['streamingPlaylists'] as List<dynamic>?;
      if (streamingPlaylists != null && streamingPlaylists.isNotEmpty) {
        final firstPlaylist = streamingPlaylists.first as Map<String, dynamic>;
        streamUrl = firstPlaylist['playlistUrl'] as String?;
      }

      if (streamUrl == null || streamUrl.isEmpty) {
        final files = data['files'] as List<dynamic>?;
        if (files != null && files.isNotEmpty) {
          final firstFile = files.first as Map<String, dynamic>;
          streamUrl = firstFile['fileUrl'] as String?;
        }
      }

      if (!mounted) return;
      if (streamUrl != null && streamUrl.isNotEmpty) {
        setState(() {
          _isResolving = false;
          _resolvedNativeStreamUrl = streamUrl;
          _resolvedReferer = sourceUri.origin;
        });
      } else {
        setState(() {
          _isResolving = false;
          _isRestricted = true;
          _restrictionMessage =
              'PeerTube host disabled external stream access for this video.';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isResolving = false;
        _isRestricted = true;
        _restrictionMessage =
            'Could not load PeerTube stream inside Usher (blocked or timed out).';
      });
    }
  }

  Future<void> _resolveDailymotionStream(ParsedVideoRoute route) async {
    setState(() => _isResolving = true);
    try {
      final metaUri = Uri.https(
        'www.dailymotion.com',
        '/player/metadata/video/${route.videoId}',
      );
      final response = await http.get(
        metaUri,
        headers: {
          'User-Agent': _browserUserAgent,
          'Referer': 'https://www.dailymotion.com/',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        if (!mounted) return;
        setState(() {
          _isResolving = false;
          _isRestricted = true;
          _restrictionMessage =
              'Dailymotion blocked external playback (HTTP ${response.statusCode}).';
        });
        return;
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data['error'] != null) {
        final errObj = data['error'];
        final errTitle =
            errObj is Map ? (errObj['title']?.toString() ?? '') : '';
        if (!mounted) return;
        setState(() {
          _isResolving = false;
          _isRestricted = true;
          _restrictionMessage = errTitle.isNotEmpty
              ? 'Dailymotion restriction: $errTitle'
              : 'Dailymotion restricted playback for this video (geo-block or copyright).';
        });
        return;
      }

      final qualities = data['qualities'] as Map<String, dynamic>?;
      final autoList = qualities?['auto'] as List<dynamic>?;
      String? hlsUrl;
      if (autoList != null && autoList.isNotEmpty) {
        final first = autoList.first as Map<String, dynamic>;
        hlsUrl = first['url'] as String?;
      }

      if (!mounted) return;
      if (hlsUrl != null && hlsUrl.isNotEmpty) {
        setState(() {
          _isResolving = false;
          _resolvedNativeStreamUrl = hlsUrl;
          _resolvedReferer = 'https://www.dailymotion.com/';
        });
      } else {
        setState(() {
          _isResolving = false;
          _isRestricted = true;
          _restrictionMessage =
              'Dailymotion restricted direct stream access for this video.';
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isResolving = false;
        _isRestricted = true;
        _restrictionMessage =
            'Could not load Dailymotion video inside Usher (restricted or timed out).';
      });
    }
  }

  Widget _buildPlayerStage() {
    final route = _activeRoute;
    if (route == null) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          width: double.infinity,
          color: const Color(0xFF141414),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: const Text(
            'Paste any YouTube, PeerTube, Dailymotion, or direct stream URL below.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60, fontSize: 13.5, height: 1.4),
          ),
        ),
      );
    }

    if (route.platform == VideoPlatform.youtube) {
      return PrivacyYtPlayer(
        key: ValueKey('yt_${route.videoId}'),
        videoId: route.videoId,
      );
    }

    if (_isResolving) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          width: double.infinity,
          color: Colors.black,
          alignment: Alignment.center,
          child: const CircularProgressIndicator(color: Colors.amber),
        ),
      );
    }

    if (_isRestricted) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: PlaybackRestrictionOverlay(
          externalUrl: route.originalUrl,
          title: 'Playback Restricted by Source',
          message: _restrictionMessage,
          onDismiss: () {
            if (mounted) setState(() => _isRestricted = false);
          },
        ),
      );
    }

    if (_resolvedNativeStreamUrl != null) {
      return NativeStreamPlayer(
        key: ValueKey('native_${_resolvedNativeStreamUrl!}'),
        streamUrl: _resolvedNativeStreamUrl!,
        originalUrl: route.originalUrl,
        referer: _resolvedReferer,
      );
    }

    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(width: double.infinity, color: Colors.black),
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
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text(
          'Usher',
          style: TextStyle(fontWeight: FontWeight.w600, letterSpacing: 0.3),
        ),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildPlayerStage(),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _urlController,
                        maxLines: 1,
                        textAlignVertical: TextAlignVertical.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Paste video URL...',
                          hintStyle: const TextStyle(
                            color: Colors.white38,
                            fontSize: 13.5,
                          ),
                          filled: true,
                          fillColor: const Color(0xFF1A1A1A),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Paste & Play',
                                icon: const Icon(
                                  Icons.content_paste_rounded,
                                  size: 18,
                                  color: Colors.amber,
                                ),
                                onPressed: _pasteFromClipboardAndPlay,
                              ),
                              if (_urlController.text.isNotEmpty)
                                IconButton(
                                  tooltip: 'Clear',
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: Colors.white54,
                                  ),
                                  onPressed: () {
                                    setState(() {
                                      _urlController.clear();
                                    });
                                  },
                                ),
                            ],
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                        onSubmitted: _loadInputUrl,
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => _loadInputUrl(_urlController.text),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.amber,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Play',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}