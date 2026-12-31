import 'dart:async';
import 'dart:convert';
import 'package:chewie/chewie.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:video_player/video_player.dart';
import '../../core/services/archive_patience.dart';
import '../../core/services/caption_language.dart';
import '../../core/services/playback_remote.dart';
import '../../core/services/real_view_tracker.dart';
import 'fit_mode.dart';
import 'playback_restriction_overlay.dart';

class NativeStreamPlayer extends StatefulWidget {
  final String streamUrl;
  final String? originalUrl;
  final VoidCallback? onFallbackRequested;
  final FitMode fit;
  final bool autoCaptions;

  /// Caption language code, or null to follow the device language.
  final String? captionLanguage;
  final PlaybackProgressCallback? onPlaybackProgress;

  /// Called when captions are on but the video has none.
  final VoidCallback? onCaptionsMissing;

  /// Lets the yellow button pause the video and go on.
  final PlaybackRemote? remote;

  const NativeStreamPlayer({
    super.key,
    required this.streamUrl,
    this.originalUrl,
    this.onFallbackRequested,
    this.fit = FitMode.fit,
    this.autoCaptions = true,
    this.captionLanguage,
    this.startAtSeconds = 0,
    this.onPlaybackProgress,
    this.onCaptionsMissing,
    this.remote,
  });

  final int startAtSeconds;

  @override
  State<NativeStreamPlayer> createState() => _NativeStreamPlayerState();

  /// Lets tests reach the static subtitle picker on [_NativeStreamPlayerState]
  /// without instantiating the widget's state.
  @visibleForTesting
  static String? selectPreferredSubtitleUrl(
    List<String> candidates, {
    String? languageCode,
  }) =>
      _NativeStreamPlayerState.selectPreferredSubtitleUrl(candidates,
          languageCode: languageCode);

  /// Picks the player widget for [fit]. Zoom and fill enlarge the picture only,
  /// never the controls and captions, so nothing of these is cut off.
  @visibleForTesting
  static Widget fitModePlayer({
    required FitMode fit,
    required Widget chewie,
    required Widget zoomPlayer,
    required Widget coverModePlayer,
  }) {
    return switch (fit) {
      FitMode.fit => ColoredBox(
          color: const Color(0xFF000000),
          child: chewie,
        ),
      FitMode.zoom => zoomPlayer,
      FitMode.fill => coverModePlayer,
    };
  }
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

  /// Internet Archive only: slow is not blocked, see [ArchivePatience].
  Timer? _patienceTimer;
  bool _isTooSlow = false;
  bool _isOpening = false;

  /// Goes up with every new start, so an older one still waiting gives up.
  int _run = 0;

  /// Where a film that broke off goes on.
  Duration _resumeAt = Duration.zero;
  Duration _lastPosition = Duration.zero;
  int _resumes = 0;
  String _restrictionTitle = PlaybackRestrictionOverlay.defaultTitle;

  bool get _isArchive => ArchivePatience.isArchiveUrl(widget.streamUrl);
  String _restrictionMessage =
      'This stream cannot play inside Usher because the platform, rights holder, or region restricted third-party playback.';

  @override
  void initState() {
    super.initState();
    widget.remote?.attach(this, _obeyButton);
    _resumeAt = Duration(seconds: widget.startAtSeconds);
    _initPlayer();
  }

  bool _obeyButton(bool play) {
    final video = _videoController;
    if (!mounted || video == null || _isRestricted || video.value.hasError) {
      return false;
    }
    unawaited(play ? video.play() : video.pause());
    return true;
  }

  @override
  void didUpdateWidget(covariant NativeStreamPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.streamUrl.trim() != widget.streamUrl.trim()) {
      _disposeControllers();
      _resumeAt = Duration.zero;
      _resumes = 0;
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
    await _loadCaptions(uri, video);
    if (!mounted || video != _videoController || wanted != widget.autoCaptions) {
      return;
    }
    if (!wanted) await video.setClosedCaptionFile(null);
  }

  ChewieController _buildChewieController(
    VideoPlayerController controller, {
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
      overlay: CaptionOverlay(controller: controller),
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

  /// Shows "too slow" when the film has not started after a long wait. The
  /// film goes on loading behind the message and takes its place if it starts.
  void _waitPatiently() {
    _patienceTimer?.cancel();
    _patienceTimer = Timer(ArchivePatience.filmWait, () {
      if (!mounted || _hasProgressed || _isRestricted) return;
      final value = _videoController?.value;
      if (value != null && !value.isBuffering && !value.isPlaying) return;
      if (widget.onFallbackRequested != null &&
          !_didInvokeFallback &&
          _resumeAt == Duration.zero) {
        _didInvokeFallback = true;
        widget.onFallbackRequested!();
        return;
      }
      setState(() => _isTooSlow = true);
    });
  }

  void _keepWaiting() {
    setState(() => _isTooSlow = false);
    if (_videoController == null && !_isOpening) {
      _initPlayer();
    } else {
      _waitPatiently();
    }
  }

  /// Opens an Archive film, trying again while Archive is only slow. Returns
  /// null when this start is no longer wanted or got no answer at all.
  Future<VideoPlayerController?> _openArchiveFilm(
    Uri uri,
    Map<String, String> headers,
    int run,
  ) async {
    bool isStale() => !mounted || run != _run;
    for (var failures = 1; failures <= 40; failures++) {
      final film = VideoPlayerController.networkUrl(uri, httpHeaders: headers);
      try {
        await film.initialize().timeout(const Duration(minutes: 2));
        if (!isStale()) return film;
        unawaited(film.dispose());
        return null;
      } catch (_) {
        unawaited(film.dispose());
      }
      if (isStale()) return null;
      final status = await ArchivePatience.statusOf(uri);
      if (isStale()) return null;
      if (ArchivePatience.isRefusal(status)) throw ArchiveRefusedException();
      // A browser may hide Archive's answer. Its own player is then tried
      // after three failures, instead of at the end of the wait.
      final isHiddenInBrowser = kIsWeb && status == null && failures >= 3;
      if (isHiddenInBrowser ||
          ArchivePatience.isHopeless(status, failures: failures)) {
        throw ArchiveFailedException();
      }
      await Future<void>.delayed(const Duration(seconds: 3));
      if (isStale()) return null;
    }
    return null;
  }

  /// Archive broke off in the middle of the film: opens it again there.
  void _resumeArchiveFilm() {
    final run = _run;
    _resumes++;
    _resumeAt = _lastPosition;
    // Not now: the controller is still telling its listeners.
    scheduleMicrotask(() {
      if (!mounted || run != _run) return;
      _disposeControllers();
      _initPlayer();
    });
  }

  void _handleFailure(
    String message, {
    String title = PlaybackRestrictionOverlay.defaultTitle,
  }) {
    _stallWatchdog?.cancel();
    _patienceTimer?.cancel();
    if (!mounted) return;
    if (widget.onFallbackRequested != null && !_didInvokeFallback) {
      _didInvokeFallback = true;
      widget.onFallbackRequested!();
      return;
    }
    if (!_isRestricted) {
      setState(() {
        _isRestricted = true;
        _isTooSlow = false;
        _restrictionTitle = title;
        _restrictionMessage = message;
      });
    }
  }

  Future<void> _initPlayer() async {
    final run = ++_run;
    _stallWatchdog?.cancel();
    if (mounted) {
      setState(() {
        _isRestricted = false;
        _isTooSlow = false;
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
      final sentHeaders = kIsWeb ? const <String, String>{} : headers;
      if (_isArchive) {
        _waitPatiently();
        _isOpening = true;
        try {
          videoCtrl = await _openArchiveFilm(uri, sentHeaders, run);
        } finally {
          if (run == _run) _isOpening = false;
        }
        if (videoCtrl == null) return;
        if (_resumeAt > Duration.zero) await videoCtrl.seekTo(_resumeAt);
      } else {
        videoCtrl = VideoPlayerController.networkUrl(
          uri,
          httpHeaders: sentHeaders,
        );
        await videoCtrl.initialize().timeout(const Duration(seconds: 30));
        if (_resumeAt > Duration.zero) await videoCtrl.seekTo(_resumeAt);
      }

      if (!mounted || run != _run || _isRestricted) {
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
        if (!val.hasError && val.position > _resumeAt) {
          _hasProgressed = true;
          _lastPosition = val.position;
          _stallWatchdog?.cancel();
          _patienceTimer?.cancel();
          if (_isTooSlow) setState(() => _isTooSlow = false);
          // A slow film can start after the "blocked" message went up. Show the
          // picture again, so it never plays as sound behind the message.
          if (_isRestricted && val.isPlaying && !val.hasError) {
            setState(() => _isRestricted = false);
          }
        }
        if (val.hasError) {
          if (run != _run) return;
          if (_isArchive && _lastPosition > Duration.zero && _resumes < 5) {
            _resumeArchiveFilm();
            return;
          }
          if (_isArchive) {
            _handleFailure(
              'Archive stopped sending this film. Tap Retry, or open it in your browser.',
              title: ArchivePatience.failedTitle,
            );
            return;
          }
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
      await _loadCaptions(uri, activeCtrl);
      if (!mounted || run != _run || _isRestricted) {
        await videoCtrl.dispose();
        return;
      }

      final chewieCtrl = _buildChewieController(
        activeCtrl,
        autoPlay: true,
      );

      setState(() {
        _videoController = activeCtrl;
        _chewieController = chewieCtrl;
      });
      if (captionsWanted != widget.autoCaptions) unawaited(_applyCaptions());

      // Guard against streams that initialize headers but stall on a black frame.
      if (_isArchive) return; // [_waitPatiently] does it.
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
      if (!mounted || run != _run) return;
      if (e is ArchiveRefusedException) {
        _handleFailure(
          'Internet Archive does not allow this film to play here. Tap Open in Browser to watch externally.',
        );
        return;
      }
      if (_isArchive) {
        _handleFailure(
          'The film is missing or damaged on Archive. Tap Open in Browser to check its page.',
          title: ArchivePatience.failedTitle,
        );
        return;
      }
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
  /// the best match to the video controller.
  /// Returns null and fails silently if disabled or missing.
  Future<void> _loadCaptions(Uri streamUri, VideoPlayerController ctrl) async {
    if (!widget.autoCaptions) return;
    final hasCaptions = await _attachCaptions(streamUri, ctrl);
    if (!hasCaptions && mounted && widget.autoCaptions) {
      widget.onCaptionsMissing?.call();
    }
  }

  Future<bool> _attachCaptions(
    Uri streamUri,
    VideoPlayerController ctrl,
  ) async {
    try {
      final lang = resolveCaptionLanguage(widget.captionLanguage);
      final candidates = await _findSubtitleUrls(streamUri, lang);
      final pick = selectPreferredSubtitleUrl(candidates, languageCode: lang);
      if (pick == null) return false;

      final res = await http
          .get(Uri.parse(pick))
          .timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return false;
      final body = _decodeSubtitleText(res);
      final isVtt = pick.toLowerCase().endsWith('.vtt') ||
          body.trimLeft().startsWith('WEBVTT');
      final file = isVtt ? WebVTTCaptionFile(body) : SubRipCaptionFile(body);
      if (file.captions.isEmpty) return false;

      await ctrl.setClosedCaptionFile(Future.value(file));
      return true;
    } catch (_) {
      return false;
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
    _patienceTimer?.cancel();
    _chewieController?.dispose();
    _videoController?.dispose();
    _chewieController = null;
    _videoController = null;
  }

  @override
  void dispose() {
    widget.remote?.detach(this);
    _disposeControllers();
    super.dispose();
  }

  Widget _buildCoverModePlayer(
    VideoPlayerController controller, {
    BoxFit videoFit = BoxFit.cover,
    double videoScale = 1.0,
  }) {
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
              child: Transform.scale(
                scale: videoScale,
                child: FittedBox(
                  fit: videoFit,
                  alignment: Alignment.center,
                  child: SizedBox(
                    width: videoW,
                    height: videoH,
                    child: VideoPlayer(controller),
                  ),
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
    final originalUrl = widget.originalUrl?.trim().isNotEmpty == true
        ? widget.originalUrl!.trim()
        : widget.streamUrl.trim();
    final fallbackUrl =
        _isArchive ? ArchivePatience.pageFor(originalUrl) : originalUrl;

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
              child: NativeStreamPlayer.fitModePlayer(
                fit: widget.fit,
                chewie: Chewie(
                  key: ObjectKey(_chewieController),
                  controller: _chewieController!,
                ),
                zoomPlayer: _buildCoverModePlayer(
                  _videoController!,
                  videoFit: BoxFit.contain,
                  videoScale: 1.11,
                ),
                coverModePlayer: _buildCoverModePlayer(_videoController!),
              ),
            )
          else if (!_isRestricted)
            const CircularProgressIndicator(color: Colors.amber),
          if (_isRestricted)
            Positioned.fill(
              child: PlaybackRestrictionOverlay(
                externalUrl: fallbackUrl,
                title: _restrictionTitle,
                message: _restrictionMessage,
                onRetry: () {
                  _disposeControllers();
                  _resumes = 0;
                  _initPlayer();
                },
              ),
            )
          else if (_isTooSlow)
            Positioned.fill(
              child: PlaybackRestrictionOverlay(
                externalUrl: fallbackUrl,
                title: ArchivePatience.tooSlowTitle,
                message: ArchivePatience.tooSlowMessage,
                onKeepWaiting: _keepWaiting,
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

/// The caption at the foot of the picture. Chewie's own captions stand above
/// the space of its control bar, the middle of a small upright picture.
class CaptionOverlay extends StatelessWidget {
  final VideoPlayerController controller;

  const CaptionOverlay({super.key, required this.controller});

  /// Height of the black band under a picture of [aspectRatio] fitted in [box].
  static double bandBelow(Size box, double aspectRatio) {
    if (aspectRatio <= 0) return 0;
    final band = (box.height - box.width / aspectRatio) / 2;
    return band > 0 ? band : 0;
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox.expand(
        child: LayoutBuilder(
          builder: (context, constraints) =>
              ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              final text = value.caption.text.trim();
              if (text.isEmpty) return const SizedBox.shrink();
              return Container(
                alignment: Alignment.bottomCenter,
                padding: EdgeInsets.fromLTRB(
                  12,
                  0,
                  12,
                  bandBelow(constraints.biggest, value.aspectRatio) + 6,
                ),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    backgroundColor: Color(0x99000000),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
