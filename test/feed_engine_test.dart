import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_engine.dart';
import 'package:usher_player/core/services/feed_reason.dart';
import 'package:usher_player/core/services/feed_subjects.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';

final _start = DateTime(2027, 1, 2, 9);

/// A library in memory, with its own clock.
class _Library extends LocalLibrary {
  _Library() {
    clock = () => now;
  }
  DateTime now = _start;
  @override
  List<VideoItem> history = [];
  @override
  List<VideoItem> bookmarks = [];
  @override
  List<String> boostedTopics = [];
  @override
  List<String> dislikedTopics = [];
  @override
  List<FavoriteChannel> favoriteChannels = [];
  Set<String> off = {'twitch'};
  @override
  bool isProviderEnabled(String providerKey) => !off.contains(providerKey);
  @override
  Future<void> init() async {}

  final Map<String, int> _times = {};
  @override
  int? playedAt(VideoItem item) => _times[item.originalUrl];

  void watch(VideoItem v, [DateTime? at]) {
    history = [v, ...history];
    _times[v.originalUrl] = (at ?? now).millisecondsSinceEpoch;
    records.watched(LocalLibrary.identityKeys(v));
  }
}

const _platforms = {
  'youtube': VideoPlatform.youtube,
  'peertube': VideoPlatform.peertube,
  'odysee': VideoPlatform.odysee,
  'archive': VideoPlatform.unknown,
  'twitch': VideoPlatform.twitch,
};

int _made = 0;

VideoItem _video(
  String site,
  String title, {
  String? channel,
  Duration age = const Duration(hours: 5),
  int? views,
  List<String> tags = const [],
  String? id,
  Duration? length,
}) {
  final n = id ?? 'v${(_made++).toString().padLeft(10, '0')}';
  final name = channel ?? 'Channel $n';
  return VideoItem(
    id: n,
    title: title,
    channelName: name,
    channelId: 'id-$name',
    source: _platforms[site]!,
    instanceHost: site == 'archive' ? 'archive.org' : null,
    originalUrl: switch (site) {
      'youtube' => 'https://www.youtube.com/watch?v=$n',
      'peertube' => 'https://framatube.org/w/$n',
      'odysee' => 'https://odysee.com/@c:1/$n:2',
      'archive' => 'https://archive.org/details/$n',
      _ => 'https://www.twitch.tv/$n',
    },
    publishedAt: _start.toUtc().subtract(age),
    duration: length ?? Duration(seconds: 300 + _made % 5000),
    viewCount: views,
    tags: tags,
  );
}

FavoriteChannel _favorite(String site, String name) => FavoriteChannel(
      id: '$site-$name',
      name: name,
      channelId: 'id-$name',
      platform: _platforms[site]!,
      instanceHost: site == 'archive' ? 'archive.org' : null,
    );

const _nouns = [
  'canoe', 'falcon', 'volcano', 'guitar', 'bridge', 'desert', 'castle', //
  'glacier', 'tractor', 'violin', 'harbor', 'orchard', 'comet', 'temple',
  'engine', 'island', 'puzzle', 'garden', 'rocket', 'lantern', 'kettle',
  'tunnel', 'marble', 'parrot', 'saddle',
];
const _adjectives = [
  'copper', 'silent', 'golden', 'frozen', 'painted', 'ancient', 'purple', //
  'hollow', 'rapid', 'velvet', 'crimson', 'rusty', 'mighty', 'gentle',
  'curious', 'northern', 'wild', 'bitter', 'polished', 'electric',
];

/// Sites with many videos. A test can make one slow, empty or broken.
class _Sites implements FeedSource {
  final Map<String, List<VideoItem>> uploads = {};
  Set<String> dead = {};
  Map<String, Duration> slow = {};

  /// Searches that find nothing, by site.
  Set<String> noSearch = {};
  Set<String> noPopular = {};
  List<VideoItem> Function(String site, String query)? extra;
  List<VideoItem> subscriptions = [];
  final List<String> asked = [];
  int running = 0;

  Future<List<VideoItem>> _answer(
    String site,
    String what,
    List<VideoItem> Function() make,
  ) async {
    asked.add('$site|$what');
    await Future<void>.delayed(slow[site] ?? const Duration(milliseconds: 5));
    return dead.contains(site) ? const [] : make();
  }

  @override
  Future<void> favorites(
    String site,
    void Function(FavoriteChannel channel, List<VideoItem> uploads) onAnswer,
  ) async {
    await Future.wait([
      for (final c in library.favoriteChannels)
        if (FeedEngine.siteOfChannel(c) == site)
          _answer(slow.containsKey(c.name) ? c.name : site, c.name,
                  () => uploads[c.name] ?? const [])
              .then((v) => onAnswer(c, v)),
    ]);
  }

  late _Library library;

  @override
  Future<List<VideoItem>> followed() async => subscriptions;

  @override
  Future<List<VideoItem>> search(String site, String query, int page) =>
      _answer(site, query, () {
        if (noSearch.contains(site)) return const [];
        final other = '${_adjectives[query.length % 20]} ${_nouns[page % 25]}';
        return [
          ...?extra?.call(site, query),
          for (var i = 0; i < 20; i++)
            _video(
              site,
              '$query number$page$i',
              tags: [query, '${_nouns[i % 3]} workshop', other],
              id: '${query.replaceAll(' ', '').padRight(8, 'x').substring(0, 8)}$page${i.toString().padLeft(2, 'a')}',
              age: Duration(days: i * 9 + page),
            ),
        ];
      });

  List<VideoItem> _many(String site, String what, int page) => [
        for (var i = 0; i < 30; i++)
          _video(
            site,
            '${_adjectives[(i + page * 7 + what.length) % 20]} '
            '${_nouns[(i * 3 + page) % 25]}',
            id: '${what.substring(0, 3)}${page.toString().padLeft(4, '0')}'
                '${i.toString().padLeft(4, '0')}',
            age: Duration(days: i * 5),
          ),
      ];

  @override
  Future<List<VideoItem>> popular(
    String site,
    int page, {
    required bool anyLanguage,
  }) =>
      _answer(site, 'popular$page',
          () => noPopular.contains(site) ? const [] : _many(site, anyLanguage ? 'any' : 'pop', page));

  @override
  Future<List<VideoItem>> newest(String site, int page) => _answer(
      site, 'newest$page', () => noPopular.contains(site) ? const [] : _many(site, 'new', page));

  @override
  Future<List<VideoItem>> starter(String site, int subject, int page) =>
      _answer(site, 'starter$subject', () => _many(site, 'sta$subject', page * 4 + subject));
}

class _Feed {
  final library = _Library();
  final sites = _Sites();
  late FeedEngine engine;
  _Feed() {
    sites.library = library;
  }

  void start({List<FeedCard> saved = const []}) => engine = FeedEngine(
        library: library,
        source: sites,
        saved: saved,
        random: Random(7),
      );

  Future<FeedRun> open(String? tab) async {
    final run = engine.open(tab);
    await finish(run.renew(keep: () => 0, onChange: () {}), run);
    return run;
  }

  Future<void> finish(Future<void> work, FeedRun run) async {
    await work;
    while (run.isWorking) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  Future<void> more(FeedRun run) =>
      finish(run.more(keep: () => 0, onChange: () {}), run);

  void favorites(String site, int count, {int posts = 6}) {
    for (var i = 0; i < count; i++) {
      final name = '$site star $i';
      library.favoriteChannels.add(_favorite(site, name));
      sites.uploads[name] = [
        for (var p = 0; p < posts; p++)
          _video(
            site,
            '${_adjectives[(i + p * 3) % 20]} ${_nouns[(i * 5 + p) % 25]} tour',
            channel: name,
            age: Duration(hours: 2 + i, days: p * 4),
            views: 100 * (p == 2 ? 50 : p + 1),
          ),
      ];
    }
  }
}

String _siteOf(FeedCard c) => FeedEngine.siteOf(c.video);

/// JP's pattern: 2 of each site, 1 random of each, and repeat.
void _expectPattern(List<FeedCard> cards, List<String> sites, String why) {
  final block = [
    for (final s in sites) ...[s, s],
    ...sites,
  ];
  for (final (i, c) in cards.indexed) {
    expect(_siteOf(c), block[i % block.length], reason: '$why, card $i');
    final isRandom = i % block.length >= sites.length * 2;
    if (isRandom) {
      expect(
        c.reason.kind,
        isIn([FeedReasonKind.related, FeedReasonKind.popular, FeedReasonKind.fresh]),
        reason: '$why, card $i is random',
      );
    }
  }
}

void _expectPatternOfSites(List<FeedCard> cards, List<String> sites) {
  final block = [
    for (final s in sites) ...[s, s],
    ...sites,
  ];
  expect(
    cards.map(_siteOf),
    [for (var i = 0; i < cards.length; i++) block[i % block.length]],
  );
}

void _expectRules(_Feed feed, List<FeedCard> cards, String why) {
  final urls = cards.map((c) => c.video.originalUrl).toList();
  expect(urls.toSet().length, urls.length, reason: '$why: nothing twice');
  for (var i = 0; i < cards.length; i += 12) {
    final part = cards.skip(i).take(12).toList();
    final channels = <String, int>{};
    for (final c in part) {
      channels.update(c.video.channelName, (n) => n + 1, ifAbsent: () => 1);
    }
    expect(channels.values.every((n) => n <= 2), isTrue,
        reason: '$why: 2 of a channel');
    final topics = <String, int>{};
    for (final c in part) {
      if (c.reason.kind.index >= 1 && c.reason.kind.index <= 3) {
        topics.update(c.reason.detail, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    expect(topics.values.every((n) => n <= 2), isTrue,
        reason: '$why: 2 of a subject $topics');
  }
  for (final c in cards) {
    expect(feed.library.isHiddenInFeed(c.video), isFalse, reason: why);
    expect(FeedEngine.isTooOld(c.video, feed.library.now), isFalse, reason: why);
  }
}

const _four = ['youtube', 'peertube', 'odysee', 'archive'];

/// The users of the audit.
final Map<String, void Function(_Feed feed)> _users = {
  'new user': (_) {},
  '3 favorites, all on YouTube': (f) => f.favorites('youtube', 3),
  '40 favorites on all sites': (f) {
    for (final s in _four) {
      f.favorites(s, 10);
    }
  },
  'one movie watched once': (f) =>
      f.library.watch(_video('youtube', 'Doctor Doom trailer analysis')),
  'bookmarks and More My Kind': (f) {
    f.library.bookmarks = [
      _video('youtube', 'Wooden boats of Norway'),
      _video('odysee', 'Quantum computing basics'),
    ];
    f.library.boostedTopics = ['jazz piano', 'electric bike repair'];
  },
  'everything': (f) {
    f.favorites('youtube', 12);
    f.favorites('peertube', 2);
    f.library.bookmarks = [_video('youtube', 'Wooden boats of Norway')];
    f.library.boostedTopics = ['jazz piano'];
    f.library.watch(_video('youtube', 'Doctor Doom trailer analysis'));
  },
};

void main() {
  group('The rule holds', () {
    for (final MapEntry(key: user, value: prepare) in _users.entries) {
      for (final tab in <String?>[null, ..._four]) {
        test('$user, ${tab ?? 'All'}: 24 cards, Load More, refresh', () async {
          final feed = _Feed();
          prepare(feed);
          feed.start();
          final run = await feed.open(tab);
          final sites = tab == null ? _four : [tab];
          expect(run.cards, hasLength(24));
          _expectPattern(run.cards, sites, 'first load');
          _expectRules(feed, run.cards, 'first load');

          final first = [...run.cards];
          await feed.more(run);
          expect(run.cards, hasLength(48));
          expect(run.cards.take(24), first, reason: 'nothing above moves');
          _expectPattern(run.cards, sites, 'Load More');
          _expectRules(feed, run.cards, 'Load More');

          // A refresh, with a new Feed on what was found.
          final saved = feed.engine.waiting();
          feed.start(saved: saved);
          final next = feed.engine.open(tab);
          expect(next.showWaiting(), isTrue, reason: 'opens at once, full');
          expect(next.cards, hasLength(24));
          _expectPattern(next.cards, sites, 'at once');
          _expectRules(feed, next.cards, 'at once');
          await feed.finish(next.renew(keep: () => 0, onChange: () {}), next);
          expect(next.cards, hasLength(24));
          _expectPattern(next.cards, sites, 'refresh');
          _expectRules(feed, next.cards, 'refresh');
        });
      }

      test('$user, Twitch on: 30 cards in All, 24 in a tab', () async {
        final feed = _Feed()..library.off = {};
        prepare(feed);
        feed.start();
        final run = await feed.open(null);
        expect(run.cards, hasLength(30));
        _expectPattern(run.cards, FeedEngine.sites, 'Twitch');
        await feed.more(run);
        expect(run.cards, hasLength(60));
        final youtube = feed.engine.open('youtube');
        expect(youtube.showWaiting(), isTrue, reason: 'from what All has found');
        expect(youtube.cards, hasLength(24));
      });

      test('$user, one site off: never under 24 cards', () async {
        final feed = _Feed()..library.off = {'twitch', 'odysee'};
        prepare(feed);
        feed.start();
        final run = await feed.open(null);
        expect(run.cards, hasLength(27));
        _expectPattern(run.cards, ['youtube', 'peertube', 'archive'], 'off');
      });
    }
  });

  group('Scrolling at once', () {
    for (final tab in <String?>[null, 'youtube', 'archive']) {
      test('${tab ?? 'All'}: cards come below, none that he saw moves',
          () async {
        final feed = _Feed();
        _users['everything']!(feed);
        feed.start();
        await feed.open(null);
        final saved = feed.engine.waiting();
        for (final seen in [1, 5, 13, 24]) {
          feed.start(saved: saved);
          final run = feed.engine.open(tab);
          expect(run.showWaiting(), isTrue);
          final before = run.cards.take(seen).toList();
          await feed.finish(
            run.renew(keep: () => seen, onChange: () {}),
            run,
          );
          expect(run.cards.take(seen), before);
          expect(run.cards.length, greaterThanOrEqualTo(24));
          expect(run.cards.length - seen, greaterThanOrEqualTo(11));
          _expectPattern(run.cards, tab == null ? _four : [tab], 'seen $seen');
          _expectRules(feed, run.cards, 'seen $seen');
        }
      });
    }

    test('little was saved: the tab is filled to 24 behind him', () async {
      final feed = _Feed();
      _users['everything']!(feed);
      feed.start();
      await feed.open(null);
      final few = feed.engine
          .waiting()
          .where((c) => _siteOf(c) == 'odysee')
          .take(6)
          .toList();
      feed.start(saved: few);
      final run = feed.engine.open('odysee');
      expect(run.showWaiting(), isFalse);
      final seen = run.cards.length;
      expect(seen, inInclusiveRange(1, 6));
      await feed.finish(run.renew(keep: () => seen, onChange: () {}), run);
      expect(run.cards.length, greaterThanOrEqualTo(24));
    });
  });

  group('Favorites', () {
    test('first, one of each before any second, the newest first', () async {
      final feed = _Feed()..favorites('youtube', 6);
      feed.start();
      final run = await feed.open('youtube');
      final own = run.cards
          .where((c) => c.reason.kind == FeedReasonKind.favorite)
          .map((c) => c.video)
          .toList();
      expect(own.take(6).map((v) => v.channelName).toSet(), hasLength(6));
      expect(own.take(6).first.channelName, 'youtube star 0');
      // The second card is the most viewed of the last 14 days.
      expect(own.skip(6).take(6).every((v) => v.viewCount == 5000), isTrue);
      expect(run.lastFavorite, isNotNull);
    });

    test('40 favorites: all are seen before anything else', () async {
      final feed = _Feed()..favorites('youtube', 40);
      feed.start();
      final run = await feed.open('youtube');
      await feed.more(run);
      await feed.more(run);
      final preferred = [
        for (final (i, c) in run.cards.indexed)
          if (i % 3 != 2) c,
      ];
      expect(
        preferred.take(40).map((c) => c.video.channelName).toSet(),
        hasLength(40),
      );
    });

    test('watched: the next post of the channel takes the place', () async {
      final feed = _Feed()..favorites('youtube', 1);
      final posts = feed.sites.uploads['youtube star 0']!;
      feed.library.watch(posts.first);
      feed.start();
      final run = await feed.open('youtube');
      expect(run.cards.first.video, posts[1]);
    });

    test('nothing new in 14 days: one card', () async {
      final feed = _Feed()..favorites('youtube', 1);
      feed.sites.uploads['youtube star 0'] = [
        for (var i = 0; i < 5; i++)
          _video('youtube', 'Old post number$i',
              channel: 'youtube star 0', age: Duration(days: 40 + i)),
      ];
      feed.start();
      final run = await feed.open('youtube');
      expect(
        run.cards.where((c) => c.video.channelName == 'youtube star 0'),
        hasLength(1),
      );
    });

    test('a slow favorite does not hold the Feed, and comes in by itself',
        () async {
      final feed = _Feed()..favorites('youtube', 4);
      feed.sites.slow['youtube star 1'] = const Duration(seconds: 8);
      feed.start();
      final run = feed.engine.open('youtube');
      final clock = Stopwatch()..start();
      var changes = 0;
      await run.renew(keep: () => 2, onChange: () => changes++);
      expect(clock.elapsed, lessThan(const Duration(seconds: 7)));
      expect(run.cards, hasLength(24));
      expect(run.lastFavorite, isNull, reason: 'one is still to come');
      final first = run.cards.take(2).toList();
      await feed.finish(Future.value(), run);
      expect(changes, 2);
      expect(run.cards.take(2), first);
      expect(
        run.cards.map((c) => c.video.channelName),
        contains('youtube star 1'),
      );
    });

    test('a site that does not answer shows what was saved', () async {
      final feed = _Feed()..favorites('youtube', 12);
      feed.start();
      await feed.open(null);
      final saved = feed.engine.waiting();
      feed.sites.dead = {'youtube'};
      feed.start(saved: saved);
      final run = await feed.open(null);
      expect(run.cards, hasLength(24));
      _expectPattern(run.cards, _four, 'YouTube is down');
      expect(run.emptySites, isEmpty);
    });
  });

  group('Passed by', () {
    void pass(_Feed feed, FeedCard card) =>
        feed.library.markPassed(card.video, hasStopped: true);

    test('24 hours, 2 days for a favorite, then never again', () async {
      final feed = _Feed();
      _users['everything']!(feed);
      feed.start();
      final run = await feed.open(null);
      for (final c in run.cards) {
        pass(feed, c);
      }
      bool hidden(FeedCard c) => feed.library.isHiddenInFeed(c.video);
      bool isFavorite(FeedCard c) => c.reason.kind == FeedReasonKind.favorite;
      feed.library.now = _start.add(const Duration(hours: 23));
      expect(run.cards.any(hidden), isFalse);
      feed.library.now = _start.add(const Duration(hours: 25));
      expect(run.cards.where((c) => !isFavorite(c)).every(hidden), isTrue);
      expect(run.cards.where(isFavorite).any(hidden), isFalse);
      feed.library.now = _start.add(const Duration(hours: 49));
      expect(run.cards.every(hidden), isTrue);
      feed.library.now = _start.add(const Duration(days: 300));
      expect(run.cards.every(hidden), isTrue);
    });

    test('60 days, every card passed: always 24, none comes back', () async {
      final feed = _Feed()..favorites('youtube', 5);
      feed.library.bookmarks = [_video('youtube', 'Wooden boats of Norway')];
      feed.start();
      final gone = <String, DateTime>{};
      for (var day = 0; day < 20; day++) {
        feed.library.now = _start.add(Duration(days: day));
        feed.start(saved: day == 0 ? const [] : feed.engine.waiting());
        final run = await feed.open(null);
        expect(run.cards.length, 24, reason: 'day $day');
        for (final c in run.cards) {
          final at = gone[c.video.originalUrl];
          if (at != null) {
            expect(feed.library.now.difference(at),
                lessThan(const Duration(hours: 48)));
          } else {
            gone[c.video.originalUrl] = feed.library.now;
          }
          pass(feed, c);
        }
      }
    });

    test('flown by: after the new ones; 3 visits count as passed', () {
      final feed = _Feed();
      final v = _video('youtube', 'Copper canoe');
      void fly() => feed.library.markPassed(v, hasStopped: false);
      final keys = LocalLibrary.identityKeys(v);
      fly();
      fly();
      expect(feed.library.records.wasSeen(keys), isTrue);
      for (var i = 1; i <= 2; i++) {
        feed.library.now = _start.add(Duration(hours: i));
        fly();
      }
      feed.library.now = _start.add(const Duration(hours: 25));
      expect(feed.library.isHiddenInFeed(v), isFalse);
      feed.library.now = _start.add(const Duration(hours: 27));
      expect(feed.library.isHiddenInFeed(v), isTrue);
    });

    test('the fast visits of one hour are one visit', () {
      final feed = _Feed();
      final v = _video('youtube', 'Copper canoe');
      for (var i = 0; i < 20; i++) {
        feed.library.markPassed(v, hasStopped: false);
      }
      feed.library.now = _start.add(const Duration(days: 9));
      expect(feed.library.isHiddenInFeed(v), isFalse);
    });

    test('picked after all: its time starts again', () {
      final feed = _Feed();
      final v = _video('youtube', 'Copper canoe');
      feed.library.markPassed(v, hasStopped: true);
      feed.library.markChosen(v);
      feed.library.now = _start.add(const Duration(days: 3));
      expect(feed.library.isHiddenInFeed(v), isFalse);
    });
  });

  group('Not Today', () {
    test('back once, the next day; passed by then: never again', () async {
      final feed = _Feed();
      _users['bookmarks and More My Kind']!(feed);
      feed.start();
      final run = await feed.open(null);
      final card = run.cards[2];
      final keys = LocalLibrary.identityKeys(card.video);
      feed.library.records.notToday(keys, feed.library.now, card: card);
      run.replace(card.video);
      expect(run.cards, hasLength(24), reason: 'another takes the place');
      expect(run.cards.map((c) => c.video), isNot(contains(card.video)));
      _expectPattern(run.cards, _four, 'Not Today');

      feed.library.now = _start.add(const Duration(days: 1));
      feed.start();
      final next = await feed.open(null);
      expect(
        next.cards.map((c) => c.video.originalUrl),
        contains(card.video.originalUrl),
      );
      feed.library.markPassed(card.video, hasStopped: true);
      feed.start();
      final last = await feed.open(null);
      expect(
        last.cards.map((c) => c.video.originalUrl),
        isNot(contains(card.video.originalUrl)),
      );
    });

    test('twice: never again', () {
      final feed = _Feed();
      final v = _video('youtube', 'Copper canoe');
      final keys = LocalLibrary.identityKeys(v);
      feed.library.records.notToday(keys, _start);
      final tomorrow = feed.library.now = _start.add(const Duration(days: 1));
      expect(feed.library.isHiddenInFeed(v), isFalse);
      feed.library.records.notToday(keys, tomorrow);
      feed.library.now = _start.add(const Duration(days: 90));
      expect(feed.library.isHiddenInFeed(v), isTrue);
    });
  });

  group('Subjects', () {
    test('a movie watched once: 2 cards in all tabs, gone after 24 hours',
        () async {
      final feed = _Feed();
      _users['one movie watched once']!(feed);
      feed.start();
      final doom = <String>{};
      int count(FeedRun run) {
        final found = run.cards
            .where((c) => c.reason.kind == FeedReasonKind.history)
            .map((c) => c.video.originalUrl);
        doom.addAll(found);
        return found.length;
      }

      for (final tab in <String?>[null, 'youtube', 'peertube']) {
        final run = await feed.open(tab);
        await feed.more(run);
        await feed.more(run);
        expect(count(run), lessThanOrEqualTo(2));
      }
      expect(doom, hasLength(2));
      feed.library.now = _start.add(const Duration(hours: 25));
      feed.start(saved: feed.engine.waiting());
      expect(count(await feed.open(null)), 0);
    });

    test('a surprise: never a subject of his own, each one different',
        () async {
      final feed = _Feed();
      _users['bookmarks and More My Kind']!(feed);
      feed.start();
      final run = await feed.open(null);
      final own = [
        for (final t in ['wooden boats', 'quantum computing', 'jazz piano'])
          SubjectFinder.keysOf(t),
      ];
      for (var b = 0; b < 2; b++) {
        final random = run.cards.skip(b * 12 + 8).take(4);
        final subjects = [
          for (final c in random)
            SubjectFinder.keysOf(SubjectFinder.find(c.video.title).join(' ')),
        ];
        for (final (i, s) in subjects.indexed) {
          expect(own.any((o) => SubjectFinder.isSame(o, s)), isFalse);
          for (final other in subjects.skip(i + 1)) {
            expect(SubjectFinder.touches(s, other), isFalse);
          }
        }
      }
      expect(
        run.cards.where((c) => c.reason.kind == FeedReasonKind.related),
        isNotEmpty,
        reason: 'close to what he likes',
      );
    });

    test('words in separate tags do not make a subject', () async {
      final feed = _Feed()..library.boostedTopics = ['electric bike'];
      feed.sites.extra = (site, query) => [
            if (query == 'electric bike')
              _video(site, 'A rally in town',
                  tags: ['electric', 'bike', 'news'], id: '${site}00rally'),
          ];
      feed.start();
      final run = await feed.open(null);
      expect(
        run.cards.map((c) => c.video.title),
        isNot(contains('A rally in town')),
      );
    });

    test('favorites on one subject keep their cards, others add none',
        () async {
      final feed = _Feed();
      for (var i = 0; i < 4; i++) {
        final name = 'News $i';
        feed.library.favoriteChannels.add(_favorite('youtube', name));
        feed.sites.uploads[name] = [
          _video('youtube', 'Trump tariffs part$i', channel: name),
        ];
      }
      feed.library.bookmarks = [_video('peertube', 'Trump tariffs explained')];
      feed.start();
      final run = await feed.open(null);
      bool isTrump(FeedCard c) => c.video.title.toLowerCase().contains('trump');
      final block = run.cards.take(12).where(isTrump).toList();
      expect(block, hasLength(2));
      expect(block.every((c) => c.reason.kind == FeedReasonKind.favorite),
          isTrue);
    });
  });

  group('A site has nothing left', () {
    test('no search, no popular list: older posts of his channels', () async {
      final feed = _Feed()..favorites('odysee', 6);
      feed.sites
        ..noSearch = {'odysee'}
        ..noPopular = {'odysee'};
      feed.start();
      final run = await feed.open(null);
      expect(run.cards, hasLength(24));
      _expectPatternOfSites(run.cards, _four);
      expect(run.emptySites, isEmpty);
    });

    test('nothing at all: no other site takes its places', () async {
      final feed = _Feed()..favorites('youtube', 4);
      feed.sites.dead = {'odysee'};
      feed.start();
      final run = await feed.open(null);
      expect(run.cards.map(_siteOf), isNot(contains('odysee')));
      expect(run.cards.length, greaterThanOrEqualTo(24));
      expect(run.emptySites, ['odysee']);
      final youtube = run.cards.where((c) => _siteOf(c) == 'youtube').length;
      expect(youtube * 3, run.cards.length);
    });

    test('a slow site does not hold the others', () async {
      final feed = _Feed()..favorites('youtube', 4);
      feed.sites.slow['peertube'] = const Duration(seconds: 9);
      feed.start();
      final run = feed.engine.open(null);
      final clock = Stopwatch()..start();
      await run.renew(keep: () => 0, onChange: () {});
      expect(clock.elapsed, lessThan(const Duration(seconds: 7)));
      expect(run.cards.length, greaterThanOrEqualTo(24));
      await feed.finish(Future.value(), run);
      _expectPattern(run.cards, _four, 'PeerTube came in');
    });

    test('no internet: the saved cards stay', () async {
      final feed = _Feed()..favorites('youtube', 8);
      feed.start();
      await feed.open(null);
      final saved = feed.engine.waiting();
      feed.sites.dead = {..._four};
      feed.start(saved: saved);
      final run = feed.engine.open(null);
      expect(run.showWaiting(), isTrue);
      await feed.finish(run.renew(keep: () => 3, onChange: () {}), run);
      expect(run.cards, hasLength(24));
    });
  });

  test('a card that is watched leaves its place to another of its site',
      () async {
    final feed = _Feed();
    _users['everything']!(feed);
    feed.start();
    final run = await feed.open(null);
    feed.library.watch(run.cards[3].video);
    expect(run.recheck(), isTrue);
    expect(run.cards, hasLength(24));
    _expectPattern(run.cards, _four, 'watched');
  });

  test('going to a new Feed keeps the cards above', () async {
    final feed = _Feed();
    _users['everything']!(feed);
    feed.start();
    final run = await feed.open(null);
    final top = run.cards.take(7).toList();
    final saved = feed.engine.waiting();
    feed.start(saved: saved);
    run.moveTo(feed.engine);
    await feed.finish(run.renew(keep: () => 7, onChange: () {}), run);
    expect(run.cards.take(7), top);
    _expectPattern(run.cards, _four, 'new Feed');
    _expectRules(feed, run.cards, 'new Feed');
  });
}
