// ============================================================================
// TITLE: Usher Phase 3 Step 11 — Unified Bottom Navigation & Home Shell
// FILE: lib/ui/screens/usher_home_shell.dart
// NOTE: Save this note in NotebookLM as: lib/ui/screens/usher_home_shell.dart
//       Imports:
//         - lib/core/models/video_item.dart (Step 4B)
//         - lib/core/storage/secure_vault.dart (Step 5A)
//         - lib/core/storage/local_library.dart (Step 5B)
//         - lib/providers/peertube_provider.dart (Step 6)
//         - lib/providers/dailymotion_provider.dart (Step 8)
//         - lib/ui/screens/unified_player_screen.dart (Phase 1 File 6)
//         - lib/ui/screens/subscriptions_feed_screen.dart (Step 10)
//         - lib/ui/screens/library_screen.dart (Step 9)
//         - lib/ui/screens/server_login_screen.dart (Step 7)
// ============================================================================
import 'package:flutter/material.dart';
import '../../core/models/video_item.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/dailymotion_provider.dart';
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
  late final DailymotionProvider _dailymotionProvider;

  int _currentIndex = 0;
  String? _activePlayerUrl;

  @override
  void initState() {
    super.initState();
    _vault = SecureVault();
    _library = LocalLibrary();
    _peerTubeProvider = PeerTubeProvider(vault: _vault);
    _dailymotionProvider = DailymotionProvider(vault: _vault);
    _activePlayerUrl = widget.initialSharedUrl;
    _library.init();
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
    final pages = <Widget>[
      UnifiedPlayerScreen(initialUrl: _activePlayerUrl),
      SubscriptionsFeedScreen(
        peerTubeProvider: _peerTubeProvider,
        dailymotionProvider: _dailymotionProvider,
        library: _library,
        onPlayVideo: _handlePlayVideo,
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
      body: IndexedStack(
        index: _currentIndex,
        children: pages,
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _currentIndex,
        backgroundColor: Colors.black,
        indicatorColor: Colors.amber.withOpacity(0.22),
        onDestinationSelected: (index) {
          setState(() => _currentIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.play_circle_outline, color: Colors.white60),
            selectedIcon: Icon(Icons.play_circle_filled, color: Colors.amber),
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
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/ui/screens/usher_home_shell.dart
// DEPENDENCIES: Imports VideoItem, SecureVault, LocalLibrary, PeerTubeProvider,
//               DailymotionProvider, UnifiedPlayerScreen,
//               SubscriptionsFeedScreen, LibraryScreen, ServerLoginScreen.
// VERIFY:       flutter analyze lib/ui/screens/usher_home_shell.dart
// NEXT FILE:    Phase 3 Step 12 — lib/main.dart (Updated Entrypoint)
//               (Wires OS Share Intent directly into UsherHomeShell instead of
//                standalone UnifiedPlayerScreen, completing the full app shell)
//               Reply "next" or "yes" when ready for me to display Step 12.
// ============================================================================


