// ============================================================================
// TITLE: Usher Core Hardening — Universal Restriction Overlay in Unified Player Screen (Step 4 of 4)
// FILE: lib/ui/screens/unified_player_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\unified_player_screen.dart
//
// WHAT THIS FILE DOES:
// - Keeps the URL paste bar visible below the 16:9 player stage at all times.
// - Resolves PeerTube and Dailymotion stream URLs with browser User-Agent
//   headers and a 10-second timeout so restricted, private, or geo-blocked
//   videos never hang the UI.
// - Displays the shared PlaybackRestrictionOverlay inside the 16:9 stage
//   whenever PeerTube, Dailymotion, or any stream endpoint blocks access
//   (HTTP 401/403/451 or missing stream), passing the original pasted URL to
//   'Open in Browser'.
// - Passes originalUrl and referer to NativeStreamPlayer so stream-level
//   blocks also show the exact same overlay card.
// ============================================================================
import 'dart:convert';
import 'package:flutter/material.dart';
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
  PlaybackTarget? _activeTarget;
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

  Future<void> _loadInputUrl(String rawUrl) async {
    final cleanedInput = rawUrl.trim();
    if (cleanedInput.isEmpty) return;

    FocusScope.of(context).unfocus();
    final target = PlayerRouter.parseUrl(cleanedInput);

    setState(() {
      _activeTarget = target;
      _resolvedNativeStreamUrl = null;
      _resolvedReferer = null;
      _isResolving = false;
      _isRestricted = false;
    });

    if (target.platform == VideoPlatform.directStream) {
      setState(() {
        _resolvedNativeStreamUrl = target.sourceUrl;
        _resolvedReferer = Uri.tryParse(target.sourceUrl)?.origin;
      });
      return;
    }

    if (target.platform == VideoPlatform.peertube) {
      await _resolvePeerTubeStream(target);
      return;
    }

    if (target.platform == VideoPlatform.dailymotion) {
      await _resolveDailymotionStream(target);
      return;
    }

    if (target.platform == VideoPlatform.unknown) {
      setState(() {
        _isRestricted = true;
        _restrictionMessage =
            'Unsupported or restricted link format. Open in your browser to view externally.';
      });
    }
  }

  Future<void> _resolvePeerTubeStream(PlaybackTarget target) async {
    setState(() => _isResolving = true);
    try {
      final sourceUri = Uri.parse(target.sourceUrl);
      final apiUri