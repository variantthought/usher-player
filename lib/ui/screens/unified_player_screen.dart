// ============================================================================
// TITLE: Usher Core Hardening — Locked 16:9 Stage & Aligned URL Bar (Step 2 of 2)
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart
//
// WHAT THIS FIXES:
// - Locks the 16:9 player stage at the top of the screen so it never collapses
//   or pushes the URL input box into the middle of a black screen.
// - Fixes URL bar text alignment and adds one-tap Paste / Clear buttons so
//   long links never look clipped or awkwardly positioned.
// - Preserves universal PlaybackRestrictionOverlay handling for YouTube,
//   PeerTube, Dailymotion, direct streams, and unknown/blocked URLs.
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