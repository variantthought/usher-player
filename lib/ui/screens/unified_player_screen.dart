import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/models/video_item.dart';
import '../../core/services/ai_content_detector.dart';
import '../../core/services/archive_patience.dart';
import '../../core/services/caption_language.dart';
import '../../core/services/embed_captions.dart';
import '../../core/services/local_recommendation_service.dart';
import '../../core/services/pip_controller.dart';
import '../../core/services/playback_remote.dart';
import '../../core/services/real_view_tracker.dart';
import '../../core/services/screen_awake.dart';
import '../../core/services/share_link.dart';
import '../../core/services/source_health.dart' show isHostedWeb;
import '../../core/services/stall_watch.dart';
import '../../core/services/web_share.dart';
import '../../core/storage/local_library.dart';
import '../../providers/odysee_provider.dart';
import '../../router/player_router.dart';
import '../widgets/ai_reason.dart';
import '../widgets/android_webview_config.dart';
import '../widgets/dont_like_sheet.dart';
import '../widgets/info_button.dart';
import '../widgets/native_stream_player.dart';
import '../widgets/playback_restriction_overlay.dart';
import '../widgets/privacy_odysee_player.dart';
import '../widgets/privacy_twitch_player.dart';
import '../widgets/privacy_yt_player.dart';
import '../widgets/usher_network_thumbnail.dart';
import '../widgets/fit_mode.dart';
import '../widgets/web_edition_label.dart';
import '../widgets/web_full_tab_close_button.dart';
import '../widgets/web_iframe_view.dart';

typedef _ResolvedVideoMetadata = ({
  String? title,
  String? channelName,
  String? channelId,
  String? thumbnailUrl,
  String? instanceHost,
  String? description,
  List<String> tags,
  bool? aiDeclared,
});

class UnifiedPlayerScreen extends StatefulWidget {
  final String? initialUrl;
  final VideoItem? initialVideoItem;
  final int playRequestNonce;
  final LocalLibrary? library;
  final bool isActiveTab;
  final VoidCallback? onExitFullscreen;
  final VoidCallback? onLibraryChanged;
  final ValueChanged<bool>? onExpandedChanged;

  /// After "Not Today": true goes to the Feed, false (Undo) comes back here.
  final ValueChanged<bool>? onShowFeed;

  const UnifiedPlayerScreen({
    super.key,
    this.initialUrl,
    this.initialVideoItem,
    this.playRequestNonce = 0,
    this.library,
    this.isActiveTab = true,
    this.onExitFullscreen,
    this.onLibraryChanged,
    this.onExpandedChanged,
    this.onShowFeed,
  });

  @override
  State<UnifiedPlayerScreen> createState() => _UnifiedPlayerScreenState();
}

class _UnifiedPlayerScreenState extends State<UnifiedPlayerScreen>
    with SingleTickerProviderStateMixin {
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const MethodChannel _deviceChannel =
      MethodChannel('com.usherplayer/browser');

  static const String _twitchGqlEndpoint = 'https://gql.twitch.tv/gql';
  static const String _twitchGqlClientId = 'kimne78kx3ncx6brgo4mv6wki5h1ko';

  static const List<String> _invidiousMetaMirrors = [
    'https://yewtu.be',
    'https://invidious.nerdvpn.de',
    'https://inv.nadeko.net',
  ];

  static const List<String> _pipedMetaMirrors = [
    'https://pipedapi.kavin.rocks',
    'https://api.piped.private.coffee',
    'https://pipedapi.adminforge.de',
  ];

  late final TextEditingController _urlController;
  final OdyseeProvider _odyseeProvider = OdyseeProvider();
  GlobalKey<PrivacyYtPlayerState> _ytPlayerKey =
      GlobalKey<PrivacyYtPlayerState>();
  String _loadedUrl = '';
  bool _isPlaying = false;
  late final AnimationController _aiPulseController;
  late final Animation<double> _aiPulseAnimation;
  Timer? _aiPulseStopTimer;

  ParsedVideoRoute? _activeRoute;
  String? _resolvedStreamUrl;
  String? _peerTubeEmbedUrl;
  String? _archiveEmbedUrl;
  String? _pendingFallbackPeerTubeEmbedUrl;
  String? _pendingFallbackArchiveEmbedUrl;
  String? _resolvedTitle;
  String? _resolvedChannelName;
  String? _resolvedChannelId;
  String? _resolvedThumbnailUrl;
  String? _resolvedInstanceHost;
  String? _resolvedDescription;
  List<String> _resolvedTags = const [];

  /// Why the open video may contain AI; null without a sign of it.
  String? _aiReason;
  bool? _aiDeclared;
  bool _isAiPillPulsing = false;
  bool _isResolving = false;
  bool _isTogglingFavorite = false;
  bool _isBoostedCurrentVideo = false;
  String? _restrictionTitle;
  String? _restrictionMessage;
  String? _restrictionUrl;
  bool _isUnsupportedLink = false;
  int _loadNonce = 0;
  bool? _isImmersiveUi;
  bool _isPipSupported = false;
  /// How the video is fitted into the display area: fit (black bars possible),
  /// zoom (enlarged a little, small strip cut off) or fill (enlarged as much
  /// as needed, more cropped at the edges).
  FitMode _fitMode = FitMode.fit;
  bool _isExpandedStage = false;

  /// Web only: the browser gave Usher the whole screen.
  bool _isBrowserFullscreen = false;
  StreamSubscription<bool>? _browserFullscreenSub;
  Timer? _orientationUnlockTimer;

  /// How long a video may take to start before Usher says it is slow.
  static const Duration _slowStartAfter = Duration(seconds: kIsWeb ? 10 : 5);
  Timer? _slowStartTimer;
  bool _isSlowStart = false;

  /// The video stopped to load in the middle (phone app only).
  bool _isStalled = false;
  late final StallWatch _stallWatch = StallWatch((isStalled) {
    if (mounted) setState(() => _isStalled = isStalled);
  });

  /// Started, then paused by the user or ended.
  bool _isPausedOrEnded = false;

  /// Captions are wanted, but none were found for this video.
  bool _areCaptionsMissing = false;

  // A video joins watch history only after 50% real playback.
  RealViewTracker _viewTracker = RealViewTracker();
  bool _isWatchRecorded = false;
  bool _isTryRecorded = false;
  VideoItem? _loadedSeedItem;
  final ScreenAwake _screenAwake = ScreenAwake();

  /// Players also report "not playing" while they load, which is not a pause.
  bool _hasStartedPlaying = false;
  ParsedVideoRoute? _historyRoute;

  /// Tracks whether the video was playing on the last progress event,
  /// to detect pause transitions.
  bool _wasPlaying = false;

  /// The yellow button: Pause while the video runs, in a player that obeys it.
  final PlaybackRemote _remote = PlaybackRemote();
  final RunningState _running = RunningState();
  bool get _showsPause =>
      _isPlaying &&
      _hasStartedPlaying &&
      _running.isRunning &&
      _remote.isAttached;

  /// Tracks the last time we saved the play position, to throttle to 10s.
  DateTime? _lastPositionSaveAt;

  /// The last play position we saved, to avoid duplicate writes.
  Duration? _lastSavedPosition;

  /// Start-at seconds passed from the previous load (resume point).
  int _startAtSeconds = 0;

  /// A video left before this is not worth remembering.
  static const Duration _leastPlace = Duration(seconds: 10);

  /// True once the current video was played past [_leastPlace].
  bool _hasPassedLeastPlace = false;

  /// Most recent progress report for the current load (used on page hide).
  PlaybackProgress? _lastProgress;

  /// The last place a player reported. YouTube says that a video paused or
  /// ended without saying where.
  Duration? _lastKnownPosition;

  /// True once the 95% erasure for the current video has already happened.
  bool _isPositionErased = false;

  /// Saves the play position when the page is hidden.
  late final AppLifecycleListener _pageListener;

  /// BoxFit for the thumbnail and anything that only knows contain/cover:
  /// fit keeps black bars, zoom and fill both cover.
  BoxFit get _videoBoxFit =>
      _fitMode == FitMode.fit ? BoxFit.contain : BoxFit.cover;

  /// Cycles through fit, zoom and fill. Changing the mode never reloads or
  /// restarts the video.
  void _toggleFitMode() {
    setState(() {
      _fitMode = switch (_fitMode) {
        FitMode.fit => FitMode.zoom,
        FitMode.zoom => FitMode.fill,
        FitMode.fill => FitMode.fit,
      };
    });
  }

  void _toggleExpandedStage() {
    final next = !_isExpandedStage;
    setState(() => _isExpandedStage = next);
    widget.onExpandedChanged?.call(next);
    if (!kIsWeb) return;
    // If the browser refuses, the player stays expanded with its buttons.
    if (next) {
      unawaited(enterBrowserFullscreen());
    } else {
      exitBrowserFullscreen();
    }
  }

  void _onBrowserFullscreenChanged(bool isFullscreen) {
    if (!mounted || _isBrowserFullscreen == isFullscreen) return;
    setState(() {
      _isBrowserFullscreen = isFullscreen;
      if (!isFullscreen) _isExpandedStage = false;
    });
    if (!isFullscreen) widget.onExpandedChanged?.call(false);
  }

  bool get _isTwitchDisabledForActiveRoute =>
      _activeRoute?.platform == VideoPlatform.twitch &&
      widget.library != null &&
      !widget.library!.isProviderEnabled('twitch');

  bool get _hasActivePlayback =>
      _isPlaying &&
      _activeRoute != null &&
      !_isResolving &&
      _restrictionUrl == null &&
      !_isTwitchDisabledForActiveRoute;

  /// Leaving Usher now makes the small window: a video plays or still loads.
  bool get _wantsSmallWindow => _hasActivePlayback && !_isPausedOrEnded;

  void _syncSmallWindow() =>
      PipController.instance.setAutoPipEnabled(_wantsSmallWindow);

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: widget.initialUrl ?? '');
    _browserFullscreenSub = watchBrowserFullscreen(_onBrowserFullscreenChanged);
    _pageListener = AppLifecycleListener(
      onHide: () => unawaited(_saveLastPlace()),
    );
    _aiPulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _aiPulseAnimation = CurvedAnimation(
      parent: _aiPulseController,
      curve: Curves.easeInOut,
    );
    PipController.instance.isInPipMode.addListener(_onPipModeChanged);
    PipController.instance.isSupported().then((supported) {
      if (mounted && supported != _isPipSupported) {
        setState(() => _isPipSupported = supported);
      }
    });
    if (widget.initialUrl != null && widget.initialUrl!.trim().isNotEmpty) {
      // Browsers block sound that starts by itself, so a shared link on the web
      // shows the video with its Play button.
      _loadUrl(
        widget.initialUrl!,
        seedItem: widget.initialVideoItem,
        autoPlay: !kIsWeb,
      );
    }
  }

  void _onPipModeChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _triggerPip() async {
    if (!_hasActivePlayback) return;
    final entered = await PipController.instance.enterPip(width: 16, height: 9);
    if (!entered && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Picture-in-Picture is not available on this device.'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _exitLandscapeFullscreenFallback() async {
    if (kIsWeb) return;
    if (widget.onExitFullscreen != null) {
      widget.onExitFullscreen!();
      return;
    }
    _orientationUnlockTimer?.cancel();
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _isImmersiveUi = false;
    _orientationUnlockTimer = Timer(const Duration(milliseconds: 650), () {
      SystemChrome.setPreferredOrientations(const []);
    });
  }

  @override
  void didUpdateWidget(covariant UnifiedPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isActiveTab) _screenAwake.release();
    final incoming = widget.initialUrl?.trim() ?? '';
    final urlChanged =
        incoming.isNotEmpty && incoming != (oldWidget.initialUrl?.trim() ?? '');
    final nonceChanged =
        incoming.isNotEmpty && widget.playRequestNonce != oldWidget.playRequestNonce;
    if (urlChanged || nonceChanged) {
      _urlController.text = incoming;
      _loadUrl(incoming, seedItem: widget.initialVideoItem);
    }
  }

  void _stopAiPillPulse() {
    _aiPulseStopTimer?.cancel();
    _aiPulseStopTimer = null;
    if (_aiPulseController.isAnimating) {
      _aiPulseController.stop();
    }
    _aiPulseController.value = 0.0;
    _isAiPillPulsing = false;
  }

  void _startAiPillPulseForTenSeconds() {
    _aiPulseStopTimer?.cancel();
    _isAiPillPulsing = true;
    _aiPulseController.repeat(reverse: true);
    _aiPulseStopTimer = Timer(const Duration(seconds: 10), () {
      if (!mounted) return;
      setState(() {
        _stopAiPillPulse();
      });
    });
  }

  void _applyAiReason(String? reason, {required int nonce}) {
    if (!mounted || nonce != _loadNonce || reason == _aiReason) return;
    final isNew = reason != null && _aiReason == null;
    setState(() {
      _aiReason = reason;
      if (isNew) _startAiPillPulseForTenSeconds();
    });
  }

  String _platformLabel(VideoPlatform platform) {
    switch (platform) {
      case VideoPlatform.youtube:
        return 'YOUTUBE';
      case VideoPlatform.peertube:
        return 'PEERTUBE';
      case VideoPlatform.odysee:
        return 'ODYSEE';
      case VideoPlatform.twitch:
        return 'TWITCH';
      case VideoPlatform.directStream:
        return 'DIRECT';
      case VideoPlatform.unknown:
        return 'WEB';
    }
  }

  /// Says that a video is slow when nothing plays after [_slowStartAfter].
  /// Works for every provider.
  void _watchForSlowStart(int nonce) {
    _slowStartTimer?.cancel();
    _slowStartTimer = Timer(_slowStartAfter, () {
      if (!mounted || nonce != _loadNonce) return;
      if (!_isPlaying || _restrictionUrl != null) return;
      // These framed players never tell the web page that a video plays.
      final isSilentFrame = kIsWeb &&
          (_activeRoute?.platform == VideoPlatform.odysee ||
              _peerTubeEmbedUrl != null ||
              _archiveEmbedUrl != null ||
              // YouTube has not answered, so it may well be playing.
              (_activeRoute?.platform == VideoPlatform.youtube &&
                  _ytPlayerKey.currentState?.hasWebAnswer != true));
      // Twitch clips never say that they play either.
      final isClip = _activeRoute?.platform == VideoPlatform.twitch &&
          _activeRoute?.twitchType == TwitchRouteType.clip;
      if (!isSilentFrame && !isClip) setState(() => _isSlowStart = true);
    });
  }

  void _endSlowStart() {
    _slowStartTimer?.cancel();
    if (_isSlowStart && mounted) setState(() => _isSlowStart = false);
  }

  bool get _isArchiveFilm =>
      ArchivePatience.isArchiveUrl(_activeRoute?.originalUrl ?? '');

  String get _slowStartMessage {
    final isInPipMode = PipController.instance.isInPipMode.value;
    if (_isArchiveFilm && !isInPipMode && !_isStalled) {
      return ArchivePatience.slowNotice;
    }
    final route = _activeRoute;
    final site = switch (route?.platform) {
      VideoPlatform.youtube => 'YouTube',
      VideoPlatform.peertube => 'PeerTube',
      VideoPlatform.odysee => 'Odysee',
      VideoPlatform.twitch => 'Twitch',
      _ => _isArchiveFilm ? 'Archive' : 'This site',
    };
    if (isInPipMode) return '$site is loading.\nPlease wait.';
    if (_isStalled) {
      return '$site has stopped to load this video.\nPlease wait.';
    }
    return '$site is taking a while to start this video.\nPlease wait.';
  }

  void _handlePlaybackProgress(int nonce, PlaybackProgress progress) {
    final showedPause = _showsPause;
    if (mounted && nonce == _loadNonce) {
      _lastProgress = progress;
      final position = progress.position;
      if (position != null && position > Duration.zero) {
        _lastKnownPosition = position;
      }
    }
    if (mounted && nonce == _loadNonce && widget.isActiveTab) {
      if (progress.isPlaying) {
        _screenAwake.videoIsPlaying();
      } else if (_hasStartedPlaying) {
        _screenAwake.videoIsPaused();
      }
    }
    // Detect pause transition to save the position immediately.
    if (mounted && nonce == _loadNonce && _wasPlaying && !progress.isPlaying) {
      unawaited(_savePlayPosition(progress, force: true));
    }
    _wasPlaying = progress.isPlaying;

    if (mounted &&
        nonce == _loadNonce &&
        progress.isPlaying &&
        (progress.isLive ||
            (progress.position ?? Duration.zero) > Duration.zero)) {
      _hasStartedPlaying = true;
      _endSlowStart();
    }
    if (!kIsWeb && mounted && nonce == _loadNonce) {
      final isYouTube = _activeRoute?.platform == VideoPlatform.youtube;
      // YouTube's own ads play without a position.
      if (isYouTube && progress.isPlaying) _endSlowStart();
      if (_hasStartedPlaying && _activeRoute?.platform != VideoPlatform.twitch) {
        _stallWatch.report(progress, saysWhenWaiting: isYouTube);
      }
      final isPausedOrEnded = _hasStartedPlaying &&
          !progress.isPlaying &&
          !progress.isWaiting;
      if (isPausedOrEnded != _isPausedOrEnded) {
        _isPausedOrEnded = isPausedOrEnded;
        _syncSmallWindow();
      }
    }
    if (mounted && nonce == _loadNonce) {
      _running.reported(
        isPlaying: progress.isPlaying,
        isWaiting: progress.isWaiting,
      );
      if (_showsPause != showedPause) setState(() {});
    }

    // Save the play position while playing, throttled to 10 seconds.
    if (mounted && nonce == _loadNonce && progress.isPlaying) {
      unawaited(_savePlayPosition(progress));
    }

    if (!mounted || nonce != _loadNonce || _isWatchRecorded) return;
    if (!_viewTracker.addProgress(progress)) {
      // Played for a while but not half: leaving it now means "tried and left".
      if (!_isTryRecorded &&
          _viewTracker.duration != null &&
          _viewTracker.played >= const Duration(minutes: 1)) {
        _isTryRecorded = true;
        unawaited(_recordRealView(isFinished: false));
      }
      return;
    }
    _isWatchRecorded = true;
    unawaited(_recordRealView());
  }

  /// The name a saved place is kept under: the video's own page, so that it is
  /// found again whether the video comes from the Feed (which may play its
  /// stream directly), from a link, or after the page was refreshed.
  static String _placeKey(ParsedVideoRoute route, VideoItem? seed) {
    final page = seed?.originalUrl.trim() ?? '';
    return page.isNotEmpty
        ? PlayerRouter.parseUrl(page).originalUrl
        : route.originalUrl;
  }

  /// The second [route] was left at, or null when there is nothing to offer.
  /// Odysee and Twitch cannot start in the middle.
  Future<int?> _readPlace(ParsedVideoRoute route, VideoItem? seed) async {
    final library = widget.library;
    if (library == null ||
        route.platform == VideoPlatform.odysee ||
        route.platform == VideoPlatform.twitch) {
      return null;
    }
    try {
      // Before v0.34 it was kept under the address that played.
      final seconds = await library.readPosition(_placeKey(route, seed)) ??
          await library.readPosition(route.originalUrl);
      return seconds != null && seconds >= _leastPlace.inSeconds
          ? seconds
          : null;
    } catch (_) {
      // The browser blocks its storage: play without the saved place.
      return null;
    }
  }

  /// Where the video that is open now is, so that Play goes on from there. 0
  /// when it has ended, and null when its player has not said.
  int? get _currentSecond {
    final position = _lastKnownPosition;
    if (position == null) return null;
    final last = _lastProgress;
    if (last != null && (last.isLive || last.duration == Duration.zero)) {
      return 0;
    }
    return _isAtTheEnd(position, last?.duration) ? 0 : position.inSeconds;
  }

  bool _isAtTheEnd(Duration position, Duration? reported) {
    final duration = reported ?? _viewTracker.duration;
    return duration != null && position >= duration * 0.95;
  }

  /// Keeps the exact place of a video that is being left.
  Future<void> _saveLastPlace() async {
    final last = _lastProgress;
    if (last == null) return;
    try {
      await _savePlayPosition(last, force: true);
    } catch (_) {
      // The browser blocks its storage: nothing is kept.
    }
  }

  Future<void> _erasePlace(ParsedVideoRoute route, VideoItem? seed) async {
    final library = widget.library;
    if (library == null) return;
    for (final key in {_placeKey(route, seed), route.originalUrl}) {
      await library.erasePosition(key);
    }
  }

  /// Saves the play position of the current video, so that Play goes on from
  /// there next time.
  ///
  /// Not for live videos. Erased at 95%, at the end, and when the user goes
  /// back to the start. Throttled to at most once every 10 seconds while
  /// playing; [force] skips the throttle (pause, close and page-hide saves).
  Future<void> _savePlayPosition(
    PlaybackProgress progress, {
    bool force = false,
  }) async {
    final lib = widget.library;
    if (lib == null) return;
    final route = _activeRoute;
    if (route == null) return;
    // Live, or a player that does not know the length yet.
    if (progress.isLive || progress.duration == Duration.zero) return;
    final position = progress.position ?? _lastKnownPosition;
    if (position == null) return;
    final isAtStart = position < _leastPlace;
    // A video that goes on from its place can say 0 before it gets there.
    if (isAtStart && !_hasPassedLeastPlace) return;
    _hasPassedLeastPlace = true;
    if (isAtStart || _isAtTheEnd(position, progress.duration)) {
      // Forget the place, once.
      if (!_isPositionErased) {
        _isPositionErased = true;
        _lastSavedPosition = null;
        await _erasePlace(route, _loadedSeedItem);
      }
      return;
    }
    // Throttle to once every 10 seconds; never write the same position twice.
    final now = DateTime.now();
    if (!force &&
        _lastPositionSaveAt != null &&
        now.difference(_lastPositionSaveAt!) < const Duration(seconds: 10)) {
      return;
    }
    if (_lastSavedPosition != null && _lastSavedPosition == position) {
      return;
    }
    _lastPositionSaveAt = now;
    _lastSavedPosition = position;
    _isPositionErased = false;
    await lib.writePosition(
      _placeKey(route, _loadedSeedItem),
      position.inSeconds,
    );
  }

  Future<void> _recordRealView({bool isFinished = true}) async {
    final lib = widget.library;
    final route = _historyRoute ?? _activeRoute;
    if (lib == null || route == null) return;
    final current = _buildCurrentVideoItem(
      route,
      title: _resolvedTitle,
      channelName: _resolvedChannelName,
      channelId: _resolvedChannelId,
      thumbnailUrl: _resolvedThumbnailUrl,
      instanceHost: _resolvedInstanceHost,
    );
    // Keep the Feed item's own URL and id, so the Feed recognizes the video.
    final seed = _loadedSeedItem;
    final watched = seed == null
        ? current
        : seed.copyWith(
            channelId: seed.channelId ?? current.channelId,
            description: current.description,
            tags: current.tags,
            isAiDeclared: current.isAiDeclared,
          );
    try {
      final played = watched.copyWith(duration: _viewTracker.duration);
      if (isFinished) {
        await lib.recordWatch(played);
      } else {
        await lib.recordNotFinished(played);
      }
      if (mounted) widget.onLibraryChanged?.call();
    } catch (_) {}
  }

  VideoItem _buildCurrentVideoItem(
    ParsedVideoRoute route, {
    String? title,
    String? channelName,
    String? channelId,
    String? thumbnailUrl,
    String? instanceHost,
    String? description,
    List<String>? tags,
  }) {
    final label = _platformLabel(route.platform);
    final resolvedTitle = title?.trim();
    final cleanTitle = (resolvedTitle != null && resolvedTitle.isNotEmpty)
        ? resolvedTitle
        : (route.videoId.isNotEmpty
            ? '$label • ${route.videoId}'
            : route.originalUrl);

    final resolvedChannel = channelName?.trim();
    final cleanChannel = (resolvedChannel != null && resolvedChannel.isNotEmpty)
        ? resolvedChannel
        : label;

    final resolvedChannelId = channelId?.trim();
    final cleanChannelId =
        (resolvedChannelId != null && resolvedChannelId.isNotEmpty)
            ? resolvedChannelId
            : null;

    final resolvedThumb = thumbnailUrl?.trim();
    final thumbUrl = (resolvedThumb != null && resolvedThumb.isNotEmpty)
        ? resolvedThumb
        : (route.platform == VideoPlatform.youtube && route.videoId.isNotEmpty
            ? 'https://i.ytimg.com/vi/${route.videoId}/hqdefault.jpg'
            : '');

    final parsedUri = Uri.tryParse(route.originalUrl);
    final explicitHost = instanceHost?.trim();
    final host = (explicitHost != null && explicitHost.isNotEmpty)
        ? explicitHost
        : (route.instanceHost ??
            ((parsedUri != null && parsedUri.host.isNotEmpty)
                ? parsedUri.host
                : null));

    final effectiveDesc = description ?? _resolvedDescription;
    final effectiveTags = tags ?? _resolvedTags;

    return VideoItem(
      id: '${label.toLowerCase()}_${route.videoId.isNotEmpty ? route.videoId : route.originalUrl.hashCode}',
      title: cleanTitle,
      channelName: cleanChannel,
      channelId: cleanChannelId,
      thumbnailUrl: thumbUrl,
      originalUrl: route.originalUrl,
      streamUrl: _resolvedStreamUrl,
      instanceHost: host,
      description: effectiveDesc,
      tags: effectiveTags,
      source: route.platform,
      isAiDeclared: _aiDeclared,
    );
  }

  bool _isArchiveOrgDetailsUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return (host == 'archive.org' || host.endsWith('.archive.org')) &&
        uri.pathSegments.length >= 2 &&
        (uri.pathSegments.first == 'details' ||
            uri.pathSegments.first == 'embed') &&
        uri.pathSegments[1].trim().isNotEmpty;
  }

  String? _firstMetadataString(dynamic value) {
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isNotEmpty ? trimmed : null;
    }
    if (value is List && value.isNotEmpty) {
      return _firstMetadataString(value.first);
    }
    return null;
  }

  List<String> _parseMetadataStringList(dynamic value) {
    if (value == null) return const [];
    if (value is List) {
      return value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    if (value is String) {
      return value
          .split(RegExp(r'[,;]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  _ResolvedVideoMetadata get _emptyMetadata => (
        title: null,
        channelName: null,
        channelId: null,
        thumbnailUrl: null,
        instanceHost: null,
        description: null,
        tags: const <String>[],
        aiDeclared: null,
      );

  Future<_ResolvedVideoMetadata> _fetchVideoMetadata(
    ParsedVideoRoute route,
  ) async {
    if (_isArchiveOrgDetailsUrl(route.originalUrl)) {
      return _fetchArchiveOrgMetadata(route.originalUrl);
    }
    switch (route.platform) {
      case VideoPlatform.youtube:
        return _fetchYouTubeMetadata(route);
      case VideoPlatform.peertube:
        return _fetchPeerTubeMetadata(route);
      case VideoPlatform.odysee:
        return _fetchOdyseeMetadata(route);
      case VideoPlatform.twitch:
        return _fetchTwitchMetadata(route);
      case VideoPlatform.directStream:
      case VideoPlatform.unknown:
        return _emptyMetadata;
    }
  }

  Future<_ResolvedVideoMetadata> _fetchTwitchMetadata(
    ParsedVideoRoute route,
  ) async {
    final fallback = _buildTwitchLocalMetadata(route);
    final id = route.videoId.trim();
    if (id.isEmpty) return fallback;

    final type = route.twitchType ?? TwitchRouteType.channel;
    late final String gqlQuery;
    late final Map<String, dynamic> variables;

    switch (type) {
      case TwitchRouteType.channel:
        gqlQuery = r'''
          query UsherTwitchChannelMeta($login: String!) {
            user(login: $login) {
              login
              displayName
              profileImageURL(width: 300)
              stream {
                title
                previewImageURL(width: 640, height: 360)
              }
            }
          }
        ''';
        variables = {'login': id.toLowerCase()};
        break;
      case TwitchRouteType.video:
        gqlQuery = r'''
          query UsherTwitchVideoMeta($id: ID!) {
            video(id: $id) {
              id
              title
              previewThumbnailURL(width: 640, height: 360)
              owner {
                login
                displayName
                profileImageURL(width: 300)
              }
            }
          }
        ''';
        variables = {'id': id};
        break;
      case TwitchRouteType.clip:
        gqlQuery = r'''
          query UsherTwitchClipMeta($slug: ID!) {
            clip(slug: $slug) {
              id
              title
              thumbnailURL
              broadcaster {
                login
                displayName
                profileImageURL(width: 300)
              }
            }
          }
        ''';
        variables = {'slug': id};
        break;
    }

    try {
      final res = await http
          .post(
            Uri.parse(_twitchGqlEndpoint),
            headers: const {
              'Client-ID': _twitchGqlClientId,
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              'User-Agent': _browserUserAgent,
            },
            body: jsonEncode({
              'query': gqlQuery,
              'variables': variables,
            }),
          )
          .timeout(const Duration(seconds: 6));

      if (res.statusCode != 200) return fallback;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return fallback;
      final data = decoded['data'];
      if (data is! Map<String, dynamic>) return fallback;

      String? cleanThumb(String? raw) {
        final t = (raw ?? '')
            .trim()
            .replaceAll('%{width}', '640')
            .replaceAll('%{height}', '360')
            .replaceAll('{width}', '640')
            .replaceAll('{height}', '360');
        return t.isNotEmpty ? t : null;
      }

      if (type == TwitchRouteType.channel) {
        final user = data['user'];
        if (user is! Map<String, dynamic>) return fallback;
        final login =
            (user['login']?.toString().trim().toLowerCase() ?? id.toLowerCase());
        final displayName = user['displayName']?.toString().trim();
        final resolvedName =
            (displayName != null && displayName.isNotEmpty) ? displayName : login;
        final stream = user['stream'] as Map<String, dynamic>?;
        final streamTitle = stream?['title']?.toString().trim();
        final thumb = cleanThumb(stream?['previewImageURL']?.toString()) ??
            cleanThumb(user['profileImageURL']?.toString());
        return (
          title: (streamTitle != null && streamTitle.isNotEmpty)
              ? streamTitle
              : '$resolvedName — Twitch Live',
          channelName: resolvedName,
          channelId: login,
          thumbnailUrl: thumb,
          instanceHost: 'twitch.tv',
          description: null,
          tags: const <String>[],
          aiDeclared: null,
        );
      }

      if (type == TwitchRouteType.video) {
        final video = data['video'];
        if (video is! Map<String, dynamic>) return fallback;
        final owner = video['owner'] as Map<String, dynamic>?;
        final login = owner?['login']?.toString().trim().toLowerCase();
        final displayName = owner?['displayName']?.toString().trim();
        final title = video['title']?.toString().trim();
        final thumb = cleanThumb(video['previewThumbnailURL']?.toString()) ??
            cleanThumb(owner?['profileImageURL']?.toString());
        return (
          title: (title != null && title.isNotEmpty) ? title : fallback.title,
          channelName: (displayName != null && displayName.isNotEmpty)
              ? displayName
              : (login != null && login.isNotEmpty ? login : fallback.channelName),
          channelId: (login != null && login.isNotEmpty) ? login : null,
          thumbnailUrl: thumb,
          instanceHost: 'twitch.tv',
          description: null,
          tags: const <String>[],
          aiDeclared: null,
        );
      }

      final clip = data['clip'];
      if (clip is! Map<String, dynamic>) return fallback;
      final broadcaster = clip['broadcaster'] as Map<String, dynamic>?;
      final login = broadcaster?['login']?.toString().trim().toLowerCase();
      final displayName = broadcaster?['displayName']?.toString().trim();
      final title = clip['title']?.toString().trim();
      final thumb = cleanThumb(clip['thumbnailURL']?.toString()) ??
          cleanThumb(broadcaster?['profileImageURL']?.toString());
      return (
        title: (title != null && title.isNotEmpty) ? title : fallback.title,
        channelName: (displayName != null && displayName.isNotEmpty)
            ? displayName
            : (login != null && login.isNotEmpty ? login : fallback.channelName),
        channelId: (login != null && login.isNotEmpty) ? login : null,
        thumbnailUrl: thumb,
        instanceHost: 'twitch.tv',
        description: null,
        tags: const <String>[],
        aiDeclared: null,
      );
    } catch (_) {
      return fallback;
    }
  }

  _ResolvedVideoMetadata _buildTwitchLocalMetadata(ParsedVideoRoute route) {
    final id = route.videoId.trim();
    if (id.isEmpty) return _emptyMetadata;
    switch (route.twitchType ?? TwitchRouteType.channel) {
      case TwitchRouteType.channel:
        return (
          title: '$id — Twitch Live',
          channelName: id,
          channelId: id,
          thumbnailUrl: null,
          instanceHost: 'twitch.tv',
          description: null,
          tags: const <String>[],
          aiDeclared: null,
        );
      case TwitchRouteType.video:
        return (
          title: 'Twitch Video $id',
          channelName: 'Twitch',
          channelId: null,
          thumbnailUrl: null,
          instanceHost: 'twitch.tv',
          description: null,
          tags: const <String>[],
          aiDeclared: null,
        );
      case TwitchRouteType.clip:
        return (
          title: 'Twitch Clip • $id',
          channelName: 'Twitch',
          channelId: null,
          thumbnailUrl: null,
          instanceHost: 'twitch.tv',
          description: null,
          tags: const <String>[],
          aiDeclared: null,
        );
    }
  }

  String? _extractYouTubeChannelIdFromText(String text) {
    final patterns = <RegExp>[
      RegExp(r'/channel/(UC[a-zA-Z0-9_-]{22})'),
      RegExp(r'"channelId"\s*:\s*"(UC[a-zA-Z0-9_-]{22})"'),
      RegExp(r'"externalId"\s*:\s*"(UC[a-zA-Z0-9_-]{22})"'),
      RegExp(r'itemprop="channelId"\s+content="(UC[a-zA-Z0-9_-]{22})"'),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(text);
      final id = match?.group(1);
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  String _unescapeHtmlAttr(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll(r'\n', '\n')
        .trim();
  }

  ({String? description, List<String> tags}) _extractYouTubeWatchTextMeta(
    String html,
  ) {
    String? description;
    final tags = <String>[];

    final shortDescMatch = RegExp(
      r'"shortDescription"\s*:\s*"((?:\\.|[^"\\])*)"',
    ).firstMatch(html);
    if (shortDescMatch != null) {
      try {
        final decoded = jsonDecode('"${shortDescMatch.group(1)}"');
        if (decoded is String && decoded.trim().isNotEmpty) {
          description = decoded.trim();
        }
      } catch (_) {}
    }

    if (description == null || description.isEmpty) {
      final metaDesc = RegExp(
        r'<meta\s+name="description"\s+content="([^"]*)"',
        caseSensitive: false,
      ).firstMatch(html);
      final raw = metaDesc?.group(1);
      if (raw != null && raw.trim().isNotEmpty) {
        description = _unescapeHtmlAttr(raw);
      }
    }

    final jsonKeywordsMatch = RegExp(
      r'"keywords"\s*:\s*\[([^\]]{1,2000})\]',
    ).firstMatch(html);
    if (jsonKeywordsMatch != null) {
      try {
        final decoded = jsonDecode('[${jsonKeywordsMatch.group(1)}]');
        if (decoded is List) {
          for (final item in decoded) {
            final clean = item.toString().trim();
            if (clean.isNotEmpty) tags.add(clean);
          }
        }
      } catch (_) {}
    }

    if (tags.isEmpty) {
      final metaKw = RegExp(
        r'<meta\s+name="keywords"\s+content="([^"]*)"',
        caseSensitive: false,
      ).firstMatch(html);
      final raw = metaKw?.group(1);
      if (raw != null && raw.trim().isNotEmpty) {
        tags.addAll(_parseMetadataStringList(_unescapeHtmlAttr(raw)));
      }
    }

    return (description: description, tags: tags);
  }

  Future<_ResolvedVideoMetadata> _fetchYouTubeMetadata(
    ParsedVideoRoute route,
  ) async {
    final videoId = route.videoId.trim();
    if (videoId.isEmpty) return _emptyMetadata;

    final watchUrl = 'https://www.youtube.com/watch?v=$videoId';

    Future<
        ({
          String? title,
          String? channelName,
          String? channelId,
          String? thumbnailUrl,
        })> fetchOembed() async {
      final endpoints = <Uri>[
        Uri.https(
          'www.youtube.com',
          '/oembed',
          {'url': watchUrl, 'format': 'json'},
        ),
        Uri.https(
          'noembed.com',
          '/embed',
          {'url': watchUrl},
        ),
      ];
      for (final uri in endpoints) {
        try {
          final res = await http.get(
            uri,
            headers: const {
              'User-Agent': _browserUserAgent,
              'Accept': 'application/json',
            },
          ).timeout(const Duration(seconds: 6));
          if (res.statusCode != 200) continue;
          final decoded = jsonDecode(res.body);
          if (decoded is! Map<String, dynamic>) continue;

          final rawTitle = decoded['title']?.toString().trim();
          final rawAuthor = decoded['author_name']?.toString().trim();
          final rawAuthorUrl = decoded['author_url']?.toString().trim() ?? '';
          final rawThumb = decoded['thumbnail_url']?.toString().trim();
          final chId = rawAuthorUrl.isNotEmpty
              ? _extractYouTubeChannelIdFromText(rawAuthorUrl)
              : null;

          if ((rawTitle != null && rawTitle.isNotEmpty) ||
              (rawAuthor != null && rawAuthor.isNotEmpty)) {
            return (
              title: (rawTitle != null && rawTitle.isNotEmpty) ? rawTitle : null,
              channelName:
                  (rawAuthor != null && rawAuthor.isNotEmpty) ? rawAuthor : null,
              channelId: chId,
              thumbnailUrl:
                  (rawThumb != null && rawThumb.isNotEmpty) ? rawThumb : null,
            );
          }
        } catch (_) {}
      }
      return (
        title: null,
        channelName: null,
        channelId: null,
        thumbnailUrl: null,
      );
    }

    Future<
        ({
          String? title,
          String? channelName,
          String? channelId,
          String? thumbnailUrl,
          String? description,
          List<String> tags,
        })> fetchInvidiousOrPiped() async {
      final completer = Completer<
          ({
            String? title,
            String? channelName,
            String? channelId,
            String? thumbnailUrl,
            String? description,
            List<String> tags,
          })>();

      final mirrorFutures = <Future<
          ({
            String? title,
            String? channelName,
            String? channelId,
            String? thumbnailUrl,
            String? description,
            List<String> tags,
          })?>>[
        ..._invidiousMetaMirrors.map((base) async {
          try {
            final uri = Uri.parse('$base/api/v1/videos/$videoId');
            final res = await http.get(
              uri,
              headers: const {
                'User-Agent': _browserUserAgent,
                'Accept': 'application/json',
              },
            ).timeout(const Duration(seconds: 5));
            if (res.statusCode != 200) return null;
            final decoded = jsonDecode(res.body);
            if (decoded is! Map<String, dynamic>) return null;
            return (
              title: decoded['title']?.toString().trim(),
              channelName: decoded['author']?.toString().trim(),
              channelId: decoded['authorId']?.toString().trim(),
              thumbnailUrl: null,
              description: decoded['description']?.toString().trim(),
              tags: _parseMetadataStringList(decoded['keywords']),
            );
          } catch (_) {
            return null;
          }
        }),
        ..._pipedMetaMirrors.map((base) async {
          try {
            final uri = Uri.parse('$base/streams/$videoId');
            final res = await http.get(
              uri,
              headers: const {
                'User-Agent': _browserUserAgent,
                'Accept': 'application/json',
              },
            ).timeout(const Duration(seconds: 5));
            if (res.statusCode != 200) return null;
            final decoded = jsonDecode(res.body);
            if (decoded is! Map<String, dynamic>) return null;
            final uploaderUrl = decoded['uploaderUrl']?.toString().trim() ?? '';
            final chId = uploaderUrl.isNotEmpty
                ? _extractYouTubeChannelIdFromText(uploaderUrl)
                : null;
            return (
              title: decoded['title']?.toString().trim(),
              channelName: decoded['uploader']?.toString().trim(),
              channelId: chId,
              thumbnailUrl: decoded['thumbnailUrl']?.toString().trim(),
              description: decoded['description']?.toString().trim(),
              tags: _parseMetadataStringList(decoded['tags']),
            );
          } catch (_) {
            return null;
          }
        }),
      ];

      var remaining = mirrorFutures.length;
      for (final f in mirrorFutures) {
        f.then((result) {
          final hasUseful = result != null &&
              ((result.title?.isNotEmpty ?? false) ||
                  (result.description?.isNotEmpty ?? false) ||
                  result.tags.isNotEmpty);
          if (hasUseful && !completer.isCompleted) {
            completer.complete(result);
          } else {
            remaining--;
            if (remaining == 0 && !completer.isCompleted) {
              completer.complete((
                title: null,
                channelName: null,
                channelId: null,
                thumbnailUrl: null,
                description: null,
                tags: const <String>[],
              ));
            }
          }
        }).catchError((_) {
          remaining--;
          if (remaining == 0 && !completer.isCompleted) {
            completer.complete((
              title: null,
              channelName: null,
              channelId: null,
              thumbnailUrl: null,
              description: null,
              tags: const <String>[],
            ));
          }
        });
      }

      return completer.future.timeout(
        const Duration(seconds: 6),
        onTimeout: () => (
          title: null,
          channelName: null,
          channelId: null,
          thumbnailUrl: null,
          description: null,
          tags: const <String>[],
        ),
      );
    }

    Future<({String? channelId, String? description, List<String> tags})>
        fetchWatchPageHtml() async {
      try {
        final res = await http.get(
          Uri.parse(watchUrl),
          headers: const {
            'User-Agent': _browserUserAgent,
            'Accept': 'text/html',
          },
        ).timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          final watchMeta = _extractYouTubeWatchTextMeta(res.body);
          return (
            channelId: _extractYouTubeChannelIdFromText(res.body),
            description: watchMeta.description,
            tags: watchMeta.tags,
          );
        }
      } catch (_) {}
      return (channelId: null, description: null, tags: const <String>[]);
    }

    // Query YouTube oEmbed in parallel with Invidious/Piped and watch HTML
    // so title, description, and tags are checked reliably and rapidly.
    final parallel = await Future.wait<dynamic>([
      fetchOembed(),
      fetchInvidiousOrPiped(),
      fetchWatchPageHtml(),
    ]);

    final oembed = parallel[0] as ({
      String? title,
      String? channelName,
      String? channelId,
      String? thumbnailUrl,
    });
    final mirror = parallel[1] as ({
      String? title,
      String? channelName,
      String? channelId,
      String? thumbnailUrl,
      String? description,
      List<String> tags,
    });
    final watchHtml = parallel[2] as ({
      String? channelId,
      String? description,
      List<String> tags,
    });

    String? pickNonEmpty(List<String?> candidates) {
      for (final c in candidates) {
        if (c != null && c.trim().isNotEmpty) return c.trim();
      }
      return null;
    }

    final mergedTags = <String>{
      ...mirror.tags,
      ...watchHtml.tags,
    }.toList();

    return (
      title: pickNonEmpty([oembed.title, mirror.title]),
      channelName: pickNonEmpty([oembed.channelName, mirror.channelName]),
      channelId: pickNonEmpty([
        oembed.channelId,
        mirror.channelId,
        watchHtml.channelId,
      ]),
      thumbnailUrl: pickNonEmpty([oembed.thumbnailUrl, mirror.thumbnailUrl]),
      instanceHost: null,
      description: pickNonEmpty([mirror.description, watchHtml.description]),
      tags: mergedTags,
      aiDeclared: null,
    );
  }

  Future<_ResolvedVideoMetadata> _fetchOdyseeMetadata(
    ParsedVideoRoute route,
  ) async {
    final claimName = route.claimName?.trim() ?? '';
    final claimId = route.claimId?.trim() ?? '';
    if (claimName.isEmpty || claimId.isEmpty) return _emptyMetadata;

    try {
      final resolved = await _odyseeProvider.resolveVideo(
        claimName: claimName,
        claimId: claimId,
      );
      if (resolved != null) {
        return (
          title: resolved.title.trim().isNotEmpty ? resolved.title.trim() : null,
          channelName: resolved.channelName.trim().isNotEmpty
              ? resolved.channelName.trim()
              : null,
          channelId: (resolved.channelId != null &&
                  resolved.channelId!.trim().isNotEmpty)
              ? resolved.channelId!.trim()
              : null,
          thumbnailUrl: (resolved.thumbnailUrl != null &&
                  resolved.thumbnailUrl!.trim().isNotEmpty)
              ? resolved.thumbnailUrl!.trim()
              : null,
          instanceHost: 'odysee.com',
          description: (resolved.description != null &&
                  resolved.description!.trim().isNotEmpty)
              ? resolved.description!.trim()
              : null,
          tags: resolved.tags,
          aiDeclared: null,
        );
      }
    } catch (_) {}

    return (
      title: null,
      channelName: null,
      channelId: null,
      thumbnailUrl: null,
      instanceHost: 'odysee.com',
      description: null,
      tags: const <String>[],
      aiDeclared: null,
    );
  }

  Future<_ResolvedVideoMetadata> _fetchPeerTubeMetadata(
    ParsedVideoRoute route,
  ) async {
    final videoId = route.videoId.trim();
    final parsedUri = Uri.tryParse(route.originalUrl);
    final host = (route.instanceHost ?? parsedUri?.host ?? '').trim();
    if (videoId.isEmpty || host.isEmpty) return _emptyMetadata;

    // 1. PeerTube public REST API
    try {
      final apiUri = Uri.https(host, '/api/v1/videos/$videoId');
      final res = await http.get(
        apiUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final title = decoded['name']?.toString().trim();
          final channelMap = decoded['channel'] as Map<String, dynamic>?;
          final accountMap = decoded['account'] as Map<String, dynamic>?;
          final channel = (channelMap?['displayName'] ??
                  accountMap?['displayName'] ??
                  channelMap?['name'])
              ?.toString()
              .trim();
          final channelHandle =
              (channelMap?['name'] ?? channelMap?['uuid'])?.toString().trim();
          final channelHost =
              (channelMap?['host'] ?? accountMap?['host'] ?? host)
                  .toString()
                  .trim();
          final rawThumb = (decoded['thumbnailPath'] ?? decoded['previewPath'])
              ?.toString()
              .trim();
          final thumb = (rawThumb != null && rawThumb.isNotEmpty)
              ? (rawThumb.startsWith('http')
                  ? rawThumb
                  : 'https://$host$rawThumb')
              : null;
          final description = (decoded['description'] ??
                  decoded['truncatedDescription'])
              ?.toString()
              .trim();
          final tags = _parseMetadataStringList(decoded['tags']);
          final peerTubeAi = AiContentDetector.declaration(decoded);

          if ((title != null && title.isNotEmpty) ||
              (channelHandle != null && channelHandle.isNotEmpty)) {
            return (
              title: (title != null && title.isNotEmpty) ? title : null,
              channelName:
                  (channel != null && channel.isNotEmpty) ? channel : null,
              channelId: (channelHandle != null && channelHandle.isNotEmpty)
                  ? channelHandle
                  : null,
              thumbnailUrl: thumb,
              instanceHost: channelHost.isNotEmpty ? channelHost : host,
              description: (description != null && description.isNotEmpty)
                  ? description
                  : null,
              tags: tags,
              aiDeclared: peerTubeAi,
            );
          }
        }
      }
    } catch (_) {}

    // 2. PeerTube oEmbed fallback
    try {
      final oembedUri = Uri.https(
        host,
        '/services/oembed',
        {'url': route.originalUrl},
      );
      final res = await http.get(
        oembedUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final title = decoded['title']?.toString().trim();
          final author = decoded['author_name']?.toString().trim();
          final authorUrl = decoded['author_url']?.toString().trim() ?? '';
          final authorUri = Uri.tryParse(authorUrl);
          final handle =
              (authorUri != null && authorUri.pathSegments.isNotEmpty)
                  ? authorUri.pathSegments.last.trim()
                  : null;
          final thumb = decoded['thumbnail_url']?.toString().trim();
          if (title != null && title.isNotEmpty) {
            return (
              title: title,
              channelName:
                  (author != null && author.isNotEmpty) ? author : null,
              channelId: (handle != null && handle.isNotEmpty) ? handle : null,
              thumbnailUrl: (thumb != null && thumb.isNotEmpty) ? thumb : null,
              instanceHost: host,
              description: null,
              tags: const <String>[],
              aiDeclared: null,
            );
          }
        }
      }
    } catch (_) {}

    return (
      title: null,
      channelName: null,
      channelId: null,
      thumbnailUrl: null,
      instanceHost: host,
      description: null,
      tags: const <String>[],
      aiDeclared: null,
    );
  }

  Future<_ResolvedVideoMetadata> _fetchArchiveOrgMetadata(
    String originalUrl,
  ) async {
    try {
      final uri = Uri.parse(originalUrl);
      if (uri.pathSegments.length < 2) {
        return (
          title: null,
          channelName: null,
          channelId: null,
          thumbnailUrl: null,
          instanceHost: 'archive.org',
          description: null,
          tags: const <String>[],
          aiDeclared: null,
        );
      }
      final identifier = uri.pathSegments[1].trim();
      final metaUri = Uri.https('archive.org', '/metadata/$identifier');
      final res = await http.get(
        metaUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 6));

      if (res.statusCode != 200) {
        return (
          title: null,
          channelName: null,
          channelId: null,
          thumbnailUrl: null,
          instanceHost: 'archive.org',
          description: null,
          tags: const <String>[],
          aiDeclared: null,
        );
      }

      final decoded = jsonDecode(res.body) as Map<String, dynamic>;
      final metadata = decoded['metadata'] as Map<String, dynamic>?;
      final title = _firstMetadataString(metadata?['title']) ?? identifier;
      final creator = _firstMetadataString(metadata?['creator']);
      final description = _firstMetadataString(metadata?['description']);
      final tags = _parseMetadataStringList(metadata?['subject']);

      return (
        title: title,
        channelName: creator ?? 'Internet Archive',
        channelId: creator,
        thumbnailUrl: 'https://archive.org/services/img/$identifier',
        instanceHost: 'archive.org',
        description: description,
        tags: tags,
        aiDeclared: null,
      );
    } catch (_) {
      return (
        title: null,
        channelName: null,
        channelId: null,
        thumbnailUrl: null,
        instanceHost: 'archive.org',
        description: null,
        tags: const <String>[],
        aiDeclared: null,
      );
    }
  }

  Future<void> _hydrateWatchMetadataAndRecordHistory(
    ParsedVideoRoute route, {
    required int nonce,
    String? title,
    String? channelName,
    String? channelId,
    String? thumbnailUrl,
    String? instanceHost,
    String? description,
    List<String>? tags,
    bool? aiDeclared,
    bool fetchRemoteIfIncomplete = true,
    bool recordHistory = true,
  }) async {
    var finalTitle = title?.trim();
    var finalChannel = channelName?.trim();
    var finalChannelId = channelId?.trim();
    var finalThumb = thumbnailUrl?.trim();
    var finalHost = instanceHost?.trim();
    var finalDesc = description?.trim();
    var finalTags = tags ?? const <String>[];
    var finalAiDeclared = aiDeclared;

    final shouldFetchFullWatchMeta = fetchRemoteIfIncomplete &&
        (route.platform == VideoPlatform.youtube ||
            route.platform == VideoPlatform.peertube ||
            route.platform == VideoPlatform.odysee ||
            route.platform == VideoPlatform.twitch ||
            _isArchiveOrgDetailsUrl(route.originalUrl));

    if (shouldFetchFullWatchMeta) {
      final fetched = await _fetchVideoMetadata(route);
      if (!mounted || nonce != _loadNonce) return;

      if ((finalTitle == null || finalTitle.isEmpty) &&
          fetched.title != null &&
          fetched.title!.isNotEmpty) {
        finalTitle = fetched.title;
      }
      if ((finalChannel == null || finalChannel.isEmpty) &&
          fetched.channelName != null &&
          fetched.channelName!.isNotEmpty) {
        finalChannel = fetched.channelName;
      }
      if ((finalChannelId == null || finalChannelId.isEmpty) &&
          fetched.channelId != null &&
          fetched.channelId!.isNotEmpty) {
        finalChannelId = fetched.channelId;
      }
      if ((finalThumb == null || finalThumb.isEmpty) &&
          fetched.thumbnailUrl != null &&
          fetched.thumbnailUrl!.isNotEmpty) {
        finalThumb = fetched.thumbnailUrl;
      }
      if ((finalHost == null || finalHost.isEmpty) &&
          fetched.instanceHost != null &&
          fetched.instanceHost!.isNotEmpty) {
        finalHost = fetched.instanceHost;
      }
      if ((finalDesc == null || finalDesc.isEmpty) &&
          fetched.description != null &&
          fetched.description!.isNotEmpty) {
        finalDesc = fetched.description;
      }
      if (finalTags.isEmpty && fetched.tags.isNotEmpty) {
        finalTags = fetched.tags;
      }
      finalAiDeclared = fetched.aiDeclared ?? finalAiDeclared;
    }

    if (!mounted || nonce != _loadNonce) return;

    if (finalTitle != null && finalTitle.isNotEmpty) {
      _resolvedTitle = finalTitle;
    }
    if (finalChannel != null && finalChannel.isNotEmpty) {
      _resolvedChannelName = finalChannel;
    }
    if (finalChannelId != null && finalChannelId.isNotEmpty) {
      _resolvedChannelId = finalChannelId;
    }
    if (finalThumb != null && finalThumb.isNotEmpty) {
      _resolvedThumbnailUrl = finalThumb;
    }
    if (finalHost != null && finalHost.isNotEmpty) {
      _resolvedInstanceHost = finalHost;
    }
    if (finalDesc != null && finalDesc.isNotEmpty) {
      _resolvedDescription = finalDesc;
    }
    if (finalTags.isNotEmpty) {
      _resolvedTags = finalTags;
    }

    _aiDeclared = finalAiDeclared ?? _aiDeclared;
    _applyAiReason(
      AiContentDetector.reason(
        title: _resolvedTitle,
        description: _resolvedDescription,
        tags: _resolvedTags,
        declared: _aiDeclared,
      ),
      nonce: nonce,
    );

    if (!recordHistory) return;
    _historyRoute = route;
    // Playback can pass 50% before the metadata arrives: save the full details.
    if (_isWatchRecorded) await _recordRealView();
  }

  Future<void> _toggleBookmark() async {
    final lib = widget.library;
    final raw = _urlController.text.trim();
    if (lib == null || raw.isEmpty) return;

    final route = _activeRoute ?? PlayerRouter.parseUrl(raw);
    final targetUrl = route.originalUrl.isNotEmpty ? route.originalUrl : raw;
    final alreadySaved = lib.isBookmarked(targetUrl);

    if (alreadySaved) {
      await lib.removeBookmark(targetUrl);
    } else {
      String? title = _resolvedTitle;
      String? channelName = _resolvedChannelName;
      String? channelId = _resolvedChannelId;
      String? thumbnailUrl = _resolvedThumbnailUrl;
      String? instanceHost = _resolvedInstanceHost;
      String? description = _resolvedDescription;
      List<String> tags = _resolvedTags;

      if (title == null || title.trim().isEmpty) {
        final fetched = await _fetchVideoMetadata(route);
        title = fetched.title;
        channelName ??= fetched.channelName;
        channelId ??= fetched.channelId;
        thumbnailUrl ??= fetched.thumbnailUrl;
        instanceHost ??= fetched.instanceHost;
        description ??= fetched.description;
        if (tags.isEmpty) tags = fetched.tags;
      }

      await lib.addBookmark(
        _buildCurrentVideoItem(
          route,
          title: title,
          channelName: channelName,
          channelId: channelId,
          thumbnailUrl: thumbnailUrl,
          instanceHost: instanceHost,
          description: description,
          tags: tags,
        ),
      );
    }

    if (!mounted) return;
    setState(() {});
    widget.onLibraryChanged?.call();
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

  Future<void> _toggleFavoriteChannel() async {
    final lib = widget.library;
    final raw = _urlController.text.trim();
    if (lib == null || raw.isEmpty || _isTogglingFavorite) return;

    final route = _activeRoute ?? PlayerRouter.parseUrl(raw);
    final isArchiveOrg = _isArchiveOrgDetailsUrl(route.originalUrl);
    final effectivePlatform =
        isArchiveOrg ? VideoPlatform.directStream : route.platform;

    setState(() => _isTogglingFavorite = true);

    try {
      String? channelId = _resolvedChannelId?.trim();
      String? channelName = _resolvedChannelName?.trim();
      String? instanceHost =
          (_resolvedInstanceHost ?? route.instanceHost)?.trim();

      final needsTwitchDisplayRefresh = route.platform == VideoPlatform.twitch &&
          (channelId == null ||
              channelId.isEmpty ||
              channelName == null ||
              channelName.isEmpty ||
              channelName.toLowerCase() == channelId.toLowerCase() ||
              channelName.toLowerCase() == 'twitch');

      if (channelId == null || channelId.isEmpty || needsTwitchDisplayRefresh) {
        final fetched = await _fetchVideoMetadata(route);
        if (fetched.channelId != null && fetched.channelId!.isNotEmpty) {
          channelId = fetched.channelId!.trim();
          _resolvedChannelId = channelId;
        }
        if (fetched.channelName != null &&
            fetched.channelName!.isNotEmpty &&
            (channelName == null ||
                channelName.isEmpty ||
                needsTwitchDisplayRefresh)) {
          channelName = fetched.channelName!.trim();
          _resolvedChannelName = channelName;
        }
        if ((instanceHost == null || instanceHost.isEmpty) &&
            fetched.instanceHost != null &&
            fetched.instanceHost!.isNotEmpty) {
          instanceHost = fetched.instanceHost!.trim();
          _resolvedInstanceHost = instanceHost;
        }
        if (_resolvedTitle == null &&
            fetched.title != null &&
            fetched.title!.isNotEmpty) {
          _resolvedTitle = fetched.title;
        }
      }

      if (channelId == null || channelId.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not identify a channel for this video link.'),
            duration: Duration(seconds: 3),
          ),
        );
        return;
      }

      final displayName = (channelName != null && channelName.isNotEmpty)
          ? channelName
          : channelId;

      final favorite = FavoriteChannel(
        id: FavoriteChannel.buildId(
          platform: effectivePlatform,
          channelId: channelId,
          instanceHost: instanceHost,
        ),
        name: displayName,
        channelId: channelId,
        platform: effectivePlatform,
        instanceHost: (instanceHost != null && instanceHost.isNotEmpty)
            ? instanceHost
            : null,
      );

      final isNowFavorite = await lib.toggleFavoriteChannel(favorite);
      if (!mounted) return;
      widget.onLibraryChanged?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isNowFavorite
                ? '★ Favorited "$displayName" — new uploads will surface in Feed'
                : 'Removed "$displayName" from favorite channels',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isTogglingFavorite = false);
      }
    }
  }

  Future<VideoItem?> _resolveCurrentItemForTaste(ParsedVideoRoute route) async {
    String? title = _resolvedTitle?.trim();
    String? channelName = _resolvedChannelName?.trim();
    String? channelId = _resolvedChannelId?.trim();
    String? thumbnailUrl = _resolvedThumbnailUrl?.trim();
    String? instanceHost = (_resolvedInstanceHost ?? route.instanceHost)?.trim();
    String? description = _resolvedDescription?.trim();
    List<String> tags = _resolvedTags;

    if ((title == null || title.isEmpty) ||
        ((channelName == null || channelName.isEmpty) &&
            (channelId == null || channelId.isEmpty))) {
      final fetched = await _fetchVideoMetadata(route);
      if (!mounted) return null;
      if ((title == null || title.isEmpty) &&
          fetched.title != null &&
          fetched.title!.isNotEmpty) {
        title = fetched.title;
        _resolvedTitle = title;
      }
      if ((channelName == null || channelName.isEmpty) &&
          fetched.channelName != null &&
          fetched.channelName!.isNotEmpty) {
        channelName = fetched.channelName;
        _resolvedChannelName = channelName;
      }
      if ((channelId == null || channelId.isEmpty) &&
          fetched.channelId != null &&
          fetched.channelId!.isNotEmpty) {
        channelId = fetched.channelId;
        _resolvedChannelId = channelId;
      }
      if ((thumbnailUrl == null || thumbnailUrl.isEmpty) &&
          fetched.thumbnailUrl != null &&
          fetched.thumbnailUrl!.isNotEmpty) {
        thumbnailUrl = fetched.thumbnailUrl;
        _resolvedThumbnailUrl = thumbnailUrl;
      }
      if ((instanceHost == null || instanceHost.isEmpty) &&
          fetched.instanceHost != null &&
          fetched.instanceHost!.isNotEmpty) {
        instanceHost = fetched.instanceHost;
        _resolvedInstanceHost = instanceHost;
      }
      if ((description == null || description.isEmpty) &&
          fetched.description != null &&
          fetched.description!.isNotEmpty) {
        description = fetched.description;
        _resolvedDescription = description;
      }
      if (tags.isEmpty && fetched.tags.isNotEmpty) {
        tags = fetched.tags;
        _resolvedTags = tags;
      }
    }

    final effectiveRoute = _isArchiveOrgDetailsUrl(route.originalUrl)
        ? ParsedVideoRoute(
            platform: VideoPlatform.directStream,
            originalUrl: route.originalUrl,
            videoId: route.videoId,
            instanceHost: instanceHost ?? 'archive.org',
          )
        : route;

    return _buildCurrentVideoItem(
      effectiveRoute,
      title: title,
      channelName: channelName,
      channelId: channelId,
      thumbnailUrl: thumbnailUrl,
      instanceHost: instanceHost,
      description: description,
      tags: tags,
    );
  }

  Future<void> _handleMoreMyKindCurrentVideo() async {
    final lib = widget.library;
    final route = _activeRoute;
    if (lib == null || route == null) return;

    final item = await _resolveCurrentItemForTaste(route);
    if (item == null || !mounted) return;

    final topic = LocalRecommendationService(library: lib)
        .extractTopicPhraseForVideo(item);
    final messenger = ScaffoldMessenger.of(context);
    if (topic.isNotEmpty) await lib.boostTopics([topic]);
    if (!mounted) return;
    if (topic.isNotEmpty) {
      setState(() => _isBoostedCurrentVideo = true);
      widget.onLibraryChanged?.call();
    }
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            topic.isNotEmpty
                ? 'More My Kind: $topic'
                : 'No clear subject in this title. To follow the channel, use its ★',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _handleDontLikeCurrentVideo() async {
    final lib = widget.library;
    final route = _activeRoute;
    if (lib == null || route == null) return;

    final choice = await showDontLikeChoiceSheet(
      context,
      channelName: _resolvedChannelName,
    );
    if (choice == null || !mounted) return;

    final item = await _resolveCurrentItemForTaste(route);
    if (item == null || !mounted) return;

    if (choice == DontLikeChoice.lessLikeThis) {
      await lib.dislikeFamily(
        LocalRecommendationService(library: lib)
            .extractWordFamilyForVideo(item),
      );
      if (!mounted) return;
      setState(() => _isBoostedCurrentVideo = false);
      widget.onLibraryChanged?.call();
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Hidden — we'll suggest less like this"),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    await lib.blockChannelFromVideo(item);
    if (!mounted) return;
    setState(() => _isBoostedCurrentVideo = false);
    widget.onLibraryChanged?.call();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Channel blocked'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  /// A refresh of the page must not bring a closed video back.
  void _clearBrowserAddress() {
    if (!isHostedWeb) return;
    final address = Uri.base;
    showAddressInBrowser('${address.origin}${ShareLink.appPath(address)}');
  }

  /// Closes the video and empties the Player.
  void _closeVideo() {
    // Anything still loading for this video is no longer wanted.
    _loadNonce++;
    unawaited(_saveLastPlace());
    _clearBrowserAddress();
    setState(() {
      _urlController.clear();
      _isPlaying = false;
      _loadedUrl = '';
      _activeRoute = null;
      _resolvedStreamUrl = null;
      _peerTubeEmbedUrl = null;
      _archiveEmbedUrl = null;
      _pendingFallbackPeerTubeEmbedUrl = null;
      _pendingFallbackArchiveEmbedUrl = null;
      _restrictionTitle = null;
      _restrictionMessage = null;
      _restrictionUrl = null;
      _isUnsupportedLink = false;
      _isResolving = false;
      _isBoostedCurrentVideo = false;
      _aiReason = null;
      _startAtSeconds = 0;
      _lastProgress = null;
      _lastKnownPosition = null;
      _stopAiPillPulse();
    });
  }

  /// Closes the video, goes back to the Feed and keeps the video out of it
  /// until tomorrow, without touching tastes.
  Future<void> _handleNotTodayCurrentVideo() async {
    final lib = widget.library;
    final route = _activeRoute;
    if (lib == null || route == null) return;
    final seed = _loadedSeedItem;
    final loadedUrl = _loadedUrl;
    final current = _buildCurrentVideoItem(
      _historyRoute ?? route,
      title: _resolvedTitle,
      channelName: _resolvedChannelName,
      channelId: _resolvedChannelId,
      thumbnailUrl: _resolvedThumbnailUrl,
      instanceHost: _resolvedInstanceHost,
    );
    // The Feed may know the video by another address than the Player.
    final keys = {
      ...LocalLibrary.identityKeys(current),
      if (seed != null) ...LocalLibrary.identityKeys(seed),
    };
    _closeVideo();
    try {
      await lib.hideForToday(keys);
    } catch (_) {}
    if (!mounted) return;
    widget.onLibraryChanged?.call();
    widget.onShowFeed?.call(true);

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('Not today. It may come back another day.'),
        duration: const Duration(seconds: 5),
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            unawaited(lib.undoHideForToday(keys).catchError((_) {}));
            if (!mounted) return;
            widget.onShowFeed?.call(false);
            _urlController.text = loadedUrl;
            _loadUrl(loadedUrl, seedItem: seed);
          },
        ),
      ),
    );
  }

  String? _defaultThumbnailForRoute(ParsedVideoRoute route) {
    if (route.platform == VideoPlatform.youtube && route.videoId.isNotEmpty) {
      return 'https://i.ytimg.com/vi/${route.videoId}/hqdefault.jpg';
    }
    if (_isArchiveOrgDetailsUrl(route.originalUrl)) {
      final uri = Uri.tryParse(route.originalUrl);
      if (uri != null && uri.pathSegments.length >= 2) {
        final identifier = uri.pathSegments[1].trim();
        if (identifier.isNotEmpty) {
          return 'https://archive.org/services/img/$identifier';
        }
      }
    }
    return null;
  }

  /// The link that opens the loaded video in Usher Web, or null when there is
  /// no video to share.
  String? get _shareUrl {
    final video = (_loadedSeedItem?.originalUrl ?? _activeRoute?.originalUrl)
        ?.trim();
    if (video == null || !ShareLink.canShare(video)) return null;
    return ShareLink.forVideo(video, webApp: isHostedWeb ? Uri.base : null);
  }

  Future<void> _shareCurrentVideo() async {
    final url = _shareUrl;
    if (url == null) return;
    final title = _resolvedTitle?.trim() ?? '';
    if (kIsWeb) {
      if (openWebShareSheet(title: title, url: url)) return;
    } else {
      try {
        final opened = await _deviceChannel.invokeMethod<bool>('shareText', {
          'text': title.isEmpty ? url : '$title\n$url',
          'subject': title,
        });
        if (opened == true) return;
      } catch (_) {}
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Link copied. Paste it in a message to share this video.'),
        duration: Duration(seconds: 3),
      ),
    );
  }

  void _handlePrimaryAction() {
    final trimmed = _urlController.text.trim();
    if (trimmed.isEmpty) return;

    final isLoadedMatch = _activeRoute != null &&
        _restrictionUrl == null &&
        _loadedUrl.isNotEmpty &&
        trimmed == _loadedUrl;

    if (!isLoadedMatch) {
      // Odysee embeds autoplay inside their own iframe, so one tap loads and plays.
      final isOdysee =
          PlayerRouter.parseUrl(trimmed).platform == VideoPlatform.odysee;
      _loadUrl(trimmed, autoPlay: isOdysee);
      return;
    }

    if (!_isPlaying) {
      _loadUrl(
        trimmed,
        seedItem: widget.initialVideoItem,
        autoPlay: true,
      );
      return;
    }

    if (_hasStartedPlaying && _remote.isAttached) {
      final play = !_running.isRunning;
      if (play ? _remote.play() : _remote.pause()) {
        setState(() => _running.tapped(play: play));
        return;
      }
    }

    final route = _activeRoute;
    if (route != null &&
        route.platform == VideoPlatform.youtube &&
        _restrictionUrl == null &&
        !_isResolving &&
        _ytPlayerKey.currentState != null) {
      _ytPlayerKey.currentState!.playOrReplay();
      return;
    }
    _loadUrl(
      trimmed,
      seedItem: widget.initialVideoItem,
      autoPlay: true,
      startAt: _currentSecond,
    );
  }

  void _showOdyseeNoticeOnce() {
    final library = widget.library;
    if (library == null) return;
    library.init().then((_) {
      if (!mounted || library.odyseeNoticeShown) return;
      library.markOdyseeNoticeShown().catchError((_) {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Odysee videos can be slow to start, and some may not play.',
          ),
          duration: Duration(seconds: 6),
        ),
      );
    });
  }

  /// Opens a video. It starts at [startAt], or else where it was left.
  Future<void> _loadUrl(
    String rawInput, {
    VideoItem? seedItem,
    bool autoPlay = true,
    int? startAt,
  }) async {
    var trimmed = rawInput.trim();
    if (trimmed.isEmpty) return;
    final sharedVideo = ShareLink.videoIn(Uri.tryParse(trimmed));
    if (sharedVideo != null) {
      trimmed = sharedVideo;
      _urlController.text = sharedVideo;
    }

    final route = PlayerRouter.parseUrl(trimmed);
    final isArchiveOrg = route.platform == VideoPlatform.unknown &&
        _isArchiveOrgDetailsUrl(route.originalUrl);
    final nonce = ++_loadNonce;
    final leaving = _saveLastPlace();
    if (route.platform == VideoPlatform.odysee) _showOdyseeNoticeOnce();

    final matchingSeed = (seedItem != null &&
            (seedItem.originalUrl.trim() == route.originalUrl ||
                seedItem.streamUrl?.trim() == route.originalUrl))
        ? seedItem
        : null;

    if (autoPlay && startAt == null) {
      await leaving;
      startAt = await _readPlace(route, matchingSeed);
      if (!mounted || nonce != _loadNonce) return;
    }

    final reuseLoadedMeta = autoPlay &&
        _activeRoute != null &&
        _activeRoute!.originalUrl == route.originalUrl &&
        _loadedUrl == trimmed;

    final initialTitle = matchingSeed?.title ??
        (reuseLoadedMeta ? _resolvedTitle : null);
    final initialChannelName = matchingSeed?.channelName ??
        (reuseLoadedMeta ? _resolvedChannelName : null);
    final initialChannelId = matchingSeed?.channelId ??
        (reuseLoadedMeta ? _resolvedChannelId : null);
    final initialThumb = matchingSeed?.thumbnailUrl ??
        (reuseLoadedMeta ? _resolvedThumbnailUrl : null) ??
        _defaultThumbnailForRoute(route);
    final initialHost = matchingSeed?.instanceHost ??
        (reuseLoadedMeta ? _resolvedInstanceHost : null) ??
        route.instanceHost;
    final initialDescription = matchingSeed?.description ??
        (reuseLoadedMeta ? _resolvedDescription : null);
    final initialTags = matchingSeed?.tags ??
        (reuseLoadedMeta ? _resolvedTags : const <String>[]);
    final seededAiReason = matchingSeed != null
        ? AiContentDetector.reasonFor(matchingSeed)
        : (reuseLoadedMeta ? _aiReason : null);
    _aiDeclared =
        matchingSeed?.isAiDeclared ?? (reuseLoadedMeta ? _aiDeclared : null);

    _stopAiPillPulse();

    _loadedSeedItem =
        matchingSeed ?? (reuseLoadedMeta ? _loadedSeedItem : null);
    _historyRoute = null;
    _isWatchRecorded = false;
    _isTryRecorded = false;
    _viewTracker =
        RealViewTracker(expectedDuration: _loadedSeedItem?.duration);

    _slowStartTimer?.cancel();
    _hasStartedPlaying = false;
    _isPausedOrEnded = false;
    _stallWatch.reset();
    _wasPlaying = false;
    _running.reset();
    _lastPositionSaveAt = null;
    _lastSavedPosition = null;
    _lastProgress = null;
    _lastKnownPosition = null;
    _isPositionErased = false;
    _hasPassedLeastPlace = false;
    if (autoPlay) {
      _watchForSlowStart(nonce);
      if (widget.isActiveTab) _screenAwake.videoIsPlaying();
    }

    setState(() {
      _startAtSeconds = startAt ?? 0;
      _isSlowStart = false;
      _areCaptionsMissing = false;
      _ytPlayerKey = GlobalKey<PrivacyYtPlayerState>();
      _loadedUrl = trimmed;
      _isPlaying = autoPlay;
      _activeRoute = route;
      _resolvedStreamUrl = null;
      _peerTubeEmbedUrl = null;
      _archiveEmbedUrl = null;
      _pendingFallbackPeerTubeEmbedUrl = null;
      _pendingFallbackArchiveEmbedUrl = null;
      _resolvedTitle = initialTitle;
      _resolvedChannelName = initialChannelName;
      _resolvedChannelId = initialChannelId;
      _resolvedThumbnailUrl = initialThumb;
      _resolvedInstanceHost = initialHost;
      _resolvedDescription = initialDescription;
      _resolvedTags = initialTags;
      _aiReason = seededAiReason;
      _restrictionTitle = null;
      _restrictionMessage = null;
      _restrictionUrl = null;
      _isUnsupportedLink = false;
      if (!reuseLoadedMeta) {
        _isBoostedCurrentVideo = false;
      }
      _isResolving =
          autoPlay && (route.platform == VideoPlatform.peertube || isArchiveOrg);
    });

    final shareUrl = _shareUrl;
    if (shareUrl == null) {
      _clearBrowserAddress();
    } else if (isHostedWeb) {
      showAddressInBrowser(shareUrl);
    }

    if (route.platform == VideoPlatform.unknown && !isArchiveOrg) {
      setState(() {
        _isPlaying = false;
        _isResolving = false;
        _isUnsupportedLink = true;
        _restrictionUrl = route.originalUrl;
        _restrictionTitle = 'Unsupported Link';
        _restrictionMessage =
            'This link format is not supported for in-app playback. Tap Open in Browser to watch externally.';
      });
      return;
    }

    if (route.platform == VideoPlatform.twitch && route.videoId.isEmpty) {
      setState(() {
        _isPlaying = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Invalid Twitch link format. Tap Open in Browser to view externally.';
      });
      return;
    }

    // Two-step Load preview mode: resolve metadata & thumbnail only without
    // mounting any WebView/player or recording watch history yet.
    if (!autoPlay) {
      if (route.platform == VideoPlatform.twitch) {
        final twitchMeta = _buildTwitchLocalMetadata(route);
        setState(() {
          _resolvedTitle ??= twitchMeta.title;
          _resolvedChannelName ??= twitchMeta.channelName;
          _resolvedChannelId ??= twitchMeta.channelId;
          _resolvedInstanceHost ??= 'twitch.tv';
        });
        unawaited(
          _hydrateWatchMetadataAndRecordHistory(
            route,
            nonce: nonce,
            title: null,
            channelName: null,
            channelId: _resolvedChannelId,
            thumbnailUrl: _resolvedThumbnailUrl,
            instanceHost: 'twitch.tv',
            description: _resolvedDescription,
            tags: _resolvedTags,
            recordHistory: false,
          ).then((_) {
            if (mounted && nonce == _loadNonce) setState(() {});
          }).catchError((_) {}),
        );
        return;
      }

      unawaited(
        _hydrateWatchMetadataAndRecordHistory(
          route,
          nonce: nonce,
          title: _resolvedTitle,
          channelName: _resolvedChannelName,
          channelId: _resolvedChannelId,
          thumbnailUrl: _resolvedThumbnailUrl,
          instanceHost: _resolvedInstanceHost,
          description: _resolvedDescription,
          tags: _resolvedTags,
          recordHistory: false,
        ).then((_) {
          if (mounted && nonce == _loadNonce) setState(() {});
        }).catchError((_) {}),
      );
      return;
    }

    if (route.platform == VideoPlatform.youtube) {
      unawaited(
        _hydrateWatchMetadataAndRecordHistory(
          route,
          nonce: nonce,
          title: _resolvedTitle,
          channelName: _resolvedChannelName,
          channelId: _resolvedChannelId,
          thumbnailUrl: _resolvedThumbnailUrl,
          description: _resolvedDescription,
          tags: _resolvedTags,
        ).then((_) {
          if (mounted && nonce == _loadNonce) setState(() {});
        }).catchError((_) {}),
      );
      return;
    }

    if (route.platform == VideoPlatform.odysee) {
      unawaited(
        _hydrateWatchMetadataAndRecordHistory(
          route,
          nonce: nonce,
          title: _resolvedTitle,
          channelName: _resolvedChannelName,
          channelId: _resolvedChannelId,
          thumbnailUrl: _resolvedThumbnailUrl,
          instanceHost: 'odysee.com',
          description: _resolvedDescription,
          tags: _resolvedTags,
        ).then((_) {
          if (mounted && nonce == _loadNonce) setState(() {});
        }).catchError((_) {}),
      );
      return;
    }

    if (route.platform == VideoPlatform.twitch) {
      if (widget.library != null &&
          !widget.library!.isProviderEnabled('twitch')) {
        return;
      }
      final twitchMeta = _buildTwitchLocalMetadata(route);
      unawaited(
        _hydrateWatchMetadataAndRecordHistory(
          route,
          nonce: nonce,
          title: _resolvedTitle,
          channelName: _resolvedChannelName,
          channelId: _resolvedChannelId ?? twitchMeta.channelId,
          thumbnailUrl: _resolvedThumbnailUrl,
          instanceHost: 'twitch.tv',
          description: _resolvedDescription,
          tags: _resolvedTags,
        ).then((_) {
          if (mounted && nonce == _loadNonce) setState(() {});
        }).catchError((_) {}),
      );
      return;
    }

    if (route.platform == VideoPlatform.directStream) {
      setState(() => _resolvedStreamUrl = route.originalUrl);
      await _hydrateWatchMetadataAndRecordHistory(
        route,
        nonce: nonce,
        title: _resolvedTitle,
        channelName: _resolvedChannelName,
        channelId: _resolvedChannelId,
        thumbnailUrl: _resolvedThumbnailUrl,
        description: _resolvedDescription,
        tags: _resolvedTags,
        fetchRemoteIfIncomplete: false,
      );
      if (mounted && nonce == _loadNonce) setState(() {});
      return;
    }

    if (route.platform == VideoPlatform.peertube) {
      await _resolvePeerTubeStream(route, nonce);
      return;
    }

    if (isArchiveOrg) {
      await _resolveArchiveOrg(route, nonce);
      return;
    }
  }

  Future<void> _resolveArchiveOrg(ParsedVideoRoute route, int nonce) async {
    final uri = Uri.tryParse(route.originalUrl);
    final identifier = (uri != null && uri.pathSegments.length >= 2)
        ? uri.pathSegments[1].trim()
        : '';

    if (identifier.isEmpty) {
      if (!mounted || nonce != _loadNonce) return;
      setState(() {
        _isResolving = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Invalid Internet Archive link format. Tap Open in Browser to view externally.';
      });
      return;
    }

    final fallbackEmbedUrl =
        'https://archive.org/embed/${Uri.encodeComponent(identifier)}'
        '${_startAtSeconds > 0 ? '?start=$_startAtSeconds' : ''}';
    final thumbUrl = 'https://archive.org/services/img/$identifier';
    String title = _resolvedTitle ?? identifier;
    String? creatorRaw = _resolvedChannelId;
    String creator = _resolvedChannelName ?? 'Internet Archive';
    String? description = _resolvedDescription;
    List<String> tags = _resolvedTags;

    try {
      final metaUri = Uri.https('archive.org', '/metadata/$identifier');
      final res = await http.get(
        metaUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 30));

      if (!mounted || nonce != _loadNonce) return;

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final metadata = data['metadata'] as Map<String, dynamic>?;
        title = _firstMetadataString(metadata?['title']) ?? title;
        creatorRaw = _firstMetadataString(metadata?['creator']) ?? creatorRaw;
        creator = creatorRaw ?? creator;
        description =
            _firstMetadataString(metadata?['description']) ?? description;
        final parsedTags = _parseMetadataStringList(metadata?['subject']);
        if (parsedTags.isNotEmpty) tags = parsedTags;

        final files = data['files'] as List<dynamic>? ?? const [];
        String? mp4File;
        for (final entry in files) {
          if (entry is! Map<String, dynamic>) continue;
          if (entry['private']?.toString().toLowerCase() == 'true') continue;
          final name = entry['name']?.toString() ?? '';
          final lower = name.toLowerCase();
          // Prefer the copy Archive makes for streaming (.ia.mp4): it starts
          // sooner than the original upload.
          if (lower.endsWith('.ia.mp4')) {
            mp4File = name;
            break;
          }
          if (lower.endsWith('.mp4')) mp4File ??= name;
        }

        if (mp4File != null && mp4File.isNotEmpty) {
          final encodedFile = mp4File
              .split('/')
              .map(Uri.encodeComponent)
              .join('/');
          final streamUrl =
              'https://archive.org/download/$identifier/$encodedFile';

          setState(() {
            _isResolving = false;
            _resolvedStreamUrl = streamUrl;
            _archiveEmbedUrl = null;
            _pendingFallbackArchiveEmbedUrl = fallbackEmbedUrl;
          });
          await _hydrateWatchMetadataAndRecordHistory(
            ParsedVideoRoute(
              platform: VideoPlatform.directStream,
              originalUrl: route.originalUrl,
              videoId: identifier,
              instanceHost: 'archive.org',
            ),
            nonce: nonce,
            title: title,
            channelName: creator,
            channelId: creatorRaw,
            thumbnailUrl: thumbUrl,
            instanceHost: 'archive.org',
            description: description,
            tags: tags,
            fetchRemoteIfIncomplete: false,
          );
          if (mounted && nonce == _loadNonce) setState(() {});
          return;
        }
      }
    } catch (_) {}

    if (!mounted || nonce != _loadNonce) return;

    // Fallback: embed https://archive.org/embed/<id> in an isolated WebView
    // whenever direct .mp4 metadata resolution fails, finds no .mp4, or times out.
    setState(() {
      _isResolving = false;
      _resolvedStreamUrl = null;
      _pendingFallbackArchiveEmbedUrl = null;
      _archiveEmbedUrl = fallbackEmbedUrl;
    });
    await _hydrateWatchMetadataAndRecordHistory(
      ParsedVideoRoute(
        platform: VideoPlatform.directStream,
        originalUrl: route.originalUrl,
        videoId: identifier,
        instanceHost: 'archive.org',
      ),
      nonce: nonce,
      title: title,
      channelName: creator,
      channelId: creatorRaw,
      thumbnailUrl: thumbUrl,
      instanceHost: 'archive.org',
      description: description,
      tags: tags,
      fetchRemoteIfIncomplete: false,
    );
    if (mounted && nonce == _loadNonce) setState(() {});
  }

  Future<void> _resolvePeerTubeStream(ParsedVideoRoute route, int nonce) async {
    final uri = Uri.tryParse(route.originalUrl);
    final videoId = route.videoId.trim();
    final instanceHost = (route.instanceHost ?? uri?.host ?? '').trim();

    if (videoId.isEmpty || instanceHost.isEmpty) {
      if (!mounted || nonce != _loadNonce) return;
      setState(() {
        _isResolving = false;
        _restrictionUrl = route.originalUrl;
        _restrictionMessage =
            'Invalid PeerTube link format. Tap Open in Browser to view externally.';
      });
      return;
    }

    final subtitleParam = _areCaptionsOn
        ? '&subtitle=${resolveCaptionLanguage(widget.library?.captionLanguageOverride)}'
        : '';
    final startParam = _startAtSeconds > 0 ? '&start=${_startAtSeconds}s' : '';
    final fallbackEmbedUrl =
        'https://$instanceHost/videos/embed/${Uri.encodeComponent(videoId)}?autoplay=1&warningTitle=0&peertubeLink=0${kIsWeb ? '&api=1' : ''}$subtitleParam$startParam';

    String? title = _resolvedTitle;
    String? channelName = _resolvedChannelName;
    String? channelId = _resolvedChannelId;
    String? channelHost = _resolvedInstanceHost;
    String? thumbUrl = _resolvedThumbnailUrl;
    String? description = _resolvedDescription;
    List<String> tags = _resolvedTags;
    bool? aiDeclared;

    try {
      final apiUri = Uri.https(instanceHost, '/api/v1/videos/$videoId');
      final res = await http.get(
        apiUri,
        headers: const {
          'User-Agent': _browserUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(const Duration(seconds: 10));

      if (!mounted || nonce != _loadNonce) return;

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        title = data['name']?.toString().trim() ?? title;
        final channelMap = data['channel'] as Map<String, dynamic>?;
        final accountMap = data['account'] as Map<String, dynamic>?;
        channelName = (channelMap?['displayName'] ??
                accountMap?['displayName'] ??
                channelMap?['name'])
            ?.toString()
            .trim() ??
            channelName;
        channelId =
            (channelMap?['name'] ?? channelMap?['uuid'])?.toString().trim() ??
                channelId;
        channelHost =
            (channelMap?['host'] ?? accountMap?['host'] ?? instanceHost)
                .toString()
                .trim();
        final rawThumb =
            (data['thumbnailPath'] ?? data['previewPath'])?.toString().trim();
        thumbUrl = (rawThumb != null && rawThumb.isNotEmpty)
            ? (rawThumb.startsWith('http')
                ? rawThumb
                : 'https://$instanceHost$rawThumb')
            : thumbUrl;
        description =
            (data['description'] ?? data['truncatedDescription'])
                    ?.toString()
                    .trim() ??
                description;
        final parsedTags = _parseMetadataStringList(data['tags']);
        if (parsedTags.isNotEmpty) tags = parsedTags;
        aiDeclared = AiContentDetector.declaration(data);

        String? streamUrl;

        final streamingPlaylists =
            data['streamingPlaylists'] as List<dynamic>? ?? const [];
        if (streamingPlaylists.isNotEmpty) {
          final first = streamingPlaylists.first;
          if (first is Map<String, dynamic>) {
            streamUrl = first['playlistUrl']?.toString().trim();
            if (streamUrl == null || streamUrl.isEmpty) {
              final nestedFiles = first['files'] as List<dynamic>? ?? const [];
              if (nestedFiles.isNotEmpty &&
                  nestedFiles.first is Map<String, dynamic>) {
                streamUrl =
                    (nestedFiles.first as Map<String, dynamic>)['fileUrl']
                        ?.toString()
                        .trim();
              }
            }
          }
        }

        if (streamUrl == null || streamUrl.isEmpty) {
          final files = data['files'] as List<dynamic>? ?? const [];
          if (files.isNotEmpty && files.first is Map<String, dynamic>) {
            streamUrl = (files.first as Map<String, dynamic>)['fileUrl']
                ?.toString()
                .trim();
          }
        }

        if (streamUrl != null && streamUrl.isNotEmpty) {
          setState(() {
            _isResolving = false;
            _resolvedStreamUrl = streamUrl;
            _peerTubeEmbedUrl = null;
            _pendingFallbackPeerTubeEmbedUrl = fallbackEmbedUrl;
          });
          await _hydrateWatchMetadataAndRecordHistory(
            route,
            nonce: nonce,
            title: title,
            channelName: channelName,
            channelId: channelId,
            thumbnailUrl: thumbUrl,
            instanceHost: channelHost.isNotEmpty
                ? channelHost
                : instanceHost,
            description: description,
            tags: tags,
            aiDeclared: aiDeclared,
            fetchRemoteIfIncomplete: false,
          );
          if (mounted && nonce == _loadNonce) setState(() {});
          return;
        }
      }
    } catch (_) {}

    if (!mounted || nonce != _loadNonce) return;

    // Fallback: embed https://<instanceHost>/videos/embed/<videoId> in an
    // isolated WebView before showing PlaybackRestrictionOverlay.
    setState(() {
      _isResolving = false;
      _resolvedStreamUrl = null;
      _pendingFallbackPeerTubeEmbedUrl = null;
      _peerTubeEmbedUrl = fallbackEmbedUrl;
    });
    await _hydrateWatchMetadataAndRecordHistory(
      route,
      nonce: nonce,
      title: title,
      channelName: channelName,
      channelId: channelId,
      thumbnailUrl: thumbUrl,
      instanceHost: (channelHost != null && channelHost.isNotEmpty)
          ? channelHost
          : instanceHost,
      description: description,
      tags: tags,
      aiDeclared: aiDeclared,
      fetchRemoteIfIncomplete: false,
    );
    if (mounted && nonce == _loadNonce) setState(() {});
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    setState(() {
      _urlController.text = text;
      if (text != _loadedUrl) {
        _isPlaying = false;
      }
    });
  }

  Widget _buildThumbnailPreviewStage(ParsedVideoRoute route) {
    final thumbUrl =
        (_resolvedThumbnailUrl?.trim().isNotEmpty ?? false)
            ? _resolvedThumbnailUrl!.trim()
            : (_defaultThumbnailForRoute(route) ?? '');
    final title = (_resolvedTitle?.trim().isNotEmpty ?? false)
        ? _resolvedTitle!.trim()
        : (route.videoId.isNotEmpty
            ? '${_platformLabel(route.platform)} • ${route.videoId}'
            : route.originalUrl);
    final channel = _resolvedChannelName?.trim() ?? '';
    final platformBadge = _isArchiveOrgDetailsUrl(route.originalUrl)
        ? 'ARCHIVE'
        : _platformLabel(route.platform);

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(color: Color(0xFF000000)),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
          UsherNetworkThumbnail(
            thumbnailUrl: thumbUrl,
            originalUrl: route.originalUrl,
            fit: _videoBoxFit,
            placeholder: Container(
              color: const Color(0xFF000000),
              alignment: Alignment.center,
              child: const Icon(
                Icons.ondemand_video_rounded,
                color: Colors.white30,
                size: 48,
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.15),
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.85),
                  ],
                  stops: const [0.0, 0.45, 1.0],
                ),
              ),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 10,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.amber.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        platformBadge,
                        style: const TextStyle(
                          color: Colors.black,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                    if (channel.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          channel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAiDisclosureBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: AnimatedBuilder(
        animation: _aiPulseAnimation,
        builder: (context, child) {
          final pulse = _isAiPillPulsing ? _aiPulseAnimation.value : 0.0;
          final bgAlpha = 0.14 + (pulse * 0.22);
          final borderAlpha = 0.72 + (pulse * 0.28);
          final glowAlpha = _isAiPillPulsing ? (0.12 + pulse * 0.36) : 0.0;

          return Align(
            alignment: Alignment.centerLeft,
            child: InkWell(
              onTap: () => showAiReason(context, _aiReason!),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.amber.withValues(alpha: bgAlpha),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.amber.withValues(alpha: borderAlpha),
                    width: 1.1,
                  ),
                  boxShadow: glowAlpha > 0
                      ? [
                          BoxShadow(
                            color: Colors.amber.withValues(alpha: glowAlpha),
                            blurRadius: 10 + (pulse * 6),
                            spreadRadius: 0.5 + (pulse * 1.2),
                          ),
                        ]
                      : null,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      AiContentDetector.badgeLabel,
                      style: TextStyle(
                        color: Colors.amber,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                    SizedBox(width: 8),
                    Text(
                      '•',
                      style: TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 12,
                      ),
                    ),
                    SizedBox(width: 8),
                    Text(
                      'Why?',
                      style: TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.underline,
                        decorationColor: Colors.amberAccent,
                      ),
                    ),
                    SizedBox(width: 3),
                    Icon(
                      Icons.open_in_new_rounded,
                      color: Colors.amberAccent,
                      size: 13,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSlowStartNotice() {
    final notice = Container(
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: const Color(0xE61F1B12),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
      ),
      // Shrinks on narrow screens, so each sentence stays on one line.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _slowStartMessage,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.amber, fontSize: 12.5),
            ),
            if (_isArchiveFilm && !PipController.instance.isInPipMode.value)
              TextButton(
                onPressed: () => PlaybackRestrictionOverlay.openExternalUrl(
                  context,
                  ArchivePatience.pageFor(_activeRoute!.originalUrl),
                ),
                child: const Text(
                  'Open in Browser',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12.5,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return Align(
      alignment: Alignment.topCenter,
      child: _isArchiveFilm ? notice : IgnorePointer(child: notice),
    );
  }

  Widget _buildPlayerStage() {
    final nonce = _loadNonce;
    void onProgress(PlaybackProgress progress) =>
        _handlePlaybackProgress(nonce, progress);

    if (_restrictionUrl != null) {
      return PlaybackRestrictionOverlay(
        externalUrl: _restrictionUrl!,
        title: _restrictionTitle ?? PlaybackRestrictionOverlay.defaultTitle,
        message: _restrictionMessage ??
            'This video could not start inside Usher. Tap Open in Browser to watch externally.',
        onRetry: _isUnsupportedLink
            ? null
            : () => _loadUrl(_restrictionUrl!, startAt: _startAtSeconds),
        onDismiss: () {
          _loadNonce++;
          _clearBrowserAddress();
          setState(() {
            _startAtSeconds = 0;
            _lastProgress = null;
            _lastKnownPosition = null;
            _restrictionTitle = null;
            _restrictionUrl = null;
            _restrictionMessage = null;
            _isUnsupportedLink = false;
            _activeRoute = null;
            _loadedUrl = '';
            _isPlaying = false;
            _isBoostedCurrentVideo = false;
            _resolvedStreamUrl = null;
            _peerTubeEmbedUrl = null;
            _archiveEmbedUrl = null;
            _pendingFallbackPeerTubeEmbedUrl = null;
            _pendingFallbackArchiveEmbedUrl = null;
            _aiReason = null;
            _stopAiPillPulse();
          });
        },
      );
    }

    if (_isResolving) {
      return Container(
        color: const Color(0xFF000000),
        alignment: Alignment.center,
        child: const CircularProgressIndicator(color: Colors.amber),
      );
    }

    final route = _activeRoute;
    if (route == null) {
      return Container(
        color: const Color(0xFF000000),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: const Text(
          'Paste any YouTube, PeerTube, Odysee, Twitch, Internet Archive, or direct stream URL below.',
          textAlign: TextAlign.justify,
          style: TextStyle(
            color: Colors.white70,
            fontSize: 13.5,
            height: 1.35,
          ),
        ),
      );
    }

    if (!_isPlaying) {
      return _buildThumbnailPreviewStage(route);
    }

    if (route.platform == VideoPlatform.youtube && route.videoId.isNotEmpty) {
      return PrivacyYtPlayer(
        key: _ytPlayerKey,
        videoId: route.videoId,
        fit: _fitMode,
        autoCaptions: _areCaptionsOn,
        captionLanguage: widget.library?.captionLanguageOverride,
        startAtSeconds: _startAtSeconds,
        onPlaybackProgress: onProgress,
        remote: _remote,
      );
    }

    if (route.platform == VideoPlatform.odysee &&
        (route.claimName?.isNotEmpty ?? false) &&
        (route.claimId?.isNotEmpty ?? false)) {
      return PrivacyOdyseePlayer(
        key: ValueKey('odysee_${route.claimName}_${route.claimId}_$_loadNonce'),
        claimName: route.claimName!,
        claimId: route.claimId!,
        originalUrl: route.originalUrl,
        fit: _fitMode,
        onPlaybackProgress: onProgress,
      );
    }

    if (route.platform == VideoPlatform.twitch && route.videoId.isNotEmpty) {
      if (_isTwitchDisabledForActiveRoute) {
        return Container(
          width: double.infinity,
          height: double.infinity,
          color: const Color(0xFF000000),
          alignment: Alignment.center,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.tv_off_rounded,
                  color: Colors.amber,
                  size: 30,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Twitch is turned off in Library > Preferences',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Tap below to turn Twitch on and play this link inside Usher.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: () async {
                    await widget.library?.setProviderEnabled('twitch', true);
                    if (!mounted) return;
                    widget.onLibraryChanged?.call();
                    await _loadUrl(route.originalUrl);
                  },
                  icon: const Icon(Icons.power_settings_new_rounded, size: 17),
                  label: const Text(
                    'Turn Twitch On',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }

      return PrivacyTwitchPlayer(
        key: ValueKey(
          'twitch_${(route.twitchType ?? TwitchRouteType.channel).name}_${route.videoId}_$_loadNonce',
        ),
        routeType: route.twitchType ?? TwitchRouteType.channel,
        mediaId: route.videoId,
        originalUrl: route.originalUrl,
        fit: _fitMode,
        onPlaybackProgress: onProgress,
      );
    }

    if (_resolvedStreamUrl != null && _resolvedStreamUrl!.isNotEmpty) {
      VoidCallback? fallbackHandler;
      if (_pendingFallbackPeerTubeEmbedUrl != null) {
        final embed = _pendingFallbackPeerTubeEmbedUrl!;
        fallbackHandler = () {
          if (!mounted) return;
          setState(() {
            _resolvedStreamUrl = null;
            _pendingFallbackPeerTubeEmbedUrl = null;
            _peerTubeEmbedUrl = embed;
          });
        };
      } else if (_pendingFallbackArchiveEmbedUrl != null) {
        final embed = _pendingFallbackArchiveEmbedUrl!;
        fallbackHandler = () {
          if (!mounted) return;
          setState(() {
            _resolvedStreamUrl = null;
            _pendingFallbackArchiveEmbedUrl = null;
            _archiveEmbedUrl = embed;
          });
        };
      }

      return NativeStreamPlayer(
        key: ValueKey('native_${_resolvedStreamUrl}_$_loadNonce'),
        streamUrl: _resolvedStreamUrl!,
        // The video's own page, needed to look up its captions when the Feed
        // plays the stream URL directly.
        originalUrl: _loadedSeedItem?.originalUrl ?? route.originalUrl,
        onFallbackRequested: fallbackHandler,
        fit: _fitMode,
        autoCaptions: _areCaptionsOn,
        startAtSeconds: _startAtSeconds,
        onCaptionsMissing: () => _handleCaptionsMissing(nonce),
        captionLanguage: widget.library?.captionLanguageOverride,
        onPlaybackProgress: onProgress,
        remote: _remote,
      );
    }

    if (_peerTubeEmbedUrl != null && _peerTubeEmbedUrl!.isNotEmpty) {
      final host =
          route.instanceHost ?? Uri.tryParse(route.originalUrl)?.host ?? '';
      return _IsolatedPeerTubeEmbedPlayer(
        key: ValueKey('pt_embed_${_peerTubeEmbedUrl}_$_loadNonce'),
        embedUrl: _peerTubeEmbedUrl!,
        originalUrl: route.originalUrl,
        instanceHost: host,
        fit: _fitMode,
        captionsOn: _areCaptionsOn,
        captionLanguage: widget.library?.captionLanguageOverride,
        onPlaybackProgress: onProgress,
        remote: _remote,
      );
    }

    if (_archiveEmbedUrl != null && _archiveEmbedUrl!.isNotEmpty) {
      return _IsolatedArchiveEmbedPlayer(
        key: ValueKey('ia_embed_${_archiveEmbedUrl}_$_loadNonce'),
        embedUrl: _archiveEmbedUrl!,
        originalUrl: route.originalUrl,
        onStartOver: () => _loadUrl(
          route.originalUrl,
          seedItem: _loadedSeedItem,
          startAt: _startAtSeconds,
        ),
        fit: _fitMode,
        captionsOn: _areCaptionsOn,
        captionLanguage: widget.library?.captionLanguageOverride,
        onPlaybackProgress: onProgress,
      );
    }

    // Never leave a blank black screen when an active route failed to resolve.
    return PlaybackRestrictionOverlay(
      externalUrl: route.originalUrl,
      title: PlaybackRestrictionOverlay.defaultTitle,
      message:
          'This provider blocked or failed embedded playback inside Usher. Tap Open in Browser to watch externally.',
      onRetry: () => _loadUrl(route.originalUrl),
    );
  }

  void _syncSystemUiMode(bool immersive) {
    if (kIsWeb) return;
    if (!widget.isActiveTab) {
      _isImmersiveUi = null;
      return;
    }
    if (_isImmersiveUi == immersive) return;
    _isImmersiveUi = immersive;
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void dispose() {
    unawaited(_saveLastPlace());
    _browserFullscreenSub?.cancel();
    _pageListener.dispose();
    _slowStartTimer?.cancel();
    _stallWatch.dispose();
    _screenAwake.release();
    _orientationUnlockTimer?.cancel();
    PipController.instance.isInPipMode.removeListener(_onPipModeChanged);
    PipController.instance.setAutoPipEnabled(false);
    _aiPulseStopTimer?.cancel();
    _aiPulseController.dispose();
    if (!kIsWeb && _isImmersiveUi == true) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _urlController.dispose();
    super.dispose();
  }

  bool get _isYouTubeRoute => _activeRoute?.platform == VideoPlatform.youtube;

  bool get _areCaptionsOn =>
      widget.library?.captionsEnabledFor(youTube: _isYouTubeRoute) ?? true;

  /// Usher has no captions for these sites.
  bool get _canHaveCaptions =>
      _activeRoute?.platform != VideoPlatform.odysee &&
      _activeRoute?.platform != VideoPlatform.twitch &&
      !_areCaptionsOnlyInSitePlayer;

  /// A web page cannot reach the captions of the Internet Archive's own player,
  /// so there only that player's CC button works.
  bool get _areCaptionsOnlyInSitePlayer =>
      kIsWeb && _resolvedStreamUrl == null && _archiveEmbedUrl != null;

  /// The site's own framed player handles captions itself, so only Usher's own
  /// player can know that there are none.
  bool get _hasNoCaptions =>
      _canHaveCaptions &&
      _areCaptionsOn &&
      _areCaptionsMissing &&
      _resolvedStreamUrl != null;

  /// The note comes up by itself once per app start, and on every tap of the
  /// button while the video has no captions.
  static bool _wasMissingCaptionsNoted = false;

  void _handleCaptionsMissing(int nonce) {
    if (!mounted || nonce != _loadNonce) return;
    setState(() => _areCaptionsMissing = true);
    if (!_wasMissingCaptionsNoted) _showNoCaptionsNote();
  }

  void _showNoCaptionsNote() {
    _wasMissingCaptionsNoted = true;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text(
          kIsWeb
              ? 'No captions were found for this video. On a phone, Live '
                  'Caption may help: phone Settings > Accessibility.'
              : "No captions were found for this video. Your phone's Live "
                  'Caption may help.',
        ),
        duration: const Duration(seconds: 8),
        persist: false,
        // A web page is not allowed to open the phone's settings.
        action: kIsWeb
            ? null
            : SnackBarAction(
                label: 'Open settings',
                textColor: Colors.amber,
                onPressed: PlaybackRestrictionOverlay.openAccessibilitySettings,
              ),
      ),
    );
  }

  Future<void> _toggleCaptions() async {
    final library = widget.library;
    if (library == null) return;
    final turnOn = !_areCaptionsOn;
    if (turnOn) _wasMissingCaptionsNoted = false;
    await library.setCaptionsEnabledFor(turnOn, youTube: _isYouTubeRoute);
    if (!mounted) return;
    setState(() => _areCaptionsMissing = false);
    widget.onLibraryChanged?.call();
  }

  Widget _buildCaptionsButton({bool compact = false}) {
    final hasNone = _hasNoCaptions;
    final isOn = _areCaptionsOn && _canHaveCaptions && !hasNone;
    return Tooltip(
      message: !_canHaveCaptions
          ? (_areCaptionsOnlyInSitePlayer
              ? 'Use the CC button inside the video'
              : 'No captions for this site')
          : hasNone
              ? 'No captions found for this video'
              : (isOn
                  ? 'Captions on. Tap to turn off'
                  : 'Captions off. Tap to turn on'),
      child: SizedBox(
        height: compact ? 38 : 46,
        width: compact ? 40 : 44,
        child: OutlinedButton(
          onPressed: !_canHaveCaptions
              ? null
              : (hasNone ? _showNoCaptionsNote : _toggleCaptions),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: isOn
                ? Colors.amber.withValues(alpha: 0.16)
                : const Color(0xFF141414),
            side: BorderSide(color: isOn ? Colors.amber : Colors.white24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Badge(
            isLabelVisible: hasNone,
            smallSize: 7,
            backgroundColor: Colors.amber,
            child: Icon(
              isOn || hasNone
                  ? Icons.closed_caption_rounded
                  : Icons.closed_caption_disabled_rounded,
              color: isOn
                  ? Colors.amber
                  : (_canHaveCaptions ? Colors.white70 : Colors.white24),
              size: compact ? 19 : 21,
            ),
          ),
        ),
      ),
    );
  }

  /// With no room for the word, the icon alone, as wide as the bookmark above.
  Widget _buildShareButton({required bool showLabel}) {
    final style = OutlinedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: showLabel
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
          : EdgeInsets.zero,
      minimumSize: showLabel ? null : const Size(44, 40),
      side: const BorderSide(color: Colors.white24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
    );
    if (!showLabel) {
      return Tooltip(
        message: 'Share',
        child: SizedBox(
          width: 44,
          child: OutlinedButton(
            onPressed: _shareCurrentVideo,
            style: style,
            child: const Icon(
              Icons.share_rounded,
              color: Colors.amber,
              size: 17,
            ),
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: _shareCurrentVideo,
      icon: const Icon(Icons.share_rounded, color: Colors.amber, size: 15),
      label: const Text(
        'Share',
        style: TextStyle(
          color: Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
      style: style,
    );
  }

  Widget _buildFitFillButton({bool compact = false}) {
    final tooltip = switch (_fitMode) {
      FitMode.fit => 'Fit mode — switch to Zoom',
      FitMode.zoom => 'Zoom mode — switch to Fill',
      FitMode.fill => 'Fill mode — switch to Fit (black bars)',
    };
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        height: compact ? 38 : 46,
        width: compact ? 40 : 44,
        child: OutlinedButton(
          onPressed: _toggleFitMode,
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: _fitMode == FitMode.fit
                ? const Color(0xFF141414)
                : Colors.amber.withValues(alpha: 0.16),
            side: BorderSide(
              color: _fitMode == FitMode.fit ? Colors.white24 : Colors.amber,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Icon(
            switch (_fitMode) {
              FitMode.fit => Icons.fit_screen,
              FitMode.zoom => Icons.zoom_in,
              FitMode.fill => Icons.crop_free,
            },
            color: _fitMode == FitMode.fit ? Colors.white70 : Colors.amber,
            size: compact ? 19 : 21,
          ),
        ),
      ),
    );
  }

  Widget _buildExpandShrinkButton({bool compact = false}) {
    final tooltip = _isExpandedStage ? 'Shrink player' : 'Expand player';
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        height: compact ? 38 : 46,
        width: compact ? 40 : 44,
        child: OutlinedButton(
          onPressed: _toggleExpandedStage,
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.zero,
            backgroundColor: _isExpandedStage
                ? Colors.amber.withValues(alpha: 0.16)
                : const Color(0xFF141414),
            side: BorderSide(
              color: _isExpandedStage ? Colors.amber : Colors.white24,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: Icon(
            _isExpandedStage ? Icons.close_fullscreen : Icons.open_in_full,
            color: _isExpandedStage ? Colors.amber : Colors.white70,
            size: compact ? 19 : 20,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final orientation = MediaQuery.orientationOf(context);
    final isInPipMode = PipController.instance.isInPipMode.value;
    final isLandscapeFullscreen = !kIsWeb &&
        widget.isActiveTab &&
        orientation == Orientation.landscape;
    final isStageOnly = isLandscapeFullscreen || isInPipMode;
    final isExpanded = !isStageOnly && _isExpandedStage;
    if (!_isPlaying) _screenAwake.release();
    _syncSystemUiMode(isLandscapeFullscreen && !isInPipMode);
    _syncSmallWindow();

    final currentText = _urlController.text.trim();
    final isLoaded = _activeRoute != null &&
        _restrictionUrl == null &&
        _loadedUrl.isNotEmpty &&
        currentText == _loadedUrl;
    final showPlayLabel = isLoaded &&
        !(_activeRoute?.platform == VideoPlatform.odysee &&
            (kIsWeb || _isPlaying));
    final showsPause = isLoaded && _showsPause;
    final primaryLabel =
        showsPause ? 'Pause' : (showPlayLabel ? 'Play' : 'Load');
    final primaryIcon = showsPause
        ? Icons.pause_rounded
        : (showPlayLabel ? Icons.play_arrow_rounded : Icons.download_rounded);
    final parsedCurrent =
        currentText.isNotEmpty ? PlayerRouter.parseUrl(currentText) : null;
    final checkUrl = parsedCurrent?.originalUrl ?? '';
    final isBookmarked = widget.library != null &&
        checkUrl.isNotEmpty &&
        widget.library!.isBookmarked(checkUrl);

    final activePlatform = parsedCurrent != null
        ? (_isArchiveOrgDetailsUrl(parsedCurrent.originalUrl)
            ? VideoPlatform.directStream
            : parsedCurrent.platform)
        : VideoPlatform.unknown;
    final isFavoriteChannel = widget.library != null &&
        currentText.isNotEmpty &&
        widget.library!.isFavoriteChannel(
          platform: activePlatform,
          channelId: _resolvedChannelId,
          channelName: _resolvedChannelName,
          instanceHost: _resolvedInstanceHost ?? parsedCurrent?.instanceHost,
        );

    return PopScope(
      canPop: !(widget.isActiveTab &&
          ((isLandscapeFullscreen && !isInPipMode) || isExpanded)),
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (widget.isActiveTab && isExpanded) {
          _toggleExpandedStage();
          return;
        }
        if (widget.isActiveTab && isLandscapeFullscreen && !isInPipMode) {
          _exitLandscapeFullscreenFallback();
        }
      },
      child: Scaffold(
        backgroundColor: (isStageOnly || isExpanded)
            ? const Color(0xFF000000)
            : const Color(0xFF121212),
        resizeToAvoidBottomInset: !(isStageOnly || isExpanded),
        appBar: (isStageOnly || isExpanded)
            ? null
            : AppBar(
                title: const Text('Usher'),
                flexibleSpace: const WebEditionLabel(),
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                elevation: 0,
                actions: [
                  if (_isPipSupported && _hasActivePlayback)
                    IconButton(
                      tooltip: 'Picture-in-Picture',
                      icon: const Icon(
                        Icons.picture_in_picture_alt_rounded,
                        color: Colors.amber,
                      ),
                      onPressed: _triggerPip,
                    ),
                  const InfoButton(),
                  const WebFullTabCloseButton(),
                ],
              ),
        body: LayoutBuilder(
          builder: (context, constraints) {
            // In real full screen the video takes the place of the buttons.
            final bool hideExpandedBar = isExpanded && _isBrowserFullscreen;
            final double expandedBarHeight = hideExpandedBar ? 0.0 : 54.0;
            final double maxStageHeight = (kIsWeb && constraints.maxWidth > 600)
                ? (constraints.maxHeight * 0.62)
                : constraints.maxHeight;
            final double stageHeight = isStageOnly
                ? constraints.maxHeight
                : (isExpanded
                    ? (constraints.maxHeight - expandedBarHeight)
                        .clamp(0.0, constraints.maxHeight)
                    : (constraints.maxWidth * 9 / 16).clamp(
                        0.0,
                        maxStageHeight,
                      ));
            final bool showBookmarkLabel = constraints.maxWidth >= 480;

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  width: constraints.maxWidth,
                  height: stageHeight,
                  decoration: const BoxDecoration(color: Color(0xFF000000)),
                  clipBehavior: Clip.hardEdge,
                  child: NotificationListener<PlaybackBlockedNotification>(
                    onNotification: (_) {
                      _endSlowStart();
                      _screenAwake.release();
                      return true;
                    },
                    child:
                        NotificationListener<PlaybackKeepWaitingNotification>(
                      onNotification: (_) {
                        _screenAwake.videoIsPlaying();
                        setState(() => _isSlowStart = true);
                        return true;
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _buildPlayerStage(),
                          if ((_isSlowStart || _isStalled) && _isPlaying)
                            _buildSlowStartNotice(),
                        ],
                      ),
                    ),
                  ),
                ),
                if (isExpanded && !hideExpandedBar)
                  Container(
                    height: expandedBarHeight,
                    color: const Color(0xFF000000),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        // The button shrinks when the icons need the room.
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: ElevatedButton.icon(
                                onPressed: _handlePrimaryAction,
                                icon: Icon(
                                  primaryIcon,
                                  color: Colors.black,
                                  size: 19,
                                ),
                                label: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    primaryLabel,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.amber,
                                  foregroundColor: Colors.black,
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                              ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (widget.library != null &&
                            constraints.maxWidth >= 400) ...[
                          _buildCaptionsButton(compact: true),
                          const SizedBox(width: 6),
                        ],
                        _buildFitFillButton(compact: true),
                        const SizedBox(width: 6),
                        _buildExpandShrinkButton(compact: true),
                        const SizedBox(width: 6),
                        if (widget.library != null) ...[
                          Tooltip(
                            message: isFavoriteChannel
                                ? 'Unstar Favorite Channel'
                                : 'Favorite Channel',
                            child: SizedBox(
                              height: 38,
                              width: 40,
                              child: OutlinedButton(
                                onPressed: (currentText.isEmpty ||
                                        _isTogglingFavorite)
                                    ? null
                                    : _toggleFavoriteChannel,
                                style: OutlinedButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  backgroundColor: isFavoriteChannel
                                      ? Colors.amber.withValues(alpha: 0.14)
                                      : const Color(0xFF141414),
                                  side: BorderSide(
                                    color: isFavoriteChannel
                                        ? Colors.amber
                                        : Colors.white24,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: _isTogglingFavorite
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.amber,
                                        ),
                                      )
                                    : Icon(
                                        isFavoriteChannel
                                            ? Icons.star_rounded
                                            : Icons.star_border_rounded,
                                        color: isFavoriteChannel
                                            ? Colors.amber
                                            : Colors.white70,
                                        size: 20,
                                      ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Tooltip(
                            message: isBookmarked
                                ? 'Remove bookmark'
                                : 'Save bookmark',
                            child: SizedBox(
                              height: 38,
                              width: 40,
                              child: OutlinedButton(
                                onPressed: currentText.isEmpty
                                    ? null
                                    : _toggleBookmark,
                                style: OutlinedButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  backgroundColor: isBookmarked
                                      ? Colors.amber.withValues(alpha: 0.14)
                                      : const Color(0xFF141414),
                                  side: BorderSide(
                                    color: isBookmarked
                                        ? Colors.amber
                                        : Colors.white24,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                child: Icon(
                                  isBookmarked
                                      ? Icons.bookmark
                                      : Icons.bookmark_border,
                                  color: isBookmarked
                                      ? Colors.amber
                                      : Colors.white70,
                                  size: 19,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (!isStageOnly && !isExpanded && _aiReason != null)
                  _buildAiDisclosureBar(),
                if (!isStageOnly && !isExpanded)
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: _urlController,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                            ),
                            decoration: InputDecoration(
                              hintText: 'Paste video URL here...',
                              hintStyle: const TextStyle(color: Colors.white38),
                              filled: true,
                              fillColor: const Color(0xFF1E1E1E),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide.none,
                              ),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Paste link',
                                    icon: const Icon(
                                      Icons.content_paste,
                                      color: Colors.amber,
                                      size: 19,
                                    ),
                                    onPressed: _pasteFromClipboard,
                                  ),
                                  if (_urlController.text.isNotEmpty)
                                    IconButton(
                                      tooltip: 'Clear',
                                      icon: const Icon(
                                        Icons.close,
                                        color: Colors.white54,
                                        size: 19,
                                      ),
                                      onPressed: _closeVideo,
                                    ),
                                ],
                              ),
                            ),
                            onChanged: (value) {
                              final trimmed = value.trim();
                              setState(() {
                                if (trimmed != _loadedUrl) {
                                  _isPlaying = false;
                                }
                              });
                            },
                            onSubmitted: (_) => _handlePrimaryAction(),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              // Play keeps to the left and the icons to the
                              // right. Play shrinks when they need the room.
                              Expanded(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: SizedBox(
                                    width:
                                        (constraints.maxWidth / 3).clamp(
                                      0.0,
                                      160.0,
                                    ),
                                    height: 42,
                                    child: ElevatedButton.icon(
                                      onPressed: _handlePrimaryAction,
                                      icon: Icon(
                                        primaryIcon,
                                        color: Colors.black,
                                        size: isLoaded ? 22 : 20,
                                      ),
                                      label: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Text(
                                          primaryLabel,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.amber,
                                        foregroundColor: Colors.black,
                                        minimumSize: const Size(0, 42),
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 10,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(10),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              if (widget.library != null) ...[
                                _buildCaptionsButton(),
                                const SizedBox(width: 6),
                              ],
                              _buildFitFillButton(),
                              const SizedBox(width: 6),
                              _buildExpandShrinkButton(),
                              if (widget.library != null) ...[
                                const SizedBox(width: 6),
                                Tooltip(
                                  message: isFavoriteChannel
                                      ? 'Unstar Favorite Channel'
                                      : 'Favorite Channel',
                                  child: SizedBox(
                                    height: 46,
                                    width: 44,
                                    child: OutlinedButton(
                                      onPressed: (currentText.isEmpty ||
                                              _isTogglingFavorite)
                                          ? null
                                          : _toggleFavoriteChannel,
                                      style: OutlinedButton.styleFrom(
                                        padding: EdgeInsets.zero,
                                        backgroundColor: isFavoriteChannel
                                            ? Colors.amber
                                                .withValues(alpha: 0.14)
                                            : null,
                                        side: BorderSide(
                                          color: isFavoriteChannel
                                              ? Colors.amber
                                              : Colors.white24,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(10),
                                        ),
                                      ),
                                      child: _isTogglingFavorite
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: Colors.amber,
                                              ),
                                            )
                                          : Icon(
                                              isFavoriteChannel
                                                  ? Icons.star_rounded
                                                  : Icons.star_border_rounded,
                                              color: isFavoriteChannel
                                                  ? Colors.amber
                                                  : Colors.white70,
                                              size: 22,
                                            ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                if (showBookmarkLabel)
                                  OutlinedButton.icon(
                                    onPressed: currentText.isEmpty
                                        ? null
                                        : _toggleBookmark,
                                    icon: Icon(
                                      isBookmarked
                                          ? Icons.bookmark
                                          : Icons.bookmark_border,
                                      color: isBookmarked
                                          ? Colors.amber
                                          : Colors.white70,
                                      size: 20,
                                    ),
                                    label: Text(
                                      isBookmarked ? 'Bookmarked' : 'Bookmark',
                                      style: TextStyle(
                                        color: isBookmarked
                                            ? Colors.amber
                                            : Colors.white70,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      side: BorderSide(
                                        color: isBookmarked
                                            ? Colors.amber
                                            : Colors.white24,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 13,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                  )
                                else
                                  Tooltip(
                                    message: isBookmarked
                                        ? 'Remove bookmark'
                                        : 'Save bookmark',
                                    child: SizedBox(
                                      height: 46,
                                      width: 44,
                                      child: OutlinedButton(
                                        onPressed: currentText.isEmpty
                                            ? null
                                            : _toggleBookmark,
                                        style: OutlinedButton.styleFrom(
                                          padding: EdgeInsets.zero,
                                          backgroundColor: isBookmarked
                                              ? Colors.amber
                                                  .withValues(alpha: 0.14)
                                              : null,
                                          side: BorderSide(
                                            color: isBookmarked
                                                ? Colors.amber
                                                : Colors.white24,
                                          ),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(10),
                                          ),
                                        ),
                                        child: Icon(
                                          isBookmarked
                                              ? Icons.bookmark
                                              : Icons.bookmark_border,
                                          color: isBookmarked
                                              ? Colors.amber
                                              : Colors.white70,
                                          size: 21,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                          if (widget.library != null && _activeRoute != null) ...[
                            const SizedBox(height: 10),
                            // Always one line: the buttons shrink before one of
                            // them would fall to the next line.
                            Row(
                              children: [
                                Flexible(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    widthFactor: 1,
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      alignment: Alignment.centerLeft,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          OutlinedButton(
                                            onPressed: _handleMoreMyKindCurrentVideo,
                                            style: OutlinedButton.styleFrom(
                                              visualDensity: VisualDensity.compact,
                                              tapTargetSize:
                                                  MaterialTapTargetSize.shrinkWrap,
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 6,
                                              ),
                                              backgroundColor: _isBoostedCurrentVideo
                                                  ? Colors.amber.withValues(alpha: 0.16)
                                                  : Colors.transparent,
                                              side: BorderSide(
                                                color: _isBoostedCurrentVideo
                                                    ? Colors.amber
                                                    : Colors.white24,
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                            ),
                                            child: Text(
                                              '👍 More My Kind',
                                              style: TextStyle(
                                                color: _isBoostedCurrentVideo
                                                    ? Colors.amber
                                                    : Colors.white70,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          OutlinedButton(
                                            onPressed: _handleDontLikeCurrentVideo,
                                            style: OutlinedButton.styleFrom(
                                              visualDensity: VisualDensity.compact,
                                              tapTargetSize:
                                                  MaterialTapTargetSize.shrinkWrap,
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 6,
                                              ),
                                              side: const BorderSide(
                                                color: Colors.white24,
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                            ),
                                            child: const Text(
                                              "👎 Don't Like",
                                              style: TextStyle(
                                                color: Colors.white70,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          OutlinedButton(
                                            onPressed: _handleNotTodayCurrentVideo,
                                            style: OutlinedButton.styleFrom(
                                              visualDensity: VisualDensity.compact,
                                              tapTargetSize:
                                                  MaterialTapTargetSize.shrinkWrap,
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 10,
                                                vertical: 6,
                                              ),
                                              side: const BorderSide(
                                                color: Colors.white24,
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                            ),
                                            child: const Text(
                                              '👋 Not Today',
                                              style: TextStyle(
                                                color: Colors.white70,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                // Share stays beside the others, on the left.
                                if (_shareUrl != null) ...[
                                  const SizedBox(width: 8),
                                  _buildShareButton(
                                    showLabel: showBookmarkLabel,
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _IsolatedPeerTubeEmbedPlayer extends StatefulWidget {
  final String embedUrl;
  final String originalUrl;
  final String instanceHost;
  final FitMode fit;
  final bool captionsOn;
  final String? captionLanguage;
  final PlaybackProgressCallback? onPlaybackProgress;

  /// Web build: lets the yellow button pause the video and go on.
  final PlaybackRemote? remote;

  const _IsolatedPeerTubeEmbedPlayer({
    super.key,
    required this.embedUrl,
    required this.originalUrl,
    required this.instanceHost,
    this.fit = FitMode.fit,
    this.captionsOn = true,
    this.captionLanguage,
    this.onPlaybackProgress,
    this.remote,
  });

  @override
  State<_IsolatedPeerTubeEmbedPlayer> createState() =>
      _IsolatedPeerTubeEmbedPlayerState();
}

class _IsolatedPeerTubeEmbedPlayerState
    extends State<_IsolatedPeerTubeEmbedPlayer> {
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  WebViewController? _controller;
  WebViewCookieManager? _cookieManager;
  Timer? _loadWatchdog;

  GlobalKey<WebIframeViewState> _webIframeKey =
      GlobalKey<WebIframeViewState>();
  bool _isLoading = true;
  bool _isRestricted = false;
  bool _isPlayerReady = false;
  String _restrictionMessage =
      'This PeerTube instance restricted embedded playback. Tap Open in Browser to watch externally.';

  @override
  void initState() {
    super.initState();
    widget.remote?.attach(this, _obeyButton);
    if (kIsWeb) {
      final uri = Uri.tryParse(widget.embedUrl);
      _isLoading = false;
      if (uri == null || !uri.hasScheme) {
        _isRestricted = true;
        _restrictionMessage =
            'Invalid PeerTube embed URL. Tap Open in Browser to watch externally.';
      }
      return;
    }

    final allowedHost = widget.instanceHost.trim().toLowerCase();

    _cookieManager = WebViewCookieManager();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_chromeMobileUserAgent)
      ..addJavaScriptChannel(
        'UsherPeerTubeBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          _handleBridgeMessage(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            _injectRestrictionDetector();
          },
          onHttpError: (HttpResponseError error) {
            final status = error.response?.statusCode ?? 0;
            final reqUri = error.request?.uri;
            final isEmbedDoc = reqUri == null ||
                reqUri.path.contains('/videos/embed/') ||
                (allowedHost.isNotEmpty &&
                    reqUri.host.toLowerCase() == allowedHost &&
                    !reqUri.path.endsWith('.ico'));
            if (status >= 400 && isEmbedDoc) {
              _triggerRestriction(
                'This PeerTube instance returned HTTP $status for the embedded video. Tap Open in Browser to watch externally.',
              );
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true) {
              _triggerRestriction(
                'Could not load this PeerTube embed inside Usher. Tap Open in Browser to watch externally.',
              );
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            if (request.url == 'about:blank' ||
                (allowedHost.isNotEmpty &&
                    (host == allowedHost || host.endsWith('.$allowedHost')))) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );

    configureAndroidWebView(_controller!);

    _loadEmbed();
  }

  Future<void> _applyMobileFitStyle() async {
    if (kIsWeb || _controller == null) return;
    final fitCss = switch (widget.fit) {
      FitMode.fit =>
          'object-fit: contain !important; transform: none !important; transform-origin: center center !important;',
      FitMode.zoom =>
          'object-fit: contain !important; transform: scale(1.11) !important; transform-origin: center center !important;',
      FitMode.fill =>
          'object-fit: cover !important; transform: none !important; transform-origin: center center !important;',
    };
    final js = '''
      (function() {
        try {
          var style = document.getElementById('usher-fit-style');
          if (!style) {
            style = document.createElement('style');
            style.id = 'usher-fit-style';
            if (document.head) document.head.appendChild(style);
          }
          style.textContent = 'html, body { margin: 0 !important; padding: 0 !important; width: 100% !important; height: 100% !important; background: #000000 !important; overflow: hidden !important; } video { $fitCss background: #000000 !important; }';
        } catch (_) {}
      })();
    ''';
    try {
      await _controller?.runJavaScript(js);
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant _IsolatedPeerTubeEmbedPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.embedUrl != widget.embedUrl) {
      if (kIsWeb) {
        final uri = Uri.tryParse(widget.embedUrl);
        setState(() {
          _isLoading = false;
          _isRestricted = uri == null || !uri.hasScheme;
          _isPlayerReady = false;
          _webIframeKey = GlobalKey<WebIframeViewState>();
        });
      } else {
        _loadEmbed();
      }
    } else if (oldWidget.fit != widget.fit && !kIsWeb) {
      _applyMobileFitStyle();
    }
    if (oldWidget.captionsOn != widget.captionsOn ||
        oldWidget.captionLanguage != widget.captionLanguage) {
      _applyCaptions();
    }
  }

  /// Shows or hides the captions of the site's player while the video plays.
  Future<void> _applyCaptions() async {
    if (kIsWeb) {
      if (!_isPlayerReady) return;
      _sendWebMessage(
        widget.captionsOn
            ? PeerTubeEmbedCaptions.listRequest()
            : PeerTubeEmbedCaptions.selectRequest(null),
      );
      return;
    }
    try {
      await _controller?.runJavaScript(
        PeerTubeEmbedCaptions.pageJs(
          captionsOn: widget.captionsOn,
          language: resolveCaptionLanguage(widget.captionLanguage),
        ),
      );
    } catch (_) {}
  }

  bool _obeyButton(bool play) {
    if (!mounted || _isRestricted || !_isPlayerReady) return false;
    if (!kIsWeb) {
      final controller = _controller;
      if (controller == null) return false;
      unawaited(
        controller.runJavaScript(pageVideoPlayJs(play: play)).catchError((_) {}),
      );
      return true;
    }
    _sendWebMessage(peerTubePlayRequest(play: play));
    return true;
  }

  void _sendWebMessage(String message) {
    final uri = Uri.tryParse(widget.embedUrl);
    if (uri == null || !uri.hasAuthority) return;
    _webIframeKey.currentState?.postMessage(message, targetOrigin: uri.origin);
  }

  /// Web build: the site's player says when it is ready and which captions the
  /// video has.
  void _handleWebMessage(String origin, String data) {
    if (!mounted || origin != Uri.tryParse(widget.embedUrl)?.origin) return;
    final progress = PlaybackProgress.tryParsePeerTubeMessage(data);
    if (progress != null) {
      widget.onPlaybackProgress?.call(progress);
      return;
    }
    final reply = PeerTubeEmbedCaptions.handshakeReply(data);
    if (reply != null) {
      _sendWebMessage(reply);
      return;
    }
    if (PeerTubeEmbedCaptions.isReady(data)) {
      _isPlayerReady = true;
      _applyCaptions();
      return;
    }
    if (!widget.captionsOn) return;
    final track = PeerTubeEmbedCaptions.trackToShow(
      data,
      resolveCaptionLanguage(widget.captionLanguage),
    );
    if (track != null) {
      _sendWebMessage(PeerTubeEmbedCaptions.selectRequest(track));
    }
  }

  void _triggerRestriction(String message) {
    _loadWatchdog?.cancel();
    if (!mounted || _isRestricted) return;
    setState(() {
      _isLoading = false;
      _isRestricted = true;
      _restrictionMessage = message;
    });
  }

  void _startLoadWatchdog() {
    _loadWatchdog?.cancel();
    _loadWatchdog = Timer(const Duration(seconds: 10), () {
      if (!mounted || _isPlayerReady || _isRestricted) return;
      _triggerRestriction(
        'PeerTube embedded playback timed out or was blocked by this instance. Tap Open in Browser to watch externally.',
      );
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';
      if (event == 'ready') {
        _isPlayerReady = true;
        _loadWatchdog?.cancel();
        if (_isLoading) setState(() => _isLoading = false);
        _applyCaptions();
        return;
      }
      if (event == 'progress') {
        widget.onPlaybackProgress?.call(PlaybackProgress.fromBridge(data));
        return;
      }
      if (event == 'restricted') {
        final reason = data['reason']?.toString().trim();
        _triggerRestriction(
          (reason != null && reason.isNotEmpty)
              ? reason
              : 'This PeerTube instance restricted embedded playback. Tap Open in Browser to watch externally.',
        );
      }
    } catch (_) {}
  }

  Future<void> _injectRestrictionDetector() async {
    const js = r'''
      (function() {
        if (window.__usherPtHooked) return;
        window.__usherPtHooked = true;
        var notifiedReady = false;
        function notifyReady() {
          if (notifiedReady || !window.UsherPeerTubeBridge) return;
          notifiedReady = true;
          try {
            window.UsherPeerTubeBridge.postMessage(JSON.stringify({ event: 'ready' }));
          } catch (_) {}
        }
        function notifyRestricted(reason) {
          if (!window.UsherPeerTubeBridge) return;
          try {
            window.UsherPeerTubeBridge.postMessage(JSON.stringify({
              event: 'restricted',
              reason: reason
            }));
          } catch (_) {}
        }
        function scanPeerTubeDom(isFinalCheck) {
          try {
            var errEl = document.querySelector('.vjs-error-display:not(.vjs-hidden), .video-error, .error-page');
            if (errEl && errEl.innerText && errEl.innerText.trim().length > 0) {
              notifyRestricted('This PeerTube video could not play inside Usher. Tap Open in Browser to watch externally.');
              return;
            }
            var text = (document.body && document.body.innerText) ? document.body.innerText.toLowerCase() : '';
            if (text && (
                text.indexOf('video cannot be found') !== -1 ||
                text.indexOf('video not found') !== -1 ||
                text.indexOf('cannot be embedded') !== -1 ||
                text.indexOf('embedding is disabled') !== -1 ||
                text.indexOf('this video is private') !== -1 ||
                text.indexOf('video is not available') !== -1 ||
                text.indexOf('access denied') !== -1 ||
                text.indexOf('403 forbidden') !== -1 ||
                text.indexOf('404 not found') !== -1)) {
              notifyRestricted('This PeerTube video is private, blocked, or unavailable for embedding. Tap Open in Browser to watch externally.');
              return;
            }
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
              var v = videos[i];
              if (!v.__usherBound) {
                v.__usherBound = true;
                v.addEventListener('error', function() {
                  notifyRestricted('PeerTube stream failed inside Usher. Tap Open in Browser to watch externally.');
                });
                v.addEventListener('loadeddata', notifyReady);
                v.addEventListener('playing', notifyReady);
              }
              if (v.readyState >= 1 || (v.videoWidth > 0 && v.videoHeight > 0)) {
                notifyReady();
                return;
              }
            }
            var playerRoot = document.querySelector('video, .video-js');
            if (playerRoot) {
              var rect = playerRoot.getBoundingClientRect();
              if (rect && rect.width > 40 && rect.height > 40) {
                notifyReady();
                return;
              }
            }
            if (isFinalCheck && !notifiedReady) {
              notifyRestricted('PeerTube player failed to load inside Usher. Tap Open in Browser to watch externally.');
            }
          } catch (_) {}
        }
        setTimeout(function() { scanPeerTubeDom(false); }, 1500);
        setTimeout(function() { scanPeerTubeDom(false); }, 4000);
        setTimeout(function() { scanPeerTubeDom(true); }, 7500);
      })();
    ''';
    try {
      await _controller?.runJavaScript(
        mediaProgressHookJs('UsherPeerTubeBridge'),
      );
      await _controller?.runJavaScript(js);
      await _applyMobileFitStyle();
    } catch (_) {}
  }

  Future<void> _clearSession() async {
    if (kIsWeb) return;
    try {
      await _cookieManager?.clearCookies();
      await _controller?.clearCache();
      await _controller?.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _loadEmbed() async {
    if (kIsWeb) {
      final uri = Uri.tryParse(widget.embedUrl);
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRestricted = uri == null || !uri.hasScheme;
          _isPlayerReady = false;
          _webIframeKey = GlobalKey<WebIframeViewState>();
        });
      }
      return;
    }
    _loadWatchdog?.cancel();
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
        _isPlayerReady = false;
      });
    }
    await _clearSession();
    final uri = Uri.tryParse(widget.embedUrl);
    if (uri == null || !uri.hasScheme) {
      _triggerRestriction(
        'Invalid PeerTube embed URL. Tap Open in Browser to watch externally.',
      );
      return;
    }
    _startLoadWatchdog();
    await _controller?.loadRequest(uri);
  }

  @override
  void dispose() {
    widget.remote?.detach(this);
    _loadWatchdog?.cancel();
    _clearSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      final uri = Uri.tryParse(widget.embedUrl);
      final valid = uri != null && uri.hasScheme;
      return Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(color: Color(0xFF000000)),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (valid && !_isRestricted)
              WebIframeView(
                key: _webIframeKey,
                src: widget.embedUrl,
                title: 'PeerTube video player',
                fit: widget.fit,
                onMessage: _handleWebMessage,
              ),
            if (!valid || _isRestricted)
              PlaybackRestrictionOverlay(
                externalUrl: widget.originalUrl,
                title: PlaybackRestrictionOverlay.defaultTitle,
                message: _restrictionMessage,
                onRetry: _loadEmbed,
              ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(color: Color(0xFF000000)),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_controller != null) WebViewWidget(controller: _controller!),
          if (_isLoading && !_isRestricted)
            Container(
              color: const Color(0xFF000000),
              alignment: Alignment.center,
              child: const CircularProgressIndicator(color: Colors.amber),
            ),
          if (_isRestricted)
            PlaybackRestrictionOverlay(
              externalUrl: widget.originalUrl,
              title: PlaybackRestrictionOverlay.defaultTitle,
              message: _restrictionMessage,
              onRetry: _loadEmbed,
            ),
        ],
      ),
    );
  }
}

class _IsolatedArchiveEmbedPlayer extends StatefulWidget {
  final String embedUrl;
  final String originalUrl;
  final FitMode fit;
  final bool captionsOn;
  final String? captionLanguage;
  final PlaybackProgressCallback? onPlaybackProgress;

  /// Retry goes back to the film itself, not to this player that just failed.
  final VoidCallback onStartOver;

  const _IsolatedArchiveEmbedPlayer({
    super.key,
    required this.embedUrl,
    required this.originalUrl,
    required this.onStartOver,
    this.fit = FitMode.fit,
    this.captionsOn = true,
    this.captionLanguage,
    this.onPlaybackProgress,
  });

  @override
  State<_IsolatedArchiveEmbedPlayer> createState() =>
      _IsolatedArchiveEmbedPlayerState();
}

class _IsolatedArchiveEmbedPlayerState
    extends State<_IsolatedArchiveEmbedPlayer> {
  static const String _chromeMobileUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  WebViewController? _controller;
  WebViewCookieManager? _cookieManager;
  Timer? _loadWatchdog;

  int _webReloadNonce = 0;
  bool _isLoading = true;
  bool _isRestricted = false;
  bool _isPlayerReady = false;
  bool _isPageMissing = false;
  String _restrictionTitle = PlaybackRestrictionOverlay.defaultTitle;
  bool get _isTooSlow => _restrictionTitle == ArchivePatience.tooSlowTitle;
  String _restrictionMessage =
      'This Internet Archive item could not play inside Usher (borrow-restricted or unavailable). Tap Open in Browser to view externally.';

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      final uri = Uri.tryParse(widget.embedUrl);
      _isLoading = false;
      if (uri == null || !uri.hasScheme) {
        _isRestricted = true;
        _restrictionMessage =
            'Invalid Internet Archive embed URL. Tap Open in Browser to watch externally.';
      }
      return;
    }

    _cookieManager = WebViewCookieManager();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.black)
      ..setUserAgent(_chromeMobileUserAgent)
      ..addJavaScriptChannel(
        'UsherArchiveBridge',
        onMessageReceived: (JavaScriptMessage msg) {
          _handleBridgeMessage(msg.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            _injectBorrowRestrictionDetector();
          },
          onHttpError: (HttpResponseError error) {
            final status = error.response?.statusCode ?? 0;
            final reqUri = error.request?.uri;
            // Only the player page itself counts. A missing side file (image,
            // subtitle, statistics) must not hide a film that plays.
            final isEmbedDoc = reqUri != null &&
                reqUri.host.toLowerCase().endsWith('archive.org') &&
                reqUri.path.startsWith('/embed/');
            if (status >= 400 && isEmbedDoc) {
              if (status >= 500 || status == 429) {
                _isPageMissing = true;
                _showTooSlow();
              } else {
                _triggerRestriction(
                  'Internet Archive returned HTTP $status for this embedded item. Tap Open in Browser to watch externally.',
                  title: ArchivePatience.isRefusal(status)
                      ? PlaybackRestrictionOverlay.defaultTitle
                      : ArchivePatience.failedTitle,
                );
              }
            }
          },
          onWebResourceError: (WebResourceError error) {
            if (error.isForMainFrame == true) {
              _isPageMissing = true;
              _showTooSlow();
            }
          },
          onNavigationRequest: (NavigationRequest request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            final host = uri.host.toLowerCase();
            if (request.url == 'about:blank' ||
                host == 'archive.org' ||
                host.endsWith('.archive.org')) {
              return NavigationDecision.navigate;
            }
            return NavigationDecision.prevent;
          },
        ),
      );

    configureAndroidWebView(_controller!);

    _loadEmbed();
  }

  Future<void> _applyMobileFitStyle() async {
    if (kIsWeb || _controller == null) return;
    final fitCss = switch (widget.fit) {
      FitMode.fit =>
          'object-fit: contain !important; transform: none !important; transform-origin: center center !important;',
      FitMode.zoom =>
          'object-fit: contain !important; transform: scale(1.11) !important; transform-origin: center center !important;',
      FitMode.fill =>
          'object-fit: cover !important; transform: none !important; transform-origin: center center !important;',
    };
    final js = '''
      (function() {
        try {
          var style = document.getElementById('usher-fit-style');
          if (!style) {
            style = document.createElement('style');
            style.id = 'usher-fit-style';
            if (document.head) document.head.appendChild(style);
          }
          style.textContent = 'html, body { margin: 0 !important; padding: 0 !important; width: 100% !important; height: 100% !important; background: #000000 !important; overflow: hidden !important; } video { $fitCss background: #000000 !important; }';
        } catch (_) {}
      })();
    ''';
    try {
      await _controller?.runJavaScript(js);
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant _IsolatedArchiveEmbedPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.embedUrl != widget.embedUrl) {
      if (kIsWeb) {
        final uri = Uri.tryParse(widget.embedUrl);
        setState(() {
          _isLoading = false;
          _isRestricted = uri == null || !uri.hasScheme;
          _webReloadNonce++;
        });
      } else {
        _loadEmbed();
      }
    } else if (oldWidget.fit != widget.fit && !kIsWeb) {
      _applyMobileFitStyle();
    }
    if (oldWidget.captionsOn != widget.captionsOn ||
        oldWidget.captionLanguage != widget.captionLanguage) {
      _applyCaptions();
    }
  }

  /// Shows or hides the captions of the site's player while the video plays. On
  /// the web build only the CC button inside the video can do it.
  Future<void> _applyCaptions() async {
    if (kIsWeb) return;
    try {
      await _controller?.runJavaScript(
        archiveEmbedCaptionsJs(
          captionsOn: widget.captionsOn,
          language: resolveCaptionLanguage(widget.captionLanguage),
        ),
      );
    } catch (_) {}
  }

  void _showTooSlow() => _triggerRestriction(
        ArchivePatience.tooSlowMessage,
        title: ArchivePatience.tooSlowTitle,
      );

  void _keepWaiting() {
    if (_isPageMissing) {
      _loadEmbed();
      return;
    }
    setState(() {
      _isRestricted = false;
      _isLoading = !_isPlayerReady;
    });
    _startLoadWatchdog();
  }

  void _triggerRestriction(
    String message, {
    String title = PlaybackRestrictionOverlay.defaultTitle,
  }) {
    _loadWatchdog?.cancel();
    if (!mounted || _isRestricted) return;
    setState(() {
      _isLoading = false;
      _isRestricted = true;
      _restrictionTitle = title;
      _restrictionMessage = message;
    });
  }

  void _startLoadWatchdog() {
    _loadWatchdog?.cancel();
    _loadWatchdog = Timer(ArchivePatience.sitePlayerWait, () {
      if (!mounted || _isPlayerReady || _isRestricted) return;
      _showTooSlow();
    });
  }

  void _handleBridgeMessage(String raw) {
    if (!mounted) return;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final event = data['event']?.toString() ?? '';
      if (event == 'ready') {
        _isPlayerReady = true;
        _loadWatchdog?.cancel();
        if (_isLoading) setState(() => _isLoading = false);
        _applyCaptions();
        return;
      }
      if (event == 'progress') {
        final progress = PlaybackProgress.fromBridge(data);
        if (_isRestricted &&
            progress.isPlaying &&
            (progress.position ?? Duration.zero) > Duration.zero) {
          setState(() => _isRestricted = false);
        }
        widget.onPlaybackProgress?.call(progress);
        return;
      }
      if (event == 'restricted') {
        final reason = data['reason']?.toString().trim();
        if (data['kind'] == 'failed') {
          _triggerRestriction(
            reason ?? '',
            title: ArchivePatience.failedTitle,
          );
          return;
        }
        _triggerRestriction(
          (reason != null && reason.isNotEmpty)
              ? reason
              : 'This Internet Archive item is borrow-restricted or unavailable for embedded playback. Tap Open in Browser to view externally.',
        );
      }
    } catch (_) {}
  }

  Future<void> _injectBorrowRestrictionDetector() async {
    const js = r'''
      (function() {
        try {
          var style = document.createElement('style');
          style.textContent = 'html, body { margin: 0 !important; padding: 0 !important; width: 100% !important; height: 100% !important; background: #000 !important; overflow: hidden !important; }';
          if (document.head) document.head.appendChild(style);
        } catch (_) {}
        if (window.__usherArchiveHooked) return;
        window.__usherArchiveHooked = true;
        var notifiedReady = false;
        function notifyReady() {
          if (notifiedReady || !window.UsherArchiveBridge) return;
          notifiedReady = true;
          try {
            window.UsherArchiveBridge.postMessage(JSON.stringify({ event: 'ready' }));
          } catch (_) {}
        }
        function notifyRestricted(reason, kind) {
          if (!window.UsherArchiveBridge) return;
          try {
            window.UsherArchiveBridge.postMessage(JSON.stringify({
              event: 'restricted',
              kind: kind || 'refused',
              reason: reason
            }));
          } catch (_) {}
        }
        function checkRestriction() {
          try {
            var mediaEl = document.querySelector('video, .jw-video, .video-js, ia-player, #jw6');
            var hasVideo = !!mediaEl;
            var text = (document.body && document.body.innerText) ? document.body.innerText.toLowerCase() : '';
            var isBorrowRestricted = text && (
              text.indexOf('log in to borrow') !== -1 ||
              text.indexOf('available for borrowing') !== -1 ||
              text.indexOf('borrow unavailable') !== -1 ||
              text.indexOf('access-restricted-item') !== -1 ||
              (!hasVideo && text.indexOf('borrow this') !== -1));
            var isFailed = text && (
              text.indexOf('item cannot be found') !== -1 ||
              text.indexOf('this item is not available') !== -1 ||
              text.indexOf('item is no longer available') !== -1 ||
              text.indexOf('item not available') !== -1 ||
              text.indexOf('error loading media') !== -1 ||
              text.indexOf('no playable sources') !== -1);
            if (isBorrowRestricted) {
              notifyRestricted('This Internet Archive item is borrow-restricted or unavailable for embedded playback. Tap Open in Browser to view externally.');
              return;
            }
            if (isFailed) {
              notifyRestricted('The film is missing or damaged on Archive. Tap Open in Browser to check its page.', 'failed');
              return;
            }
            var videos = document.querySelectorAll('video');
            for (var i = 0; i < videos.length; i++) {
              var v = videos[i];
              if (!v.__usherBound) {
                v.__usherBound = true;
                v.addEventListener('error', function() {
                  notifyRestricted('Archive stopped sending this film. Tap Retry, or open it in your browser.', 'failed');
                });
                v.addEventListener('loadeddata', notifyReady);
                v.addEventListener('playing', notifyReady);
              }
            }
            if (mediaEl) {
              var rect = mediaEl.getBoundingClientRect();
              if (rect && rect.width > 40 && rect.height > 40) {
                notifyReady();
                return;
              }
            }
          } catch (_) {}
        }
        setTimeout(checkRestriction, 1800);
        setTimeout(checkRestriction, 4200);
        setTimeout(checkRestriction, 7500);
      })();
    ''';
    try {
      await _controller?.runJavaScript(
        mediaProgressHookJs('UsherArchiveBridge'),
      );
      await _controller?.runJavaScript(js);
      await _applyMobileFitStyle();
    } catch (_) {}
  }

  Future<void> _clearSession() async {
    if (kIsWeb) return;
    try {
      await _cookieManager?.clearCookies();
      await _controller?.clearCache();
      await _controller?.clearLocalStorage();
    } catch (_) {}
  }

  Future<void> _loadEmbed() async {
    if (kIsWeb) {
      final uri = Uri.tryParse(widget.embedUrl);
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRestricted = uri == null || !uri.hasScheme;
          _webReloadNonce++;
        });
      }
      return;
    }
    _loadWatchdog?.cancel();
    if (mounted) {
      setState(() {
        _isLoading = true;
        _isRestricted = false;
        _isPlayerReady = false;
        _isPageMissing = false;
      });
    }
    await _clearSession();
    final uri = Uri.tryParse(widget.embedUrl);
    if (uri == null || !uri.hasScheme) {
      _triggerRestriction(
        'Invalid Internet Archive embed URL. Tap Open in Browser to watch externally.',
      );
      return;
    }
    _startLoadWatchdog();
    await _controller?.loadRequest(uri);
  }

  @override
  void dispose() {
    _loadWatchdog?.cancel();
    _clearSession();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      final uri = Uri.tryParse(widget.embedUrl);
      final valid = uri != null && uri.hasScheme;
      return Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(color: Color(0xFF000000)),
        clipBehavior: Clip.hardEdge,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (valid && !_isRestricted)
              WebIframeView(
                key: ValueKey('archive_${widget.embedUrl}_$_webReloadNonce'),
                src: widget.embedUrl,
                title: 'Internet Archive video player',
                fit: widget.fit,
              ),
            if (!valid || _isRestricted)
              PlaybackRestrictionOverlay(
                externalUrl: widget.originalUrl,
                title: PlaybackRestrictionOverlay.defaultTitle,
                message: _restrictionMessage,
                onRetry: _loadEmbed,
              ),
          ],
        ),
      );
    }

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: const BoxDecoration(color: Color(0xFF000000)),
      clipBehavior: Clip.hardEdge,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_controller != null) WebViewWidget(controller: _controller!),
          if (_isLoading && !_isRestricted)
            Container(
              color: const Color(0xFF000000),
              alignment: Alignment.center,
              child: const CircularProgressIndicator(color: Colors.amber),
            ),
          if (_isRestricted)
            PlaybackRestrictionOverlay(
              externalUrl: widget.originalUrl,
              title: _restrictionTitle,
              message: _restrictionMessage,
              onKeepWaiting: _isTooSlow ? _keepWaiting : null,
              onRetry: widget.onStartOver,
            ),
        ],
      ),
    );
  }
}
