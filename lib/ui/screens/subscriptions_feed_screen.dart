// ============================================================================
// TITLE: Usher Phase 4 + Phase 6 — Step 2 of 3 (Subscriptions & Discovery Feed)
// FILE: lib/ui/screens/subscriptions_feed_screen.dart
// SAVE AT: C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\subscriptions_feed_screen.dart
//
// WHAT THIS FILE DOES:
// - Displays personalized video thumbnail recommendations derived locally from
//   your on-device watch history and bookmarks via LocalRecommendationService
//   (no account login required).
// - Provides a live keyword search bar and one-tap platform filter chips
//   (All, YouTube, PeerTube, Dailymotion) so you can search across every
//   connected platform or isolate a single source.
// - Shows clear platform identification badges (YT, PT, DM) on every thumbnail
//   card, lets you bookmark any video directly to LocalLibrary, and passes
//   the video's source URL into UnifiedPlayerScreen when tapped.
// ============================================================================
import 'package:flutter/material.dart';
import '../../core/models/video_item.dart';
import '../../core/services/local_recommendation_service.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/dailymotion_provider.dart';
import '../../providers/peertube_provider.dart';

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

      // Also merge connected PeerTube / Dailymotion subscription feeds when
      // browsing without a manual search query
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
        if (seenUrls.add(item.streamUrl)) {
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
    final alreadySaved = widget.library.isBookmarked(item.streamUrl);
    if (alreadySaved) {
      await widget.library.removeBookmark(item.streamUrl);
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

  ({String label, Color bg, Color fg}) _badgeStyle(String platform) {
    switch (platform.toLowerCase()) {
      case 'youtube':
        return (
          label: 'YT',
          bg: const Color(0xFFB71C1C),
          fg: Colors.white,
        );
      case 'peertube':
        return (
          label: 'PT',
          bg: const Color(0xFFE65100),
          fg: Colors.white,
        );
      case 'dailymotion':
        return (
          label: 'DM',
          bg: const Color(0xFF0D47A1),
          fg: Colors.white,
        );
      default:
        return (
          label: platform.toUpperCase(),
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
          // Search Bar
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
                  onPressed: () => _loadFeed(explicitQuery: _searchController.text),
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

          // Platform Filter Chips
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
                      _searchController.text.trim().isEmpty
                          ? 'Suggested from local history: "$_activeTopicLabel"'
                          : 'Results for: "$_activeTopicLabel"',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Thumbnail Card Feed
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.amber),
                  )
                : _errorMessage != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: () => _loadFeed(),
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _items.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'No thumbnails found for "$_activeTopicLabel". Try another search term or switch platforms.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white54),
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            color: Colors.amber,
                            onRefresh: () => _loadFeed(),
                            child: ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                              itemCount: _items.length,
                              itemBuilder: (context, index) {
                                return _buildVideoCard(_items[index]);
                              },
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip(String label, String value) {
    final selected = _selectedPlatform == value;
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => _selectPlatform(value),
      selectedColor: Colors.amber,
      backgroundColor: const Color(0xFF1E1E1E),
      labelStyle: TextStyle(
        color: selected ? Colors.black : Colors.white70,
        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        fontSize: 12.5,
      ),
      side: BorderSide(
        color: selected ? Colors.amber : Colors.white12,
      ),
    );
  }

  Widget _buildVideoCard(VideoItem item) {
    final badge = _badgeStyle(item.platform);
    final isSaved = widget.library.isBookmarked(item.streamUrl);

    return Card(
      color: const Color(0xFF1A1A1A),
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        onTap: () => widget.onPlayUrl(item.streamUrl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 16:9 Thumbnail + Platform Identification Badge
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.thumbnailUrl.isNotEmpty)
                    Image.network(
                      item.thumbnailUrl,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(
                        color: const Color(0xFF262626),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.play_circle_outline,
                          color: Colors.white38,
                          size: 44,
                        ),
                      ),
                    )
                  else
                    Container(
                      color: const Color(0xFF262626),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.play_circle_outline,
                        color: Colors.white38,
                        size: 44,
                      ),
                    ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: badge.bg.withValues(alpha: 0.92),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        badge.label,
                        style: TextStyle(
                          color: badge.fg,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Title, Channel & Bookmark Action
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          item.channelName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: isSaved ? 'Remove bookmark' : 'Save to Library',
                    icon: Icon(
                      isSaved ? Icons.bookmark : Icons.bookmark_border,
                      color: isSaved ? Colors.amber : Colors.white54,
                    ),
                    onPressed: () => _toggleBookmark(item),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// NEXT STEP:
// 1. Replace and save this file at:
//    C:\Users\SDH-ATX\Desktop\usher-player\lib\ui\screens\subscriptions_feed_screen.dart
// 2. Reply "done" or "next" for Step 3 of 3 (wiring live watch history,
//    Player bookmarking, and Play-bar URL sync into unified_player_screen.dart
//    and usher_home_shell.dart).
// ============================================================================