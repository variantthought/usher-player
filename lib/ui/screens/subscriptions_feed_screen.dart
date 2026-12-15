// ============================================================================
// TITLE: Usher Thumbnail Fix — Step 2 of 3 (Subscriptions & Discovery Feed)
// FILE: lib/ui/screens/subscriptions_feed_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\subscriptions_feed_screen.dart
//
// WHAT THIS FIXES:
// - Updates SubscriptionsFeedScreen to use your exact VideoItem fields
//   (source: VideoPlatform.*, originalUrl) and LocalLibrary bookmark calls
//   so thumbnail cards, platform badges (YT, PT, DM), filter chips, and
//   search compile cleanly.
// ============================================================================
import 'package:flutter/material.dart';
import '../../core/models/video_item.dart';
import '../../core/services/local_recommendation_service.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/dailymotion_provider.dart';
import '../../providers/peertube_provider.dart';
import '../../router/player_router.dart';

class SubscriptionsFeedScreen extends StatefulWidget {
  final LocalLibrary library;
  final SecureVault vault;
  final ValueChanged<String> onPlayUrl;

  const SubscriptionsFeedScreen({
    super.key,
    required this.library,
    required this.vault,
    required this.onPlayUrl,
  });

  @override
  State<SubscriptionsFeedScreen> createState() =>
      _SubscriptionsFeedScreenState();
}

class _SubscriptionsFeedScreenState extends State<SubscriptionsFeedScreen> {
  late final LocalRecommendationService _recommendationService;
  final TextEditingController _searchController = TextEditingController();

  List<VideoItem> _items = [];
  bool _isLoading = true;
  String? _errorMessage;
  String _selectedPlatform = 'all';
  String _activeTopicLabel = '';

  @override
  void initState() {
    super.initState();
    _recommendationService = LocalRecommendationService(
      library: widget.library,
    );
    _loadFeed();
  }

  Future<List<String>> _getConnectedPeerTubeHosts() async {
    try {
      final creds = await widget.vault.getAllCredentials();
      return creds.keys
          .where((k) => k.startsWith('peertube_'))
          .map((k) => k.replaceFirst('peertube_', '').trim())
          .where((h) => h.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _loadFeed({String? explicitQuery}) async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final queryText = (explicitQuery ?? _searchController.text).trim();
      final topic = _recommendationService.deriveQueryFromHistory(
        explicitQuery: queryText,
      );
      final connectedHosts = await _getConnectedPeerTubeHosts();

      final results = await _recommendationService.fetchFeed(
        query: queryText.isEmpty ? null : queryText,
        platformFilter: _selectedPlatform,
        connectedPeerTubeHosts: connectedHosts,
      );

      final extraItems = <VideoItem>[];
      if (queryText.isEmpty) {
        if (_selectedPlatform == 'all' || _selectedPlatform == 'peertube') {
          for (final host in connectedHosts.take(2)) {
            try {
              final ptProvider = PeerTubeProvider(
                instanceHost: host,
                vault: widget.vault,
              );
              final subItems = await ptProvider.fetchSubscriptionsFeed();
              extraItems.addAll(subItems.take(5));
            } catch (_) {}
          }
        }
        if (_selectedPlatform == 'all' || _selectedPlatform == 'dailymotion') {
          try {
            final dmProvider = DailymotionProvider(vault: widget.vault);
            final dmSubs = await dmProvider.fetchSubscriptionsFeed();
            extraItems.addAll(dmSubs.take(5));
          } catch (_) {}
        }
      }

      final combined = <VideoItem>[];
      final seenUrls = <String>{};
      for (final item in [...extraItems, ...results]) {
        if (seenUrls.add(item.originalUrl)) {
          combined.add(item);
        }
      }

      if (!mounted) return;
      setState(() {
        _items = combined;
        _activeTopicLabel = topic;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = 'Could not load recommendations: $e';
        _isLoading = false;
      });
    }
  }

  void _selectPlatform(String platform) {
    if (_selectedPlatform == platform) return;
    setState(() => _selectedPlatform = platform);
    _loadFeed();
  }

  Future<void> _toggleBookmark(VideoItem item) async {
    final alreadySaved = widget.library.isBookmarked(item.originalUrl);
    if (alreadySaved) {
      await widget.library.removeBookmark(item.originalUrl);
    } else {
      await widget.library.addBookmark(item);
    }
    if (!mounted) return;
    setState(() {});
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

  ({String label, Color bg, Color fg}) _badgeStyle(VideoPlatform source) {
    switch (source) {
      case VideoPlatform.youtube:
        return (
          label: 'YT',
          bg: const Color(0xFFB71C1C),
          fg: Colors.white,
        );
      case VideoPlatform.peertube:
        return (
          label: 'PT',
          bg: const Color(0xFFE65100),
          fg: Colors.white,
        );
      case VideoPlatform.dailymotion:
        return (
          label: 'DM',
          bg: const Color(0xFF0D47A1),
          fg: Colors.white,
        );
      case VideoPlatform.directStream:
        return (
          label: 'STREAM',
          bg: Colors.white24,
          fg: Colors.white,
        );
      case VideoPlatform.unknown:
        return (
          label: 'WEB',
          bg: Colors.white24,
          fg: Colors.white,
        );
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: const Text('Discover & Feed'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Refresh suggestions',
            icon: const Icon(Icons.refresh, color: Colors.amber),
            onPressed: () => _loadFeed(),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      hintText:
                          'Search across YouTube, PeerTube, Dailymotion...',
                      hintStyle: const TextStyle(
                        color: Colors.white38,
                        fontSize: 13,
                      ),
                      prefixIcon: const Icon(
                        Icons.search,
                        color: Colors.white54,
                        size: 20,
                      ),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(
                                Icons.close,
                                color: Colors.white54,
                                size: 18,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                _loadFeed(explicitQuery: '');
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: const Color(0xFF1E1E1E),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (val) => _loadFeed(explicitQuery: val),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () =>
                      _loadFeed(explicitQuery: _searchController.text),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 13,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    'Search',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                _buildFilterChip('All', 'all'),
                const SizedBox(width: 8),
                _buildFilterChip('YouTube', 'youtube'),
                const SizedBox(width: 8),
                _buildFilterChip('PeerTube', 'peertube'),
                const SizedBox(width: 8),
                _buildFilterChip('Dailymotion', 'dailymotion'),
              ],
            ),
          ),
          if (_activeTopicLabel.isNotEmpty && !_isLoading)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: Row(
                children: [
                  const Icon(
                    Icons.auto_awesome,
                    size: 14,
                    color: Colors.amber,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(