import 'dart:async';
import 'dart:convert';
import 'package:chewie/chewie.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import '../../core/services/caption_language.dart';
import '../../core/services/real_view_tracker.dart';
import 'playback_restriction_overlay.dart';

class NativeStreamPlayer extends StatefulWidget {
  final String streamUrl;
  final String? originalUrl;
  final VoidCallback? onFallbackRequested;
  final BoxFit fit;
  final bool autoCaptions;

  /// Caption language code, or null to follow the device language.
  final String? captionLanguage;
  final PlaybackProgressCallback? onPlaybackProgress;

  /// Called when captions are on but the video has none.
  final VoidCallback? onCaptionsMissing;

  const NativeStreamPlayer({
    super.key,
    required this.streamUrl,
    this.originalUrl,
    this.onFallbackRequested,
    this.fit = BoxFit.contain,
    this.autoCaptions = true,
    this.captionLanguage,
    this.onPlaybackProgress,
    this.onCaptionsMissing,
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
    } else if (oldWidget.autoCaptions != widget.autoCaptions ||
        oldWidget.captionLanguage != widget.captionLanguage) {
      _applyCaptions();
    }
  }

  /// Turns captions on or off while the video keeps playing. Before the player
  /// is ready there is nothing to do: [_initPlayer] checks the choice again.
  Future<void> _applyCaptions() async {
    final video = _videoController;
    final uri = Uri.tryParse(widget.streamUrl.trim());
    if (video == null || uri == null) return;
    final wanted = widget.autoCaptions;
    final subtitles = await _loadAutoSubtitles(uri, video);
    if (!mounted || video != _videoController || wanted != widget.autoCaptions) {
      return;
    }
    if (!wanted) await video.setClosedCaptionFile(null);
    if (!mounted || video != _videoController) return;
    final previous = _chewieController;
    setState(() {
      _chewieController = _buildChewieController(
        video,
        subtitles,
        autoPlay: video.value.isPlaying,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
  }

  ChewieController _buildChewieController(
    VideoPlayerController controller,
    Subtitles? subtitles, {
    required bool autoPlay,
  }) {
    final original = widget.originalUrl?.trim() ?? '';
    final fallbackUrl =
        original.isNotEmpty ? original : widget.streamUrl.trim();
    final videoSize = controller.value.size;
    final naturalAspectRatio = (videoSize.width > 0 && videoSize.height > 0)
        ? (videoSize.width / videoSize.height)
        : (controller.value.aspectRatio > 0
            ? controller.value.aspectRatio
            : (16 / 9));
    return ChewieController(
      videoPlayerController: controller,
      subtitle: subtitles,
      showSubtitles: subtitles != null,
      subtitleBuilder: (context, text) => Container(
        padding: const EdgeInsets.all(4),
        child: Text(
          text.toString(),
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            backgroundColor: Color(0x99000000),
          ),
        ),
      ),
      aspectRatio: naturalAspectRatio,
      autoPlay: autoPlay,
      looping: false,
      allowFullScreen: true,
      allowMuting: true,
      placeholder: const ColoredBox(color: Color(0xFF000000)),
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

    const headers = <String, String>{
      'User-Agent': _browserUserAgent,
    };

    VideoPlayerController? videoCtrl;
    try {
      videoCtrl = VideoPlayerController.networkUrl(
        uri,
        httpHeaders: kIsWeb ? const <String, String>{} : headers,
      );
      await videoCtrl.initialize().timeout(const Duration(seconds: 30));

      if (!mounted || _isRestricted) {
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
          // A slow film can start after the "blocked" message went up. Show the
          // picture again, so it never plays as sound behind the message.
          if (_isRestricted && val.isPlaying && !val.hasError) {
            setState(() => _isRestricted = false);
          }
        }
        if (val.hasError) {
          _handleFailure(
            'Playback was blocked or interrupted by the streaming source. Tap Open in Browser to watch externally.',
          );
          return;
        }
        widget.onPlaybackProgress?.call(
          PlaybackProgress(
            isPlaying: val.isPlaying,
            position: val.position,
            duration: val.duration,
          ),
        );
      });

      final captionsWanted = widget.autoCaptions;
      final subtitles = await _loadAutoSubtitles(uri, activeCtrl);
      if (!mounted || _isRestricted) {
        await videoCtrl.dispose();
        return;
      }

      final chewieCtrl = _buildChewieController(
        activeCtrl,
        subtitles,
        autoPlay: true,
      );

      setState(() {
        _videoController = activeCtrl;
        _chewieController = chewieCtrl;
      });
      if (captionsWanted != widget.autoCaptions) unawaited(_applyCaptions());

      // Guard against streams that initialize headers but stall on a black frame.
      _stallWatchdog = Timer(const Duration(seconds: 30), () {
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

  static final RegExp _subtitleExt = RegExp(r'\.(srt|vtt)$', caseSensitive: false);

  static const Map<String, List<String>> _languageAliases = {
    'en': ['en', 'eng', 'english'],
    'fr': ['fr', 'fra', 'fre', 'french'],
    'es': ['es', 'spa', 'spanish'],
    'de': ['de', 'deu', 'ger', 'german'],
    'pt': ['pt', 'por', 'portuguese'],
    'it': ['it', 'ita', 'italian'],
    'ja': ['ja', 'jpn', 'japanese'],
    'ko': ['ko', 'kor', 'korean'],
    'ar': ['ar', 'ara', 'arabic'],
    'hi': ['hi', 'hin', 'hindi'],
    'zh': ['zh', 'zho', 'chi', 'chinese'],
  };

  /// Picks the best matching `.srt` / `.vtt` subtitle URL for [languageCode]
  /// (falling back to `'en'` when empty/`'und'`), or the first available track
  /// when no language-tagged filename matches. Returns `null` if [candidates] is empty.
  static String? selectPreferredSubtitleUrl(
    List<String> candidates, {
    String? languageCode,
  }) {
    if (candidates.isEmpty) return null;
    final lang = resolveCaptionLanguage(languageCode);
    final tokens = _languageAliases[lang] ?? <String>[lang];
    for (final token in tokens) {
      final langRe = RegExp('(^|[^a-z])(${RegExp.escape(token)})([^a-z]|\$)');
      for (final candidate in candidates) {
        String name;
        try {
          name = Uri.decodeComponent(candidate.split('/').last).toLowerCase();
        } catch (_) {
          name = candidate.split('/').last.toLowerCase();
        }
        if (langRe.hasMatch(name)) {
          return candidate;
        }
      }
    }
    return candidates.first;
  }

  /// Finds `.srt` / `.vtt` tracks next to the stream (Internet Archive item
  /// metadata, PeerTube captions API, or same-name sibling files), attaches
  /// the best match to the video controller and returns Chewie subtitles.
  /// Returns null and fails silently if disabled or missing.
  Future<Subtitles?> _loadAutoSubtitles(
    Uri streamUri,
    VideoPlayerController ctrl,
  ) async {
    if (!widget.autoCaptions) return null;
    final subtitles = await _fetchSubtitles(streamUri, ctrl);
    if (subtitles == null && mounted && widget.autoCaptions) {
      widget.onCaptionsMissing?.call();
    }
    return subtitles;
  }

  Future<Subtitles?> _fetchSubtitles(
    Uri streamUri,
    VideoPlayerController ctrl,
  ) async {
    try {
      final lang = resolveCaptionLanguage(widget.captionLanguage);
      final candidates = await _findSubtitleUrls(streamUri, lang);
      final pick = selectPreferredSubtitleUrl(candidates, languageCode: lang);
      if (pick == null) return null;

      final res = await http
          .get(Uri.parse(pick))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return null;
      final body = _decodeSubtitleText(res);
      final isVtt = pick.toLowerCase().endsWith('.vtt') ||
          body.trimLeft().startsWith('WEBVTT');
      final file = isVtt ? WebVTTCaptionFile(body) : SubRipCaptionFile(body);
      if (file.captions.isEmpty) return null;

      await ctrl.setClosedCaptionFile(Future.value(file));
      return Subtitles(
        file.captions
            .map((c) => Subtitle(
                  index: c.number,
                  start: c.start,
                  end: c.end,
                  text: c.text,
                ))
            .toList(),
      );
    } catch (_) {
      return null;
    }
  }

  /// Subtitle files are usually UTF-8 but often served without a charset, which
  /// makes `Response.body` garble accented letters.
  static String _decodeSubtitleText(http.Response response) {
    try {
      return utf8.decode(response.bodyBytes);
    } on FormatException {
      return latin1.decode(response.bodyBytes);
    }
  }

  String? _extractArchiveIdentifier(Uri streamUri) {
    final host = streamUri.host.toLowerCase();
    final segs = streamUri.pathSegments;
    if (host == 'archive.org' || host.endsWith('.archive.org')) {
      if (segs.length >= 3 && segs.first == 'download') {
        return segs[1].trim();
      }
      final itemsIdx = segs.indexOf('items');
      if (itemsIdx != -1 && itemsIdx + 1 < segs.length) {
        return segs[itemsIdx + 1].trim();
      }
    }
    final orig = widget.originalUrl?.trim() ?? '';
    final origUri = Uri.tryParse(orig);
    if (origUri != null) {
      final origHost = origUri.host.toLowerCase();
      final origSegs = origUri.pathSegments;
      if ((origHost == 'archive.org' || origHost.endsWith('.archive.org')) &&
          origSegs.length >= 2 &&
          (origSegs.first == 'details' ||
              origSegs.first == 'embed' ||
              origSegs.first == 'download')) {
        return origSegs[1].trim();
      }
    }
    return null;
  }

  /// Caption tracks in [lang] from the PeerTube captions API, else one in the
  /// spoken language (the one PeerTube generated itself), or null when the
  /// original URL is not a PeerTube video page.
  Future<List<String>?> _findPeerTubeCaptionUrls(String lang) async {
    final orig = widget.originalUrl?.trim() ?? '';
    final origUri = Uri.tryParse(orig);
    if (origUri == null || !origUri.hasAuthority) return null;
    final segs = origUri.pathSegments;
    String? videoId;
    if (segs.length >= 2 && segs[0] == 'w') {
      videoId = segs[1].trim();
    } else if (segs.length >= 3 && segs[0] == 'videos' && segs[1] == 'watch') {
      videoId = segs[2].trim();
    }
    if (videoId == null || videoId.isEmpty) return null;

    try {
      final apiUri = Uri.https(origUri.host, '/api/v1/videos/$videoId/captions');
      final res = await http
          .get(apiUri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return const [];
      final decoded = jsonDecode(res.body);
      final data = decoded is Map<String, dynamic>
          ? (decoded['data'] as List<dynamic>? ?? const [])
          : const <dynamic>[];
      final matching = <String>[];
      String? generated;
      String? first;
      for (final entry in data) {
        if (entry is! Map<String, dynamic>) continue;
        final path = (entry['captionPath'] ?? entry['fileUrl'])?.toString().trim() ?? '';
        if (path.isEmpty) continue;
        final fullUrl = path.startsWith('http')
            ? path
            : 'https://${origUri.host}${path.startsWith('/') ? '' : '/'}$path';
        first ??= fullUrl;
        if (entry['automaticallyGenerated'] == true) generated ??= fullUrl;
        final langMap = entry['language'];
        final entryLang = langMap is Map<String, dynamic>
            ? (langMap['id']?.toString().trim().toLowerCase() ?? '')
            : '';
        if (entryLang == lang || entryLang.startsWith('$lang-')) {
          matching.add(fullUrl);
        }
      }
      if (matching.isNotEmpty) return matching;
      final other = generated ?? first;
      return [if (other != null) other];
    } catch (_) {
      return const [];
    }
  }

  Future<List<String>> _findSubtitleUrls(Uri streamUri, String lang) async {
    final segs = streamUri.pathSegments;
    final found = <String>[];

    final archiveId = _extractArchiveIdentifier(streamUri);
    if (archiveId != null && archiveId.isNotEmpty) {
      final res = await http
          .get(Uri.https('archive.org', '/metadata/$archiveId'))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        final files = decoded is Map ? decoded['files'] : null;
        if (files is List) {
          for (final f in files) {
            final name = f is Map ? f['name']?.toString() : null;
            if (name != null && _subtitleExt.hasMatch(name)) {
              found.add(
                'https://archive.org/download/${Uri.encodeComponent(archiveId)}/'
                '${name.split('/').map(Uri.encodeComponent).join('/')}',
              );
            }
          }
        }
      }
      return found;
    }

    final peerTubeUrls = await _findPeerTubeCaptionUrls(lang);
    if (peerTubeUrls != null) return peerTubeUrls;

    // Generic: same-name sibling subtitle files in the stream's directory.
    if (segs.isEmpty || !streamUri.hasAuthority) return found;
    final file = segs.last;
    final dot = file.lastIndexOf('.');
    if (dot <= 0) return found;
    final base = file.substring(0, dot);
    final dir = segs.sublist(0, segs.length - 1);
    final names = ['$base.$lang.vtt', '$base.$lang.srt', '$base.vtt', '$base.srt'];
    for (final n in names) {
      final u = streamUri.replace(
        pathSegments: [...dir, n],
        query: '',
        fragment: '',
      );
      try {
        final r = await http.head(u).timeout(const Duration(seconds: 3));
        if (r.statusCode == 200) found.add(u.toString());
      } catch (_) {}
    }
    return found;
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

  Widget _buildCoverModePlayer(VideoPlayerController controller) {
    final size = controller.value.size;
    final videoW = size.width > 0 ? size.width : 16.0;
    final videoH = size.height > 0 ? size.height : 9.0;

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final isPlaying = value.isPlaying;
        final isMuted = value.volume == 0.0;
        return Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: Color(0xFF000000)),
            ClipRect(
              child: FittedBox(
                fit: BoxFit.cover,
                alignment: Alignment.center,
                child: SizedBox(
                  width: videoW,
                  height: videoH,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
            if (value.caption.text.isNotEmpty)
              Positioned(
                left: 12,
                right: 12,
                bottom: 48,
                child: Text(
                  value.caption.text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    backgroundColor: Color(0x99000000),
                  ),
                ),
              ),
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  if (controller.value.isPlaying) {
                    controller.pause();
                  } else {
                    controller.play();
                  }
                },
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 6),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.78),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                      onPressed: () {
                        if (isPlaying) {
                          controller.pause();
                        } else {
                          controller.play();
                        }
                      },
                    ),
                    Expanded(
                      child: VideoProgressIndicator(
                        controller,
                        allowScrubbing: true,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        colors: const VideoProgressColors(
                          playedColor: Colors.amber,
                          bufferedColor: Colors.white24,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        isMuted
                            ? Icons.volume_off_rounded
                            : Icons.volume_up_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      onPressed: () {
                        controller.setVolume(isMuted ? 1.0 : 0.0);
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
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
      decoration: const BoxDecoration(color: Color(0xFF000000)),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_chewieController != null &&
              _videoController != null &&
              _videoController!.value.isInitialized &&
              !_isRestricted)
            Positioned.fill(
              child: widget.fit == BoxFit.cover
                  ? _buildCoverModePlayer(_videoController!)
                  : ColoredBox(
                      color: const Color(0xFF000000),
                      child: Chewie(
                        key: ObjectKey(_chewieController),
                        controller: _chewieController!,
                      ),
                    ),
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
