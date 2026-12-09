// ============================================================================
// TITLE: Usher Phase 1 Step 2B — Native Hardware Stream Player Widget
// FILE: lib/ui/widgets/native_stream_player.dart
// SAVE NOTE AS: lib/ui/widgets/native_stream_player.dart
//
// WHAT THIS FILE IS ABOUT (SUMMARY FOR YOUR NOTEBOOK):
// - Hardware-accelerated native media player widget for PeerTube, Dailymotion,
//   and direct HLS (.m3u8) / MP4 stream URLs.
// - Uses Flutter's video_player + chewie packages (no WebView or HTML iframe)
//   to provide native playback controls, scrubbing, mute, and fullscreen mode.
// - Automatically disposes and re-initializes controllers when switching videos
//   and displays clear fallback states for loading and stream errors.
// ============================================================================
import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

class NativeStreamPlayer extends StatefulWidget {
  final String streamUrl;

  const NativeStreamPlayer({super.key, required this.streamUrl});

  @override
  State<NativeStreamPlayer> createState() => _NativeStreamPlayerState();
}

class _NativeStreamPlayerState extends State<NativeStreamPlayer> {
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
    if (oldWidget.streamUrl != widget.streamUrl) {
      _disposeControllers();
      _initPlayer();
    }
  }

  Future<void> _initPlayer() async {
    setState(() => _error = null);
    try {
      final videoCtrl = VideoPlayerController.networkUrl(
        Uri.parse(widget.streamUrl),
      );
      await videoCtrl.initialize();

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
          child: Text(_error!, style: const TextStyle(color: Colors.redAccent)),
        ),
      );
    }

    if (_chewieController == null) {
      return const AspectRatio(
        aspectRatio: 16 / 9,
        child: ColoredBox(
          color: Colors.black,
          child: Center(child: CircularProgressIndicator()),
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
// ENDING COMMENT — SAVE INSTRUCTIONS & SUMMARY
// SAVE NOTE AS: lib/ui/widgets/native_stream_player.dart
// ABOUT:        Native hardware stream player (video_player + chewie) used by
//               UnifiedPlayerScreen for PeerTube, Dailymotion, and direct
//               .m3u8/.mp4 video streams.
// DEPENDENCIES: video_player: ^2.8.6, chewie: ^1.8.1 in pubspec.yaml
// VERIFY:       flutter analyze lib/ui/widgets/native_stream_player.dart
// ============================================================================



