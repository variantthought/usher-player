import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import '../../core/models/video_item.dart';
import '../../core/services/ai_content_detector.dart';
import '../../core/services/feed_return.dart';
import '../../core/services/feed_balance.dart';
import '../../core/services/local_recommendation_service.dart';
import '../../core/services/source_health.dart';
import '../../core/storage/local_library.dart';
import '../../core/storage/library_last_feed.dart';
import '../../core/storage/secure_vault.dart';
import '../../providers/peertube_provider.dart';
import '../../router/player_router.dart';
import '../widgets/ai_reason.dart';
import '../widgets/info_button.dart';
import '../widgets/dont_like_sheet.dart';
import '../widgets/seen_on_screen.dart';
import '../widgets/two_finger_zoom.dart';
import '../widgets/usher_network_thumbnail.dart';
import '../widgets/web_edition_label.dart';
import '../widgets/web_full_tab_close_button.dart';

class SubscriptionsFeedScreen extends StatefulWidget {
  final LocalLibrary library;
  final SecureVault vault;
  final ValueChanged<VideoItem> onPlayVideo;
  final VoidCallback? onLibraryChanged;
  final int libraryRevision;
  final DateTime Function()? clock;

  const SubscriptionsFeedScreen({
    super.key,
    required this.library,
    required this.vault,
    required this.onPlayVideo,
    this.onLibraryChanged,
    this.libraryRevision = 0,
    this.clock,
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
  /// Replaced on refresh; [LocalLibrary.lastShownInFeed] covers earlier Feeds.
  Set<String> _seenVideoIds = <String>{};

  /// Set while the "All" Feed runs the 12-card cycle; null for searches,
  /// single-provider chips and the starter Feed.
  FeedCycleSession? _feedCycle;
  DateTime? _feedStartedAt;

  /// False while another tab covers the Feed, which stays built underneath.
  bool _isTabVisible = true;

  /// Tracks time away and signals when the user returns after 30+ minutes.
  final _feedReturn = FeedReturn();

  /// Listens to app lifecycle (page hidden/shown).
  late final AppLifecycleListener _pageListener;

  Timer? _feedMemorySaveTimer;

  /// Make Room: preference cards really seen, waiting for the user to scroll
  /// on. The one he stops at, or opens, is not passed by.
  final Map<String, VideoItem> _seenCards = {};
  final Set<String> _boostedUrls = <String>{};
  final Set<String> _dismissedUrls = <String>{};
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMoreResults = false;
  int _currentPage = 1;
  int _loadGeneration = 0;
  String? _errorMessage;

  /// The reason of each saved card, by original URL.
  Map<String, FeedReason> _savedReasons = {};
  String? _savedLastFavoriteUrl;
  /// True while the saved cards are on screen: at opening, and after a toggle.
  bool _showingSavedFeed = false;
  /// True while a new Feed is being prepared behind the saved cards.
  bool _preparingNewFeed = false;
  /// The new Feed's first page, waiting to swap in after the user scrolls.
  List<VideoItem>? _preparedItems;
  FeedCycleSession? _preparedCycle;
  Timer? _refreshBehindTimer;

  /// Tabs Remember: what each tab showed when the user left it.
  final Map<String, _TabFeed> _tabFeeds = {};
  static const Duration _tabFeedAge = Duration(minutes: 30);
  DateTime? _loadedAt;

  /// The new list of a site's own tab, ready behind the one on screen: to show
  /// it from the top, or to go on with it below.
  ({VoidCallback show, VoidCallback append})? _pendingNewFeed;

  /// One Long Feed: the user reached the end and tapped Load More before the
  /// new Feed was ready. It goes on below, and he keeps his place.
  bool _appendWhenReady = false;

  /// A new list behind did not come. Load More asks for it again.
  bool _behindFailed = false;

  /// When the new Feed that waits behind was ready.
  DateTime? _readyAt;

  /// The page and the Feed in the store of the last Feed.
  (List<VideoItem>, FeedCycleSession)? _lastSaved;

  /// The load that works behind the cards on screen, without the wheel.
  int? _behindGeneration;
  bool get _isWorkingBehind =>
      _preparingNewFeed || _behindGeneration == _loadGeneration;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();
  /// The cycle's own seen-video set for the prepared new Feed.
  Set<String>? _preparedSeenVideoIds;
  final ScrollController _scrollController = ScrollController();

  /// Whether the list is at the top right now (no clients = top).
  bool get _isFeedAtTop =>
      !_scrollController.hasClients ||
      _scrollController.position.pixels <= 1;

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
    _openFeed();
    _pageListener = AppLifecycleListener(
      onHide: () => _onFeedVisibility(page: false),
      onShow: () => _onFeedVisibility(page: true),
    );
  }

  void _onFeedVisibility({bool? tab, bool? page}) {
    if (!mounted) return;
    final isBack = _feedReturn.setVisible(
      tab: tab,
      page: page,
      now: widget.clock?.call(),
    );
    if (isBack &&
        !_isLoading &&
        !_preparingNewFeed &&
        _searchController.text.isEmpty &&
        _activeSearchQuery.isEmpty) {
      _renew();
    }
  }

  @override
  void didUpdateWidget(covariant SubscriptionsFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.libraryRevision != oldWidget.libraryRevision) {
      final nextSignature = _computeFeedConfigSignature();
      if (nextSignature != _lastFeedConfigSignature) {
        String sites(String signature) => signature.split('|').first;
        String settings(String signature) =>
            signature.substring(sites(signature).length);
        final last = _lastFeedConfigSignature;
        _lastFeedConfigSignature = nextSignature;
        final isSitesOnly = settings(last) == settings(nextSignature);
        _tabFeeds.removeWhere((tab, _) => !_isPlatformChipVisible(tab));
        _tabFeeds.forEach((tab, feed) {
          if (tab == 'all' || !isSitesOnly) feed.isStale = true;
        });
        if (!_isPlatformChipVisible(_selectedPlatform)) {
          _showTab('all', remember: false);
        } else if (_selectedPlatform != 'all' && isSitesOnly) {
          // Another site was turned on or off: nothing changes in this tab.
        } else if (!_refreshBehind()) {
          _loadFeed(behind: true);
        }
      } else if (!_isPlatformChipVisible(_selectedPlatform)) {
        _showTab('all', remember: false);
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
    // Saved cards (_feedCycle == null while _showingSavedFeed) keep their
    // saved order and are never reordered.
    _items = _selectedPlatform == 'all' &&
            _feedCycle == null &&
            !_showingSavedFeed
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

  bool _isPlatformChipVisible(String platformKey) {
    switch (platformKey) {
      case 'all':
        return true;
      case 'twitch':
        return widget.library.isProviderEnabled('twitch');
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
        return widget.library.isProviderEnabled('twitch');
      case VideoPlatform.directStream:
      case VideoPlatform.unknown:
        return true;
    }
  }

  bool get _canPaginateFeed => _selectedPlatform != 'twitch';

  /// A new Feed waits, or is on its way, behind the cards on screen. Load More
  /// goes on with it.
  bool get _hasNewFeedBehind =>
      _activeSearchQuery.isEmpty &&
      ((_selectedPlatform == 'all' && _showingSavedFeed) ||
          _pendingNewFeed != null ||
          _behindGeneration == _loadGeneration ||
          _behindFailed);

  bool get _showLoadMoreFooter =>
      _hasNewFeedBehind ||
      (_canPaginateFeed && (_hasMoreResults || _isLoadingMore));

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
    } else if (silent.isNotEmpty) {
      _sourceNotice = '${silent.join(', ')} did not answer. Tap to retry.';
    } else if (nothingNew.isNotEmpty) {
      _sourceNotice = 'No new ${nothingNew.join(', ')} videos right now.';
    } else {
      _sourceNotice = null;
    }
  }

  /// Quick Toggle: after a change of settings, the cards that may stay remain
  /// on screen, without the wheel, and the new Feed is prepared behind them,
  /// once the user has finished with the toggles. Returns false when there is
  /// nothing to keep, and the Feed has to be loaded as usual.
  bool _refreshBehind({bool isNow = false}) {
    final cycle = _feedCycle;
    if (_isLoading ||
        _selectedPlatform != 'all' ||
        _activeSearchQuery.isNotEmpty ||
        _searchController.text.trim().isNotEmpty ||
        (cycle == null && !_showingSavedFeed)) {
      return false;
    }
    final kept = LocalRecommendationService.filterFeedItems(
      _items,
      widget.library,
    );
    if (kept.isEmpty) return false;
    if (cycle != null) {
      _savedReasons = {
        for (final item in kept)
          if (_reasonOf(item) case final reason?) item.originalUrl: reason,
      };
      _savedLastFavoriteUrl = cycle.lastFavoriteUrl;
    }
    // Whatever is still on its way belongs to the old settings.
    final generation = ++_loadGeneration;
    _dropPreparedFeed();
    _items = kept;
    _feedCycle = null;
    _showingSavedFeed = true;
    _isLoadingMore = false;
    _hasMoreResults = false;
    _sourceNotice = null;
    _errorMessage = null;
    _refreshBehindTimer?.cancel();
    if (isNow) {
      _behindWork = _prepareNewFeed();
      return true;
    }
    _refreshBehindTimer = Timer(const Duration(seconds: 1), () {
      if (!mounted || generation != _loadGeneration) return;
      _prepareNewFeed();
    });
    return true;
  }

  Future<void>? _behindWork;

  /// Makes the Feed new, with the cards on screen until it is ready. The wheel
  /// shows only when there is nothing to keep, and for a search.
  Future<void> _renew() async {
    if (_isLoading ||
        _items.isEmpty ||
        _errorMessage != null ||
        _activeSearchQuery.isNotEmpty ||
        _searchController.text.trim().isNotEmpty) {
      return _loadFeed();
    }
    if (_refreshBehind(isNow: true)) {
      setState(() {});
      await _behindWork;
      return;
    }
    await _loadFeed(behind: true);
  }

  /// The user asked for it: go to the top, so that the new Feed comes in by
  /// itself.
  Future<void> _refresh() async {
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    final readyAt = _readyAt;
    if (readyAt != null && _now().difference(readyAt) < _tabFeedAge) {
      // It is ready already.
      final pending = _pendingNewFeed;
      if (pending != null) {
        _pendingNewFeed = null;
        pending.show();
        return;
      }
      if (_preparedItems != null && _showingSavedFeed) {
        _showPreparedFeed();
        return;
      }
    }
    await _renew();
  }

  /// Keeps what this tab shows, for when the user comes back to it.
  void _rememberTab() {
    if (_isLoading ||
        _items.isEmpty ||
        _errorMessage != null ||
        _activeSearchQuery.isNotEmpty) {
      return;
    }
    _tabFeeds[_selectedPlatform] = _TabFeed(
      items: _items,
      seenVideoIds: _seenVideoIds,
      cycle: _feedCycle,
      startedAt: _feedStartedAt,
      topicLabel: _activeTopicLabel,
      isFreshBrowse: _isFreshBrowseFeed,
      page: _currentPage,
      hasMore: _hasMoreResults,
      isLoadingMore: _isLoadingMore && _feedCycle != null,
      isSaved: _showingSavedFeed,
      savedReasons: Map.of(_savedReasons),
      savedLastFavoriteUrl: _savedLastFavoriteUrl,
      preparedItems: _preparedItems,
      preparedCycle: _preparedCycle,
      preparedSeenVideoIds: _preparedSeenVideoIds,
      readyAt: _readyAt,
      sourceNotice: _sourceNotice,
      offset: _scrollController.hasClients
          ? _scrollController.position.pixels
          : 0,
      loadedAt: _loadedAt,
      isStale: _isWorkingBehind ||
          _pendingNewFeed != null ||
          (_refreshBehindTimer?.isActive ?? false) ||
          (_showingSavedFeed && _preparedItems == null),
    );
  }

  /// Shows [platform]'s tab: as the user left it, else with its cards of the
  /// "All" Feed or the last saved Feed while its own are on their way.
  void _showTab(String platform, {bool remember = true}) {
    if (remember) _rememberTab();
    ++_loadGeneration;
    _refreshBehindTimer?.cancel();
    _dropPreparedFeed();
    _behindFailed = false;
    _seenCards.clear();
    _selectedPlatform = platform;
    if (_searchController.text.trim().isNotEmpty) {
      _items = const [];
      _loadFeed();
      return;
    }
    _activeSearchQuery = '';

    List<VideoItem> keep(List<VideoItem> items) =>
        LocalRecommendationService.filterFeedItems(
          items
              .where((v) => !_dismissedUrls.contains(v.originalUrl))
              .toList(),
          widget.library,
        );

    final feed = _tabFeeds.remove(platform);
    final kept = feed == null ? const <VideoItem>[] : keep(feed.items);
    if (feed != null && kept.isNotEmpty) {
      setState(() {
        _items = kept;
        _seenVideoIds = feed.seenVideoIds;
        _feedCycle = feed.cycle;
        _feedStartedAt = feed.startedAt;
        _activeTopicLabel = feed.topicLabel;
        _isFreshBrowseFeed = feed.isFreshBrowse;
        _currentPage = feed.page;
        _hasMoreResults = feed.hasMore;
        _isLoadingMore = feed.isLoadingMore;
        _showingSavedFeed = feed.isSaved;
        _savedReasons = feed.savedReasons;
        _savedLastFavoriteUrl = feed.savedLastFavoriteUrl;
        _preparedItems = feed.preparedItems;
        _preparedCycle = feed.preparedCycle;
        _preparedSeenVideoIds = feed.preparedSeenVideoIds;
        _readyAt = feed.preparedItems == null ? null : feed.readyAt;
        _sourceNotice = feed.sourceNotice;
        _loadedAt = feed.loadedAt;
        _errorMessage = null;
        _isLoading = false;
      });
      _goTo(feed.offset);
      final loadedAt = feed.loadedAt;
      if (feed.isStale ||
          loadedAt == null ||
          _now().difference(loadedAt) >= _tabFeedAge) {
        _renew();
      }
      return;
    }

    final all = _tabFeeds['all'];
    final fromAll = platform == 'all'
        ? const <VideoItem>[]
        : keep(all?.items ?? const [])
            .where(
              (v) => LocalRecommendationService.sourceKeyOf(v) == platform,
            )
            .toList();
    setState(() {
      _items = fromAll;
      _seenVideoIds = <String>{};
      _feedCycle = null;
      _isFreshBrowseFeed = false;
      _showingSavedFeed = false;
      _savedReasons = {
        for (final v in fromAll)
          if (all?.cycle?.reasonFor(v) ?? all?.savedReasons[v.originalUrl]
              case final reason?)
            v.originalUrl: reason,
      };
      _savedLastFavoriteUrl = null;
      _activeTopicLabel = _recommendationService.deriveQueryFromHistory();
      _currentPage = 1;
      _hasMoreResults = false;
      _isLoadingMore = false;
      _sourceNotice = null;
      _errorMessage = null;
      _isLoading = fromAll.isEmpty;
    });
    _goTo(0);
    if (platform == 'all') {
      _openFeed();
    } else {
      _loadFeed(behind: fromAll.isNotEmpty);
    }
  }

  /// Puts the list where it was, once its cards are there.
  void _goTo(double offset) {
    final generation = _loadGeneration;
    if (_scrollController.hasClients) _scrollController.jumpTo(offset);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      // Asked to renew at once: the cards are the same, so is the place.
      if (generation != _loadGeneration && generation + 1 != _loadGeneration) {
        return;
      }
      if (_scrollController.position.pixels != offset) {
        _scrollController.jumpTo(
          min(offset, _scrollController.position.maxScrollExtent),
        );
      }
    });
  }

  /// Cancels a Feed prepared behind the saved cards so it never swaps in.
  void _dropPreparedFeed() {
    _pendingNewFeed = null;
    _behindGeneration = null;
    _preparingNewFeed = false;
    _preparedItems = null;
    _preparedCycle = null;
    _readyAt = null;
    _appendWhenReady = false;
  }

  /// The new Feed did not come: the cards on screen stay, and Load More asks
  /// for it again.
  void _newFeedFailed() {
    final wasAsked = _appendWhenReady;
    _dropPreparedFeed();
    setState(() {
      _reportSources(const <VideoItem>[], isSearch: false);
      _isLoadingMore = false;
    });
    if (wasAsked) _showLoadMoreError();
  }

  /// Opens the Feed: shows the saved \"All\" Feed at once (without the wheel)
  /// and prepares the new Feed behind it, or loads normally when there is
  /// nothing saved. Opening only.
  Future<void> _openFeed() async {
    if (!mounted) return;
    if (!_isPlatformChipVisible(_selectedPlatform)) {
      _selectedPlatform = 'all';
    }
    final generation = _loadGeneration;
    await widget.library.init();
    if (!mounted || generation != _loadGeneration) return;
    // The first signature was made before the library was loaded. Without this,
    // the shell's first libraryRevision would look like a change of settings
    // and replace the saved Feed by the wheel.
    _lastFeedConfigSignature = _computeFeedConfigSignature();
    if (_selectedPlatform != 'all') {
      _loadFeed();
      return;
    }
    // No local taste signals means there is nothing meaningful saved: load
    // normally instead of showing a saved Feed.
    if (!_recommendationService.hasLocalTasteSignals) {
      _loadFeed();
      return;
    }
    final saved = await widget.library.readLastFeed();
    if (!mounted || generation != _loadGeneration) return;
    final cards = <VideoItem>[];
    final reasons = <String, FeedReason>{};
    String? lastFavoriteUrl;
    if (saved != null) {
      final surviving = LocalRecommendationService.filterFeedItems(
        [
          for (final c in saved.cards.followedBy(saved.spares)) c.video,
        ],
        widget.library,
      );
      final survivingUrls = surviving.map((v) => v.originalUrl).toSet();
      bool mayShow(LastFeedCard card) =>
          // A random video the user has already seen does not come back.
          !(_isRandom(card.reason) && _randomSeenAt(card.video) != null) &&
          // Neither does a card that has made room for another.
          !widget.library.hasMadeRoom(
            LocalRecommendationService.videoIdentityKeys(card.video),
            card.reason.kind.daysInPlace,
          ) &&
          survivingUrls.contains(card.video.originalUrl) &&
          !LocalRecommendationService.isTooOld(card.video);
      final inFeed = {for (final c in saved.cards) c.video.originalUrl};
      final spares = saved.spares
          .where((c) => mayShow(c) && !inFeed.contains(c.video.originalUrl))
          .toList();
      for (final card in saved.cards) {
        var shown = mayShow(card) ? card : null;
        if (shown == null) {
          // Its place goes to another video of the same site, so the Feed
          // keeps its 2 whole blocks: 24 cards, or 30 with Twitch.
          final site = LocalRecommendationService.sourceKeyOf(card.video);
          final same = spares.where((c) =>
              LocalRecommendationService.sourceKeyOf(c.video) == site);
          shown = (_isRandom(card.reason)
                  ? same.where((c) => _isRandom(c.reason))
                  : same)
              .firstOrNull;
          if (shown == null) continue;
          spares.remove(shown);
        }
        cards.add(shown.video);
        reasons[shown.video.originalUrl] = shown.reason;
      }
      lastFavoriteUrl = saved.lastFavoriteUrl;
      if (lastFavoriteUrl != null &&
          !cards.any((v) => v.originalUrl == lastFavoriteUrl)) {
        lastFavoriteUrl = null;
      }
    }
    if (cards.isNotEmpty) {
      setState(() {
        _items = cards;
        _savedReasons = reasons;
        _savedLastFavoriteUrl = lastFavoriteUrl;
        _activeTopicLabel = _recommendationService.deriveQueryFromHistory();
        _showingSavedFeed = true;
        _feedStartedAt = DateTime.now();
        _loadedAt = _now();
        _isLoading = false;
        _sourceNotice = null;
        _errorMessage = null;
      });
      _prepareNewFeed();
      return;
    }
    _loadFeed();
  }

  /// Prepares the new \"All\" Feed behind the saved cards, without the wheel.
  Future<void> _prepareNewFeed() async {
    if (_preparingNewFeed) return;
    _preparingNewFeed = true;
    _recommendationService.health.beginLoad();
    final generation = _loadGeneration;
    try {
      await widget.library.init();
      if (!mounted || generation != _loadGeneration || !_showingSavedFeed) {
        return;
      }
      final queryText = _searchController.text.trim();
      if (_selectedPlatform != 'all' || queryText.isNotEmpty) {
        _dropPreparedFeed();
        if (_isLoadingMore) setState(() => _isLoadingMore = false);
        return;
      }

      final connectedHosts = await _getConnectedPeerTubeHosts();

      Future<List<VideoItem>> Function()? fetchExtraTier2;
      if (_selectedPlatform == 'peertube' || _selectedPlatform == 'all') {
        if (widget.library.isProviderEnabled('peertube') &&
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
      }

      final seenVideoIds = <String>{};
      // The cards on screen now also count as seen.
      final onScreen = {
        for (final v in _items)
          ...LocalRecommendationService.videoIdentityKeys(v),
      };
      final openedAt = DateTime.now().millisecondsSinceEpoch;
      final cycle = _recommendationService.startFeedCycle(
        seenVideoIds: seenVideoIds,
        connectedPeerTubeHosts: connectedHosts,
        fetchExtraTier2: fetchExtraTier2,
        isAllowed: (item) => !_dismissedUrls.contains(item.originalUrl),
        lastShownAt: (item) => widget.library.lastShownInFeed(
          LocalRecommendationService.videoIdentityKeys(item),
        ),
        randomShownAt: (item) =>
            LocalRecommendationService.videoIdentityKeys(item)
                    .any(onScreen.contains)
                ? openedAt
                : _randomSeenAt(item),
      );
      // nextPage() already returns unique, filtered cards. Keep only the
      // dismissed URLs and filter again when the Feed is shown.
      final firstPage = await cycle.nextPage();
      if (!mounted || generation != _loadGeneration || !_showingSavedFeed) {
        return;
      }

      // New Feed empty: keep the saved cards, show the usual source notice,
      // never the error page. Never save an empty Feed.
      if (firstPage.isEmpty) {
        _newFeedFailed();
        return;
      }

      // Save the ready first page so it can be shown at the next opening.
      await _saveLastFeedPage(firstPage, cycle);
      if (!mounted || generation != _loadGeneration || !_showingSavedFeed) {
        return;
      }

      _preparedItems = firstPage;
      _preparedCycle = cycle;
      _preparedSeenVideoIds = seenVideoIds;
      _preparingNewFeed = false;
      _readyAt = _now();

      // At the top means where the list is right now, not whether the user
      // ever scrolled (no clients = top). Otherwise the saved cards stay, and
      // the new Feed goes on below them with Load More.
      if (_appendWhenReady) {
        _appendPreparedFeed();
      } else if (_isFeedAtTop) {
        _showPreparedFeed();
      } else {
        setState(() {});
      }
    } catch (_) {
      // New Feed failed: keep the saved cards, show the usual source notice,
      // never the error page.
      if (!mounted || generation != _loadGeneration || !_showingSavedFeed) {
        return;
      }
      _newFeedFailed();
    }
  }

  /// One Long Feed: the new Feed goes on below the cards on screen. Nothing
  /// above moves, and no video comes twice.
  void _appendPreparedFeed() {
    final items = _preparedItems;
    final cycle = _preparedCycle;
    if (items == null || cycle == null) return;
    _seenVideoIds = _preparedSeenVideoIds ?? <String>{};
    final below = cycle.continueBelow(items, _items);
    setState(() {
      _items = [..._items, ...below];
      _feedCycle = cycle;
      _loadedAt = _now();
      _currentPage = 1;
      _hasMoreResults = cycle.hasMore;
      _isLoadingMore = false;
      _isFreshBrowseFeed = false;
      _lastFeedConfigSignature = _computeFeedConfigSignature();
      _savedLastFavoriteUrl = null;
      _dropPreparedFeed();
      _preparedSeenVideoIds = null;
      _showingSavedFeed = false;
      _reportSources(items, isSearch: false);
    });
    unawaited(_saveLastFeedPage(items, cycle));
    if (below.isEmpty) _loadMore();
  }

  /// Load More while a new Feed waits, or is on its way, behind the cards.
  void _loadMoreOfNewFeed() {
    final pending = _pendingNewFeed;
    if (pending != null) {
      _pendingNewFeed = null;
      pending.append();
      return;
    }
    if (_preparedItems != null && _showingSavedFeed) {
      _appendPreparedFeed();
      return;
    }
    final isOnItsWay =
        _isWorkingBehind || (_refreshBehindTimer?.isActive ?? false);
    if (!isOnItsWay && !_showingSavedFeed) {
      _loadFeed(behind: true, isMore: true);
      return;
    }
    setState(() {
      _isLoadingMore = true;
      _appendWhenReady = true;
    });
    if (!isOnItsWay) _prepareNewFeed();
  }

  /// Shows the prepared new Feed, in place of the saved cards, from the top.
  /// Filters again at this moment and loads as a fresh Feed so Load More keeps
  /// working.
  void _showPreparedFeed() {
    final items = _preparedItems;
    final cycle = _preparedCycle;
    if (items == null || cycle == null) return;
    final shown = LocalRecommendationService.filterFeedItems(
      items.where((i) => !_dismissedUrls.contains(i.originalUrl)).toList(),
      widget.library,
    );
    setState(() {
      _items = shown;
      _feedCycle = cycle;
      _seenVideoIds = _preparedSeenVideoIds ?? <String>{};
      _feedStartedAt = DateTime.now();
      _loadedAt = _now();
      _activeTopicLabel = _recommendationService.deriveQueryFromHistory();
      _currentPage = 1;
      _hasMoreResults = cycle.hasMore;
      _isFreshBrowseFeed = false;
      _lastFeedConfigSignature = _computeFeedConfigSignature();
      _savedReasons.clear();
      _savedLastFavoriteUrl = null;
      _seenCards.clear();
      _preparedItems = null;
      _preparedCycle = null;
      _preparedSeenVideoIds = null;
      _readyAt = null;
      _isLoadingMore = false;
      _showingSavedFeed = false;
      _preparingNewFeed = false;
      // _reportSources must be called inside setState.
      _reportSources(shown, isSearch: false);
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  /// Saves the first page of the just-ready \"All\" Feed so it can be shown at
  /// the next opening, before the new Feed is ready. Cards are stored in
  /// order with their FeedReason (kind and detail) and lastFavoriteUrl;
  /// descriptions are cut to 300 characters. Full storage is ignored.
  Future<void> _saveLastFeedPage(List<VideoItem> items, FeedCycleSession cycle) async {
    _lastSaved = (items, cycle);
    await widget.library.writeLastFeed(LastFeedData(
      spares: [
        for (final (:video, :reason) in cycle.spareCards())
          LastFeedCard(video: video, reason: reason),
      ],
      cards: [
        for (final item in items)
          LastFeedCard(
            video: item,
            reason: cycle.reasonFor(item) ?? FeedReason(FeedReasonKind.fresh),
          ),
      ],
      lastFavoriteUrl: cycle.lastFavoriteUrl,
    ));
  }

  /// With [behind], the cards on screen stay until the new ones are ready. Not
  /// for the "All" Feed of 12 cards, which has [_refreshBehind].
  /// [isMore] when Load More asked for it: it goes on below.
  Future<void> _loadFeed({
    String? explicitQuery,
    bool behind = false,
    bool isMore = false,
  }) async {
    if (!mounted) return;
    if (!_isPlatformChipVisible(_selectedPlatform)) {
      _selectedPlatform = 'all';
    }
    final isSearch =
        (explicitQuery ?? _searchController.text).trim().isNotEmpty;
    if (isSearch && _activeSearchQuery.isEmpty) {
      _rememberTab();
    } else if (!isSearch && _activeSearchQuery.isNotEmpty) {
      // The search is over: back to the tab as it was.
      _showTab(_selectedPlatform, remember: false);
      return;
    }
    final isBehind = behind &&
        !isSearch &&
        _items.isNotEmpty &&
        (_selectedPlatform != 'all' ||
            !_recommendationService.hasLocalTasteSignals);
    final generation = ++_loadGeneration;
    _seenCards.clear();
    // A refresh, chip, search or return cancels any waiting prepared Feed.
    _dropPreparedFeed();
    _refreshBehindTimer?.cancel();
    _behindFailed = false;
    final hadMore = _hasMoreResults;
    if (isBehind) {
      setState(() {
        _behindGeneration = generation;
        _isLoading = false;
        _isLoadingMore = isMore;
        _appendWhenReady = isMore;
        _hasMoreResults = false;
        _errorMessage = null;
        _sourceNotice = null;
      });
    } else {
      setState(() {
      _isLoading = true;
      _isLoadingMore = false;
      _hasMoreResults = false;
      _currentPage = 1;
      _errorMessage = null;
      _sourceNotice = null;
      _showingSavedFeed = false;
      _savedReasons.clear();
      _savedLastFavoriteUrl = null;
      });
    }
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
        final cycle = _recommendationService.startFeedCycle(
          seenVideoIds: seenVideoIds,
          connectedPeerTubeHosts: connectedHosts,
          fetchExtraTier2: fetchExtraTier2,
          isAllowed: (item) => !_dismissedUrls.contains(item.originalUrl),
          lastShownAt: (item) => widget.library.lastShownInFeed(
            LocalRecommendationService.videoIdentityKeys(item),
          ),
          randomShownAt: _randomSeenAt,
        );
        final firstPage = await cycle.nextPage();
        if (!mounted || generation != _loadGeneration) return;
        _lastFeedConfigSignature = _computeFeedConfigSignature();
        setState(() {
          _items = firstPage;
          _seenVideoIds = seenVideoIds;
          _feedCycle = cycle;
          _feedStartedAt = DateTime.now();
          _loadedAt = _now();
          _activeTopicLabel = topic;
          _activeSearchQuery = queryText;
          _isFreshBrowseFeed = false;
          _currentPage = 1;
          _hasMoreResults = firstPage.isNotEmpty && cycle.hasMore;
          _isLoading = false;
          _reportSources(firstPage, isSearch: false);
        });
        // Save the ready first page so it can be shown at the next opening. An
        // empty one (offline) must not erase the last good Feed.
        if (firstPage.isNotEmpty) {
          unawaited(_saveLastFeedPage(firstPage, cycle));
        }
        return;
      }

      // A site's own tab: the same Feed as "All", with that site alone. Twitch
      // has its own list, and a search is not a Feed.
      FeedCycleSession? siteCycle;
      if (queryText.isEmpty &&
          !isFreshBrowse &&
          _selectedPlatform != 'all' &&
          _selectedPlatform != 'twitch') {
        final onScreen = {
          if (isBehind)
            for (final v in _items)
              ...LocalRecommendationService.videoIdentityKeys(v),
        };
        final openedAt = DateTime.now().millisecondsSinceEpoch;
        siteCycle = _recommendationService.startFeedCycle(
          site: _selectedPlatform,
          seenVideoIds: seenVideoIds,
          connectedPeerTubeHosts: connectedHosts,
          fetchExtraTier2: fetchExtraTier2,
          isAllowed: (item) => !_dismissedUrls.contains(item.originalUrl),
          lastShownAt: (item) => widget.library.lastShownInFeed(
            LocalRecommendationService.videoIdentityKeys(item),
          ),
          randomShownAt: (item) =>
              LocalRecommendationService.videoIdentityKeys(item)
                      .any(onScreen.contains)
                  ? openedAt
                  : _randomSeenAt(item),
        );
      }

      final results = siteCycle != null
          ? await siteCycle.nextPage()
          : await _recommendationService.fetchFeed(
              query: queryText.isEmpty ? null : queryText,
              platformFilter: _selectedPlatform,
              connectedPeerTubeHosts: connectedHosts,
              page: 1,
              fetchExtraTier2: fetchExtraTier2,
            );
      if (!mounted || generation != _loadGeneration) return;

      final combined = <VideoItem>[];
      for (final item in siteCycle != null ? const <VideoItem>[] : results) {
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
      if (siteCycle != null) {
        // Already in the order of the rule, and filtered.
        balancedCombined = results;
      } else if (isFreshBrowse && _selectedPlatform != 'twitch') {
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
      if (isBehind && balancedCombined.isEmpty) {
        _behindListFailed(hadMore: hadMore);
        return;
      }
      void append() {
        // A page still on its way belongs to the list that was.
        ++_loadGeneration;
        final onScreen = {
          for (final v in _items)
            ...LocalRecommendationService.videoIdentityKeys(v),
        };
        final below = siteCycle?.continueBelow(balancedCombined, _items) ?? [
          for (final v in balancedCombined)
            if (!_dismissedUrls.contains(v.originalUrl) &&
                !LocalRecommendationService.videoIdentityKeys(v)
                    .any(onScreen.contains))
              v,
        ];
        setState(() {
          _savedReasons = {
            for (final v in _items)
              if (_reasonOf(v) case final reason?) v.originalUrl: reason,
          };
          _items = [..._items, ...below];
          _seenVideoIds =
              siteCycle != null ? seenVideoIds : {...seenVideoIds, ...onScreen};
          _feedCycle = siteCycle;
          _activeTopicLabel = topic;
          _isFreshBrowseFeed = isFreshBrowse;
          _currentPage = 1;
          _hasMoreResults =
              siteCycle?.hasMore ?? _selectedPlatform != 'twitch';
          _isLoadingMore = false;
          _appendWhenReady = false;
          _behindGeneration = null;
          _readyAt = null;
          _loadedAt = _now();
          _reportSources(balancedCombined, isSearch: false);
        });
        if (below.isEmpty) _loadMore();
      }

      void show() {
        // A page still on its way belongs to the list that leaves.
        if (isBehind) ++_loadGeneration;
        setState(() {
          _items = balancedCombined;
          _seenVideoIds = seenVideoIds;
          _feedCycle = siteCycle;
          _savedReasons = {};
          _feedStartedAt = DateTime.now();
          _activeTopicLabel = topic;
          _activeSearchQuery = queryText;
          _isFreshBrowseFeed = isFreshBrowse;
          _currentPage = 1;
          _hasMoreResults = balancedCombined.isNotEmpty &&
              (siteCycle?.hasMore ?? _selectedPlatform != 'twitch');
          _isLoading = false;
          _isLoadingMore = false;
          _behindGeneration = null;
          _readyAt = null;
          _loadedAt = _now();
          _reportSources(balancedCombined, isSearch: queryText.isNotEmpty);
        });
        if (isBehind && _scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      }

      if (isBehind && _appendWhenReady) {
        append();
      } else if (isBehind && !_isFeedAtTop) {
        setState(() {
          _behindGeneration = null;
          _readyAt = _now();
          _pendingNewFeed = (show: show, append: append);
        });
      } else {
        show();
      }
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      if (isBehind) {
        _behindListFailed(hadMore: hadMore);
        return;
      }
      setState(() {
        _errorMessage = 'Could not load recommendations: $e';
        _isLoading = false;
      });
    }
  }

  /// The new list of a tab did not come: its cards stay, with Load More.
  void _behindListFailed({required bool hadMore}) {
    final wasAsked = _appendWhenReady;
    setState(() {
      _behindGeneration = null;
      _appendWhenReady = false;
      _isLoadingMore = false;
      _hasMoreResults = hadMore;
      _behindFailed = !hadMore;
      _reportSources(const <VideoItem>[], isSearch: false);
    });
    if (wasAsked) _showLoadMoreError();
  }

  Future<void> _loadMore() async {
    if (!mounted || _isLoading || _isLoadingMore) return;
    if (_hasNewFeedBehind) {
      _loadMoreOfNewFeed();
      return;
    }
    if (!_hasMoreResults || !_canPaginateFeed) return;

    final generation = _loadGeneration;
    final nextPage = _currentPage + 1;
    final queryText = _activeSearchQuery;
    final platform = _selectedPlatform;
    final cycle = _feedCycle;

    setState(() => _isLoadingMore = true);

    try {
      if (cycle != null) {
        var page = const <VideoItem>[];
        try {
          page = await cycle.nextPage();
        } catch (_) {
          // Said below, like a page without cards.
        }
        if (!mounted) return;
        final saved = _lastSaved;
        if (saved != null && identical(saved.$2, cycle)) {
          // The videos kept for the next opening must be ones not given yet.
          unawaited(_saveLastFeedPage(saved.$1, cycle));
        }
        if (!identical(_feedCycle, cycle)) {
          // The user went to another tab meanwhile: it waits for him there.
          final feed = _tabFeeds.values
              .where((f) => identical(f.cycle, cycle))
              .firstOrNull;
          if (feed != null) {
            feed
              ..items = [...feed.items, ...page]
              ..page = nextPage
              ..hasMore = cycle.hasMore
              ..isLoadingMore = false;
          }
          return;
        }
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
    _showTab(platform);
  }

  Future<void> _toggleBookmark(VideoItem item) async {
    _handleCardChosen(item);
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
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    if (diff.inDays < 30) return '${(diff.inDays / 7).floor()}w ago';
    if (diff.inDays < 365) return '${(diff.inDays / 30).floor()}mo ago';
    return '${(diff.inDays / 365).floor()}y ago';
  }

  Future<void> _handleMoreMyKind(VideoItem item) async {
    _handleCardChosen(item);
    final topic = _recommendationService.extractTopicPhraseForVideo(item);
    if (topic.isNotEmpty) {
      await widget.library.boostTopics([topic]);
    }
    if (!mounted) return;
    setState(() => _boostedUrls.add(item.originalUrl));
    widget.onLibraryChanged?.call();
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          topic.isNotEmpty
              ? 'More My Kind: $topic'
              : 'Saved taste preference for future Feed refreshes',
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Takes a video out of the Feed until tomorrow, without touching tastes.
  void _handleNotToday(VideoItem item) {
    final index = _items.indexOf(item);
    if (index < 0) return;
    final keys = LocalRecommendationService.videoIdentityKeys(item);
    setState(() => _items = [..._items]..removeAt(index));
    unawaited(widget.library.hideForToday(keys).catchError((_) {}));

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
            unawaited(widget.library.undoHideForToday(keys).catchError((_) {}));
            if (!mounted || _items.contains(item)) return;
            setState(
              () => _items = [..._items]
                ..insert(index.clamp(0, _items.length), item),
            );
          },
        ),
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

  /// Remembers a card of the Feed, of "All" or of a site's tab, once it is drawn, so videos the user
  /// never scrolled to still count as new later.
  ///
  /// The last Feed shown at opening counts too, also when the user never goes
  /// on with the new one.
  void _rememberShown(VideoItem item) {
    if (!_isTabVisible || (_feedCycle == null && !_showingSavedFeed)) return;
    final keys = LocalRecommendationService.videoIdentityKeys(item);
    if (!widget.library.markShownInFeed(keys, since: _feedStartedAt)) {
      return;
    }
    final reason = _reasonOf(item);
    if (reason != null && _isRandom(reason)) {
      widget.library.markRandomSeen(keys);
    }
    if (reason != null &&
        reason.sources.isNotEmpty &&
        widget.library.noteHistoryCard(keys)) {
      widget.library.markHistoryCardShown(reason.sources);
    }
    _saveFeedMemorySoon();
  }

  void _saveFeedMemorySoon() {
    _feedMemorySaveTimer?.cancel();
    _feedMemorySaveTimer = Timer(const Duration(seconds: 2), _saveFeedMemory);
  }

  /// Why [item] is in the "All" Feed, or null in any other list.
  FeedReason? _reasonOf(VideoItem item) => _showingSavedFeed
      ? _savedReasons[item.originalUrl]
      : _feedCycle?.reasonFor(item) ?? _savedReasons[item.originalUrl];

  bool _isFeedOnScreen() {
    final state = WidgetsBinding.instance.lifecycleState;
    return _isTabVisible &&
        (state == null || state == AppLifecycleState.resumed);
  }

  void _handleCardSeen(VideoItem item) {
    if (_reasonOf(item)?.kind.daysInPlace == null) return;
    _seenCards[item.originalUrl] = item;
  }

  /// The user scrolls: he has passed by the cards he saw before.
  bool _handleUserScroll(UserScrollNotification scroll) {
    if (scroll.depth != 0 ||
        scroll.direction == ScrollDirection.idle ||
        _seenCards.isEmpty) {
      return false;
    }
    for (final item in _seenCards.values) {
      widget.library
          .markPassed(LocalRecommendationService.videoIdentityKeys(item));
    }
    _seenCards.clear();
    _saveFeedMemorySoon();
    return false;
  }

  /// The user did something with [item], so its days start again.
  void _handleCardChosen(VideoItem item) {
    _seenCards.remove(item.originalUrl);
    widget.library
        .forgetPassed(LocalRecommendationService.videoIdentityKeys(item));
    _saveFeedMemorySoon();
  }

  /// Whether a card is there by chance, not for a preference of the user.
  static bool _isRandom(FeedReason reason) =>
      reason.kind == FeedReasonKind.popular ||
      reason.kind == FeedReasonKind.fresh;

  int? _randomSeenAt(VideoItem item) => widget.library
      .randomSeenAt(LocalRecommendationService.videoIdentityKeys(item));

  Future<void> _saveFeedMemory() async {
    try {
      await widget.library.saveFeedMemory();
    } catch (_) {
      // The Feed still works; these videos may just come back after a restart.
    }
  }

  void _handleCardTap(VideoItem item) {
    _handleCardChosen(item);
    widget.onPlayVideo(item);
  }

  @override
  void dispose() {
    if (_feedMemorySaveTimer?.isActive ?? false) {
      _feedMemorySaveTimer!.cancel();
      _saveFeedMemory();
    }
    _refreshBehindTimer?.cancel();
    _pageListener.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _isTabVisible = Visibility.of(context);

    // Check tab visibility changes in post-frame (never load during build).
    final isTabVisible = _isTabVisible;
    if (isTabVisible != _feedReturn.tabVisible) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _onFeedVisibility(tab: isTabVisible),
      );
    }
    final showTwitchChip = widget.library.isProviderEnabled('twitch');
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
        title: const Text('Discover & Feed'),
        flexibleSpace: const WebEditionLabel(),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: 'Refresh suggestions',
            icon: const Icon(Icons.refresh, color: Colors.amber),
            onPressed: _refresh,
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
                if (showTwitchChip) ...[
                  const SizedBox(width: 8),
                  _buildFilterChip('Twitch', 'twitch'),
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
              child: _isFreshBrowseFeed &&
                      _activeSearchQuery.isEmpty &&
                      _selectedPlatform != 'twitch'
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
                                ? (_feedCycle != null ||
                                        _showingSavedFeed ||
                                        (_selectedPlatform != 'all' &&
                                            _selectedPlatform != 'twitch' &&
                                            !_isFreshBrowseFeed)
                                    ? 'Your favorites first, then your topics'
                                    : _selectedPlatform == 'twitch'
                                        ? 'Your starred channels first, then popular live streams'
                                        : 'Suggested from local history: "$_activeTopicLabel"')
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
              onTap: _refresh,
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

          // A thin line while a new Feed is prepared behind the cards.
          SizedBox(
            height: 2,
            child: _isWorkingBehind && !_isLoading
                ? const LinearProgressIndicator(
                    minHeight: 2,
                    color: Colors.amber,
                    backgroundColor: Colors.transparent,
                  )
                : null,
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
                                _selectedPlatform == 'twitch' &&
                                        _activeSearchQuery.isEmpty
                                    ? 'Nothing from Twitch right now. Please try again in a moment.'
                                    : 'No results found for $_activeTopicLabel. Try another search term or switch platforms.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white54),
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            color: Colors.amber,
                            onRefresh: _refresh,
                            child: NotificationListener<UserScrollNotification>(
                              onNotification: _handleUserScroll,
                              child: TwoFingerZoom(
                              controller: _scrollController,
                              child: LayoutBuilder(
                              builder: (context, constraints) {
                                final maxWidth = constraints.maxWidth;
                                final lastFavorite =
                                    _feedCycle?.lastFavoriteUrl ??
                                    (_showingSavedFeed
                                        ? _savedLastFavoriteUrl
                                        : null);
                                final favoritesEnd = lastFavorite == null
                                    ? -1
                                    : _items.indexWhere(
                                        (v) => v.originalUrl == lastFavorite,
                                      );
                                if (maxWidth < 600) {
                                  return ListView.builder(
                                    controller: _scrollController,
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
                                      final card =
                                          _buildVideoCard(_items[index]);
                                      return index == favoritesEnd
                                          ? Column(
                                              children: [
                                                card,
                                                _buildUpToDateLine(),
                                              ],
                                            )
                                          : card;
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
                                    (cardWidth * 9 / 16) + 168.0;

                                return Center(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: maxGridWidth,
                                    ),
                                    child: CustomScrollView(
                                      controller: _scrollController,
                                      slivers: [
                                        for (final (:from, :to) in [
                                          if (favoritesEnd >= 0)
                                            (from: 0, to: favoritesEnd + 1),
                                          (
                                            from: favoritesEnd + 1,
                                            to: _items.length,
                                          ),
                                        ]) ...[
                                          if (from > 0)
                                            SliverToBoxAdapter(
                                              child: _buildUpToDateLine(),
                                            ),
                                          SliverPadding(
                                            padding: EdgeInsets.fromLTRB(
                                              horizontalPadding,
                                              from > 0 ? 0 : 8,
                                              horizontalPadding,
                                              _showLoadMoreFooter ||
                                                      to < _items.length
                                                  ? 8
                                                  : 20,
                                            ),
                                            sliver: SliverGrid(
                                              gridDelegate:
                                                  SliverGridDelegateWithFixedCrossAxisCount(
                                                crossAxisCount: crossAxisCount,
                                                crossAxisSpacing:
                                                    crossAxisSpacing,
                                                mainAxisSpacing:
                                                    mainAxisSpacing,
                                                mainAxisExtent: mainAxisExtent,
                                              ),
                                              delegate:
                                                  SliverChildBuilderDelegate(
                                                (context, index) =>
                                                    _buildVideoCard(
                                                  _items[from + index],
                                                  isGridCard: true,
                                                ),
                                                childCount: to - from,
                                              ),
                                            ),
                                          ),
                                        ],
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

  Widget _buildUpToDateLine() {
    const line = Expanded(child: Divider(color: Colors.white24));
    return const Padding(
      padding: EdgeInsets.fromLTRB(4, 4, 4, 14),
      child: Row(
        children: [
          line,
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              'You are up to date with your favorites',
              style: TextStyle(color: Colors.white70, fontSize: 12.5),
            ),
          ),
          line,
        ],
      ),
    );
  }

  Widget _buildVideoCard(VideoItem item, {bool isGridCard = false}) {
    _rememberShown(item);
    final badge = _badgeStyle(item);
    final formatTag = _formatTagStyle(item);
    final durationLabel = _formatDuration(item);
    final relativeTime = _formatRelativePublishedAt(item.publishedAt);
    final aiReason = AiContentDetector.reasonFor(item);
    final isSaved = widget.library.isBookmarked(item.originalUrl);
    final isBoosted = _boostedUrls.contains(item.originalUrl);
    final isFavoriteChannel = widget.library.isFavoriteVideo(item);
    final thumbUrl = item.thumbnailUrl?.trim() ?? '';
    final channelText = item.channelName.trim();
    final reason = _activeSearchQuery.isEmpty
        ? _reasonOf(item)?.text
        : null;

    final card = Card(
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
                            if (aiReason != null) ...[
                              const SizedBox(width: 8),
                              GestureDetector(
                                onTap: () => showAiReason(context, aiReason),
                                child: Container(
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
                              ),
                            ],
                          ],
                        ),
                        if (reason != null) ...[
                          const SizedBox(height: 3),
                          Text(
                            reason,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11.5,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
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

            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                children: [
                  _cardButton(
                    '👍 More My Kind',
                    flex: 11,
                    isOn: isBoosted,
                    onPressed: () => _handleMoreMyKind(item),
                  ),
                  const SizedBox(width: 6),
                  _cardButton(
                    "👎 Don't Like",
                    flex: 9,
                    onPressed: () => _handleDontLike(item),
                  ),
                  const SizedBox(width: 6),
                  _cardButton(
                    '👋 Not Today',
                    flex: 9,
                    onPressed: () => _handleNotToday(item),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (_reasonOf(item)?.kind.daysInPlace == null) return card;
    return SeenOnScreen(
      key: ValueKey('seen_${item.originalUrl}'),
      isActive: _isFeedOnScreen,
      onSeen: () => _handleCardSeen(item),
      child: card,
    );
  }

  /// A button under a Feed card. The words shrink rather than being cut off
  /// when three buttons are tight on a narrow phone.
  Widget _cardButton(
    String label, {
    required int flex,
    required VoidCallback onPressed,
    bool isOn = false,
  }) {
    return Flexible(
      flex: flex,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          backgroundColor:
              isOn ? Colors.amber.withValues(alpha: 0.16) : Colors.transparent,
          side: BorderSide(color: isOn ? Colors.amber : Colors.white12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              color: isOn ? Colors.amber : Colors.white70,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// What a tab of the Feed showed when the user left it.
class _TabFeed {
  List<VideoItem> items;
  final Set<String> seenVideoIds;
  final FeedCycleSession? cycle;
  final DateTime? startedAt;
  final String topicLabel;
  final bool isFreshBrowse;
  int page;
  bool hasMore;
  bool isLoadingMore;
  final bool isSaved;
  final Map<String, FeedReason> savedReasons;
  final String? savedLastFavoriteUrl;
  final List<VideoItem>? preparedItems;
  final FeedCycleSession? preparedCycle;
  final Set<String>? preparedSeenVideoIds;
  final DateTime? readyAt;
  final String? sourceNotice;
  final double offset;
  final DateTime? loadedAt;

  /// Shown at once like the others, and made new behind.
  bool isStale;

  _TabFeed({
    required this.items,
    required this.seenVideoIds,
    required this.cycle,
    required this.startedAt,
    required this.topicLabel,
    required this.isFreshBrowse,
    required this.page,
    required this.hasMore,
    required this.isLoadingMore,
    required this.isSaved,
    required this.savedReasons,
    required this.savedLastFavoriteUrl,
    required this.preparedItems,
    required this.preparedCycle,
    required this.preparedSeenVideoIds,
    required this.readyAt,
    required this.sourceNotice,
    required this.offset,
    required this.loadedAt,
    required this.isStale,
  });
}
