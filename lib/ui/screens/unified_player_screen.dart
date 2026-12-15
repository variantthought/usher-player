// ============================================================================
// TITLE: Usher Phase 4 + Phase 6 — Step 3A of 3 (Unified Player Screen)
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart
//
// WHAT THIS FILE DOES:
// - Keeps the locked 16:9 top player stage, clean URL input bar with Paste/Clear
//   buttons, and universal PlaybackRestrictionOverlay fallback across all
//   supported platforms (YouTube, PeerTube, Dailymotion, Direct Streams).
// - Adds an amber Bookmark / Bookmarked button right next to Play so any
//   pasted or playing link saves directly to LocalLibrary (Library tab).
// - Automatically calls LocalLibrary.recordWatch(...) whenever a video starts
//   playing so on-device watch history updates continuously and feeds Phase 4
//   recommendations in the Feed tab.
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
            ? '${platformName.toUpperCase()} •${route.videoId}'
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
      await _recordHistory(route