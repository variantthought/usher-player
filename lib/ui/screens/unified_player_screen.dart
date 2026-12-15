// ============================================================================
// TITLE: Usher Thumbnail Fix — Step 3 of 3 (FINAL — Unified Player Screen)
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart
//
// WHAT THIS FIXES:
// - Updates UnifiedPlayerScreen to use your exact VideoItem fields
//   (source: route.platform, originalUrl: route.originalUrl) so live watch
//   history and the Player Bookmark button compile cleanly alongside your
//   justified idle stage text.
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

  String _platformLabel(VideoPlatform platform) {
    switch (platform) {
      case VideoPlatform.youtube:
        return 'YOUTUBE';
      case VideoPlatform.peertube:
        return 'PEERTUBE';
      case VideoPlatform.dailymotion:
        return 'DAILYMOTION';
      case VideoPlatform.directStream:
        return 'DIRECT';
      case VideoPlatform.unknown:
        return 'WEB';
    }
  }

  VideoItem _buildCurrentVideoItem(ParsedVideoRoute route, {String? title}) {
    final label = _platformLabel(route.platform);
    final cleanTitle = (title != null && title.trim().isNotEmpty)
        ? title.trim()
        : (route.videoId != null && route.videoId!.isNotEmpty
            ? '$label • ${route.videoId}'
            : route.originalUrl);

    final thumbUrl = route.platform == VideoPlatform.youtube &&
            route.videoId != null &&
            route.videoId!.isNotEmpty
        ? 'https://i.ytimg.com/vi/${route.videoId}/hqdefault.jpg'
        : '';

    return VideoItem(
      id: '${label.toLowerCase()}_${route.videoId ?? route.originalUrl.hashCode}',
      title: cleanTitle,
      channelName: label,
      thumbnailUrl: thumbUrl,
      originalUrl: route.originalUrl,
      streamUrl: _resolvedStreamUrl,
      source: route.platform,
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
      final