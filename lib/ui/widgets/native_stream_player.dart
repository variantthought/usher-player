// ============================================================================
// TITLE: Usher Core Hardening Hotfix — Step 3A of 4 (Native Stream Player Headers)
// FILE: lib/ui/widgets/native_stream_player.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\native_stream_player.dart
// NOTE: Replaces lib/ui/widgets/native_stream_player.dart to enforce Rule 0:
//       1. Attaches standard mobile Chrome User-Agent, Accept, and Referer
//          headers to VideoPlayerController.networkUrl(..., httpHeaders: ...)
//          so Dailymotion and strict PeerTube instances never return HTTP 403
//          when fetching .m3u8 HLS playlists or .mp4 streams.
//       2. Adds a 15-second initialization timeout so slow or stalled servers
//          surface a clean message instead of spinning forever.
// ============================================================================
import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

class NativeStreamPlayer extends StatefulWidget {
  final String streamUrl;
  final String? refererUrl;

  const NativeStreamPlayer({
    super.key,
    required this.streamUrl,
    this.refererUrl,
  });

  @override
  State<NativeStreamPlayer> createState() => _NativeStreamPlayerState();
}

class _NativeStreamPlayerState extends State<NativeStreamPlayer> {
  static const String _cleanMobileChromeUa =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

  VideoPlayerController? _videoController;
  ChewieController? _chewieController;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  @override
  void didUpdateWidget(covariant NativeStreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamUrl != widget.streamUrl ||
        oldWidget.refererUrl != widget.refererUrl) {
      _disposeControllers();
      _initPlayer();
    }
  }

  Future<void> _initPlayer() async {
    setState(() => _error = null);
    try {
      final streamUri = Uri.parse(widget.streamUrl);
      final originReferer = widget.refererUrl ??
          '${streamUri.scheme}://${streamUri.host}/';

      final videoCtrl = VideoPlayerController.networkUrl(
        streamUri,
        httpHeaders: {
          'User-Agent': _cleanMobileChromeUa,
          'Accept': '*/*',
          'Referer': originReferer,
          'Origin': '${streamUri.scheme}://${streamUri.host}',
        },
      );

      await videoCtrl.initialize().timeout(const Duration(seconds: 15));

      final chewieCtrl = ChewieController(
        videoPlayerController: videoCtrl,
        autoPlay: true,
        looping: false,
        allowFullScreen: true,
        allowMuting: true,
        materialProgressColors: ChewieProgressColors(
          playedColor: Colors.amber,
          handleColor: Colors.amberAccent,
          bufferedColor: Colors.white38,
          backgroundColor: Colors.white12,
        ),
      );

      if (!mounted) {
        videoCtrl.dispose();
        chewieCtrl.dispose();
        return;
      }

      setState(() {
        _videoController = videoCtrl;
        _chewieController = chewieCtrl;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Failed to load stream: $e');
      }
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
    if (_error != null) {
      return AspectRatio(
        aspectRatio: 16 / 9,
        child: Container(
          color: Colors.black,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(16),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.redAccent),
          ),
        ),
      );
    }

    if (_chewieController == null) {
      return const AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: Colors.black,
          child: Center(
            child: CircularProgressIndicator(color: Colors.amber),
          ),
        ),
      );
    }

    return AspectRatio(
      aspectRatio: _videoController!.value.aspectRatio,
      child: Chewie(controller: _chewieController!),
    );
  }
}

// ============================================================================
// ENDING COMMENT — HOTFIX STEP 3A SAVE & NEXT FILE PROMPT
// FILE SAVED: lib/ui/widgets/native_stream_player.dart
// SAVE AT:    C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\widgets\native_stream_player.dart
//
// NEXT FILE (HOTFIX STEP 3B OF 4):
//   lib/ui/screens/unified_player_screen.dart (Browser headers + 10-second
//   timeouts on Dailymotion & PeerTube metadata API calls, plus a graceful
//   in-app fallback message & "Open in Browser" action when a site blocks
//   third-party playback)
//
// Reply "done" or "next" once lib/ui/widgets/native_stream_player.dart is saved.
// ============================================================================