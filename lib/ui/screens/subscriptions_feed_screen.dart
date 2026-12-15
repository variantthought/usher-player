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
      final tokens = await widget.vault.getAllTokens();
      return tokens
          .where((t) => t.platform == PeerTubeProvider.platformId)
          .map((t) => t.instanceHost.trim())
          .where((h) => h.isNotEmpty)
          .toSet()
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
          final ptProvider = PeerTubeProvider(vault: widget.vault);
          for (final host in connectedHosts.take(2)) {
            try {
              final subItems = await ptProvider.fetchSubscriptionsFeed(
                instanceHost: host,
              );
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

  ({String label, Color bg, Color fg}) _badgeStyle(VideoItem item) {
    if (item.instanceHost == 'archive.org' ||
        item.originalUrl.contains('archive.org/')) {
      return (
        label: 'ARCHIVE',
        bg: const Color(0xFF2E7D32),
        fg: Colors.white,
      );
    }
    switch (item.source) {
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
                          'Search YouTube, PeerTube, Dailymotion, Archive...',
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
                const SizedBox(width: 8),
                _buildFilterChip('Archive', 'archive'),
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
    final badge = _badgeStyle(item);
    final isSaved = widget.library.isBookmarked(item.originalUrl);
    final isFavoriteChannel = widget.library.isFavoriteVideo(item);
    final thumbUrl = item.thumbnailUrl?.trim() ?? '';

    return Card(
      color: const Color(0xFF1A1A1A),
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isFavoriteChannel
            ? const BorderSide(color: Colors.amber, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: () => widget.onPlayUrl(item.originalUrl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 16:9 Thumbnail + Platform Identification & Favorite Badges
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumbUrl.isNotEmpty)
                    Image.network(
                      thumbUrl,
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
                  if (isFavoriteChannel)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          '★ Favorite',
                          style: TextStyle(
                            color: Colors.black,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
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