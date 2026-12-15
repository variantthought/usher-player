// ============================================================================
// TITLE: Usher Phase 4 + Phase 6 — Step 3B of 3 (FINAL — Home Shell)
// FILE: lib/ui/screens/usher_home_shell.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\usher_home_shell.dart
//
// WHAT THIS FILE DOES:
// - Connects LocalLibrary into UnifiedPlayerScreen so the Player screen's
//   Bookmark button and automatic watch-history recording persist locally,
//   appear immediately in the Library tab, and power Phase 4 recommendations.
// - Connects SubscriptionsFeedScreen's onPlayUrl callback directly to
//   UnifiedPlayerScreen's URL bar and switches to the Player tab when you
//   tap any recommended or searched thumbnail.
// ============================================================================
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/models/video_item.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/peertube_provider.dart';
import 'library_screen.dart';
import 'server_login_screen.dart';
import 'subscriptions_feed_screen.dart';
import 'unified_player_screen.dart';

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
        _currentIndex = 0;
      });
    }
  }

  void _handlePlayUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    setState(() {
      _activePlayerUrl = trimmed;
      _currentIndex = 0;
    });
  }

  Future<void> _handlePlayVideo(VideoItem item) async {
    await _library.recordWatch(item);
    final playableUrl = (item.streamUrl != null && item.streamUrl!.isNotEmpty)
        ? item.streamUrl!
        : item.originalUrl;

    if (!mounted) return;
    setState(() {
      _activePlayerUrl = playableUrl;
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
        library: _library,
        isActiveTab: _currentIndex == 0,
      ),
      SubscriptionsFeedScreen(
        library: _library,
        vault: _vault,
        onPlayUrl: _handlePlayUrl,
      ),
      LibraryScreen(
        library: _library,
        onPlayVideo: _handlePlayVideo,
      ),
      ServerLoginScreen(
        peerTubeProvider: _peerTubeProvider,
      ),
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
              ],
            ),
    );
  }
}

// ============================================================================
// FINAL STEP — SAVE & PUSH PHASE 4 + PHASE 6 TO GITHUB:
// 1. Replace and save this file at:
//    C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\usher_home_shell.dart
// 2. Run this single command in your Git Bash (UCRT64) terminal at
//    ~/Desktop/usher-player to push all 4 Phase 4 + Phase 6 files:
//    git add lib/core/services/local_recommendation_service.dart lib/ui/screens/subscriptions_feed_screen.dart lib/ui/screens/unified_player_screen.dart lib/ui/screens/usher_home_shell.dart && git commit -m "Phase 4 & 6: Local recommendations, search feed, player bookmarks & watch history" && git push
// ============================================================================