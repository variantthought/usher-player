// ============================================================================
// TITLE: Usher Phase 3 Step 10 — Unified Subscriptions & Search Feed Screen
// FILE: lib/ui/screens/subscriptions_feed_screen.dart
// NOTE: Save this note in NotebookLM as: lib/ui/screens/subscriptions_feed_screen.dart
//       Imports:
//         - lib/core/models/video_item.dart (Step 4B)
//         - lib/core/storage/local_library.dart (Step 5B)
//         - lib/providers/peertube_provider.dart (Step 6)
//         - lib/providers/dailymotion_provider.dart (Step 8)
// ============================================================================
import 'package:flutter/material.dart';
import '../../core/models/video_item.dart';
import '../../core/storage/local_library.dart';
import '../../providers/dailymotion_provider.dart';
import '../../providers/peertube_provider.dart';

enum FeedSourceFilter {
  all,
  peertube,
  dailymotion,
}

class SubscriptionsFeedScreen extends StatefulWidget {
  final PeerTubeProvider peerTubeProvider;
  final DailymotionProvider dailymotionProvider;
  final LocalLibrary library;
  final ValueChanged<VideoItem> onPlayVideo;

  const SubscriptionsFeedScreen({
    super.key,
    required this.peerTubeProvider,
    required this.dailymotionProvider,
    required this.library,
    required this.onPlayVideo,
  });

  @override
  State<SubscriptionsFeedScreen> createState() =>
      _SubscriptionsFeedScreenState();
}

class _SubscriptionsFeedScreenState extends State<SubscriptionsFeedScreen> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _searchHostController =
      TextEditingController(text: 'peertube.fr');

  List<VideoItem> _feedItems = [];
  bool _isLoading = false;
  bool _isSearchMode = false;
  FeedSourceFilter _filter = FeedSourceFilter.all;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _loadSubscriptions();
  }

  Future<void> _loadSubscriptions() async {
    setState(() {
      _isLoading = true;
      _isSearchMode = false;
      _statusMessage = null;
    });

    final aggregated = <VideoItem>[];
    final errors = <String>[];

    try {
      await widget.library.init();

      // 1. Fetch from all connected PeerTube instances
      if (_filter == FeedSourceFilter.all ||
          _filter == FeedSourceFilter.peertube) {
        final ptAccounts = await widget.peerTubeProvider.getConnectedAccounts();
        for (final account in ptAccounts) {
          try {
            final ptVideos = await widget.peerTubeProvider
                .fetchSubscriptionsFeed(instanceHost: account.instanceHost);
            aggregated.addAll(ptVideos);
          } catch (e) {
            errors.add('${account.instanceHost}: $e');
          }
        }
      }

      // 2. Fetch from connected Dailymotion account
      if (_filter == FeedSourceFilter.all ||
          _filter == FeedSourceFilter.dailymotion) {
        final dmAccount = await widget.dailymotionProvider.getConnectedAccount();
        if (dmAccount != null) {
          try {
            final dmVideos =
                await widget.dailymotionProvider.fetchSubscriptionsFeed();
            aggregated.addAll(dmVideos);
          } catch (e) {
            errors.add('Dailymotion: $e');
          }
        }
      }

      // Sort merged feed newest-first
      aggregated.sort((a, b) {
        final aTime = a.publishedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.publishedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });

      if (!mounted) return;
      setState(() {
        _feedItems = aggregated;
        _isLoading = false;
        if (aggregated.isEmpty) {
          _statusMessage = errors.isNotEmpty
              ? errors.join('\n')
              : 'No subscriptions loaded. Connect a PeerTube or Dailymotion account, or search public videos above.';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _statusMessage = 'Feed error: $e';
      });
    }
  }

  Future<void> _runSearch() async {
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      await _loadSubscriptions();
      return;
    }

    setState(() {
      _isLoading = true;
      _isSearchMode = true;
      _statusMessage = null;
    });

    final results = <VideoItem>[];
    final errors = <String>[];

    if (_filter == FeedSourceFilter.all ||
        _filter == FeedSourceFilter.peertube) {
      final host = _searchHostController.text.trim().isEmpty
          ? 'peertube.fr'
          : _searchHostController.text.trim();
      try {
        final ptResults = await widget.peerTubeProvider.searchVideos(
          instanceHost: host,
          query: query,
        );
        results.addAll(ptResults);
      } catch (e) {
        errors.add('PeerTube ($host): $e');
      }
    }

    if (_filter == FeedSourceFilter.all ||
        _filter == FeedSourceFilter.dailymotion) {
      try {
        final dmResults =
            await widget.dailymotionProvider.searchVideos(query: query);
        results.addAll(dmResults);
      } catch (e) {
        errors.add('Dailymotion: $e');
      }
    }

    if (!mounted) return;
    setState(() {
      _feedItems = results;
      _isLoading = false;
      if (results.isEmpty) {
        _statusMessage = errors.isNotEmpty
            ? errors.join('\n')
            : 'No videos found for "$query".';
      }
    });
  }

  Future<void> _toggleBookmark(VideoItem item) async {
    await widget.library.toggleBookmark(item);
    if (!mounted) return;
    setState(() {});
  }

  String _formatDuration(Duration? d) {
    if (d == null) return '';
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchHostController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        title: Text(_isSearchMode ? 'Discover Videos' : 'Subscriptions'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh Feed',
            onPressed: _isSearchMode ? _runSearch : _loadSubscriptions,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    style: const TextStyle(color: Colors.white),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _runSearch(),
                    decoration: InputDecoration(
                      hintText: 'Search PeerTube & Dailymotion...',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF1E1E1E),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(
                                Icons.clear,
                                color: Colors.white54,
                                size: 18,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                _loadSubscriptions();
                              },
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _runSearch,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.amber,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 14,
                    ),
                  ),
                  child: const Icon(Icons.search),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: _filter == FeedSourceFilter.all,
                  onSelected: (_) {
                    setState(() => _filter = FeedSourceFilter.all);
                    _isSearchMode ? _runSearch() : _loadSubscriptions();
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('PeerTube'),
                  selected: _filter == FeedSourceFilter.peertube,
                  onSelected: (_) {
                    setState(() => _filter = FeedSourceFilter.peertube);
                    _isSearchMode ? _runSearch() : _loadSubscriptions();
                  },
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text('Dailymotion'),
                  selected: _filter == FeedSourceFilter.dailymotion,
                  onSelected: (_) {
                    setState(() => _filter = FeedSourceFilter.dailymotion);
                    _isSearchMode ? _runSearch() : _loadSubscriptions();
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _feedItems.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _statusMessage ?? 'No videos available.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh:
                            _isSearchMode ? _runSearch : _loadSubscriptions,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _feedItems.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (context, index) {
                            final item = _feedItems[index];
                            final bookmarked = widget.library.isBookmarked(item);
                            final durationLabel = _formatDuration(item.duration);

                            return Card(
                              color: const Color(0xFF1E1E1E),
                              margin: EdgeInsets.zero,
                              child: ListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    width: 88,
                                    height: 50,
                                    color: Colors.black,
                                    child: item.thumbnailUrl != null
                                        ? Image.network(
                                            item.thumbnailUrl!,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) =>
                                                const Icon(
                                              Icons.play_circle_outline,
                                              color: Colors.white54,
                                            ),
                                          )
                                        : const Icon(
                                            Icons.play_circle_outline,
                                            color: Colors.white54,
                                          ),
                                  ),
                                ),
                                title: Text(
                                  item.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                subtitle: Text(
                                  [
                                    item.channelName,
                                    item.instanceHost ??
                                        item.source.name.toUpperCase(),
                                    if (durationLabel.isNotEmpty) durationLabel,
                                  ].join(' • '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: Icon(
                                    bookmarked
                                        ? Icons.bookmark
                                        : Icons.bookmark_border,
                                    color: bookmarked
                                        ? Colors.amber
                                        : Colors.white54,
                                  ),
                                  onPressed: () => _toggleBookmark(item),
                                ),
                                onTap: () => widget.onPlayVideo(item),
                              ),
                            );
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/ui/screens/subscriptions_feed_screen.dart
// DEPENDENCIES: Imports lib/core/models/video_item.dart (Step 4B)
//               Imports lib/core/storage/local_library.dart (Step 5B)
//               Imports lib/providers/peertube_provider.dart (Step 6)
//               Imports lib/providers/dailymotion_provider.dart (Step 8)
// VERIFY:       flutter analyze lib/ui/screens/subscriptions_feed_screen.dart
// NEXT FILE:    Phase 3 Step 11 — lib/ui/screens/usher_home_shell.dart
//               (Unified Bottom Navigation Shell wiring Player, Subscriptions,
//                Local Library, and PeerTube/Dailymotion Server Accounts)
//               Reply "next" or "yes" when ready for me to display Step 11.
// ============================================================================


