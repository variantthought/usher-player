import 'dart:async';
import 'dart:math';

import '../models/video_item.dart';
import '../storage/feed_records.dart';
import '../storage/local_library.dart';
import 'feed_reason.dart';
import 'feed_subjects.dart';
import 'word_families.dart';

/// Where the Feed gets its videos. The lists come as the sites give them: the
/// Feed itself leaves out what may not show.
abstract class FeedSource {
  /// The uploads of each ★ Favorite of [site]. A channel that did not answer
  /// gives an empty list. Done when all have answered.
  Future<void> favorites(
    String site,
    void Function(FavoriteChannel channel, List<VideoItem> uploads) onAnswer,
  );

  /// New videos of the channels followed on a connected PeerTube account.
  Future<List<VideoItem>> followed();

  Future<List<VideoItem>> search(String site, String query, int page);

  Future<List<VideoItem>> popular(
    String site,
    int page, {
    required bool anyLanguage,
  });

  /// The newest videos of a site, when its popular ones are all read.
  Future<List<VideoItem>> newest(String site, int page);

  /// News, Sports, Science or Trailers, in the user's language.
  Future<List<VideoItem>> starter(String site, int subject, int page);
}

/// One place of the Feed: always for the same site.
class FeedSlot {
  final String site;
  final bool isRandom;

  /// The 12 cards or so in which the limits of the rule count.
  final int window;

  /// The place's block, and so the starter subject of a new user.
  final int block;
  FeedCard? card;

  /// The topic that gave the card.
  String? topic;
  int _level = _Level.none;

  FeedSlot(this.site, {required this.isRandom, required this.window, required this.block});

  FeedSlot copy() => FeedSlot(
        site,
        isRandom: isRandom,
        window: window,
        block: block,
      )
        ..card = card
        ..topic = topic
        .._level = _level;
}

/// Where a card came from, the best first.
abstract final class _Level {
  static const int favorite = 0;
  static const int returning = 1;
  static const int topic = 2;
  static const int starter = 3;
  static const int close = 4;
  static const int popular = 5;
  static const int older = 6;

  /// From here on, cards the user has seen before.
  static const int seen = 10;
  static const int none = 99;
}

/// A list of cards from one search, and how far it was read.
class _Pool {
  final List<FeedCard> cards = [];

  /// Videos that only mention the subject, after those about it.
  final List<FeedCard> mentions = [];
  int page = 0;
  int misses = 0;
  Future<void>? loading;

  Iterable<FeedCard> get all => cards.followedBy(mentions);

  /// Two misses in a row, so one network failure does not end a search.
  bool get isOpen => misses < 2 && page < 8;
}

/// What the Feed knows of one site.
class _Site {
  final String name;
  _Site(this.name);

  /// The uploads of each favorite that answered, newest first.
  final Map<String, List<VideoItem>> uploads = {};

  /// The favorites of the last Feed, for those that are late or do not answer.
  final List<FeedCard> savedFavorites = [];
  Future<void>? favoritesLoading;
  bool hasAllFavorites = false;

  /// The topics' own searches: topic key and query.
  final Map<String, _Pool> topics = {};
  final Map<String, _Pool> close = {};
  final List<FeedCard> savedClose = [];
  final Map<int, _Pool> starters = {};
  final List<FeedCard> popular = [];

  /// The pages of popular videos still to read.
  List<Future<List<FeedCard>> Function()>? popularPages;
  bool get isPopularRead => popularPages?.isEmpty ?? false;
}

/// What is always the same about a video.
class _Facts {
  final Set<String> keys;
  final String channel;
  final bool isFavorite;
  final Set<String> subject;
  final String title;
  _Facts(this.keys, this.channel, this.isFavorite, this.subject, this.title);
}

/// A subject of the user, with the phrases that come with it.
class _Interest {
  final String name;
  final Set<String> keys;
  final double weight;
  _Interest(this.name, this.keys, this.weight);
}

/// The Feed of Usher, the only one: for "All" and for the tab of each site,
/// for a new user and for one with favorites, on the web and on the phone.
///
/// JP's rule, not to be changed. A block is 2 cards of each site, then 1 random
/// card of each site, and repeat. Every place belongs to one site and is filled
/// from that site only: its ★ Favorites, then bookmarks, More My Kind and the
/// videos watched in the last 24 hours, and when it has nothing left, what is
/// close to these, popular videos, and older posts of the chosen channels. A
/// site's tab is the same with that site alone.
///
/// The engine holds what was found. Each tab is a [FeedRun] on the same engine,
/// so what one tab has found, the others have too.
class FeedEngine {
  FeedEngine({
    required this.library,
    required this.source,
    Iterable<FeedCard> saved = const [],
    this.isAllowed,
    this.language = 'en',
    List<String>? languages,
    Random? random,
  })  : languages = {language, ...?languages}.toList(),
        _random = random ?? Random() {
    readTopics();
    saved.forEach(_putBack);
  }

  static const List<String> sites = [
    'youtube',
    'peertube',
    'odysee',
    'archive',
    'twitch',
  ];
  static const Map<String, String> siteNames = {
    'youtube': 'YouTube',
    'peertube': 'PeerTube',
    'odysee': 'Odysee',
    'archive': 'Archive',
    'twitch': 'Twitch',
  };
  static const List<String> starterNames = [
    'News',
    'Sports',
    'Science',
    'Trailers',
  ];

  static const int cardsPerSite = 2;

  /// Never more in a block.
  static const int maxPerChannel = 2;
  static const int maxPerSubject = 2;

  /// A favorite's second card is from this time.
  static const Duration recentTime = Duration(days: 14);

  /// Nothing older, except on Archive, where old films are the point.
  static const Duration oldest = Duration(days: 365);

  /// A subject watched on this many days of the last 30 is a usual interest.
  static const int usualDays = 3;
  static const Duration usualTime = Duration(days: 30);

  static const int _maxInterests = 8;
  static const int _phrasesPerInterest = 3;
  static const int _maxRounds = 8;
  static const Duration _longest = Duration(seconds: 18);

  final LocalLibrary library;
  final FeedSource source;
  final bool Function(VideoItem video)? isAllowed;
  final String language;

  /// All the languages of the phone or the browser.
  final List<String> languages;
  final Random _random;

  final Map<String, _Site> _sites = {for (final s in sites) s: _Site(s)};
  List<FeedTopic> _topics = const [];

  /// Phrases found with a subject: subject, phrase, and the channels with it.
  final Map<String, Map<String, ({Set<String> channels, bool isTag})>>
      _phrases = {};
  final Set<String> _learned = {};
  final Map<String, _Facts> _facts = {};
  final List<FeedRun> _runs = [];
  Map<String, bool> _usable = {};
  DislikedFamilies _disliked = DislikedFamilies(const []);

  /// Nothing is known of the user's tastes yet.
  late final bool isNewUser = !library.hasTaste;

  static String siteOf(VideoItem v) {
    if (v.instanceHost == 'archive.org' ||
        v.originalUrl.contains('archive.org/')) {
      return 'archive';
    }
    return v.source.name;
  }

  static String siteOfChannel(FavoriteChannel c) =>
      c.instanceHost == 'archive.org' ? 'archive' : c.platform.name;

  List<String> sitesFor(String? tab) => [
        for (final s in sites)
          if ((tab == null || tab == s) && library.isProviderEnabled(s)) s,
      ];

  FeedRun open(String? tab) {
    final run = FeedRun._(this, tab);
    _runs.add(run);
    return run;
  }

  // ------------------------------------------------------------------ Videos

  static bool isTooOld(VideoItem v, DateTime now) {
    final at = v.publishedAt;
    final site = siteOf(v);
    return at != null &&
        site != 'archive' &&
        site != 'twitch' &&
        now.toUtc().difference(at.toUtc()) > oldest;
  }

  static String _titleKey(String title) => title
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
      .trim();

  /// One key for each channel. Uploads without a creator have only a general
  /// name: they are not one channel.
  static String channelKey(VideoItem v) {
    final site = siteOf(v);
    final host = site == 'peertube' ? v.instanceHost?.toLowerCase() ?? '' : '';
    final id = v.channelId?.trim() ?? '';
    final name = v.channelName.trim().toLowerCase().replaceFirst('@', '');
    final isNamed = name.isNotEmpty &&
        !(id.isEmpty &&
            const {'odysee', 'internet archive', 'youtube', 'peertube'}
                .contains(name));
    return isNamed
        ? '$site:$host:$name'
        : id.isNotEmpty
            ? '$site:$host:$id'
            : v.originalUrl;
  }

  _Facts _factsOf(VideoItem v) => _facts.putIfAbsent(v.originalUrl, () {
        final favorite = library.favoriteOf(v);
        final channel = channelKey(v);
        return _Facts(
          LocalLibrary.identityKeys(v),
          favorite == null ? channel : 'favorite:${favorite.id}',
          favorite != null,
          SubjectFinder.keysOf(
            SubjectFinder.find(
              v.title,
              tags: v.tags,
              channel: v.channelName,
              repeated: library.records.repeatedWords(channel),
              language: language,
            ).join(' '),
          ),
          _titleKey(v.title),
        );
      });

  /// Whether the Feed may show [v] now, for any place.
  bool _isUsable(VideoItem v) => _usable.putIfAbsent(v.originalUrl, () {
        if (!library.isProviderEnabled(siteOf(v)) ||
            library.isBlockedVideo(v) ||
            isTooOld(v, library.clock()) ||
            !(isAllowed?.call(v) ?? true)) {
          return false;
        }
        if (!library.includeShorts && _isShort(v)) return false;
        if (_disliked.leavesOut(v) && !_factsOf(v).isFavorite) return false;
        final facts = _factsOf(v);
        return !library.isHiddenInFeed(
          v,
          keys: facts.keys,
          isFavorite: facts.isFavorite,
        );
      });

  static bool _isShort(VideoItem v) =>
      v.originalUrl.toLowerCase().contains('/shorts/') ||
      (v.durationSeconds > 0 && v.durationSeconds <= 60);

  bool _wasSeen(VideoItem v) => library.records.wasSeen(_factsOf(v).keys);

  /// What changed since the last time counts again.
  void _startDeal() {
    _usable = {};
    _disliked = DislikedFamilies(
      library.dislikedTopics,
      strengthOf: library.dislikeStrength,
    );
  }

  bool isShowable(VideoItem v) {
    _startDeal();
    return _isUsable(v);
  }

  static void _sortNewest(List<VideoItem> videos) {
    int at(VideoItem v) => v.publishedAt?.millisecondsSinceEpoch ?? 0;
    // Dart's sort is not stable: the place decides between equals.
    final order = {for (final (i, v) in videos.indexed) v: i};
    videos.sort((a, b) {
      final byDate = at(b).compareTo(at(a));
      return byDate != 0 ? byDate : order[a]!.compareTo(order[b]!);
    });
  }

  // --------------------------------------------------------------- Interests

  /// The user's subjects, in the order of the Feed.
  void readTopics() {
    final topics = <FeedTopic>[];
    void add(List<String> words, InterestTier tier, {int watchedAt = 0}) {
      if (words.length < 2) return;
      final topic = FeedTopic(words, tier, watchedAt: watchedAt);
      if (topic.keys.length < 2) return;
      if (_disliked.strengthFor(topic.name) > 0) return;
      if (topics.any((t) => t.isSameAs(topic.keys))) return;
      topics.add(topic);
    }

    _disliked = DislikedFamilies(library.dislikedTopics);
    final shared = <String, int>{};
    final mine = library.bookmarks.take(30).followedBy(library.history.take(60));
    for (final v in mine) {
      for (final w in SubjectFinder.keysOf(v.title)) {
        shared[w] = (shared[w] ?? 0) + 1;
      }
    }
    for (final v in library.bookmarks.take(12)) {
      if (library.isBlockedVideo(v)) continue;
      add(subjectOf(v, shared: shared), InterestTier.bookmark);
    }
    for (final words in _likedTopics(mine)) {
      add(words, InterestTier.boosted);
    }
    final now = library.clock().millisecondsSinceEpoch;
    for (final v in library.history.take(40)) {
      final at = library.playedAt(v);
      if (at == null ||
          now - at >= FeedRecords.passedTime.inMilliseconds ||
          library.isBlockedVideo(v)) {
        continue;
      }
      add(subjectOf(v, shared: shared), InterestTier.history, watchedAt: at);
    }
    _topics = topics;
    _knownInterests = null;
  }

  /// What [v] is about, 2 or 3 words, or nothing.
  List<String> subjectOf(VideoItem v, {Map<String, int> shared = const {}}) =>
      SubjectFinder.find(
        v.title,
        tags: v.tags,
        channel: v.channelName,
        repeated: library.records.repeatedWords(channelKey(v)),
        language: language,
        shared: shared,
      );

  /// "More My Kind". Early versions saved each word alone, the last one first:
  /// two that stand together in a saved or watched title are one topic again.
  List<List<String>> _likedTopics(Iterable<VideoItem> mine) {
    final liked = library.boostedTopics.take(24).toList();
    final titles = [
      for (final v in mine) ' ${_titleKey(v.title)} ',
    ];
    final topics = <List<String>>[];
    for (var i = 0; i < liked.length && topics.length < 12; i++) {
      final words = liked[i].trim().toLowerCase().split(RegExp(r'\s+'));
      if (words.length > 1) {
        topics.add(words.take(SubjectFinder.maxWords).toList());
      } else if (i + 1 < liked.length) {
        final pair = [liked[i + 1].trim().toLowerCase(), words.single];
        if (pair.every((w) => !w.contains(' ')) &&
            titles.any((t) => t.contains(' ${pair.join(' ')} '))) {
          topics.add(pair);
          i++;
        }
      }
    }
    return topics;
  }

  /// What usually interests the user: the subjects of his bookmarks, of More My
  /// Kind, those watched on 3 different days, and those his favorites come back
  /// to. Only the strongest, and only to choose the random cards.
  List<_Interest> _interests() => _knownInterests ??= _readInterests();
  List<_Interest>? _knownInterests;

  List<_Interest> _readInterests() {
    final found = <_Interest>[
      for (final t in _topics)
        if (t.tier != InterestTier.history) _Interest(t.name, t.keys, 3),
    ];
    void addAll(
      Iterable<({VideoItem video, Object group})> videos,
      double Function(int groups) weigh,
    ) {
      final clusters =
          <({String name, Set<String> keys, Set<Object> groups})>[];
      for (final (:video, :group) in videos) {
        final keys = _factsOf(video).subject;
        if (keys.length < 2) continue;
        var cluster =
            clusters.where((c) => SubjectFinder.isSame(c.keys, keys)).firstOrNull;
        if (cluster == null) {
          cluster = (
            name: subjectOf(video).join(' '),
            keys: keys,
            groups: <Object>{},
          );
          clusters.add(cluster);
        }
        cluster.groups.add(group);
      }
      for (final c in clusters) {
        final weight = weigh(c.groups.length);
        if (weight <= 0 || c.name.isEmpty) continue;
        if (found.any((i) => SubjectFinder.isSame(i.keys, c.keys))) continue;
        found.add(_Interest(c.name, c.keys, weight));
      }
    }

    final since = library.clock().subtract(usualTime).millisecondsSinceEpoch;
    addAll(
      [
        for (final v in library.history)
          if (library.playedAt(v) case final at? when at >= since)
            (
              video: v,
              group: () {
                final t = DateTime.fromMillisecondsSinceEpoch(at);
                return '${t.year}-${t.month}-${t.day}';
              }(),
            ),
      ],
      (days) => days >= usualDays ? 3 : 0,
    );
    addAll(
      [
        for (final site in _sites.values)
          for (final uploads in site.uploads.values)
            for (final v in uploads.take(15)) (video: v, group: v.originalUrl),
      ],
      (videos) => videos >= 2 ? min(2.0, 0.5 + videos * 0.25) : 0,
    );
    final order = {for (final (i, f) in found.indexed) f: i};
    found.sort((a, b) {
      final byWeight = b.weight.compareTo(a.weight);
      return byWeight != 0 ? byWeight : order[a]!.compareTo(order[b]!);
    });
    return found.take(_maxInterests).toList();
  }

  /// Keeps the other phrases of videos about [subject]: tags of 2 or 3 words,
  /// and what the titles are about.
  void _learn(String subject, Set<String> own, Iterable<VideoItem> videos) {
    final phrases = _phrases.putIfAbsent(subject, () => {});
    for (final v in videos) {
      void add(List<String> words, {required bool isTag}) {
        if (words.length < 2 || words.length > 3) return;
        final keys = SubjectFinder.keysOf(words.join(' '));
        if (keys.length < 2 ||
            SubjectFinder.isSame(keys, own) ||
            keys.containsAll(own) ||
            own.containsAll(keys)) {
          return;
        }
        final phrase = words.join(' ');
        final known = phrases[phrase];
        final channel = channelKey(v);
        if (phrase == v.channelName.toLowerCase().trim()) return;
        phrases[phrase] = (
          channels: {...?known?.channels, channel},
          isTag: isTag || (known?.isTag ?? false),
        );
      }

      for (final tag in v.tags.take(20)) {
        // A tag is a title of its own: only when all of it says something.
        final count = SubjectFinder.keysOf(tag).length;
        if (count < 2 || count > 3) continue;
        final words = SubjectFinder.find(tag, language: language);
        if (words.length == count) add(words, isTag: true);
      }
      add(subjectOf(v), isTag: false);
    }
  }

  /// The subjects close to the user's own, each interest in its turn. Never one
  /// of his own subjects.
  List<({String phrase, String of})> _closePhrases() {
    final interests = _interests();
    bool isOwn(Set<String> keys) =>
        interests.any((i) => SubjectFinder.isSame(i.keys, keys)) ||
        _topics.any((t) => t.isSameAs(keys));
    final lists = <List<({String phrase, String of})>>[];
    for (final interest in interests) {
      final found = <({String phrase, int channels, bool touches})>[];
      for (final MapEntry(key: phrase, :value)
          in (_phrases[interest.name] ?? const {}).entries) {
        final keys = SubjectFinder.keysOf(phrase);
        final touches = SubjectFinder.touches(keys, interest.keys);
        if (value.channels.length < 2 && !(value.isTag && touches)) continue;
        if (isOwn(keys) || _disliked.strengthFor(phrase) > 0) continue;
        found.add((
          phrase: phrase,
          channels: value.channels.length,
          touches: touches,
        ));
      }
      final order = {for (final (i, f) in found.indexed) f: i};
      found.sort((a, b) {
        if (a.touches != b.touches) return a.touches ? 1 : -1;
        final byChannels = b.channels.compareTo(a.channels);
        return byChannels != 0 ? byChannels : order[a]!.compareTo(order[b]!);
      });
      lists.add([
        for (final f in found.take(_phrasesPerInterest))
          (phrase: f.phrase, of: interest.name),
      ]);
    }
    return [
      for (var i = 0; i < _phrasesPerInterest; i++)
        for (final list in lists)
          if (i < list.length) list[i],
    ];
  }

  // ------------------------------------------------------------- What is there

  /// A card of an earlier Feed, for its place until the new ones are here, and
  /// after that as the reserve of its site.
  void _putBack(FeedCard card) {
    final site = _sites[siteOf(card.video)];
    if (site == null) return;
    switch (card.reason.kind) {
      case FeedReasonKind.favorite:
        site.savedFavorites.add(card);
      case FeedReasonKind.bookmark:
      case FeedReasonKind.moreMyKind:
      case FeedReasonKind.history:
        final topic = _topics
            .where((t) => t.queries.contains(card.reason.detail))
            .firstOrNull;
        if (topic != null) {
          site.topics
              .putIfAbsent(topic.key, _Pool.new)
              .cards
              .add(FeedCard(card.video, _topicReason(topic, card.reason.detail)));
        }
      case FeedReasonKind.related:
        site.savedClose.add(card);
      case FeedReasonKind.popular:
      case FeedReasonKind.fresh:
        site.popular.add(card);
      case FeedReasonKind.starter:
        final i = starterNames.indexOf(card.reason.detail);
        if (isNewUser && i >= 0) {
          site.starters.putIfAbsent(i, _Pool.new).cards.add(card);
        } else {
          site.popular.add(
            FeedCard(
              card.video,
              FeedReason(FeedReasonKind.fresh, detail: siteNames[site.name]!),
            ),
          );
        }
    }
  }

  /// What to keep for the next opening and for a refresh: for each site the
  /// cards that wait, those not seen yet first.
  List<FeedCard> waiting() {
    _startDeal();
    final kept = <FeedCard>[];
    for (final site in _sites.values) {
      final given = <String>{};
      int take(Iterable<FeedCard> cards, int count) {
        var taken = 0;
        for (final card in cards) {
          if (taken >= count) break;
          if (!_isUsable(card.video)) continue;
          if (!given.add(card.video.originalUrl)) continue;
          kept.add(card);
          taken++;
        }
        return taken;
      }

      final (:queue, :older) = _favoritesOf(site);
      take(queue, 24);
      take(older, 4);
      for (final pool in site.topics.values) {
        take(pool.all.where((c) => !_wasSeen(c.video)), 3);
      }
      for (final pool in site.starters.values) {
        take(pool.all.where((c) => !_wasSeen(c.video)), 5);
      }
      take(_closeCards(site).where((c) => !_wasSeen(c.video)), 8);
      take(site.popular.where((c) => !_wasSeen(c.video)), 24);
    }
    return kept;
  }

  /// The favorites' cards of a site in their order, and the older posts for
  /// when the site has nothing else.
  ///
  /// At most 2 waiting posts for each channel: the newest, and the most viewed
  /// of the last 14 days. The newest posts first; every favorite gets one card
  /// before any gets a second. What he has already seen comes after.
  ({List<FeedCard> queue, List<FeedCard> older}) _favoritesOf(_Site site) {
    const reason = FeedReason(FeedReasonKind.favorite);
    final now = library.clock().toUtc();
    bool isRecent(VideoItem v) =>
        v.publishedAt != null &&
        now.difference(v.publishedAt!.toUtc()) <= recentTime;
    final saved = <String, List<VideoItem>>{};
    for (final card in site.savedFavorites) {
      final favorite = library.favoriteOf(card.video);
      // No longer a favorite.
      if (favorite == null) continue;
      saved.putIfAbsent(favorite.id, () => []).add(card.video);
    }
    final lists = {...saved};
    site.uploads.forEach((id, uploads) {
      if (uploads.isNotEmpty) lists[id] = uploads;
    });
    final keepsOld = site.name == 'archive' || site.name == 'twitch';
    final firsts = <VideoItem>[];
    final seconds = <VideoItem>[];
    final older = <VideoItem>[];
    for (final uploads in lists.values) {
      final all = [...uploads];
      _sortNewest(all);
      final open = all.where(_isUsable).toList();
      if (open.isEmpty) continue;
      // A hidden video is skipped. Its place is for the channel's next post,
      // as long as that is a new one.
      final first = open.first;
      final isNewest = identical(first, all.first) || isRecent(first);
      if (isNewest || keepsOld) firsts.add(first);
      final recent = open.skip(1).where(isRecent).toList();
      VideoItem? second;
      if (recent.isNotEmpty && (isNewest || keepsOld)) {
        second = recent.any((v) => v.viewCount == null)
            ? recent.first
            : recent.reduce((a, b) => b.viewCount! > a.viewCount! ? b : a);
        seconds.add(second);
      }
      older.addAll(
        open.where((v) =>
            !identical(v, second) && !(identical(v, first) && isNewest)),
      );
    }
    _sortNewest(firsts);
    _sortNewest(seconds);
    _sortNewest(older);
    bool isNew(VideoItem v) => !_wasSeen(v);
    return (
      queue: [
        for (final v in [
          ...firsts.where(isNew),
          ...seconds.where(isNew),
          ...firsts.where(_wasSeen),
          ...seconds.where(_wasSeen),
        ])
          FeedCard(v, reason),
      ],
      older: [for (final v in older) FeedCard(v, reason)],
    );
  }

  List<FeedCard> _closeCards(_Site site) => [
        // One of each subject, then the next.
        for (var i = 0; i < 6; i++)
          for (final pool in site.close.values)
            if (i < pool.cards.length) pool.cards[i],
        ...site.savedClose,
      ];

  static FeedReason _topicReason(FeedTopic topic, String query) => FeedReason(
        switch (topic.tier) {
          InterestTier.bookmark => FeedReasonKind.bookmark,
          InterestTier.boosted => FeedReasonKind.moreMyKind,
          InterestTier.history => FeedReasonKind.history,
        },
        detail: query,
      );

  // ----------------------------------------------------------------- Reading

  Future<void> _loadFavorites(_Site site) => site.favoritesLoading ??= () async {
        try {
          final followed = site.name == 'peertube'
              ? source.followed().then((videos) {
                  for (final v in videos) {
                    if (library.favoriteOf(v) != null) continue;
                    site.uploads
                        .putIfAbsent('followed:${channelKey(v)}', () => [])
                        .add(v);
                  }
                }).catchError((Object _) {})
              : Future<void>.value();
          await source.favorites(site.name, (channel, uploads) {
            site.uploads[channel.id] = uploads;
            _knownInterests = null;
            if (uploads.isEmpty) return;
            final repeated =
                SubjectFinder.repeatedWords(uploads.map((v) => v.title));
            library.records
                .setRepeatedWords(channelKey(uploads.first), repeated);
          });
          await followed;
        } catch (_) {
          // The Feed goes on with what has answered.
        } finally {
          site.hasAllFavorites = true;
        }
      }();

  Future<void> _read(
    _Pool pool,
    Future<List<VideoItem>> Function(int page) fetch,
    bool Function(List<VideoItem> videos) store,
  ) {
    final running = pool.loading;
    if (running != null) return running;
    final reading = () async {
      try {
        final videos = await fetch(pool.page + 1);
        if (videos.isNotEmpty) pool.page++;
        pool.misses = store(videos) ? 0 : pool.misses + 1;
      } catch (_) {
        pool.misses++;
      }
    }();
    pool.loading = reading;
    return reading.whenComplete(() {
      pool.loading = null;
    });
  }

  /// How a video is about [words]: in its title, in one of its tags, or only
  /// close together in its text. Null when it is not. Words spread over many
  /// tags say nothing: "electric" in one and "bike" in another.
  static int? _matchOf(VideoItem v, Set<String> words) {
    if (SubjectFinder.keysOf(v.title).containsAll(words)) return 0;
    if (v.tags.any((t) => SubjectFinder.keysOf(t).containsAll(words))) return 1;
    final text = v.description ?? '';
    return SubjectFinder.holdsTogether(text, words) ? 2 : null;
  }

  /// One more page of a topic on a site: the 3 words first, then 2 of them.
  Future<void> _readTopic(_Site site, FeedTopic topic) {
    final queries = topic.queries;
    final pool = site.topics.putIfAbsent(topic.key, _Pool.new);
    final known = {for (final c in pool.all) c.video.originalUrl};
    return _read(
      pool,
      (page) async {
        // The narrow search has one page, the wider one the next.
        final i = min(page - 1, queries.length - 1);
        final found = await source.search(site.name, queries[i], page - i);
        // An empty narrow search leads to the wider one.
        if (found.isEmpty && i < queries.length - 1) {
          pool.page++;
          return source.search(site.name, queries[i + 1], 1);
        }
        return found;
      },
      (videos) {
        final found = [<FeedCard>[], <FeedCard>[], <FeedCard>[]];
        _sortNewest(videos = [...videos]);
        for (final v in videos) {
          if (siteOf(v) != site.name || !known.add(v.originalUrl)) continue;
          for (final query in queries) {
            final match = _matchOf(v, SubjectFinder.keysOf(query));
            if (match == null) continue;
            found[match].add(FeedCard(v, _topicReason(topic, query)));
            break;
          }
        }
        final about = [...found[0], ...found[1]];
        final mentions = found[2];
        pool.cards.addAll(about);
        pool.mentions.addAll(mentions);
        if (topic.tier != InterestTier.history) {
          _learn(topic.name, topic.keys, about.map((c) => c.video));
        }
        return about.isNotEmpty || mentions.isNotEmpty;
      },
    );
  }

  Future<void> _readClose(_Site site, ({String phrase, String of}) subject) {
    final pool = site.close.putIfAbsent(subject.phrase, _Pool.new);
    final words = SubjectFinder.keysOf(subject.phrase);
    final known = {for (final c in pool.cards) c.video.originalUrl};
    return _read(
      pool,
      (page) => source.search(site.name, subject.phrase, page),
      (videos) {
        final cards = [
          for (final v in videos)
            if (siteOf(v) == site.name &&
                (_matchOf(v, words) ?? 2) < 2 &&
                known.add(v.originalUrl))
              FeedCard(
                v,
                FeedReason(FeedReasonKind.related, detail: subject.of),
              ),
        ];
        pool.cards.addAll(cards);
        return cards.isNotEmpty;
      },
    );
  }

  /// The user's language first, where a title tells another one.
  List<VideoItem> _ownLanguageFirst(List<VideoItem> videos) {
    bool isOther(VideoItem v) => SubjectFinder.isOther(v.title, languages);
    return [
      ...videos.where((v) => !isOther(v)),
      ...videos.where(isOther),
    ];
  }

  Future<void> _readStarter(_Site site, int subject) {
    final pool = site.starters.putIfAbsent(subject, _Pool.new);
    final known = {for (final c in pool.cards) c.video.originalUrl};
    return _read(
      pool,
      (page) => source.starter(site.name, subject, page),
      (videos) {
        final cards = [
          for (final v in _ownLanguageFirst(videos))
            if (siteOf(v) == site.name && known.add(v.originalUrl))
              FeedCard(
                v,
                FeedReason(
                  FeedReasonKind.starter,
                  detail: starterNames[subject],
                ),
              ),
        ];
        pool.cards.addAll(cards);
        return cards.isNotEmpty;
      },
    );
  }

  /// The pages of a site's popular videos: those in the user's languages, the
  /// site's general list, then its newest videos. The first pages come in a
  /// random order, so that a new Feed does not always start at the top.
  List<Future<List<FeedCard>> Function()> _popularPagesOf(_Site site) {
    final name = site.name;
    final detail = siteNames[name]!;
    Future<List<FeedCard>> Function() page(
      FeedReasonKind kind,
      Future<List<VideoItem>> Function() fetch,
    ) =>
        () async => [
              for (final v in await fetch())
                FeedCard(v, FeedReason(kind, detail: detail)),
            ];
    Iterable<int> mixed() =>
        ([1, 2, 3, 4, 5]..shuffle(_random)).followedBy([6, 7, 8, 9, 10]);
    final hasOnePage = name == 'youtube' || name == 'twitch';
    return [
      for (final anyLanguage in hasOnePage ? [false] : [false, true])
        for (final p in hasOnePage ? [1] : mixed())
          page(
            FeedReasonKind.popular,
            () => source.popular(name, p, anyLanguage: anyLanguage),
          ),
      if (name != 'twitch')
        for (var p = 1; p <= 12; p++)
          page(FeedReasonKind.fresh, () => source.newest(name, p)),
    ];
  }

  Future<void> _readPopular(_Site site, int pages) async {
    final left = site.popularPages ??= _popularPagesOf(site);
    final now = left.take(pages).toList();
    left.removeRange(0, now.length);
    final known = {for (final c in site.popular) c.video.originalUrl};
    await Future.wait([
      for (final fetch in now)
        () async {
          try {
            final cards = [
              for (final c in await fetch())
                if (siteOf(c.video) == site.name &&
                    known.add(c.video.originalUrl))
                  c,
            ]..shuffle(_random);
            bool isOther(FeedCard c) =>
                SubjectFinder.isOther(c.video.title, languages);
            // Before the videos in other languages that wait already.
            final at = site.popular.indexWhere(isOther);
            site.popular
              ..insertAll(
                at < 0 ? site.popular.length : at,
                cards.where((c) => !isOther(c)),
              )
              ..addAll(cards.where(isOther));
          } catch (_) {
            // The next page may answer.
          }
        }(),
    ]);
  }

  /// Reads about a few interests that have no phrases yet, on the sites whose
  /// videos carry tags.
  Future<void> _learnInterests() async {
    final tagged = [
      for (final s in ['peertube', 'odysee', 'archive', 'youtube'])
        if (library.isProviderEnabled(s)) _sites[s]!,
    ];
    if (tagged.isEmpty) return;
    final jobs = <Future<void>>[];
    for (final interest in _interests()) {
      if (jobs.length >= 3) break;
      if (_topics.any((t) =>
              t.tier != InterestTier.history && t.name == interest.name) &&
          (_phrases[interest.name]?.isNotEmpty ?? false)) {
        continue;
      }
      if (!_learned.add(interest.name)) continue;
      final site = tagged[jobs.length % tagged.length];
      jobs.add(() async {
        try {
          final videos = await source.search(site.name, interest.name, 1);
          _learn(
            interest.name,
            interest.keys,
            videos.where((v) => (_matchOf(v, interest.keys) ?? 2) < 2),
          );
        } catch (_) {
          // Without phrases, popular videos take the random places.
        }
      }());
    }
    await Future.wait(jobs);
  }

  /// Finds videos for the places of [run] from [from] on. Each site works by
  /// itself: a slow one does not hold the others.
  Future<void> _gather(FeedRun run, int from) async {
    readTopics();
    final clock = Stopwatch()..start();
    final learning = isNewUser ? Future<void>.value() : _learnInterests();
    await Future.wait([
      for (final name in sitesFor(run.tab))
        _gatherSite(_sites[name]!, run, from, clock, learning),
    ]);
  }

  Future<void> _gatherSite(
    _Site site,
    FeedRun run,
    int from,
    Stopwatch clock,
    Future<void> learning,
  ) async {
    final favorites = _loadFavorites(site);
    final hasFavorites =
        library.favoriteChannels.any((c) => siteOfChannel(c) == site.name);
    for (var round = 0;
        round < _maxRounds && clock.elapsed < _longest;
        round++) {
      final plan = run._plan(from);
      final mine = plan.where((s) => s.site == site.name);
      final preferred = mine.where((s) => !s.isRandom).toList();
      final random = mine.where((s) => s.isRandom).toList();
      final jobs = <Future<void>>[if (round == 0) favorites];

      // Preferences still to ask for.
      var missing = preferred.where((s) => s._level > _Level.starter).length;
      if (round == 0 && hasFavorites && !site.hasAllFavorites) {
        // The favorites that are on their way will take these places.
        missing -= library.favoriteChannels
            .where((c) => siteOfChannel(c) == site.name)
            .length;
      }
      if (site.name != 'twitch') {
        if (isNewUser) {
          if (missing > 0) {
            for (var i = 0; i < starterNames.length; i++) {
              final pool = site.starters[i];
              if (pool == null || pool.isOpen) jobs.add(_readStarter(site, i));
            }
          }
        } else if (missing > 0) {
          final open = [
            for (final t in _topics)
              if ((site.topics[t.key]?.isOpen ?? true) &&
                  _canStillGive(t))
                t,
          ];
          final count = min(5, (missing / cardsPerSite).ceil() + 1);
          for (final t in open.take(count)) {
            jobs.add(_readTopic(site, t));
          }
        }

        // The random places: subjects close to his own.
        if (!isNewUser) {
          final weak =
              random.where((s) => s._level > _Level.close).length +
                  (jobs.isEmpty ? max<int>(0, missing) : 0);
          if (weak > 0) {
            final open = _closePhrases()
                .where((p) {
                  final pool = site.close[p.phrase];
                  return pool == null || pool.isOpen && pool.page < 2;
                })
                .take(min(3, weak));
            for (final p in open) {
              jobs.add(_readClose(site, p));
            }
            if (round == 0 && open.isEmpty) jobs.add(learning);
          }
        }
      }

      // Popular videos for the random places and for what is left.
      final unseen = site.popular
          .where((c) => _isUsable(c.video) && !_wasSeen(c.video))
          .length;
      final needed = random.length +
          (preferred.every((s) => s._level <= _Level.starter)
              ? 0
              : preferred.where((s) => s._level >= _Level.popular).length);
      final isEmpty = mine.any((s) => s._level >= _Level.older);
      if (!(site.popularPages?.isEmpty ?? false) &&
          (site.popularPages == null || unseen < needed || isEmpty)) {
        jobs.add(_readPopular(site, round == 0 ? 1 : 3));
      }
      if (jobs.isEmpty) return;
      await Future.wait(jobs);
    }
  }

  /// A watched subject gives 2 cards in all.
  bool _canStillGive(FeedTopic topic) {
    if (topic.tier != InterestTier.history) return true;
    return _cardsOfWatched(topic).length < FeedRecords.cardsPerWatchedSubject;
  }

  /// The cards a watched subject has given, in any tab.
  Set<String> _cardsOfWatched(FeedTopic topic, {List<FeedSlot>? also}) => {
        ...library.records.cardsOfSubject(topic.key, topic.watchedAt),
        for (final slot in also ?? [for (final r in _runs) ...r._slots])
          if (slot.topic == topic.key && slot.card != null)
            FeedRecords.idOf(_factsOf(slot.card!.video).keys)!,
      };

  /// Cards of a favorite that are still to come in [run].
  bool _hasMoreFavorites(FeedRun run) {
    final given = run._givenKeys();
    return sitesFor(run.tab).any((name) {
      final site = _sites[name]!;
      if (!site.hasAllFavorites) return true;
      return _favoritesOf(site).queue.any((c) =>
          !_wasSeen(c.video) && !_factsOf(c.video).keys.any(given.contains));
    });
  }

  bool _hasFavoritesReady(String name) {
    final site = _sites[name]!;
    if (site.hasAllFavorites) return true;
    final now = library.clock().toUtc();
    return site.uploads.values
            .where((uploads) => uploads.any((v) =>
                v.publishedAt == null ||
                now.difference(v.publishedAt!.toUtc()) <= recentTime))
            .length >=
        cardsPerSite;
  }
}

/// The cards of one tab: "All", or one site.
class FeedRun {
  /// A load is 24 cards: 2 blocks of 12 in "All", 8 blocks of 3 in a site's
  /// tab. With Twitch on, "All" has 2 blocks of 15.
  static const int cardsPerLoad = 24;

  static const Duration _soon = Duration(seconds: 3);
  static const Duration _late = Duration(seconds: 6);

  FeedEngine _engine;

  /// The site, or null for "All".
  final String? tab;
  List<FeedSlot> _slots = [];
  int _generation = 0;
  bool _isWorking = false;
  bool _hasMore = true;
  bool _isComplete = false;

  FeedRun._(this._engine, this.tab);

  FeedEngine get engine => _engine;

  List<FeedCard> get cards => [
        for (final slot in _slots)
          if (slot.card case final card?) card,
      ];

  /// Videos are still being looked for.
  bool get isWorking => _isWorking;

  /// False once a load brought nothing.
  bool get hasMore => _hasMore;

  /// Whether the cards of a whole load are there.
  bool get isFull => cards.length >= _loadSize;

  List<String> get _siteNames => _engine.sitesFor(tab);

  int get _blockSize => _siteNames.length * (FeedEngine.cardsPerSite + 1);

  int get _blocksPerLoad =>
      _blockSize == 0 ? 0 : (cardsPerLoad / _blockSize).ceil();

  int get _loadSize => _blocksPerLoad * _blockSize;

  /// The sites that have nothing left for their places.
  List<String> get emptySites => !_isComplete
      ? const []
      : [
          for (final site in _siteNames)
            if (_slots.any((s) => s.site == site) &&
                _slots
                        .where((s) => s.site == site && s.card == null)
                        .length *
                    2 >
                _slots.where((s) => s.site == site).length)
              site,
        ];

  /// The card after which he has seen all of his favorites, or null while some
  /// are still to come.
  VideoItem? get lastFavorite {
    _engine._startDeal();
    final last = _slots.lastWhere(
      (s) => s.card?.reason.kind == FeedReasonKind.favorite,
      orElse: () => FeedSlot('', isRandom: false, window: 0, block: 0),
    );
    if (last.card == null || _engine._hasMoreFavorites(this)) return null;
    return last.card!.video;
  }

  Set<String> _givenKeys() => {
        for (final slot in _slots)
          if (slot.card case final card?) ..._engine._factsOf(card.video).keys,
      };

  // ------------------------------------------------------------------ Places

  /// Adds one block: 2 places of each site, then 1 random of each.
  static void _addBlock(List<FeedSlot> slots, List<String> sites) {
    final block = slots.isEmpty ? 0 : slots.last.block + 1;
    final size = sites.length * (FeedEngine.cardsPerSite + 1);
    final previous = slots.isEmpty ? -1 : slots.last.window;
    final inWindow =
        slots.reversed.takeWhile((s) => s.window == previous).length;
    final window = previous < 0
        ? 0
        : inWindow + size <= max(12, size)
            ? previous
            : previous + 1;
    for (final site in sites) {
      for (var i = 0; i < FeedEngine.cardsPerSite; i++) {
        slots.add(
          FeedSlot(site, isRandom: false, window: window, block: block),
        );
      }
    }
    for (final site in sites) {
      slots.add(FeedSlot(site, isRandom: true, window: window, block: block));
    }
  }

  /// The places with the first [keep] cards as they are, and the others empty.
  ({List<FeedSlot> slots, int kept}) _clearedAfter(int keep) {
    final sites = _siteNames;
    final slots = <FeedSlot>[];
    var cards = 0;
    for (final slot in _slots) {
      if (cards >= keep) break;
      slots.add(slot.copy());
      if (slot.card != null) cards++;
    }
    final kept = slots.length;
    if (slots.isEmpty) return (slots: slots, kept: 0);
    // The block goes on as it was, when its sites are still the same.
    final block = slots.last.block;
    final whole = _slots.where((s) => s.block == block).toList();
    final isSame = whole.length == sites.length * 3 &&
        whole.every((s) => sites.contains(s.site));
    if (isSame) {
      final done = slots.where((s) => s.block == block).length;
      for (final slot in whole.skip(done)) {
        slots.add(
          FeedSlot(
            slot.site,
            isRandom: slot.isRandom,
            window: slot.window,
            block: slot.block,
          ),
        );
      }
    }
    return (slots: slots, kept: kept);
  }

  /// Fills the places after the first [keep] cards, and adds blocks until
  /// there are [count] cards. A site with nothing leaves its places empty: no
  /// other site takes them, the pattern only goes on longer.
  List<FeedSlot> _deal(int keep, int count) {
    _engine._startDeal();
    final sites = _siteNames;
    final (:slots, :kept) = _clearedAfter(keep);
    if (sites.isEmpty) return slots;
    final dealer = _Dealer(this, slots);
    var cards = slots.where((s) => s.card != null).length;
    // An empty place above stays empty: filling it would move his cards.
    for (final slot in slots.skip(kept)) {
      if (dealer.fill(slot)) cards++;
    }
    for (var empty = 0; cards < count && empty < 2;) {
      final start = slots.length;
      _addBlock(slots, sites);
      var got = 0;
      for (final slot in slots.skip(start).toList()) {
        if (dealer.fill(slot)) got++;
      }
      cards += got;
      if (got > 0) {
        empty = 0;
      } else {
        empty++;
        slots.removeRange(start, slots.length);
      }
    }
    return slots;
  }

  int _target = 0;

  /// What each place after the first [keep] cards would get now.
  List<FeedSlot> _plan(int keep) {
    final slots = _deal(keep, _target);
    // The pattern of a whole load, also for a site that has nothing yet.
    final missing = <FeedSlot>[...slots.where((s) => s.card == null)];
    final sites = _siteNames;
    final wanted = (_target / max(1, _blockSize)).ceil();
    for (final site in sites) {
      final preferred =
          slots.where((s) => s.site == site && !s.isRandom).length;
      for (var i = preferred; i < wanted * FeedEngine.cardsPerSite; i++) {
        missing.add(FeedSlot(site, isRandom: false, window: 0, block: 0));
      }
      final random = slots.where((s) => s.site == site && s.isRandom).length;
      for (var i = random; i < wanted; i++) {
        missing.add(FeedSlot(site, isRandom: true, window: 0, block: 0));
      }
    }
    final kept = <FeedSlot>[];
    var cards = 0;
    for (final slot in slots) {
      if (slot.card == null) continue;
      if (++cards > keep) kept.add(slot);
    }
    return [...kept, ...missing];
  }

  // ------------------------------------------------------------------- Loads

  /// Shows at once what is there, from an earlier Feed or another tab. True
  /// when that is a whole load.
  bool showWaiting() {
    _slots = _deal(0, _loadSize);
    return isFull;
  }

  /// Goes on with [engine], the new Feed, below the cards that stay.
  void moveTo(FeedEngine engine) {
    _generation++;
    _isWorking = false;
    _engine._runs.remove(this);
    _engine = engine;
    engine._runs.add(this);
    _hasMore = true;
  }

  /// Brings the new Feed. The first [keep] cards, those he has looked at, stay
  /// where they are; asked again when the videos are here, as he may have gone
  /// on. [onChange] is called each time the cards change: when there is enough,
  /// and once more when everything has answered.
  Future<void> renew({
    required int Function() keep,
    required void Function() onChange,
  }) {
    int count() {
      final kept = keep();
      final end = _blockSize == 0
          ? 0
          : (min(kept, cards.length) / _blockSize).ceil() * _blockSize;
      // What is below him is always new, and never short.
      return max(_loadSize, end + _loadSize ~/ 2);
    }

    return _work(keep: keep, count: count, onChange: onChange);
  }

  /// Load More: a whole load below what is there.
  Future<void> more({
    required int Function() keep,
    required void Function() onChange,
  }) async {
    final before = cards.length;
    await _work(
      keep: () => max(before, keep()),
      count: () => before + _loadSize,
      onChange: onChange,
      after: before,
    );
  }

  Future<void> _work({
    required int Function() keep,
    required int Function() count,
    required void Function() onChange,
    int after = 0,
  }) async {
    final generation = ++_generation;
    bool isOld() => generation != _generation;
    _isWorking = true;
    _isComplete = false;
    _target = count();
    final all = _engine
        ._gather(this, min(keep(), cards.length))
        .catchError((Object _) {});
    bool isEnough() {
      final kept = min(keep(), cards.length);
      final plan = _plan(kept);
      return plan.every((s) => s.card != null && s._level < _Level.seen) &&
          _siteNames.every(_engine._hasFavoritesReady);
    }

    void show({required bool isDone}) {
      _target = count();
      _slots = _deal(min(keep(), cards.length), _target);
      if (isDone) {
        _isWorking = false;
        _isComplete = true;
        _hasMore = cards.length > after;
      }
      onChange();
    }

    var isDone = false;
    final done = all.whenComplete(() => isDone = true);
    await _waitEnough(done, isEnough);
    if (isOld()) return;
    show(isDone: isDone);
    if (!isDone) {
      unawaited(done.then((_) {
        if (!isOld()) show(isDone: true);
      }));
    }
  }

  /// No longer than 3 seconds when there is enough, never longer than 6. What
  /// is late comes in by itself.
  static Future<void> _waitEnough(
    Future<void> all,
    bool Function() isEnough,
  ) async {
    const step = Duration(milliseconds: 250);
    var isDone = false;
    final done = all.whenComplete(() => isDone = true);
    for (var waited = Duration.zero; !isDone && waited < _late; waited += step) {
      await done.timeout(step, onTimeout: () {});
      if (isDone) return;
      if (waited >= _soon && isEnough()) return;
    }
  }

  // ------------------------------------------------------------ Single cards

  /// The user sees [video]: a watched subject has given one of its 2 cards.
  void noteShown(VideoItem video) {
    final slot = _slots
        .where((s) => s.card?.video.originalUrl == video.originalUrl)
        .firstOrNull;
    final topic = _engine._topics
        .where((t) =>
            t.key == slot?.topic && t.tier == InterestTier.history)
        .firstOrNull;
    if (topic == null) return;
    _engine.library.records.noteSubjectCard(
      topic.key,
      topic.watchedAt,
      _engine._factsOf(video).keys,
    );
  }

  /// Takes [video] out. Another of the same site takes its place, so that the
  /// pattern and the number of cards stay. Gives the place, for [putBack].
  FeedSlot? replace(VideoItem video) {
    final slot = _slots
        .where((s) => s.card?.video.originalUrl == video.originalUrl)
        .firstOrNull;
    if (slot == null) return null;
    _engine._startDeal();
    slot
      ..card = null
      ..topic = null;
    _Dealer(this, _slots, without: _engine._factsOf(video).keys).fill(slot);
    return slot;
  }

  /// "Undo": [card] has its [slot] again.
  void putBack(FeedCard card, FeedSlot slot) {
    if (_slots.contains(slot)) slot.card = card;
  }

  /// Replaces the cards that may no longer show: watched, blocked, or from a
  /// site that was turned off. True when something changed.
  bool recheck() {
    _engine._startDeal();
    final sites = _siteNames;
    final gone = [
      for (final slot in _slots)
        if (slot.card != null &&
            (!sites.contains(slot.site) || !_engine._isUsable(slot.card!.video)))
          slot,
    ];
    if (gone.isEmpty) return false;
    final records = _engine.library.records;
    final now = _engine.library.clock();
    for (final slot in gone) {
      final keys = _engine._factsOf(slot.card!.video).keys;
      // "Not Today" in the player: this is the card that comes back.
      if (records.isNotToday(keys, now)) {
        records.notToday(keys, now, card: slot.card);
      }
      slot
        ..card = null
        ..topic = null;
    }
    final dealer = _Dealer(this, _slots);
    for (final slot in gone) {
      if (sites.contains(slot.site)) dealer.fill(slot);
    }
    _slots.removeWhere((s) => !sites.contains(s.site));
    return true;
  }
}

/// Gives each place its card, in the order of the rule.
class _Dealer {
  final FeedEngine _engine;

  /// The tab of [_slots], which may be a copy of its places.
  final FeedRun _owner;
  final List<FeedSlot> _slots;
  final Set<String> _given = {};
  final Map<String, List<({String site, int seconds})>> _titles = {};
  final Map<String, ({List<FeedCard> queue, List<FeedCard> older})>
      _favorites = {};
  final Map<String, List<FeedCard>> _close = {};
  late final List<_Interest> _interests = _engine._interests();
  late final List<FeedCard> _returning =
      _engine.library.records.returning(_engine.library.clock());

  _Dealer(this._owner, this._slots, {Set<String> without = const {}})
      : _engine = _owner._engine {
    _given.addAll(without);
    for (final slot in _slots) {
      if (slot.card case final card?) _note(card.video);
    }
  }

  void _note(VideoItem v) {
    final facts = _engine._factsOf(v);
    _given.addAll(facts.keys);
    _titles
        .putIfAbsent(facts.title, () => [])
        .add((site: FeedEngine.siteOf(v), seconds: v.durationSeconds));
  }

  /// The same video from another site: the same title, and almost the same
  /// length.
  bool _isCopy(VideoItem v, _Facts facts) {
    if (facts.title.length < 12) return false;
    final site = FeedEngine.siteOf(v);
    return (_titles[facts.title] ?? const []).any((t) =>
        t.site != site &&
        t.seconds > 0 &&
        v.durationSeconds > 0 &&
        (t.seconds - v.durationSeconds).abs() <= 3);
  }

  bool fill(FeedSlot slot) {
    final site = _engine._sites[slot.site]!;
    final favorites =
        _favorites.putIfAbsent(slot.site, () => _engine._favoritesOf(site));
    final close = _close.putIfAbsent(slot.site, () => _engine._closeCards(site));
    final window = [
      for (final s in _slots)
        if (s.window == slot.window && s.card != null && !identical(s, slot)) s,
    ];
    final channels = <String, int>{};
    for (final s in window) {
      final channel = _engine._factsOf(s.card!.video).channel;
      channels[channel] = (channels[channel] ?? 0) + 1;
    }

    Set<String> subjectOf(FeedSlot s) => s.topic != null &&
            s.card!.reason.kind != FeedReasonKind.related
        ? SubjectFinder.keysOf(s.topic!)
        : _engine._factsOf(s.card!.video).subject;
    final subjects = [
      for (final s in window)
        (
          keys: subjectOf(s),
          isFavorite: s.card!.reason.kind == FeedReasonKind.favorite,
        ),
    ];

    bool isFree(FeedCard card, int level) {
      final v = card.video;
      if (!_engine._isUsable(v)) return false;
      final facts = _engine._factsOf(v);
      // A favorite has its own cards, and no others.
      if (facts.isFavorite &&
          level != _Level.favorite &&
          level != _Level.returning &&
          level != _Level.older) {
        return false;
      }
      return !facts.keys.any(_given.contains) &&
          (channels[facts.channel] ?? 0) < FeedEngine.maxPerChannel &&
          !_isCopy(v, facts);
    }

    /// No more than 2 cards on a subject, and none when the favorites already
    /// show it. A video without a subject never counts.
    bool hasRoom(Set<String> keys) {
      if (keys.length < 2) return true;
      var count = 0;
      for (final s in subjects) {
        if (!SubjectFinder.isSame(s.keys, keys)) continue;
        if (s.isFavorite) return false;
        count++;
      }
      return count < FeedEngine.maxPerSubject;
    }

    /// A random card: not one of his own subjects, and not one of this block.
    bool isSurprise(FeedCard card) {
      final keys = _engine._factsOf(card.video).subject;
      if (keys.length < 2) return true;
      return !_interests.any((i) => SubjectFinder.isSame(i.keys, keys)) &&
          !_engine._topics.any((t) => t.isSameAs(keys)) &&
          !subjects.any((s) => SubjectFinder.touches(s.keys, keys));
    }

    bool take(
      Iterable<FeedCard> cards,
      int level, {
      bool? seen,
      bool Function(FeedCard card)? where,
      String? topic,
    }) {
      for (final card in cards) {
        if (!isFree(card, level) || !(where?.call(card) ?? true)) continue;
        if (seen != null && _engine._wasSeen(card.video) != seen) continue;
        slot
          ..card = card
          ..topic = topic
          .._level = seen == true ? level + _Level.seen : level;
        _note(card.video);
        return true;
      }
      return false;
    }

    bool fits(FeedCard card) => hasRoom(_engine._factsOf(card.video).subject);

    bool takeTopic({required bool seen}) {
      final served = <String, int>{};
      for (final s in _slots) {
        if (s.site == slot.site && s.topic != null && s.card != null) {
          served[s.topic!] = (served[s.topic!] ?? 0) + 1;
        }
      }
      // 2 cards for each topic, in the order of the rule, and then again.
      final order = [
        for (final (i, t) in _engine._topics.indexed)
          (
            round: (served[t.key] ?? 0) ~/ FeedEngine.maxPerSubject,
            i: i,
            topic: t,
          ),
      ]..sort((a, b) {
          final byRound = a.round.compareTo(b.round);
          return byRound != 0 ? byRound : a.i.compareTo(b.i);
        });
      for (final (round: _, i: _, :topic) in order) {
        final pool = site.topics[topic.key];
        if (pool == null || !hasRoom(topic.keys)) continue;
        bool Function(FeedCard)? where;
        if (topic.tier == InterestTier.history) {
          final given = _engine._cardsOfWatched(topic, also: [
            ..._slots,
            for (final run in _engine._runs)
              if (!identical(run, _owner)) ...run._slots,
          ]);
          where = (card) =>
              given.length < FeedRecords.cardsPerWatchedSubject ||
              given.contains(
                FeedRecords.idOf(_engine._factsOf(card.video).keys),
              );
        }
        if (take(pool.all, _Level.topic,
            seen: seen, where: where, topic: topic.key)) {
          return true;
        }
      }
      return false;
    }

    bool takeStarter({required bool seen}) {
      if (!_engine.isNewUser) return false;
      for (var i = 0; i < FeedEngine.starterNames.length; i++) {
        final subject = (slot.block + i) % FeedEngine.starterNames.length;
        final pool = site.starters[subject];
        if (pool != null &&
            take(pool.all, _Level.starter, seen: seen, where: fits)) {
          return true;
        }
      }
      return false;
    }

    final popular = site.popular;

    /// Rather a popular video on a subject that is there already than an empty
    /// place. Never one of his topics: these keep to their 2 cards.
    bool takeAny() =>
        take(popular, _Level.popular, seen: false) ||
        take(popular, _Level.popular, seen: true);

    if (slot.isRandom) {
      for (final seen in [false, true]) {
        if (take(close, _Level.close, seen: seen, where: isSurprise) ||
            take(popular, _Level.popular, seen: seen, where: isSurprise) ||
            take(popular, _Level.popular, seen: seen, where: fits) ||
            takeStarter(seen: seen) ||
            take(favorites.older, _Level.older, seen: seen)) {
          return true;
        }
      }
      return takeAny();
    }
    if (take(favorites.queue, _Level.favorite)) return true;
    if (take(
      _returning.where((c) => FeedEngine.siteOf(c.video) == slot.site),
      _Level.returning,
    )) {
      return true;
    }
    for (final seen in [false, true]) {
      if (takeTopic(seen: seen) ||
          takeStarter(seen: seen) ||
          take(close, _Level.close, seen: seen, where: fits) ||
          take(popular, _Level.popular, seen: seen, where: fits) ||
          take(favorites.older, _Level.older, seen: seen)) {
        return true;
      }
    }
    return takeAny();
  }
}
