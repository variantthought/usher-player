import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../core/models/video_item.dart';
import '../../core/services/ai_content_detector.dart';
import '../../core/services/feed_return.dart';
import '../../core/services/feed_engine.dart';
import '../../core/services/feed_reason.dart';
import '../../core/services/local_recommendation_service.dart';
import '../../core/services/source_health.dart';
import '../../core/storage/local_library.dart';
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
  /// After this time, a Feed is made new when the user comes to it.
  static const Duration _feedAge = Duration(minutes: 30);

  late final LocalRecommendationService _recommendationService;
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  /// What was found for the Feed. Every tab is made from it, with the same
  /// rule: see [FeedEngine].
  FeedEngine? _engine;
  DateTime? _engineAt;
  final Map<String, _FeedTab> _tabs = {};

  /// The results of a search, or Twitch's own list, which are not a Feed.
  final _VideoList _list = _VideoList();
  final _VideoList _twitch = _VideoList();
  int _listGeneration = 0;

  String _selectedPlatform = 'all';
  String _activeSearchQuery = '';

  /// One line about sites that gave nothing, or null when all is well.
  String? _sourceNotice;
  final Set<String> _boostedUrls = <String>{};
  final Set<String> _dismissedUrls = <String>{};

  /// Cards the user did something with: going on from them is no answer.
  final Set<String> _chosenUrls = <String>{};

  /// False while another tab covers the Feed, which stays built underneath.
  bool _isTabVisible = true;
  final _feedReturn = FeedReturn();
  late final AppLifecycleListener _pageListener;
  Timer? _feedMemorySaveTimer;
  Timer? _settingsTimer;
  late String _lastFeedConfigSignature;

  bool get _isSearch => _activeSearchQuery.isNotEmpty;
  bool get _isFeed => !_isSearch && _selectedPlatform != 'twitch';
  _FeedTab? get _tab => _isFeed ? _tabs[_selectedPlatform] : null;
  _VideoList get _shownList => _isSearch ? _list : _twitch;

  List<FeedCard> get _cards => _tab?.run.cards ?? const [];
  List<VideoItem> get _items =>
      _isFeed ? [for (final c in _cards) c.video] : _shownList.items;

  /// The wheel: only when there is nothing to show yet.
  bool get _isLoading => _isFeed
      ? _tab == null || _tab!.run.cards.isEmpty && _tab!.run.isWorking
      : _shownList.isLoading && _shownList.items.isEmpty;

  bool get _isWorkingBehind =>
      _isFeed ? _tab?.run.isWorking ?? false : _shownList.isLoading;

  DateTime _now() => widget.clock?.call() ?? DateTime.now();

  String _computeFeedConfigSignature() {
    final providers = [
      for (final key in FeedEngine.sites)
        '$key:${widget.library.isProviderEnabled(key)}',
    ].join(',');
    final favIds =
        widget.library.favoriteChannels.map((c) => c.id).join(',');
    return '$providers|shorts:${widget.library.includeShorts}'
        '|hideWatched:${widget.library.hideWatchedInFeed}'
        '|buzz:${widget.library.buzzSeedEnabled}|favs:$favIds';
  }

  @override
  void initState() {
    super.initState();
    _recommendationService = LocalRecommendationService(
      library: widget.library,
    );
    _lastFeedConfigSignature = _computeFeedConfigSignature();
    _openFeed();
    _pageListener = AppLifecycleListener(
      onHide: () {
        _onFeedVisibility(page: false);
        _saveWaitingCards();
      },
      onShow: () => _onFeedVisibility(page: true),
    );
  }

  // ------------------------------------------------------------------ Opening

  /// Opens with the cards that wait from the last time, without the wheel. The
  /// new ones come in by themselves.
  Future<void> _openFeed() async {
    await widget.library.init();
    if (!mounted) return;
    // The first signature was made before the library was loaded.
    _lastFeedConfigSignature = _computeFeedConfigSignature();
    final saved = await widget.library.readLastFeed();
    if (!mounted) return;
    await _startEngine(saved);
    if (!mounted) return;
    _showTab();
  }

  /// A new Feed for all tabs, which begins with what [waiting] holds.
  Future<void> _startEngine(List<FeedCard> waiting) async {
    final hosts = await _getConnectedPeerTubeHosts();
    _recommendationService
      ..health.beginLoad()
      ..peerTubeHosts = hosts
      ..fetchFollowed = hosts.isEmpty
          ? null
          : () => _fetchPeerTubeSubscriptions(hosts);
    _engine = FeedEngine(
      library: widget.library,
      source: _recommendationService,
      saved: waiting,
      isAllowed: (v) => !_dismissedUrls.contains(v.originalUrl),
      language: LocalRecommendationService.resolvedDeviceLanguage(),
      languages: LocalRecommendationService.deviceLanguages(),
    );
    _engineAt = _now();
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

  Future<List<VideoItem>> _fetchPeerTubeSubscriptions(
    List<String> hosts,
  ) async {
    if (!widget.library.isProviderEnabled('peertube')) return const [];
    final provider = PeerTubeProvider(vault: widget.vault);
    final groups = await Future.wait(
      hosts.take(2).map((host) async {
        try {
          return await provider
              .fetchSubscriptionsFeed(instanceHost: host)
              .timeout(const Duration(seconds: 7));
        } catch (_) {
          return const <VideoItem>[];
        }
      }),
    );
    return [for (final group in groups) ...group.take(5)];
  }

  bool get _isEngineOld {
    final at = _engineAt;
    return at == null || _now().difference(at) >= _feedAge;
  }

  /// Shows the selected tab: as the user left it, else at once with what the
  /// other tabs have found. What is new comes in below what he looks at.
  void _showTab() {
    if (!_isPlatformChipVisible(_selectedPlatform)) _selectedPlatform = 'all';
    _sourceNotice = null;
    final engine = _engine;
    if (engine == null) {
      setState(() {});
      return;
    }
    if (_selectedPlatform == 'twitch') {
      setState(() {});
      _goTo(_twitch.offset);
      final at = _twitch.loadedAt;
      if (at == null || _now().difference(at) >= _feedAge) _loadTwitch();
      return;
    }
    final known = _tabs[_selectedPlatform];
    if (known != null) {
      known.looked = known.bottom;
      known.run.recheck();
      setState(() {});
      _goTo(known.offset);
      if (_isEngineOld) {
        _renewFeed();
      } else if (!identical(known.run.engine, engine)) {
        known.run.moveTo(engine);
        _renew(known);
      }
      return;
    }
    final tab = _FeedTab(
      engine.open(_selectedPlatform == 'all' ? null : _selectedPlatform),
    );
    _tabs[_selectedPlatform] = tab;
    tab.run.showWaiting();
    _goTo(0);
    if (_isEngineOld) {
      _renewFeed();
    } else {
      _renew(tab);
    }
  }

  void _leaveTab() {
    final offset =
        _scrollController.hasClients ? _scrollController.position.pixels : 0.0;
    final tab = _tab;
    if (tab != null) {
      tab
        ..offset = offset
        ..bottom = _lowestOnScreen(tab);
      tab.onScreen.clear();
    } else if (!_isSearch) {
      _twitch.offset = offset;
    }
  }

  /// Puts the list where it was, once its cards are there.
  void _goTo(double offset) {
    final platform = _selectedPlatform;
    if (_scrollController.hasClients) _scrollController.jumpTo(offset);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scrollController.hasClients ||
          platform != _selectedPlatform ||
          _isSearch) {
        return;
      }
      final to = min(offset, _scrollController.position.maxScrollExtent);
      if (_scrollController.position.pixels != to) {
        _scrollController.jumpTo(to);
      }
    });
  }

  // ------------------------------------------------------------------ Renewing

  /// Looks for what is new for [tab]. The cards he has looked at stay where
  /// they are; after a refresh he asked for, the new Feed comes from the top.
  Future<void> _renew(_FeedTab tab, {bool fromTop = false}) async {
    tab.isFromTop = fromTop;
    final work = tab.run.renew(
      keep: () => tab.isFromTop ? 0 : tab.looked,
      onChange: () => _onCards(tab),
    );
    setState(() {});
    await work;
  }

  void _onCards(_FeedTab tab) {
    if (!mounted) return;
    if (tab.isFromTop) {
      tab
        ..isFromTop = false
        ..looked = 0
        ..offset = 0
        ..onScreen.clear();
    }
    setState(() {
      if (!tab.run.isWorking) {
        tab.isLoadingMore = false;
        if (identical(tab, _tab)) _reportSources(tab);
      }
    });
    if (!tab.run.isWorking) _saveWaitingCards();
  }

  /// Makes the whole Feed new, for every tab. What was found and not shown yet
  /// goes on with it.
  Future<void> _renewFeed({bool fromTop = false}) async {
    final old = _engine;
    if (old == null) return;
    final tab = _tab;
    if (tab != null && tab.onScreen.isNotEmpty) {
      tab.looked = _lowestOnScreen(tab);
    }
    await _startEngine(old.waiting());
    if (!mounted) return;
    final now = _tab;
    if (now == null) return;
    now.run.moveTo(_engine!);
    await _renew(now, fromTop: fromTop);
  }

  /// The refresh button, or pulling the list down.
  Future<void> _refresh() async {
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    if (_isSearch) return _search(_activeSearchQuery);
    if (_selectedPlatform == 'twitch') return _loadTwitch();
    await _renewFeed(fromTop: true);
  }

  Future<void> _loadMore() async {
    if (!_isFeed) return _loadMoreResults();
    final tab = _tab;
    if (tab == null || tab.isLoadingMore) return;
    final before = tab.run.cards.length;
    setState(() => tab.isLoadingMore = true);
    await tab.run.more(
      keep: () => tab.looked,
      onChange: () {
        if (tab.run.cards.length >= before + 12) tab.isLoadingMore = false;
        _onCards(tab);
        if (!mounted || tab.run.isWorking) return;
        if (tab.run.cards.length <= before && identical(tab, _tab)) {
          _showLoadMoreError();
        }
      },
    );
  }

  void _onFeedVisibility({bool? tab, bool? page}) {
    if (!mounted) return;
    final isBack = _feedReturn.setVisible(
      tab: tab,
      page: page,
      now: widget.clock?.call(),
    );
    if (!isBack || _isSearch || _searchController.text.isNotEmpty) return;
    if (_selectedPlatform == 'twitch') {
      _loadTwitch();
    } else if (!(_tab?.run.isWorking ?? true)) {
      _renewFeed();
    }
  }

  @override
  void didUpdateWidget(covariant SubscriptionsFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.libraryRevision == oldWidget.libraryRevision) return;
    // Watched, refused or blocked in the player, or a site turned off.
    for (final tab in _tabs.values) {
      tab.run.recheck();
    }
    _twitch.items.removeWhere((v) => !_mayList(v) || widget.library.isHiddenInFeed(v));
    _list.items.removeWhere((v) => !_mayList(v));
    _tabs.removeWhere((name, _) => !_isPlatformChipVisible(name));
    if (!_isPlatformChipVisible(_selectedPlatform)) {
      _selectedPlatform = 'all';
      if (!_isSearch) _showTab();
    }
    final signature = _computeFeedConfigSignature();
    if (signature == _lastFeedConfigSignature || _engine == null) return;
    _lastFeedConfigSignature = signature;
    // Once he has finished with the toggles.
    _settingsTimer?.cancel();
    _settingsTimer = Timer(const Duration(seconds: 1), () {
      if (mounted) _renewFeed();
    });
  }

  bool _isPlatformChipVisible(String platform) =>
      platform == 'all' ||
      FeedEngine.sites.contains(platform) &&
          widget.library.isProviderEnabled(platform);

  /// Keeps the cards that wait for the next opening.
  void _saveWaitingCards() {
    final engine = _engine;
    if (engine == null) return;
    unawaited(
      widget.library.writeLastFeed(engine.waiting()).catchError((Object _) {}),
    );
  }

  /// Explains missing sites in [_sourceNotice] and keeps a line for each in the
  /// Library's Source Health record. Call inside setState.
  void _reportSources(_FeedTab tab) => _report(
        shown: [for (final c in tab.run.cards) c.video],
        empty: tab.run.emptySites,
      );

  void _report({required List<VideoItem> shown, List<String> empty = const []}) {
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
      } else if (empty.contains(key)) {
        nothingNew.add(name);
        lines.add('$time  $name: nothing new, $count videos');
      }
    }
    widget.library.addSourceHealth(lines).catchError((_) {});

    if (silent.length > 1 && silent.length == asked.length) {
      _sourceNotice =
          'No source answered. Check your internet connection, then tap to retry.';
    } else if (silent.isNotEmpty) {
      _sourceNotice = '${silent.join(', ')} did not answer. Tap to retry.';
    } else if (nothingNew.isNotEmpty) {
      _sourceNotice = 'Nothing new from ${nothingNew.join(', ')} today.';
    } else {
      _sourceNotice = null;
    }
  }

  // ------------------------------------------------------- Search and Twitch

  bool _mayList(VideoItem v) =>
      (!FeedEngine.sites.contains(FeedEngine.siteOf(v)) ||
          widget.library.isProviderEnabled(FeedEngine.siteOf(v))) &&
      !widget.library.isBlockedVideo(v) &&
      (widget.library.includeShorts ||
          !LocalRecommendationService.isShortVideo(v)) &&
      !_dismissedUrls.contains(v.originalUrl);

  Future<void> _search(String text) async {
    final query = text.trim();
    if (query.isEmpty) {
      // The search is over: back to the tab as it was.
      _listGeneration++;
      final was = _isSearch;
      _activeSearchQuery = '';
      if (was) _showTab();
      return;
    }
    if (!_isSearch) _leaveTab();
    setState(() {
      _activeSearchQuery = query;
      _sourceNotice = null;
      _list.clear();
    });
    await _loadList(_list, query: query);
  }

  Future<void> _loadTwitch() => _loadList(_twitch);

  Future<void> _loadList(_VideoList list, {String? query}) async {
    final generation = ++_listGeneration;
    final platform = _selectedPlatform;
    _recommendationService.health.beginLoad();
    setState(() {
      list
        ..isLoading = true
        ..error = null;
    });
    try {
      await widget.library.init();
      final found = await _recommendationService.fetchFeed(
        query: query,
        platformFilter: platform,
        connectedPeerTubeHosts: await _getConnectedPeerTubeHosts(),
      );
      if (!mounted || generation != _listGeneration) return;
      setState(() {
        // An empty answer does not take away what is there.
        final isKept = query == null && found.isEmpty && list.items.isNotEmpty;
        if (!isKept) {
          list.items.clear();
          _addResults(list, found, platform: platform);
        }
        list
          ..isLoading = false
          ..page = 1
          ..hasMore = query != null && list.items.isNotEmpty && platform != 'twitch'
          ..loadedAt = _now();
        _report(shown: list.items);
      });
    } catch (e) {
      if (!mounted || generation != _listGeneration) return;
      setState(() {
        list
          ..isLoading = false
          ..error = 'Could not load recommendations: $e';
      });
    }
  }

  /// Adds the videos that are not there yet. Returns how many.
  int _addResults(
    _VideoList list,
    List<VideoItem> found, {
    required String platform,
  }) {
    final given = {
      for (final v in list.items) ...LocalLibrary.identityKeys(v),
    };
    final fresh = [
      for (final v in found)
        if (_mayList(v) && !LocalLibrary.identityKeys(v).any(given.contains))
          if (() {
            given.addAll(LocalLibrary.identityKeys(v));
            return true;
          }())
            v,
    ];
    final capped = LocalRecommendationService.capPerChannelItems(
      fresh,
      widget.library.favoriteChannels,
      maxPerChannel: LocalRecommendationService.favoriteChannelUploadLimit,
      existingItems: list.items,
    );
    final ordered = platform == 'all'
        ? LocalRecommendationService.enforceMaxConsecutivePerProvider(
            capped,
            maxConsecutivePerProvider: 2,
            existingItems: list.items,
          )
        : capped;
    list.items.addAll(ordered);
    return ordered.length;
  }

  Future<void> _loadMoreResults() async {
    final list = _shownList;
    if (!_isSearch || list.isLoading || list.isLoadingMore || !list.hasMore) {
      return;
    }
    final generation = _listGeneration;
    final platform = _selectedPlatform;
    setState(() => list.isLoadingMore = true);
    try {
      final found = await _recommendationService.fetchFeed(
        query: _activeSearchQuery,
        platformFilter: platform,
        connectedPeerTubeHosts: await _getConnectedPeerTubeHosts(),
        page: list.page + 1,
      );
      if (!mounted || generation != _listGeneration) return;
      setState(() {
        list
          ..hasMore = _addResults(list, found, platform: platform) > 0
          ..page += 1
          ..isLoadingMore = false;
      });
    } catch (_) {
      if (!mounted || generation != _listGeneration) return;
      setState(() => list.isLoadingMore = false);
      _showLoadMoreError();
    }
  }

  // ------------------------------------------------------------- Load More

  bool get _showLoadMoreFooter => _isFeed
      ? _cards.isNotEmpty
      : _shownList.hasMore || _shownList.isLoadingMore;

  /// The small wheel at the end: after Load More, and while a tab does not have
  /// its 24 cards yet. Load More comes only after these.
  bool get _isFooterBusy {
    final tab = _tab;
    if (tab == null) return _shownList.isLoadingMore;
    return tab.isLoadingMore || tab.run.isWorking && !tab.run.isFull;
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
        child: _isFooterBusy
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
    if (!_isSearch) _leaveTab();
    _selectedPlatform = platform;
    final text = _searchController.text.trim();
    if (text.isNotEmpty) {
      _activeSearchQuery = text;
      _search(text);
    } else {
      _activeSearchQuery = '';
      _showTab();
    }
  }

  // ------------------------------------------------- What he does with a card

  bool _isFeedOnScreen() {
    final state = WidgetsBinding.instance.lifecycleState;
    return _isTabVisible &&
        (state == null || state == AppLifecycleState.resumed);
  }

  /// How many cards, from the top, end with the lowest one he sees now.
  int _lowestOnScreen(_FeedTab tab) => tab.onScreen.isEmpty
      ? 0
      : min(
          tab.run.cards.length,
          tab.run.cards.lastIndexWhere(
                (c) => tab.onScreen.contains(c.video.originalUrl),
              ) +
              1,
        );

  void _handleCardEnter(_FeedTab tab, VideoItem item, int index, int columns) {
    tab.onScreen.add(item.originalUrl);
    // A part of the next card, or of the next row, is on the screen too.
    tab.looked = max(tab.looked, index + 1 + columns);
    tab.run.noteShown(item);
  }

  void _handleCardLeave(
    _FeedTab tab,
    VideoItem item, {
    required bool hasStopped,
  }) {
    tab.onScreen.remove(item.originalUrl);
    // He went to another tab, where this one waits for him.
    if (!identical(tab, _tab)) return;
    if (_chosenUrls.remove(item.originalUrl)) return;
    widget.library.markPassed(item, hasStopped: hasStopped);
    _saveFeedMemorySoon();
  }

  /// The user did something with [item]: it was not passed by.
  void _handleCardChosen(VideoItem item) {
    if (!_isFeed) return;
    _chosenUrls.add(item.originalUrl);
    widget.library.markChosen(item);
    _saveFeedMemorySoon();
  }

  void _saveFeedMemorySoon() {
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
    _handleCardChosen(item);
    widget.onPlayVideo(item);
  }

  /// Takes a card out of every tab. In the Feed, another card of the same site
  /// takes its place.
  FeedSlot? _takeOut(VideoItem item) {
    FeedSlot? slot;
    for (final tab in _tabs.values) {
      final left = tab.run.replace(item);
      if (identical(tab, _tab)) slot = left;
    }
    _list.items.removeWhere((v) => v.originalUrl == item.originalUrl);
    _twitch.items.removeWhere((v) => v.originalUrl == item.originalUrl);
    return slot;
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
    _say(
      alreadySaved
          ? 'Removed from Library bookmarks'
          : 'Saved to Library bookmarks',
    );
  }

  void _say(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
      );
  }

  Future<void> _handleMoreMyKind(VideoItem item) async {
    _handleCardChosen(item);
    final topic = _recommendationService.extractTopicPhraseForVideo(item);
    if (topic.isEmpty) {
      _say('No clear subject in this title. To follow the channel, use its ★');
      return;
    }
    await widget.library.boostTopics([topic]);
    if (!mounted) return;
    setState(() => _boostedUrls.add(item.originalUrl));
    widget.onLibraryChanged?.call();
    _say('More My Kind: $topic');
  }

  /// Takes a video out of the Feed until tomorrow, when it comes back once.
  /// Says nothing about tastes.
  void _handleNotToday(VideoItem item) {
    final card = _cards
        .where((c) => c.video.originalUrl == item.originalUrl)
        .firstOrNull;
    final index = _items.indexWhere((v) => v.originalUrl == item.originalUrl);
    if (index < 0) return;
    final tab = _tab;
    final keys = LocalLibrary.identityKeys(item);
    unawaited(widget.library.hideForToday(keys, card: card).catchError((_) {}));
    FeedSlot? slot;
    setState(() => slot = _takeOut(item));
    _chosenUrls.add(item.originalUrl);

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
            if (!mounted) return;
            setState(() {
              if (tab == null) {
                final items = _shownList.items;
                items.insert(index.clamp(0, items.length), item);
              } else if (card != null && slot != null) {
                tab.run.putBack(card, slot!);
              }
            });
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
    final isLess = choice == DontLikeChoice.lessLikeThis;
    if (isLess) {
      await widget.library.dislikeFamily(
        _recommendationService.extractWordFamilyForVideo(item),
      );
    } else {
      await widget.library.blockChannelFromVideo(item);
    }
    if (!mounted) return;
    setState(() {
      _dismissedUrls.add(item.originalUrl);
      _boostedUrls.remove(item.originalUrl);
      _takeOut(item);
      for (final tab in _tabs.values) {
        tab.run.recheck();
      }
      _list.items.removeWhere(widget.library.isBlockedVideo);
      _twitch.items.removeWhere(widget.library.isBlockedVideo);
    });
    widget.onLibraryChanged?.call();
    _say(isLess ? "Hidden — we'll suggest less like this" : 'Channel blocked');
  }

  @override
  void dispose() {
    if (_feedMemorySaveTimer?.isActive ?? false) {
      _feedMemorySaveTimer!.cancel();
      _saveFeedMemory();
    }
    _settingsTimer?.cancel();
    _pageListener.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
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

    final cards = _cards;
    final items = _items;
    final error = _isFeed ? null : _shownList.error;
    final isNewUser = _isFeed && (_engine?.isNewUser ?? false);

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
                                _search('');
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
                    onSubmitted: (val) => _search(val),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () =>
                      _search(_searchController.text),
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
          if (!_isLoading &&
              (!isNewUser ||
                  (!widget.library.starterBannerDismissed &&
                      widget.library.effectiveInteractionCount < 3)))
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
              child: isNewUser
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
                              'To start: News, Sports, Science and Trailers • Tap 👍/👎 to tune your feed',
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
                            _isSearch
                                ? 'Results for: $_activeSearchQuery'
                                : _isFeed
                                    ? 'Your favorites first, then your topics'
                                    : 'Your starred channels first, then popular live streams',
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
                : error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                error,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70),
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton(
                                onPressed: _refresh,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : items.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _selectedPlatform == 'twitch' &&
                                        !_isSearch
                                    ? 'Nothing from Twitch right now. Please try again in a moment.'
                                    : _isSearch
                                        ? 'No results found for $_activeSearchQuery. Try another search term or switch platforms.'
                                        : 'Nothing came in. Check your internet connection, then tap the refresh button.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white54),
                              ),
                            ),
                          )
                        : RefreshIndicator(
                            color: Colors.amber,
                            onRefresh: _refresh,
                            child: NotificationListener<UserScrollNotification>(
                              onNotification: (scroll) {
                                // He goes on from where he is: the new cards
                                // come below.
                                if (scroll.depth == 0) _tab?.isFromTop = false;
                                return false;
                              },
                              child: TwoFingerZoom(
                              controller: _scrollController,
                              child: LayoutBuilder(
                              builder: (context, constraints) {
                                final maxWidth = constraints.maxWidth;
                                final lastFavorite =
                                    _tab?.run.lastFavorite?.originalUrl;
                                final favoritesEnd = lastFavorite == null
                                    ? -1
                                    : items.indexWhere(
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
                                    itemCount: items.length +
                                        (_showLoadMoreFooter ? 1 : 0),
                                    itemBuilder: (context, index) {
                                      if (index >= items.length) {
                                        return _buildLoadMoreFooter();
                                      }
                                      final card =
                                          _buildVideoCard(
                                        items[index],
                                        index,
                                        card: _isFeed ? cards[index] : null,
                                      );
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
                                            to: items.length,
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
                                                      to < items.length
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
                                                  items[from + index],
                                                  from + index,
                                                  card: _isFeed
                                                      ? cards[from + index]
                                                      : null,
                                                  columns: crossAxisCount,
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
          Flexible(
            flex: 8,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                'You are up to date with your favorites',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 12.5),
              ),
            ),
          ),
          line,
        ],
      ),
    );
  }

  Widget _buildVideoCard(
    VideoItem item,
    int index, {
    FeedCard? card,
    int columns = 1,
  }) {
    final isGridCard = columns > 1;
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
    final reason = card?.reason.text;

    final box = Card(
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
    final tab = _tab;
    if (card == null || tab == null) return box;
    return SeenOnScreen(
      key: ValueKey('${tab.hashCode} ${item.originalUrl}'),
      isActive: _isFeedOnScreen,
      onEnter: () => _handleCardEnter(tab, item, index, columns),
      onLeave: ({required hasStopped}) =>
          _handleCardLeave(tab, item, hasStopped: hasStopped),
      onGone: () => tab.onScreen.remove(item.originalUrl),
      child: box,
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


/// One tab of the Feed: its cards, and where the user is in them.
class _FeedTab {
  final FeedRun run;

  /// The cards he has looked at, from the top: these never move.
  int looked = 0;

  /// The same when he left the tab, for those on the screen only.
  int bottom = 0;
  final Set<String> onScreen = {};
  double offset = 0;
  bool isLoadingMore = false;

  /// A refresh he asked for brings the new Feed from the top.
  bool isFromTop = false;

  _FeedTab(this.run);
}

/// A plain list of videos: a search, or Twitch.
class _VideoList {
  final List<VideoItem> items = [];
  bool isLoading = false;
  bool isLoadingMore = false;
  bool hasMore = false;
  int page = 1;
  String? error;
  double offset = 0;
  DateTime? loadedAt;

  void clear() {
    items.clear();
    isLoading = false;
    isLoadingMore = false;
    hasMore = false;
    page = 1;
    error = null;
  }
}
