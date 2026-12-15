// ============================================================================
// TITLE: Usher Core Hardening — Universal Restriction Overlay in Native Stream Player (Step 3 of 4)
// FILE: lib/ui/widgets/native_stream_player.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\native_stream_player.dart
//
// WHAT THIS FILE DOES:
// - Plays PeerTube, Dailymotion, and direct HLS (.m3u8) / MP4 streams via
//   Android/iOS hardware video_player + chewie with standard browser headers
//   (User-Agent + Referer) so CDNs do not block requests with HTTP 403.
// - Replaces raw red error text with the shared PlaybackRestrictionOverlay
//   whenever a stream fails, is geo-blocked, or returns HTTP 401/403/451,
//   giving the user a one-tap 'Open in Browser' fallback using the original
//   pasted sourceUrl.
// ============================================================================
import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'playback_restriction_overlay.dart';

class NativeStreamPlayer extends StatefulWidget {
  final String streamUrl;
  final String? originalUrl;
  final String? referer;

  const NativeStreamPlayer({
    super.key,
    required this.streamUrl,
    this.originalUrl,
    this.referer,
  });

  @override
  State<NativeStreamPlayer> createState() => _NativeStreamPlayerState();
}

class _NativeStreamPlayerState extends State<NativeStreamPlayer> {
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N981U) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  bool _isRestricted = false;
  String _restrictionMessage =
      'This stream cannot play inside Usher because the platform, rights holder, or region restricted third-party playback.';

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  @override
  void didUpdateWidget(covariant NativeStreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamUrl.trim() != widget.streamUrl.trim()) {
      _disposeControllers();
      _initPlayer();
    }
  }

  Future<void> _initPlayer() async {
    if (mounted) {
      setState(() {
        _isRestricted = false;
      });
    }

    final cleanStreamUrl = widget.streamUrl.trim();
    final uri = Uri.tryParse(cleanStreamUrl);
    if (uri == null || !uri.hasScheme) {
      if (mounted) {
        setState(() {
          _isRestricted = true;
          _restrictionMessage =
              'Invalid or blocked stream address returned by this platform.';
        });
      }
      return;
    }

    final headers = <String, String>{
      'User-Agent': _browserUserAgent,
      if (widget.referer != null && widget.referer!.trim().isNotEmpty)
        'Referer': widget.referer!.trim(),
    };

    try {
      final videoCtrl = VideoPlayerController.networkUrl(
        uri,
        httpHeaders: headers,
      );
      await videoCtrl.initialize().timeout(const Duration(seconds: 12));

      if (!mounted) {
        await videoCtrl.dispose();
        return;
      }

      videoCtrl.addListener(() {
        if (videoCtrl.value.hasError && mounted && !_isRestricted) {
          setState(() {
            _isRestricted = true;
            _restrictionMessage =
                'Playback was blocked or interrupted by the streaming source.';
          });
        }
      });

      final chewieCtrl = ChewieController(
        videoPlayerController: videoCtrl,
        autoPlay: true,
        looping: false,
        allowFullScreen: true,
        allowMuting: true,
        materialProgressColors: ChewieProgressColors(
          playedColor: Colors.amber,
          handleColor: Colors.amberAccent,
          bufferedColor: Colors.white24,
          backgroundColor: Colors.white12,
        ),
      );

      setState(() {
        _videoController = videoCtrl;
        _chewieController = chewieCtrl;
      });
    } catch (e) {
      if (!mounted) return;
      final lowerError = e.toString().toLowerCase();
      final isHttpBlock = lowerError.contains('403') ||
          lowerError.contains('401') ||
          lowerError.contains('451') ||
          lowerError.contains('forbidden');
      setState(() {
        _isRestricted = true;
        _restrictionMessage = isHttpBlock
            ? 'Access denied by the streaming server (copyright, geo-block, or hotlink restriction).'
            : 'This stream could not play inside Usher because the source restricted or timed out playback.';
      });
    }
  }

  void _disposeControllers() {
    _chewieController?.dispose();
    _videoController?.dispose();
    _chewieController = null;
    _videoController = null;
  }

  @override
  void dispose() {
    _disposeControllers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fallbackUrl = (widget.originalUrl != null &&
            widget.originalUrl!.trim().isNotEmpty)
        ? widget.originalUrl!.trim()
        : widget.streamUrl.trim();

    return Container(
      width: double.infinity,
      height: double.infinity,
      color: Colors.black,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_chewieController != null &&
              _videoController != null &&
              _videoController!.value.isInitialized)
            Positioned.fill(
              child: Chewie(controller: _chewieController!),
            )
          else if (!_isRestricted)
            const CircularProgressIndicator(color: Colors.amber),
          if (_isRestricted)
            Positioned.fill(
              child: PlaybackRestrictionOverlay(
                externalUrl: fallbackUrl,
                title: 'Playback Restricted by Source',
                message: _restrictionMessage,
                onDismiss: () {
                  if (mounted) setState(() => _isRestricted = false);
                },
              ),
            ),
        ],
      ),
    );
  }
}

// ============================================================================
// NEXT STEP:
// Replace C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\native_stream_player.dart
// with this code and press Ctrl + S.
// Reply "done" for Step 4 of 4 (lib/ui/screens/unified_player_screen.dart).
// ============================================================================