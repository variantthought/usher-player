// ============================================================================
// TITLE: Usher Phase 4 + Phase 6 — Update Idle Stage Text Alignment (lib/ui/screens/unified_player_screen.dart)
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart
//
// WHAT THIS UPDATES:
// - Updates the idle player-stage prompt in UnifiedPlayerScreen to:
//   'Paste any YouTube, PeerTube, Dailymotion, or direct stream URL below.'
//   with `textAlign: TextAlign.justify` so the first line stretches cleanly
//   between left and right edges while the final line (`URL below.`) stays
//   aligned underneath—matching the layout in your screenshot while keeping all
//   Phase 4 + Phase 6 history recording, Bookmark button, and URL sync intact.
// ============================================================================
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../../core/models/video_item.dart';
import '../../core/storage/local_library.dart';
import '../../router/player_router.dart';
import '../widgets/native_stream_player.dart';
import '../widgets/playback_restriction_overlay.dart';
import '../widgets/privacy_yt_player.dart';

class UnifiedPlayerScreen extends StatefulWidget {
  final String? initialUrl;
  final LocalLibrary? library;

  const UnifiedPlayerScreen({
    super.key,
    this.initialUrl,
    this.library,
  });

  @override
  State<UnifiedPlayerScreen> createState() => _UnifiedPlayerScreenState();
}

class _UnifiedPlayerScreenState extends State<UnifiedPlayerScreen> {
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  late final TextEditingController _urlController;
  ParsedVideoRoute? _activeRoute;
  String? _resolvedStreamUrl;
  bool _isResolving = false;
  String? _restrictionMessage;
  String? _restrictionUrl;
  int _loadNonce = 0;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
    if (widget.initialUrl != null && widget.initialUrl!.trim().isNotEmpty) {
      _loadUrl(widget.initialUrl!);
    }
  }

  @override
  void didUpdateWidget(covariant UnifiedPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.initialUrl?.trim() ?? '';
    if (incoming.isNotEmpty && incoming != (oldWidget.initialUrl?.trim() ?? '')) {
      _urlController.text = incoming;
      _loadUrl(incoming);
    }
  }

  String _platformKey(VideoPlatform platform) {
    switch (platform) {
      case VideoPlatform.youtube:
        return 'youtube';
      case VideoPlatform.peertube:
        return 'peertube';
      case VideoPlatform.dailymotion:
        return 'dailymotion';
      case VideoPlatform.directStream:
        return 'direct';
      case VideoPlatform.unknown:
        return 'web';
    }
  }

  VideoItem _buildCurrentVideoItem(ParsedVideoRoute route, {String? title}) {
    final platformName = _platformKey(route.platform);
    final cleanTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (route.videoId != null && route.videoId!.isNotEmpty
            ? '${platformName.toUpperCase()} • ${route.videoId}'
            : route.originalUrl);

    final thumbUrl = route.platform == VideoPlatform.youtube &&
            route.videoId != null &&
            route.videoId!.isNotEmpty
        ? 'https://i.ytimg.com/vi/${route.videoId}/hqdefault.jpg'
        : '';

    return VideoItem(
      id: '${platformName}_${route.videoId ?? route.originalUrl.hashCode}',
      title: cleanTitle,
      channelName: platformName.toUpperCase(),
      thumbnailUrl: thumbUrl,
      streamUrl: route.originalUrl,
      platform: platformName,
    );
  }

  Future<void> _recordHistory(ParsedVideoRoute route, {String? title}) async {
    final lib = widget.library;
    if (lib == null) return;
    try {
      await lib.recordWatch(_buildCurrentVideoItem(route, title: title));
    } catch (_) {}
  }

  Future<void> _toggleBookmark() async {
    final lib = widget.library;
    final raw = _urlController.text.trim();
    if (lib == null || raw.isEmpty) return;

    final route = _activeRoute ?? PlayerRouter.parse(raw);
    final targetUrl = route.originalUrl.isNotEmpty ? route.originalUrl : raw;
    final alreadySaved = lib.isBookmarked(targetUrl);

    if (alreadySaved) {
      await lib.removeBookmark(targetUrl);
    } else {
      await lib.addBookmark(_buildCurrentVideoItem(route));
    }

    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          alreadySaved
              ? 'Removed from Library bookmarks'
              : 'Saved to Library bookmarks',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _loadUrl(String rawInput) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) return;

    final route = PlayerRouter.parse(trimmed);
    final nonce = ++_loadNonce;

    setState(() {
      _activeRoute = route;
      _resolvedStreamUrl = null;
      _restrictionMessage = null;
      _restrictionUrl = null;
      _isResolving = route.platform == VideoPlatform.peertube ||
          route.platform == VideoPlatform.dailymotion;
    });

    if (route.platform == VideoPlatform.youtube) {
      await _recordHistory(route);
      if (mounted) setState(() {});
      return;
    }

    if (route.platform == VideoPlatform.directStream) {
      setState(() => _resolvedStreamUrl = route.originalUrl);
      await _recordHistory(route);
      if (mounted) setState(() {});
      return;
    }

    if (route.platform == VideoPlatform.peertube) {
      await _resolvePeerTube(route, nonce);
      return;
    }

    if (route.platform == VideoPlatform.dailymotion) {
      await _resolveDailymotion(route, nonce);
      return;
    }

    setState(() {
      _isResolving = false;
      _restrictionUrl = route.originalUrl;
      _restrictionMessage =
          'This link format is not supported for in-app playback. Tap Open in Browser to watch externally.';
    });
  }

  Future<void> _resolvePeerTube(ParsedVideoRoute route, int nonce) async {
    try {
      final uri = Uri.parse(route.originalUrl);
      final videoId = route.videoId;
      if (videoId == null || videoId.isEmpty) {
        throw Exception('Missing PeerTube video ID');
      }

      final apiUri = Uri.parse('https://${uri.host}/api/v1/videos/$videoId');
      final res = await http.get(
        apiUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (!mounted || nonce != _loadNonce) return;

      if (res.statusCode == 401 || res.statusCode == 403 || res.statusCode == 451) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'This PeerTube instance blocked third-party embed access (HTTP ${res.statusCode}).';
        });
        return;
      }

      if (res.statusCode != 200) {
        throw Exception('PeerTube API returned HTTP ${res.statusCode}');
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final title = data['name']?.toString();
      String? streamUrl;

      final streamingPlaylists =
          data['streamingPlaylists'] as List<dynamic>? ?? const [];
      if (streamingPlaylists.isNotEmpty) {
        final first = streamingPlaylists.first as Map<String, dynamic>;
        streamUrl = first['playlistUrl']?.toString();
      }

      if (streamUrl == null || streamUrl.isEmpty) {
        final files = data['files'] as List<dynamic>? ?? const [];
        if (files.isNotEmpty) {
          final firstFile = files.first as Map<String, dynamic>;
          streamUrl = firstFile['fileUrl']?.toString();
        }
      }

      if (streamUrl == null || streamUrl.isEmpty) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'No direct playable stream was exposed for this PeerTube video.';
        });
        return;
      }

      setState(() {
        _isResolving = false;
        _resolvedStreamUrl = streamUrl;
      });
      await _recordHistory(route, title: title);
      if (mounted) setState(() {});
    } catch (_) {
      if (!mounted || nonce != _loadNonce) return;
      setState(() {
        _isResolving = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Could not load this PeerTube stream inside Usher. Tap Open in Browser to watch externally.';
      });
    }
  }

  Future<void> _resolveDailymotion(ParsedVideoRoute route, int nonce) async {
    try {
      final videoId = route.videoId;
      if (videoId == null || videoId.isEmpty) {
        throw Exception('Missing Dailymotion video ID');
      }

      final metaUri = Uri.parse(
        'https://www.dailymotion.com/player/metadata/video/$videoId',
      );
      final res = await http.get(
        metaUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Referer': 'https://www.dailymotion.com/',
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (!mounted || nonce != _loadNonce) return;

      if (res.statusCode != 200) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'Dailymotion blocked third-party metadata access (HTTP ${res.statusCode}).';
        });
        return;
      }

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (data['error'] != null) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'This Dailymotion video is geo-restricted or disabled for third-party playback.';
        });
        return;
      }

      final title = data['title']?.toString();
      final qualities = data['qualities'] as Map<String, dynamic>? ?? const {};
      final autoList = qualities['auto'] as List<dynamic>? ?? const [];
      String? hlsUrl;

      for (final entry in autoList) {
        if (entry is Map<String, dynamic>) {
          final url = entry['url']?.toString() ?? '';
          if (url.isNotEmpty) {
            hlsUrl = url;
            break;
          }
        }
      }

      if (hlsUrl == null || hlsUrl.isEmpty) {
        setState(() {
          _isResolving = false;
          _restrictionUrl = route.originalUrl;
          _restrictionMessage =
              'No embeddable Dailymotion stream was returned for this video.';
        });
        return;
      }

      setState(() {
        _isResolving = false;
        _resolvedStreamUrl = hlsUrl;
      });
      await _recordHistory(route, title: title);
      if (mounted) setState(() {});
    } catch (_) {
      if (!mounted || nonce != _loadNonce) return;
      setState(() {
        _isResolving = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Could not load this Dailymotion video inside Usher. Tap Open in Browser to watch externally.';
      });
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    setState(() => _urlController.text = text);
  }

  Widget _buildPlayerStage() {
    if (_restrictionUrl != null) {
      return PlaybackRestrictionOverlay(
        externalUrl: _restrictionUrl!,
        message: _restrictionMessage ??
            'This video could not start inside Usher. Tap Open in Browser to watch externally.',
        onDismiss: () {
          setState(() {
            _restrictionUrl = null;
            _restrictionMessage = null;
            _activeRoute = null;
            _resolvedStreamUrl = null;
          });
        },
      );
    }

    if (_isResolving) {
      return Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: const CircularProgressIndicator(color: Colors.amber),
      );
    }

    final route = _activeRoute;
    if (route == null) {
      return Container(
        color: const Color(0xFF0E0E0E),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: const Text(
          'Paste any YouTube, PeerTube, Dailymotion, or direct stream URL below.',
          textAlign: TextAlign.justify,
          style: TextStyle(
            color: Colors.white70,
            fontSize: 13.5,
            height: 1.35,
          ),
        ),
      );
    }

    if (route.platform == VideoPlatform.youtube &&
        route.videoId != null &&
        route.videoId!.isNotEmpty) {
      return PrivacyYtPlayer(
        key: ValueKey('yt_${route.videoId}_$_loadNonce'),
        videoId: route.videoId!,
        originalUrl: route.originalUrl,
      );
    }

    if (_resolvedStreamUrl != null && _resolvedStreamUrl!.isNotEmpty) {
      return NativeStreamPlayer(
        key: ValueKey('native_${_resolvedStreamUrl}_$_loadNonce'),
        streamUrl: _resolvedStreamUrl!,
        originalUrl: route.originalUrl,
      );
    }

    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: const Text(
        'Ready to play',
        style: TextStyle(color: Colors.white54),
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
    final currentText = _urlController.text.trim();
    final checkUrl = currentText.isNotEmpty
        ? PlayerRouter.parse(currentText).originalUrl
        : '';
    final isBookmarked = widget.library != null &&
        checkUrl.isNotEmpty &&
        widget.library!.isBookmarked(checkUrl);

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: const Text('Usher'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Locked 16:9 Top Player Stage
            AspectRatio(
              aspectRatio: 16 / 9,
              child: _buildPlayerStage(),
            ),

            // URL Input Bar + Play + Bookmark Controls
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _urlController,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: 'Paste video URL here...',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF1E1E1E),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Paste link',
                            icon: const Icon(
                              Icons.content_paste,
                              color: Colors.amber,
                              size: 19,
                            ),
                            onPressed: _pasteFromClipboard,
                          ),
                          if (_urlController.text.isNotEmpty)
                            IconButton(
                              tooltip: 'Clear',
                              icon: const Icon(
                                Icons.close,
                                color: Colors.white54,
                                size: 19,
                              ),
                              onPressed: () {
                                setState(() => _urlController.clear());
                              },
                            ),
                        ],
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: _loadUrl,
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () => _loadUrl(_urlController.text),
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: const Text(
                            'Play',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.amber,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                      if (widget.library != null) ...[
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: currentText.isEmpty ? null : _toggleBookmark,
                          icon: Icon(
                            isBookmarked
                                ? Icons.bookmark
                                : Icons.bookmark_border,
                            color: isBookmarked ? Colors.amber : Colors.white70,
                            size: 20,
                          ),
                          label: Text(
                            isBookmarked ? 'Bookmarked' : 'Bookmark',
                            style: TextStyle(
                              color:
                                  isBookmarked ? Colors.amber : Colors.white70,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: isBookmarked
                                  ? Colors.amber
                                  : Colors.white24,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 13,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// NEXT STEP:
// 1. Replace and save C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart (Ctrl + A, Ctrl + V, Ctrl + S).
// 2. Push all 5 updated files together in Git Bash:
//    git add lib/ui/widgets/playback_restriction_overlay.dart lib/core/services/local_recommendation_service.dart lib/ui/screens/subscriptions_feed_screen.dart lib/ui/screens/unified_player_screen.dart lib/ui/screens/usher_home_shell.dart && git commit -m "Justify stage text & complete Phase 4 + Phase 6" && git push
// ============================================================================