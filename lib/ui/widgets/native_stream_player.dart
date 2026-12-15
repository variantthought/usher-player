import 'dart:async';
import 'package:chewie/chewie.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'playback_restriction_overlay.dart';

class NativeStreamPlayer extends StatefulWidget {
  final String streamUrl;
  final String? originalUrl;
  final String? referer;
  final VoidCallback? onFallbackRequested;

  const NativeStreamPlayer({
    super.key,
    required this.streamUrl,
    this.originalUrl,
    this.referer,
    this.onFallbackRequested,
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
  Timer? _stallWatchdog;
  bool _isRestricted = false;
  bool _hasProgressed = false;
  bool _didInvokeFallback = false;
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

  void _handleFailure(String message) {
    _stallWatchdog?.cancel();
    if (!mounted) return;
    if (widget.onFallbackRequested != null && !_didInvokeFallback) {
      _didInvokeFallback = true;
      widget.onFallbackRequested!();
      return;
    }
    if (!_isRestricted) {
      setState(() {
        _isRestricted = true;
        _restrictionMessage = message;
      });
    }
  }

  Future<void> _initPlayer() async {
    _stallWatchdog?.cancel();
    if (mounted) {
      setState(() {
        _isRestricted = false;
        _hasProgressed = false;
        _didInvokeFallback = false;
      });
    }

    final cleanStreamUrl = widget.streamUrl.trim();
    final uri = Uri.tryParse(cleanStreamUrl);
    if (uri == null || !uri.hasScheme) {
      _handleFailure(
        'Invalid or blocked stream address returned by this platform. Tap Open in Browser to watch externally.',
      );
      return;
    }

    final headers = <String, String>{
      'User-Agent': _browserUserAgent,
      if (widget.referer != null && widget.referer!.trim().isNotEmpty)
        'Referer': widget.referer!.trim(),
    };

    VideoPlayerController? videoCtrl;
    try {
      videoCtrl = VideoPlayerController.networkUrl(
        uri,
        httpHeaders: headers,
      );
      await videoCtrl.initialize().timeout(const Duration(seconds: 12));

      if (!mounted) {
        await videoCtrl.dispose();
        return;
      }

      if (videoCtrl.value.hasError ||
          (videoCtrl.value.size.width == 0 &&
              videoCtrl.value.size.height == 0 &&
              videoCtrl.value.duration == Duration.zero)) {
        await videoCtrl.dispose();
        _handleFailure(
          'This stream returned an empty or unsupported video track. Tap Open in Browser to watch externally.',
        );
        return;
      }

      final activeCtrl = videoCtrl;
      activeCtrl.addListener(() {
        if (!mounted) return;
        final val = activeCtrl.value;
        if (val.position > Duration.zero) {
          _hasProgressed = true;
          _stallWatchdog?.cancel();
        }
        if (val.hasError) {
          _handleFailure(
            'Playback was blocked or interrupted by the streaming source. Tap Open in Browser to watch externally.',
          );
        }
      });

      final fallbackUrl = (widget.originalUrl != null &&
              widget.originalUrl!.trim().isNotEmpty)
          ? widget.originalUrl!.trim()
          : widget.streamUrl.trim();

      final chewieCtrl = ChewieController(
        videoPlayerController: activeCtrl,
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
        errorBuilder: (context, errorMessage) {
          return PlaybackRestrictionOverlay(
            externalUrl: fallbackUrl,
            title: PlaybackRestrictionOverlay.defaultTitle,
            message:
                'This stream could not play inside Usher. Tap Open in Browser to watch externally.',
            onRetry: () {
              _disposeControllers();
              _initPlayer();
            },
          );
        },
      );

      setState(() {
        _videoController = activeCtrl;
        _chewieController = chewieCtrl;
      });

      // Guard against streams that initialize headers but stall on a black frame.
      _stallWatchdog = Timer(const Duration(seconds: 10), () {
        if (!mounted || _hasProgressed || _isRestricted) return;
        final val = _videoController?.value;
        if (val == null ||
            val.hasError ||
            (val.position == Duration.zero && val.isBuffering)) {
          _handleFailure(
            'This stream timed out before playback started. Tap Open in Browser to watch externally.',
          );
        }
      });
    } catch (e) {
      await videoCtrl?.dispose();
      if (!mounted) return;
      final lowerError = e.toString().toLowerCase();
      final isHttpBlock = lowerError.contains('403') ||
          lowerError.contains('401') ||
          lowerError.contains('451') ||
          lowerError.contains('forbidden');
      _handleFailure(
        isHttpBlock
            ? 'Access denied by the streaming server (copyright, geo-block, or hotlink restriction). Tap Open in Browser to watch externally.'
            : 'This stream could not play inside Usher because the source restricted or timed out playback. Tap Open in Browser to watch externally.',
      );
    }
  }

  void _disposeControllers() {
    _stallWatchdog?.cancel();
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
              _videoController!.value.isInitialized &&
              !_isRestricted)
            Positioned.fill(
              child: Chewie(controller: _chewieController!),
            )
          else if (!_isRestricted)
            const CircularProgressIndicator(color: Colors.amber),
          if (_isRestricted)
            Positioned.fill(
              child: PlaybackRestrictionOverlay(
                externalUrl: fallbackUrl,
                title: PlaybackRestrictionOverlay.defaultTitle,
                message: _restrictionMessage,
                onRetry: () {
                  _disposeControllers();
                  _initPlayer();
                },
              ),
            ),
        ],
      ),
    );
  }
}
