import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/models/video_item.dart';
import '../../core/services/ai_content_detector.dart';
import '../../core/services/local_recommendation_service.dart';
import '../../core/services/source_health.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/peertube_provider.dart';
import '../../router/player_router.dart';
import '../widgets/info_button.dart';
import '../widgets/dont_like_sheet.dart';
import '../widgets/usher_network_thumbnail.dart';
import '../widgets/web_full_tab_close_button.dart';

class SubscriptionsFeedScreen extends StatefulWidget {
  final LocalLibrary library;
  final SecureVault vault;
  final ValueChanged<VideoItem> onPlayVideo;
  final VoidCallback? onLibraryChanged;
  final int libraryRevision;

  const SubscriptionsFeedScreen({
    super.key,
    required this.library,
    required this.vault,
    required this.onPlayVideo,
    this.onLibraryChanged,
    this.libraryRevision = 0,
  });

  @override
  State<SubscriptionsFeedScreen> createState() =>
      _SubscriptionsFeedScreenState();
}

class _SubscriptionsFeedScreenState extends State<SubscriptionsFeedScreen> {
  late final LocalRecommendationService _recommendationService;
  final TextEditingController _searchController = TextEditingController();

  List<VideoItem> _items = [];

  /// Every video already shown in this Feed, across cycles and Load More pages.
  /// Replaced on refresh; [LocalLibrary.wasShownInFeed] covers earlier Feeds.
  Set<String> _seenVideoIds = <String>{};

  /// Set while the "All" Feed runs the 12-card cycle; null for searches,
  /// single-provider chips and the starter Feed.
  FeedCycleSession? _feedCycle;

  /// False while another tab covers the Feed, which stays built underneath.
  bool _isTabVisible = true;
  Timer? _feedMemorySaveTimer;
  final Set<String> _boostedUrls = <String>{};
  final Set<String> _dismissedUrls = <String>{};
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMoreResults = false;
  int _currentPage = 1;
  int _loadGeneration = 0;
  String? _errorMessage;

  /// One line about sources that gave nothing, or null when all is well.
  String? _sourceNotice;
  String _selectedPlatform = 'all';
  String _activeTopicLabel = '';
  String _activeSearchQuery = '';
  bool _isFreshBrowseFeed = false;
  late String _lastFeedConfigSignature;

  String _computeFeedConfigSignature() {
    final providers = [
      for (final key in const [
        'youtube',
        'peertube',
        'odysee',
        'archive',
        'twitch',
      ])
        '$key:${widget.library.isProviderEnabled(key)}',
    ].join(',');
    final favIds =
        widget.library.favoriteChannels.map((c) => c.id).join(',');
    return '$providers|shorts:${widget.library.includeShorts}|hideWatched:${widget.library.hideWatchedInFeed}|buzz:${widget.library.buzzSeedEnabled}|favs:$favIds';
  }

  @override
  void initState() {
    super.initState();
    _recommendationService = LocalRecommendationService(
      library: widget.library,
    );
    _lastFeedConfigSignature = _computeFeedConfigSignature();
    _searchController.clear();
    _activeSearchQuery = '';
    _loadFeed();
  }

  @override
  void didUpdateWidget(covariant SubscriptionsFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.libraryRevision != oldWidget.libraryRevision) {
      final nextSignature = _computeFeedConfigSignature();
      if (nextSignature != _lastFeedConfigSignature) {
        _lastFeedConfigSignature = nextSignature;
        if (!_isPlatformChipVisible(_selectedPlatform)) {
          _selectedPlatform = 'all';
        }
        _loadFeed();
      } else if (!_isPlatformChipVisible(_selectedPlatform)) {
        _selectedPlatform = 'all';
        _loadFeed();
      } else {
        _removeNewlyWatched();
      }
    }
  }

  /// Drops a video from the loaded Feed as soon as it counts as watched.
  /// Manual search results stay complete.
  void _removeNewlyWatched() {
    if (_activeSearchQuery.isNotEmpty) return;
    final unwatched =
        LocalRecommendationService.filterWatched(_items, widget.library);
    if (unwatched.length == _items.length) return;
    if (unwatched.isEmpty) {
      _loadFeed();
      return;
    }
    // The 12-card cycle keeps its card order; only the watched card leaves.
    _items = _selectedPlatform == 'all' && _feedCycle == null
        ? LocalRecommendationService.enforceMaxConsecutivePerProvider(
            unwatched,
            maxConsecutivePerProvider: 2,
          )
        : unwatched;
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

  bool get _canShowTwitchInFeed =>
      widget.library.enabledProviders['twitch'] == true &&
      widget.library.favoriteChannels.any(
        (c) => c.platform == VideoPlatform.twitch,
      );

  bool _isPlatformChipVisible(String platformKey) {
    switch (platformKey) {
      case 'all':
        return true;
      case 'twitch':
        return _canShowTwitchInFeed;
      case 'youtube':
        return widget.library.isProviderEnabled('youtube');
      case 'peertube':
        return widget.library.isProviderEnabled('peertube');
      case 'odysee':
        return widget.library.isProviderEnabled('odysee');
      case 'archive':
        return widget.library.isProviderEnabled('archive');
      default:
        return false;
    }
  }

  bool _isItemAllowedByProviderSettings(VideoItem item) {
    if (item.instanceHost == 'archive.org' ||
        item.originalUrl.contains('archive.org/')) {
      return widget.library.isProviderEnabled('archive');
    }
    switch (item.source) {
      case VideoPlatform.youtube:
        return widget.library.isProviderEnabled('youtube');
      case VideoPlatform.peertube:
        return widget.library.isProviderEnabled('peertube');
      case VideoPlatform.odysee:
        return widget.library.isProviderEnabled('odysee');
      case VideoPlatform.twitch:
        return _canShowTwitchInFeed;
      case VideoPlatform.directStream:
      case VideoPlatform.unknown:
        return true;
    }
  }

  bool get _canPaginateFeed => _selectedPlatform != 'twitch';

  bool get _showLoadMoreFooter =>
      _canPaginateFeed && (_hasMoreResults || _isLoadingMore);

  /// Explains missing sources in [_sourceNotice] and keeps a line for each in
  /// the Library's Source Health record. Call inside setState.
  void _reportSources(List<VideoItem> shown, {required bool isSearch}) {
    final health = _recommendationService.health;
    final counts = <String, int>{};
    for (final item in shown) {
      final key = LocalRecommendationService.sourceKeyOf(item);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final asked = SourceHealth.names.keys.where(
      (key) =>
          widget.library.isProviderEnabled(key) &&
          (_selectedPlatform == 'all' || _selectedPlatform == key),
    );
    final silent = <String>[];
    final nothingNew = <String>[];
    final lines = <String>[];
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final time = '${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}:${two(now.minute)}';

    for (final key in asked) {
      final name = SourceHealth.names[key]!;
      final reason = health.failures[key];
      final count = counts[key] ?? 0;
      if (reason != null) {
        silent.add(name);
        lines.add('$time  $name: $reason, $count videos');
      } else if (count == 0 && !isSearch && health.hasAnswered(key)) {
        nothingNew.add(name);
        lines.add('$time  $name: answered, nothing new, 0 videos');
      }
    }
    widget.library.addSourceHealth(lines).catchError((_) {});

    if (silent.length > 1 && silent.length == asked.length) {
      _sourceNotice =
          'No source answered. Check your internet connection, then tap to retry.';
    } else if (isHostedWeb && silent.length == 1 && silent.first == 'Odysee') {
      _sourceNotice = "Odysee's feed is not available on the web version. "
          'You can still paste an Odysee link.';
    } else if (silent.isNotEmpty) {
      _sourceNotice = '${silent.join(', ')} did not answer. Tap to retry.';
    } else if (nothingNew.isNotEmpty) {
      _sourceNotice = 'No new ${nothingNew.join(', ')} videos right now.';
    } else {
      _sourceNotice = null;
    }
  }

  Future<void> _loadFeed({String? explicitQuery}) async {
    if (!mounted) return;
    if (!_isPlatformChipVisible(_selectedPlatform)) {
      _selectedPlatform = 'all';
    }
    final generation = ++_loadGeneration;
    setState(() {
      _isLoading = true;
      _isLoadingMore = false;
      _hasMoreResults = false;
      _currentPage = 1;
      _errorMessage = null;
      _sourceNotice = null;
    });
    _recommendationService.health.beginLoad();

    try {
      // Favorites, topics and the Feed's memory must be loaded first.
      await widget.library.init();
      if (!mounted || generation != _loadGeneration) return;
      final queryText = (explicitQuery ?? _searchController.text).trim();
      final isFreshBrowse =
          queryText.isEmpty && !_recommendationService.hasLocalTasteSignals;
      final topic = isFreshBrowse
          ? 'Starter vibe: News, Sports, Science & Trailers'
          : _recommendationService.deriveQueryFromHistory(
              explicitQuery: queryText,
            );
      final connectedHosts = await _getConnectedPeerTubeHosts();

      Future<List<VideoItem>> Function()? fetchExtraTier2;
      if (queryText.isEmpty &&
          (_selectedPlatform == 'all' || _selectedPlatform == 'peertube') &&
          widget.library.isProviderEnabled('peertube') &&
          connectedHosts.isNotEmpty) {
        final ptProvider = PeerTubeProvider(vault: widget.vault);
        fetchExtraTier2 = () async {
          final subGroups = await Future.wait(
            connectedHosts.take(2).map((host) async {
              try {
                final subItems = await ptProvider
                    .fetchSubscriptionsFeed(instanceHost: host)
                    .timeout(
                      const Duration(seconds: 7),
                      onTimeout: () => const <VideoItem>[],
                    );
                return subItems.take(5).toList();
              } catch (_) {
                return const <VideoItem>[];
              }
            }),
          );
          return [for (final group in subGroups) ...group];
        };
      }

      final seenVideoIds = <String>{};
      if (_selectedPlatform == 'all' && queryText.isEmpty && !isFreshBrowse) {
        var skippedShown = false;
        bool wasShown(VideoItem item) {
          final shown = widget.library.wasShownInFeed(
            LocalRecommendationService.videoIdentityKeys(item),
          );
          if (shown) skippedShown = true;
          return shown;
        }

        FeedCycleSession startCycle({required bool skipShown}) =>
            _recommendationService.startFeedCycle(
              seenVideoIds: seenVideoIds,
              connectedPeerTubeHosts: connectedHosts,
              fetchExtraTier2: fetchExtraTier2,
              isAllowed: (item) =>
                  !_dismissedUrls.contains(item.originalUrl) &&
                  !(skipShown && wasShown(item)),
            );
        var cycle = startCycle(skipShown: true);
        var firstPage = await cycle.nextPage();
        if (!mounted || generation != _loadGeneration) return;
        if (firstPage.isEmpty && skippedShown) {
          // Nothing new right now: older videos are better than an empty Feed.
          cycle = startCycle(skipShown: false);
          firstPage = await cycle.nextPage();
        }
        if (!mounted || generation != _loadGeneration) return;
        _lastFeedConfigSignature = _computeFeedConfigSignature();
        setState(() {
          _items = firstPage;
          _seenVideoIds = seenVideoIds;
          _feedCycle = cycle;
          _activeTopicLabel = topic;
          _activeSearchQuery = queryText;
          _isFreshBrowseFeed = false;
          _currentPage = 1;
          _hasMoreResults = firstPage.isNotEmpty && cycle.hasMore;
          _isLoading = false;
          _reportSources(firstPage, isSearch: false);
        });
        return;
      }

      final results = await _recommendationService.fetchFeed(
        query: queryText.isEmpty ? null : queryText,
        platformFilter: _selectedPlatform,
        connectedPeerTubeHosts: connectedHosts,
        page: 1,
        fetchExtraTier2: fetchExtraTier2,
      );
      if (!mounted || generation != _loadGeneration) return;

      final combined = <VideoItem>[];
      for (final item in results) {
        if (!_isItemAllowedByProviderSettings(item)) {
          continue;
        }
        if (widget.library.isBlockedVideo(item)) continue;
        if (!widget.library.includeShorts &&
            LocalRecommendationService.isShortVideo(item)) {
          continue;
        }
        if (_dismissedUrls.contains(item.originalUrl)) continue;
        final ids = LocalRecommendationService.videoIdentityKeys(item);
        if (ids.any(seenVideoIds.contains)) continue;
        seenVideoIds.addAll(ids);
        combined.add(item);
      }

      final channelCapped = LocalRecommendationService.capPerChannelItems(
        combined,
        widget.library.favoriteChannels,
        maxPerChannel: LocalRecommendationService.favoriteChannelUploadLimit,
      );

      final List<VideoItem> balancedCombined;
      if (isFreshBrowse && _selectedPlatform != 'twitch') {
        // Preserve cold-start category showcase (News -> Sports -> Science -> Trailers)
        // while enforcing maxConsecutivePerProvider = 2 on "All" without artificial host truncation.
        balancedCombined = _selectedPlatform == 'all'
            ? LocalRecommendationService.enforceMaxConsecutivePerProvider(
                channelCapped,
                maxConsecutivePerProvider: 2,
              )
            : channelCapped;
      } else if (_selectedPlatform == 'twitch') {
        balancedCombined = channelCapped;
      } else {
        // Keep each provider's bucket sorted newest-first independently with
        // starred ★ Favorites at the top of their own provider's bucket:
        // - On "All": merge all enabled provider buckets 2-by-2 and enforce
        //   maxConsecutivePerProvider = 2.
        // - On single-provider chips: show all starred ★ Favorites for that
        //   provider interleaved round-robin at the top before discovery items.
        final interleaved =
            LocalRecommendationService.interleaveProviderBuckets(
          channelCapped,
          maxConsecutivePerProvider: 2,
          dislikedTopics: widget.library.dislikedTopics,
          favorites: widget.library.favoriteChannels,
        );
        balancedCombined = _selectedPlatform == 'all'
            ? LocalRecommendationService.enforceMaxConsecutivePerProvider(
                interleaved,
                maxConsecutivePerProvider: 2,
              )
            : interleaved;
      }

      if (!mounted || generation != _loadGeneration) return;
      _lastFeedConfigSignature = _computeFeedConfigSignature();
      setState(() {
        _items = balancedCombined;
        _seenVideoIds = seenVideoIds;
        _feedCycle = null;
        _activeTopicLabel = topic;
        _activeSearchQuery = queryText;
        _isFreshBrowseFeed = isFreshBrowse;
        _currentPage = 1;
        _hasMoreResults =
            _selectedPlatform != 'twitch' && balancedCombined.isNotEmpty;
        _isLoading = false;
        _reportSources(balancedCombined, isSearch: queryText.isNotEmpty);
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _errorMessage = 'Could not load recommendations: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (!mounted ||
        _isLoading ||
        _isLoadingMore ||
        !_hasMoreResults ||
        !_canPaginateFeed) {
      return;
    }

    final generation = _loadGeneration;
    final nextPage = _currentPage + 1;
    final queryText = _activeSearchQuery;
    final platform = _selectedPlatform;
    final cycle = _feedCycle;

    setState(() => _isLoadingMore = true);

    try {
      if (cycle != null) {
        final page = await cycle.nextPage();
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _items = [..._items, ...page];
          _currentPage = nextPage;
          _hasMoreResults = cycle.hasMore;
          _isLoadingMore = false;
        });
        if (page.isEmpty && cycle.hasMore) _showLoadMoreError();
        return;
      }

      final connectedHosts = await _getConnectedPeerTubeHosts();
      final results = await _recommendationService.fetchFeed(
        query: queryText.isEmpty ? null : queryText,
        platformFilter: platform,
        connectedPeerTubeHosts: connectedHosts,
        page: nextPage,
      );
      if (!mounted || generation != _loadGeneration) return;

      final freshItems = <VideoItem>[];
      for (final item in results) {
        if (!_isItemAllowedByProviderSettings(item)) continue;
        if (widget.library.isBlockedVideo(item)) continue;
        if (!widget.library.includeShorts &&
            LocalRecommendationService.isShortVideo(item)) {
          continue;
        }
        if (_dismissedUrls.contains(item.originalUrl)) continue;
        final ids = LocalRecommendationService.videoIdentityKeys(item);
        if (ids.any(_seenVideoIds.contains)) continue;
        _seenVideoIds.addAll(ids);
        freshItems.add(item);
      }

      if (freshItems.isEmpty) {
        setState(() {
          _isLoadingMore = false;
          _hasMoreResults = false;
        });
        return;
      }

      final List<VideoItem> balancedPage;
      if (_isFreshBrowseFeed && platform != 'twitch') {
        // Preserve cold-start category order on pagination while enforcing
        // global per-channel cap and 2-by-2 provider continuity on "All".
        final channelCapped = LocalRecommendationService.capPerChannelItems(
          freshItems,
          widget.library.favoriteChannels,
          maxPerChannel: LocalRecommendationService.favoriteChannelUploadLimit,
          existingItems: _items,
        );
        balancedPage = platform == 'all'
            ? LocalRecommendationService.enforceMaxConsecutivePerProvider(
                channelCapped,
                maxConsecutivePerProvider: 2,
                existingItems: _items,
              )
            : channelCapped;
      } else {
        // Enforce global max-2-per-channel across ALL loaded pages and append
        // new unique results using the same 2-by-2 provider rotation.
        LocalRecommendationService.sortNewestFirst(freshItems);
        final cappedFresh = LocalRecommendationService.capPerChannelItems(
          freshItems,
          widget.library.favoriteChannels,
          maxPerChannel: LocalRecommendationService.favoriteChannelUploadLimit,
          existingItems: _items,
        );

        if (cappedFresh.isEmpty) {
          setState(() {
            _isLoadingMore = false;
            _hasMoreResults = false;
          });
          return;
        }

        final interleaved = platform == 'twitch'
            ? cappedFresh
            : LocalRecommendationService.interleaveProviderBuckets(
                cappedFresh,
                maxConsecutivePerProvider: 2,
                dislikedTopics: widget.library.dislikedTopics,
                favorites: widget.library.favoriteChannels,
              );
        balancedPage = platform == 'all'
            ? LocalRecommendationService.enforceMaxConsecutivePerProvider(
                interleaved,
                maxConsecutivePerProvider: 2,
                existingItems: _items,
              )
            : interleaved;
      }

      if (balancedPage.isEmpty) {
        setState(() {
          _isLoadingMore = false;
          _hasMoreResults = false;
        });
        return;
      }

      setState(() {
        _items = [..._items, ...balancedPage];
        _currentPage = nextPage;
        _isLoadingMore = false;
      });
    } catch (_) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() => _isLoadingMore = false);
      _showLoadMoreError();
    }
  }

  void _showLoadMoreError() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not load more results. Try again.'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Widget _buildLoadMoreFooter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Center(
        child: _isLoadingMore
            ? const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.amber,
                    ),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Loading more results...',
                    style: TextStyle(color: Colors.white60, fontSize: 13),
                  ),
                ],
              )
            : OutlinedButton.icon(
                onPressed: _loadMore,
                icon: const Icon(
                  Icons.expand_more,
                  color: Colors.amber,
                  size: 18,
                ),
                label: const Text(
                  'Load More',
                  style: TextStyle(
                    color: Colors.amber,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A1A1A),
                  side: BorderSide(
                    color: Colors.amber.withValues(alpha: 0.65),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
      ),
    );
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
      case VideoPlatform.odysee:
        return (
          label: 'ODYSEE',
          bg: const Color(0xFFC2185B),
          fg: Colors.white,
        );
      case VideoPlatform.twitch:
        return (
          label: 'TWITCH',
          bg: const Color(0xFF6441A5),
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

  String? _formatDuration(VideoItem item) {
    final totalSeconds = item.durationSeconds;
    if (totalSeconds <= 0) return null;
    final duration = Duration(seconds: totalSeconds);
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    final seconds = duration.inSeconds.remainder(60);
    final secStr = seconds.toString().padLeft(2, '0');
    if (hours > 0) {
      final minStr = minutes.toString().padLeft(2, '0');
      return '$hours:$minStr:$secStr';
    }
    return '${duration.inMinutes}:$secStr';
  }

  ({String label, Color bg, Color fg})? _formatTagStyle(VideoItem item) {
    final totalSeconds = item.durationSeconds;
    if (totalSeconds <= 0) return null;

    if (totalSeconds <= 60) {
      return (
        label: 'SHORT',
        bg: const Color(0xFF6A1B9A),
        fg: Colors.white,
      );
    }

    if (totalSeconds >= 45 * 60) {
      final titleLower = item.title.toLowerCase();
      final tagsLower = item.tags.join(' ').toLowerCase();
      final isMovie = totalSeconds >= 75 * 60 ||
          item.instanceHost == 'archive.org' ||
          titleLower.contains('movie') ||
          titleLower.contains('film') ||
          titleLower.contains('feature') ||
          tagsLower.contains('movie') ||
          tagsLower.contains('film');
      return isMovie
          ? (
              label: 'MOVIE',
              bg: const Color(0xFF1A237E),
              fg: Colors.amberAccent,
            )
          : (
              label: 'LONG',
              bg: const Color(0xFF37474F),
              fg: Colors.white,
            );
    }

    return null;
  }

  String? _formatRelativePublishedAt(DateTime? publishedAt) {
    if (publishedAt == null) return null;
    final diff = DateTime.now().toUtc().difference(publishedAt.toUtc());
    if (diff.isNegative || diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    if (diff.inDays < 30) return '${(diff.inDays / 7).floor()}w ago';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
    return '${(diff.inDays / 365).floor()}y ago';
  }

  Future<void> _handleMoreMyKind(VideoItem item) async {
    final keywords = _recommendationService.extractTopicKeywordsForVideo(item);
    if (keywords.isNotEmpty) {
      await widget.library.boostTopics(keywords);
    }
    if (!mounted) return;
    setState(() => _boostedUrls.add(item.originalUrl));
    widget.onLibraryChanged?.call();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          keywords.isNotEmpty
              ? 'Boosted topics: ${keywords.take(3).join(', ')}'
              : 'Saved taste preference for future Feed refreshes',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _handleDontLike(VideoItem item) async {
    final choice = await showDontLikeChoiceSheet(
      context,
      channelName: item.channelName,
    );
    if (choice == null || !mounted) return;

    if (choice == DontLikeChoice.lessLikeThis) {
      await widget.library.dislikeFamily(
        _recommendationService.extractWordFamilyForVideo(item),
      );
      if (!mounted) return;
      setState(() {
        _dismissedUrls.add(item.originalUrl);
        _boostedUrls.remove(item.originalUrl);
        _items.removeWhere((v) => v.originalUrl == item.originalUrl);
      });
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

    await widget.library.blockChannelFromVideo(item);
    if (!mounted) return;
    setState(() {
      _dismissedUrls.add(item.originalUrl);
      _boostedUrls.remove(item.originalUrl);
      _items.removeWhere(
        (v) =>
            v.originalUrl == item.originalUrl ||
            widget.library.isBlockedVideo(v),
      );
    });
    widget.onLibraryChanged?.call();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Channel blocked'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  /// Remembers a card of the "All" Feed once it is drawn, so videos the user
  /// never scrolled to can still come up later.
  void _rememberShown(VideoItem item) {
    if (_feedCycle == null || !_isTabVisible) return;
    final keys = LocalRecommendationService.videoIdentityKeys(item);
    if (!widget.library.markShownInFeed(keys)) return;
    _feedMemorySaveTimer?.cancel();
    _feedMemorySaveTimer = Timer(const Duration(seconds: 2), _saveFeedMemory);
  }

  Future<void> _saveFeedMemory() async {
    try {
      await widget.library.saveFeedMemory();
    } catch (_) {
      // The Feed still works; these videos may just come back after a restart.
    }
  }

  void _handleCardTap(VideoItem item) {
    widget.onPlayVideo(item);
  }

  @override
  void dispose() {
    if (_feedMemorySaveTimer?.isActive ?? false) {
      _feedMemorySaveTimer!.cancel();
      _saveFeedMemory();
    }
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _isTabVisible = Visibility.of(context);
    final showTwitchChip = _canShowTwitchInFeed;
    final showYouTubeChip = widget.library.isProviderEnabled('youtube');
    final showPeerTubeChip = widget.library.isProviderEnabled('peertube');
    final showOdyseeChip = widget.library.isProviderEnabled('odysee');
    final showArchiveChip = widget.library.isProviderEnabled('archive');

    if (!_isPlatformChipVisible(_selectedPlatform)) {
      _selectedPlatform = 'all';
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadFeed();
      });
    } else if (_items.any((v) => !_isItemAllowedByProviderSettings(v))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          final allowed =
              _items.where(_isItemAllowedByProviderSettings).toList();
          if (_feedCycle != null) {
            _items = allowed;
          } else if (_selectedPlatform == 'all' && !_isFreshBrowseFeed) {
            final interleaved =
                LocalRecommendationService.interleaveProviderBuckets(
              allowed,
              maxConsecutivePerProvider: 2,
              dislikedTopics: widget.library.dislikedTopics,
              favorites: widget.library.favoriteChannels,
            );
            _items = LocalRecommendationService.enforceMaxConsecutivePerProvider(
              interleaved,
              maxConsecutivePerProvider: 2,
            );
          } else if (_selectedPlatform == 'all') {
            _items = LocalRecommendationService.enforceMaxConsecutivePerProvider(
              allowed,
              maxConsecutivePerProvider: 2,
            );
          } else {
            _items = allowed;
          }
        });
      });
    }

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        // On a narrow phone browser both are smaller, so they fit side by side.
        title: Text(
          'Discover & Feed',
          style: isHostedWeb && MediaQuery.sizeOf(context).width < 480
              ? const TextStyle(fontSize: 16)
              : null,
        ),
        flexibleSpace: isHostedWeb
            ? IgnorePointer(
                child: Center(
                  child: Text(
                    'Web Edition',
                    style: TextStyle(
                      color: Colors.amber,
                      fontSize:
                          MediaQuery.sizeOf(context).width < 480 ? 12 : 14,
                    ),
                  ),
                ),
              )
            : null,
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Refresh suggestions',
            icon: const Icon(Icons.refresh, color: Colors.amber),
            onPressed: () => _loadFeed(),
          ),
          const InfoButton(),
          const WebFullTabCloseButton(),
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
                          'Search videos (use "quotes" for exact phrase)...',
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
                if (showTwitchChip) ...[
                  const SizedBox(width: 8),
                  _buildFilterChip('Twitch', 'twitch'),
                ],
                if (showYouTubeChip) ...[
                  const SizedBox(width: 8),
                  _buildFilterChip('YouTube', 'youtube'),
                ],
                if (showPeerTubeChip) ...[
                  const SizedBox(width: 8),
                  _buildFilterChip('PeerTube', 'peertube'),
                ],
                if (showOdyseeChip) ...[
                  const SizedBox(width: 8),
                  _buildFilterChip('Odysee', 'odysee'),
                ],
                if (showArchiveChip) ...[
                  const SizedBox(width: 8),
                  _buildFilterChip('Archive', 'archive'),
                ],
              ],
            ),
          ),
          if (_activeTopicLabel.isNotEmpty &&
              !_isLoading &&
              (!_isFreshBrowseFeed ||
                  (!widget.library.starterBannerDismissed &&
                      widget.library.effectiveInteractionCount < 3)))
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: _isFreshBrowseFeed && _activeSearchQuery.isEmpty
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F1B12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: Colors.amber.withValues(alpha: 0.35),
                        ),
                      ),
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
                              '$_activeTopicLabel • Tap 👍/👎 to tune your feed',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () async {
                              await widget.library.dismissStarterBanner();
                              if (mounted) setState(() {});
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: const Padding(
                              padding: EdgeInsets.all(2),
                              child: Icon(
                                Icons.close,
                                size: 15,
                                color: Colors.white54,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : Row(
                      children: [
                        const Icon(
                          Icons.auto_awesome,
                          size: 14,
                          color: Colors.amber,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _activeSearchQuery.isEmpty
                                ? 'Suggested from local history: "$_activeTopicLabel"'
                                : 'Results for: $_activeTopicLabel',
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

          if (_sourceNotice != null && !_isLoading)
            InkWell(
              onTap: () => _loadFeed(),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 4),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      size: 14,
                      color: Colors.amber,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _sourceNotice!,
                        style: const TextStyle(
                          color: Colors.amber,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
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
                                'No results found for $_activeTopicLabel. Try another search term or switch platforms.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white54),
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            color: Colors.amber,
                            onRefresh: () => _loadFeed(),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final maxWidth = constraints.maxWidth;
                                if (maxWidth < 600) {
                                  return ListView.builder(
                                    padding: const EdgeInsets.fromLTRB(
                                      12,
                                      6,
                                      12,
                                      16,
                                    ),
                                    itemCount: _items.length +
                                        (_showLoadMoreFooter ? 1 : 0),
                                    itemBuilder: (context, index) {
                                      if (index >= _items.length) {
                                        return _buildLoadMoreFooter();
                                      }
                                      return _buildVideoCard(_items[index]);
                                    },
                                  );
                                }

                                const maxGridWidth = 1680.0;
                                const horizontalPadding = 16.0;
                                const crossAxisSpacing = 14.0;
                                const mainAxisSpacing = 14.0;
                                final effectiveWidth =
                                    maxWidth > maxGridWidth
                                        ? maxGridWidth
                                        : maxWidth;
                                final crossAxisCount = maxWidth >= 1480
                                    ? 4
                                    : (maxWidth >= 1100 ? 3 : 2);
                                final cardWidth = (effectiveWidth -
                                        horizontalPadding * 2 -
                                        crossAxisSpacing *
                                            (crossAxisCount - 1)) /
                                    crossAxisCount;
                                final mainAxisExtent =
                                    (cardWidth * 9 / 16) + 150.0;

                                return Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: maxGridWidth,
                                    ),
                                    child: CustomScrollView(
                                      slivers: [
                                        SliverPadding(
                                          padding: EdgeInsets.fromLTRB(
                                            horizontalPadding,
                                            8,
                                            horizontalPadding,
                                            _showLoadMoreFooter ? 8 : 20,
                                          ),
                                          sliver: SliverGrid(
                                            gridDelegate:
                                                SliverGridDelegateWithFixedCrossAxisCount(
                                              crossAxisCount: crossAxisCount,
                                              crossAxisSpacing:
                                                  crossAxisSpacing,
                                              mainAxisSpacing: mainAxisSpacing,
                                              mainAxisExtent: mainAxisExtent,
                                            ),
                                            delegate:
                                                SliverChildBuilderDelegate(
                                              (context, index) {
                                                return _buildVideoCard(
                                                  _items[index],
                                                  isGridCard: true,
                                                );
                                              },
                                              childCount: _items.length,
                                            ),
                                          ),
                                        ),
                                        if (_showLoadMoreFooter)
                                          SliverToBoxAdapter(
                                            child: _buildLoadMoreFooter(),
                                          ),
                                      ],
                                    ),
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

  Widget _buildVideoCard(VideoItem item, {bool isGridCard = false}) {
    _rememberShown(item);
    final badge = _badgeStyle(item);
    final formatTag = _formatTagStyle(item);
    final durationLabel = _formatDuration(item);
    final relativeTime = _formatRelativePublishedAt(item.publishedAt);
    final isPossibleAi = AiContentDetector.isPossibleAiItem(item);
    final isSaved = widget.library.isBookmarked(item.originalUrl);
    final isBoosted = _boostedUrls.contains(item.originalUrl);
    final isFavoriteChannel = widget.library.isFavoriteVideo(item);
    final thumbUrl = item.thumbnailUrl?.trim() ?? '';
    final channelText = item.channelName.trim();

    return Card(
      color: const Color(0xFF1A1A1A),
      margin: isGridCard ? EdgeInsets.zero : const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: isFavoriteChannel
            ? const BorderSide(color: Colors.amber, width: 1.5)
            : BorderSide.none,
      ),
      child: InkWell(
        onTap: () => _handleCardTap(item),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 16:9 Thumbnail + Platform/Format Tags, Favorite Badge & Duration Pill
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  UsherNetworkThumbnail(
                    thumbnailUrl: thumbUrl,
                    originalUrl: item.originalUrl,
                    fit: BoxFit.cover,
                    placeholder: Container(
                      color: const Color(0xFF262626),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.play_circle_outline,
                        color: Colors.white38,
                        size: 44,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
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
                        if (formatTag != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: formatTag.bg.withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: Colors.white24,
                                width: 0.6,
                              ),
                            ),
                            child: Text(
                              formatTag.label,
                              style: TextStyle(
                                color: formatTag.fg,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                        ],
                      ],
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
                  if (durationLabel != null)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.84),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          durationLabel,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.3,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // Title, Channel, Relative Timestamp + Inline Possible AI Pill & Bookmark Action
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.displayTitle,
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
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            if (channelText.isNotEmpty)
                              Flexible(
                                child: Text(
                                  channelText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12.5,
                                  ),
                                ),
                              ),
                            if (relativeTime != null)
                              Text(
                                channelText.isNotEmpty
                                    ? ' • $relativeTime'
                                    : relativeTime,
                                maxLines: 1,
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 12,
                                ),
                              ),
                            if (isPossibleAi) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.amber.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: Colors.amber.withValues(alpha: 0.8),
                                    width: 0.9,
                                  ),
                                ),
                                child: const Text(
                                  AiContentDetector.badgeLabel,
                                  style: TextStyle(
                                    color: Colors.amber,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                            ],
                          ],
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

            if (isGridCard) const Spacer(),

            // Two-Button Taste Controls
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                children: [
                  Flexible(
                    child: OutlinedButton(
                      onPressed: () => _handleMoreMyKind(item),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        backgroundColor: isBoosted
                            ? Colors.amber.withValues(alpha: 0.16)
                            : Colors.transparent,
                        side: BorderSide(
                          color: isBoosted ? Colors.amber : Colors.white12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: Text(
                        '👍 More My Kind',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isBoosted ? Colors.amber : Colors.white70,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: OutlinedButton(
                      onPressed: () => _handleDontLike(item),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        side: const BorderSide(color: Colors.white12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: const Text(
                        "👎 Don't Like",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white60,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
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
