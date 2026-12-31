import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/video_item.dart';
import '../../core/services/info_texts.dart';
import '../../core/services/pip_controller.dart';
import '../../core/services/share_link.dart';
import '../../core/services/source_health.dart' show isHostedWeb;
import '../../core/services/web_share.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/peertube_provider.dart';
import '../../router/player_router.dart';
import '../widgets/clear_of_buttons.dart';
import 'info_screen.dart';
import 'library_screen.dart';
import 'pro_vision_screen.dart';
import 'subscriptions_feed_screen.dart';
import 'unified_player_screen.dart';

class UsherHomeShell extends StatefulWidget {
  final String? initialSharedUrl;
  final int sharedUrlNonce;

  const UsherHomeShell({
    super.key,
    this.initialSharedUrl,
    this.sharedUrlNonce = 0,
  });

  @override
  State<UsherHomeShell> createState() => _UsherHomeShellState();
}

class _UsherHomeShellState extends State<UsherHomeShell> {
  static const int _playerTabIndex = 0;
  static const int _feedTabIndex = 1;

  late final SecureVault _vault;
  late final LocalLibrary _library;
  late final PeerTubeProvider _peerTubeProvider;

  // Cold launch starts directly on Feed (index 1), unless launched with a
  // shared external URL (which routes straight to Player at index 0).
  int _currentIndex = _feedTabIndex;
  String? _activePlayerUrl;
  VideoItem? _activePlayerItem;
  int _playRequestNonce = 0;
  int _libraryRevision = 0;
  bool _hasUserNavigated = false;
  bool _isPlayerExpanded = false;
  bool? _isImmersiveUi;
  Timer? _orientationUnlockTimer;

  /// Opens the page named in the address, such as `/app/help/`.
  Future<void> _showPage(InfoPage page) async {
    await InfoScreen.open(context, page);
    final address = Uri.base;
    showAddressInBrowser('${address.origin}${ShareLink.appPath(address)}');
  }

  @override
  void initState() {
    super.initState();
    _vault = SecureVault();
    _library = LocalLibrary();
    _peerTubeProvider = PeerTubeProvider(vault: _vault);
    final page = isHostedWeb ? InfoPage.fromAddress(Uri.base) : null;
    if (page != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _showPage(page));
    }
    final initialShared = widget.initialSharedUrl?.trim() ?? '';
    if (initialShared.isNotEmpty) {
      _activePlayerUrl = initialShared;
      _currentIndex = _playerTabIndex;
      _hasUserNavigated = true;
    } else {
      _currentIndex = _feedTabIndex;
    }

    PipController.instance.isInPipMode.addListener(_onPipModeChanged);

    _library.init().then((_) {
      if (!mounted) return;
      if (!_hasUserNavigated &&
          (_activePlayerUrl == null || _activePlayerUrl!.trim().isEmpty)) {
        final preferredIndex =
            _library.defaultStartTab == LocalLibrary.startTabPlayer
                ? _playerTabIndex
                : _feedTabIndex;
        setState(() {
          _currentIndex = preferredIndex;
          _libraryRevision++;
        });
      } else {
        setState(() => _libraryRevision++);
      }
    });
  }

  void _onPipModeChanged() {
    if (!mounted) return;
    setState(() {
      // The small window holds the video, also when he left from the Feed.
      if (PipController.instance.isInPipMode.value) {
        _hasUserNavigated = true;
        _currentIndex = _playerTabIndex;
      }
    });
  }

  void _syncSystemUiMode(bool immersive) {
    if (kIsWeb) return;
    if (_isImmersiveUi == immersive) return;
    _isImmersiveUi = immersive;
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  Future<void> _exitLandscapeFullscreen() async {
    if (kIsWeb) return;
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
  void dispose() {
    _orientationUnlockTimer?.cancel();
    PipController.instance.isInPipMode.removeListener(_onPipModeChanged);
    if (!kIsWeb && _isImmersiveUi == true) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant UsherHomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.initialSharedUrl?.trim() ?? '';
    final urlChanged = incoming.isNotEmpty &&
        incoming != (oldWidget.initialSharedUrl?.trim() ?? '');
    final nonceChanged =
        incoming.isNotEmpty && widget.sharedUrlNonce != oldWidget.sharedUrlNonce;
    if (urlChanged || nonceChanged) {
      setState(() {
        _activePlayerUrl = incoming;
        _activePlayerItem = null;
        _playRequestNonce++;
        _hasUserNavigated = true;
        _currentIndex = _playerTabIndex;
      });
    }
  }

  // UnifiedPlayerScreen records the watch after 50% real playback, not on tap.
  void _handlePlayVideo(VideoItem item) {
    // Always route YouTube, Odysee, and Twitch via originalUrl so they use
    // their isolated privacy WebView players.
    final preferOriginal = item.source == VideoPlatform.youtube ||
        item.source == VideoPlatform.odysee ||
        item.source == VideoPlatform.twitch;
    final playableUrl =
        (!preferOriginal && item.streamUrl != null && item.streamUrl!.isNotEmpty)
            ? item.streamUrl!
            : item.originalUrl;

    setState(() {
      _activePlayerUrl = playableUrl;
      _activePlayerItem = item;
      _playRequestNonce++;
      _hasUserNavigated = true;
      _currentIndex = _playerTabIndex;
    });
  }

  void _notifyLibraryChanged() {
    if (!mounted) return;
    setState(() => _libraryRevision++);
  }

  void _handleBackPressed(bool isPlayerLandscape) {
    if (PipController.instance.isInPipMode.value) return;

    // 1. Exit landscape fullscreen first before changing tabs.
    if (isPlayerLandscape) {
      _exitLandscapeFullscreen();
      return;
    }

    // 2. Step back from Player / Premier / Library to Feed before exiting.
    if (_currentIndex != _feedTabIndex) {
      setState(() {
        _hasUserNavigated = true;
        _currentIndex = _feedTabIndex;
      });
      return;
    }

    // 3. Already on Feed in portrait -> exit app naturally.
    if (!kIsWeb) {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final orientation = MediaQuery.orientationOf(context);
    final isInPipMode = PipController.instance.isInPipMode.value;
    final isPlayerLandscape = !kIsWeb &&
        _currentIndex == _playerTabIndex &&
        orientation == Orientation.landscape;
    final isPlayerExpanded =
        _currentIndex == _playerTabIndex && _isPlayerExpanded;
    final hideChrome = isPlayerLandscape || isInPipMode || isPlayerExpanded;
    _syncSystemUiMode(isPlayerLandscape && !isInPipMode);

    final pages = <Widget>[
      UnifiedPlayerScreen(
        initialUrl: _activePlayerUrl,
        initialVideoItem: _activePlayerItem,
        playRequestNonce: _playRequestNonce,
        library: _library,
        isActiveTab: _currentIndex == _playerTabIndex,
        onExitFullscreen: _exitLandscapeFullscreen,
        onLibraryChanged: _notifyLibraryChanged,
        onShowFeed: (showFeed) {
          if (!mounted) return;
          setState(() {
            _hasUserNavigated = true;
            _currentIndex = showFeed ? _feedTabIndex : _playerTabIndex;
          });
        },
        onExpandedChanged: (expanded) {
          if (mounted && _isPlayerExpanded != expanded) {
            setState(() => _isPlayerExpanded = expanded);
          }
        },
      ),
      SubscriptionsFeedScreen(
        library: _library,
        vault: _vault,
        onPlayVideo: _handlePlayVideo,
        onLibraryChanged: _notifyLibraryChanged,
        libraryRevision: _libraryRevision,
      ),
      const ProVisionScreen(),
      LibraryScreen(
        library: _library,
        peerTubeProvider: _peerTubeProvider,
        onPlayVideo: _handlePlayVideo,
        onPreferencesChanged: _notifyLibraryChanged,
      ),
    ];

    final safeIndex = _currentIndex.clamp(0, pages.length - 1);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBackPressed(isPlayerLandscape);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: ClearOfButtons(
          isOn: !hideChrome,
          child: IndexedStack(
            index: safeIndex,
            children: pages,
          ),
        ),
        bottomNavigationBar: hideChrome
            ? null
            : NavigationBar(
                selectedIndex: safeIndex,
                backgroundColor: Colors.black,
                indicatorColor: Colors.amber.withValues(alpha: 0.22),
                onDestinationSelected: (index) {
                  if (index < 0 || index >= pages.length) return;
                  setState(() {
                    _hasUserNavigated = true;
                    _currentIndex = index;
                  });
                },
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.play_circle_outline, color: Colors.white60),
                    selectedIcon:
                        Icon(Icons.play_circle_filled, color: Colors.amber),
                    label: 'Player',
                  ),
                  NavigationDestination(
                    icon:
                        Icon(Icons.subscriptions_outlined, color: Colors.white60),
                    selectedIcon:
                        Icon(Icons.subscriptions, color: Colors.amber),
                    label: 'Feed',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.theaters_outlined, color: Colors.white60),
                    selectedIcon: Icon(Icons.theaters, color: Colors.amber),
                    label: 'Premier',
                  ),
                  NavigationDestination(
                    icon:
                        Icon(Icons.video_library_outlined, color: Colors.white60),
                    selectedIcon:
                        Icon(Icons.video_library, color: Colors.amber),
                    label: 'Library',
                  ),
                ],
              ),
      ),
    );
  }
}
