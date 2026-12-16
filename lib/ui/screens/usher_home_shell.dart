import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/video_item.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/peertube_provider.dart';
import '../../router/player_router.dart';
import 'library_screen.dart';
import 'server_login_screen.dart';
import 'subscriptions_feed_screen.dart';
import 'unified_player_screen.dart';
import 'vision_pro_screen.dart';

class UsherHomeShell extends StatefulWidget {
  final String? initialSharedUrl;

  const UsherHomeShell({
    super.key,
    this.initialSharedUrl,
  });

  @override
  State<UsherHomeShell> createState() => _UsherHomeShellState();
}

class _UsherHomeShellState extends State<UsherHomeShell> {
  late final SecureVault _vault;
  late final LocalLibrary _library;
  late final PeerTubeProvider _peerTubeProvider;

  int _currentIndex = 0;
  String? _activePlayerUrl;
  VideoItem? _activePlayerItem;
  int _playRequestNonce = 0;
  bool? _isImmersiveUi;

  @override
  void initState() {
    super.initState();
    _vault = SecureVault();
    _library = LocalLibrary();
    _peerTubeProvider = PeerTubeProvider(vault: _vault);
    _activePlayerUrl = widget.initialSharedUrl;
    _library.init().then((_) {
      if (mounted) setState(() {});
    });
  }

  void _syncSystemUiMode(bool immersive) {
    if (_isImmersiveUi == immersive) return;
    _isImmersiveUi = immersive;
    SystemChrome.setEnabledSystemUIMode(
      immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void dispose() {
    if (_isImmersiveUi == true) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant UsherHomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialSharedUrl != null &&
        widget.initialSharedUrl != oldWidget.initialSharedUrl &&
        widget.initialSharedUrl!.isNotEmpty) {
      setState(() {
        _activePlayerUrl = widget.initialSharedUrl;
        _activePlayerItem = null;
        _playRequestNonce++;
        _currentIndex = 0;
      });
    }
  }

  void _handlePlayUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _activePlayerUrl = trimmed;
      _activePlayerItem = null;
      _playRequestNonce++;
      _currentIndex = 0;
    });
  }

  Future<void> _handlePlayVideo(VideoItem item) async {
    await _library.recordWatch(item);
    // Always route YouTube and Odysee via originalUrl so they use
    // PrivacyYtPlayer and PrivacyOdyseePlayer respectively.
    final preferOriginal = item.source == VideoPlatform.youtube ||
        item.source == VideoPlatform.odysee;
    final playableUrl =
        (!preferOriginal && item.streamUrl != null && item.streamUrl!.isNotEmpty)
            ? item.streamUrl!
            : item.originalUrl;

    if (!mounted) return;
    setState(() {
      _activePlayerUrl = playableUrl;
      _activePlayerItem = item;
      _playRequestNonce++;
      _currentIndex = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final orientation = MediaQuery.orientationOf(context);
    final isPlayerLandscape =
        _currentIndex == 0 && orientation == Orientation.landscape;
    _syncSystemUiMode(isPlayerLandscape);

    final pages = <Widget>[
      UnifiedPlayerScreen(
        initialUrl: _activePlayerUrl,
        initialVideoItem: _activePlayerItem,
        playRequestNonce: _playRequestNonce,
        library: _library,
        isActiveTab: _currentIndex == 0,
      ),
      SubscriptionsFeedScreen(
        library: _library,
        vault: _vault,
        onPlayUrl: _handlePlayUrl,
        onPlayVideo: _handlePlayVideo,
      ),
      LibraryScreen(
        library: _library,
        onPlayVideo: _handlePlayVideo,
      ),
      ServerLoginScreen(
        peerTubeProvider: _peerTubeProvider,
      ),
      const VisionProScreen(),
    ];

    return Scaffold(
      backgroundColor: Colors.black,
      body: IndexedStack(
        index: _currentIndex,
        children: pages,
      ),
      bottomNavigationBar: isPlayerLandscape
          ? null
          : NavigationBar(
              selectedIndex: _currentIndex,
              backgroundColor: Colors.black,
              indicatorColor: Colors.amber.withValues(alpha: 0.22),
              onDestinationSelected: (index) {
                setState(() => _currentIndex = index);
              },
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.play_circle_outline, color: Colors.white60),
                  selectedIcon:
                      Icon(Icons.play_circle_filled, color: Colors.amber),
                  label: 'Player',
                ),
                NavigationDestination(
                  icon: Icon(Icons.subscriptions_outlined, color: Colors.white60),
                  selectedIcon: Icon(Icons.subscriptions, color: Colors.amber),
                  label: 'Feed',
                ),
                NavigationDestination(
                  icon: Icon(Icons.video_library_outlined, color: Colors.white60),
                  selectedIcon: Icon(Icons.video_library, color: Colors.amber),
                  label: 'Library',
                ),
                NavigationDestination(
                  icon: Icon(Icons.dns_outlined, color: Colors.white60),
                  selectedIcon: Icon(Icons.dns, color: Colors.amber),
                  label: 'Servers',
                ),
                NavigationDestination(
                  icon: Icon(Icons.auto_awesome_outlined, color: Colors.white60),
                  selectedIcon: Icon(Icons.auto_awesome, color: Colors.amber),
                  label: 'Usher Pro',
                ),
              ],
            ),
    );
  }
}
