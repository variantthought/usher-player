import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_engine.dart';
import 'package:usher_player/core/services/feed_reason.dart';
import 'package:usher_player/core/storage/library_last_feed.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/core/storage/secure_vault.dart';
import 'package:usher_player/router/player_router.dart';
import 'package:usher_player/ui/screens/subscriptions_feed_screen.dart';
import 'package:usher_player/ui/widgets/clear_of_buttons.dart';
import 'package:usher_player/ui/widgets/seen_on_screen.dart';

import 'support/fake_web.dart';

class _Library extends LocalLibrary {
  _Library({super.lastFeedStore});
  @override
  List<VideoItem> history = [];
  @override
  List<VideoItem> bookmarks = [];
  @override
  List<String> boostedTopics = ['deep astronomy', 'fine woodworking'];
  @override
  List<FavoriteChannel> favoriteChannels = youTubeChannels(3);
  @override
  bool includeShorts = true;
  Set<String> disabled = {'twitch'};
  @override
  bool isProviderEnabled(String providerKey) => !disabled.contains(providerKey);
  @override
  Map<String, bool> get enabledProviders =>
      {for (final s in FeedEngine.sites) s: isProviderEnabled(s)};
  @override
  Future<void> init() async {}
  @override
  Future<void> saveFeedMemory() async {}
  @override
  Future<void> addSourceHealth(List<String> lines) async {}
  @override
  Future<void> hideForToday(Set<String> keys, {FeedCard? card}) async =>
      records.notToday(keys, clock(), card: card);
  @override
  Future<void> undoHideForToday(Set<String> keys) async =>
      records.undoNotToday(keys);
}

class _Vault extends SecureVault {
  _Vault() : super(storage: const FlutterSecureStorage());
  @override
  Future<List<AuthTokenRecord>> getAllTokens() async => [];
}

/// The store of the cards that wait, in memory.
class _Store {
  String? json;
  late final store = LastFeedStore(
    read: () async => json,
    write: (text) async => json = text,
    clear: () async => json = null,
  );
}

const _four = ['youtube', 'peertube', 'odysee', 'archive'];
const _chips = {
  'all': 'All',
  'youtube': 'YouTube',
  'peertube': 'PeerTube',
  'odysee': 'Odysee',
  'archive': 'Archive',
};

/// The app on a screen, with its sites.
class _App {
  final WidgetTester tester;
  final _Library library;
  final FakeWeb web;
  int revision = 0;
  DateTime? now;
  VideoItem? played;

  /// When false, no site answers.
  bool isOnline = true;

  _App(this.tester, this.library, this.web);

  Widget get _screen => MaterialApp(
        home: SubscriptionsFeedScreen(
          library: library,
          vault: _Vault(),
          onPlayVideo: (v) => played = v,
          onLibraryChanged: () {},
          libraryRevision: revision,
          clock: () => now ?? DateTime(2027, 1, 2, 9),
        ),
      );

  Future<void> show() => tester.pumpWidget(_screen);

  Future<void> libraryChanged() {
    revision++;
    return show();
  }

  Future<void> wait(double seconds) async {
    for (var i = 0; i < seconds * 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> tab(String name) async {
    await tester.ensureVisible(find.widgetWithText(ChoiceChip, _chips[name]!));
    await tester.tap(find.widgetWithText(ChoiceChip, _chips[name]!));
    await tester.pump();
  }

  Finder get cards => find.byType(SeenOnScreen);

  /// The address of each card that is built, from the top.
  List<String> get built => [
        for (final e in cards.evaluate())
          (e.widget.key! as ValueKey<String>).value.split(' ').last,
      ];

  /// The cards on the screen now.
  List<String> get onScreen {
    final height = tester.view.physicalSize.height;
    return [
      for (final e in cards.evaluate())
        if (tester.getTopLeft(find.byWidget(e.widget)).dy < height)
          (e.widget.key! as ValueKey<String>).value.split(' ').last,
    ];
  }

  Future<void> scroll(double by) async {
    await tester.drag(find.byType(Scrollable).last, Offset(0, -by));
    await tester.pump(const Duration(milliseconds: 100));
  }

  /// Goes down card by card until Load More, and gives every card met.
  Future<List<String>> goToEnd() async {
    final met = <String>{...built};
    for (var i = 0; i < 300; i++) {
      if (find.text('Load More').evaluate().isNotEmpty &&
          tester.getBottomLeft(find.text('Load More')).dy <
              tester.view.physicalSize.height) {
        return met.toList();
      }
      await scroll(300);
      met.addAll(built);
    }
    fail('Load More never came. Met ${met.length} cards.');
  }

  Future<void> close() async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 90));
  }
}

void _testApp(
  String name,
  Future<void> Function(_App app) body, {
  _Store? store,
  Size size = const Size(400, 800),
  void Function(_Library library, FakeWeb web)? prepare,
}) {
  testWidgets(name, (tester) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = _Library(lastFeedStore: (store ?? _Store()).store);
    final web = FakeWeb();
    prepare?.call(library, web);
    final app = _App(tester, library, web);
    await http.runWithClient(
      () async {
        await body(app);
        await app.close();
      },
      () => MockClient((r) async {
        if (!app.isOnline) return http.Response('', 503);
        return web.handle(r);
      }),
    );
  });
}

String _siteOf(String url) => switch (Uri.parse(url).host) {
      final h when h.contains('youtube') => 'youtube',
      final h when h.contains('odysee') => 'odysee',
      final h when h.contains('archive') => 'archive',
      _ => 'peertube',
    };

/// 2 of each site, 1 random of each, and repeat.
void _expectPattern(List<String> urls, List<String> sites) {
  final block = [
    for (final s in sites) ...[s, s],
    ...sites,
  ];
  expect(
    urls.map(_siteOf),
    [for (var i = 0; i < urls.length; i++) block[i % block.length]],
  );
}

void _newUser(_Library library, FakeWeb web) {
  library
    ..boostedTopics = []
    ..favoriteChannels = [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('On a phone, never under 24 cards before Load More', () {
    for (final (user, prepare) in [
      ('with favorites', null),
      ('new user', _newUser),
    ]) {
      for (final tab in _chips.keys) {
        final sites = tab == 'all' ? _four : [tab];
        _testApp('$user, $tab, waits first', prepare: prepare, (app) async {
          await app.show();
          await app.wait(1);
          if (tab != 'all') await app.tab(tab);
          await app.wait(25);
          final met = await app.goToEnd();
          expect(met.length, greaterThanOrEqualTo(24));
          _expectPattern(met, sites);
          await app.tester.tap(find.text('Load More'));
          await app.wait(25);
          final more = await app.goToEnd();
          expect(more.length, greaterThanOrEqualTo(24));
        });

        _testApp('$user, $tab, scrolls at once', prepare: prepare, (app) async {
          await app.show();
          await app.wait(1);
          if (tab != 'all') await app.tab(tab);
          for (var i = 0; i < 60 && app.cards.evaluate().isEmpty; i++) {
            await app.wait(0.2);
          }
          final met = await app.goToEnd();
          expect(met.length, greaterThanOrEqualTo(24));
          _expectPattern(met, sites);
        });
      }
    }

    _testApp('Twitch on: 30 in All',
        prepare: (library, _) => library.disabled = {}, (app) async {
      await app.show();
      await app.wait(25);
      expect((await app.goToEnd()).length, greaterThanOrEqualTo(30));
    });

    _testApp('one site off', prepare: (library, _) {
      library.disabled = {'twitch', 'peertube'};
    }, (app) async {
      await app.show();
      await app.wait(25);
      final met = await app.goToEnd();
      expect(met.length, greaterThanOrEqualTo(24));
      _expectPattern(met, ['youtube', 'odysee', 'archive']);
    });

    _testApp('a wide screen, as on a computer', size: const Size(1280, 900),
        (app) async {
      await app.show();
      await app.wait(25);
      final met = await app.goToEnd();
      expect(met.length, greaterThanOrEqualTo(24));
    });
  });

  group('Opening again', () {
    final store = _Store();
    _testApp('the first time the cards that wait are kept', store: store,
        (app) async {
      await app.show();
      await app.wait(25);
      expect(store.json, isNotNull);
    });

    for (final tab in ['all', 'youtube', 'odysee']) {
      _testApp('$tab: 24 cards at once, no wheel, also without internet',
          store: store, (app) async {
        app.isOnline = false;
        await app.show();
        await app.tester.pump(const Duration(milliseconds: 50));
        await app.tester.pump(const Duration(milliseconds: 50));
        if (tab != 'all') await app.tab(tab);
        expect(app.cards, findsWidgets);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        final first = app.onScreen;
        await app.wait(30);
        expect(app.onScreen, first, reason: 'they stay');
        expect((await app.goToEnd()).length, greaterThanOrEqualTo(24));
      });
    }

    _testApp('what comes in moves no card that he sees', store: store,
        (app) async {
      await app.show();
      await app.wait(0.4);
      await app.scroll(1000);
      await app.wait(0.4);
      final before = app.onScreen;
      await app.wait(25);
      expect(app.onScreen, before);
    });

    _testApp('a card he passed by 24 hours ago is not there', store: store,
        (app) async {
      await app.show();
      await app.wait(0.4);
      final first = app.built.first;
      app.library.records.passed(
        {'youtube:${Uri.parse(first).queryParameters['v']}'},
        DateTime.now().subtract(const Duration(days: 3)),
      );
      await app.close();
      await app.show();
      await app.wait(0.4);
      expect(app.built, isNot(contains(first)));
      await app.wait(25);
      expect((await app.goToEnd()).length, greaterThanOrEqualTo(24));
    });
  });

  group('Tabs', () {
    _testApp('a tab is there again as he left it', (app) async {
      await app.show();
      await app.wait(25);
      await app.scroll(1500);
      final before = app.onScreen;
      await app.tab('youtube');
      expect(app.cards, findsWidgets, reason: 'at once, from what All found');
      await app.wait(25);
      await app.tab('all');
      await app.wait(1);
      expect(app.onScreen, before);
    });

    _testApp('after 30 minutes: its cards at once, and new ones below',
        (app) async {
      await app.show();
      await app.wait(25);
      await app.tab('youtube');
      await app.wait(25);
      final asked = app.web.calls.length;
      app.now = DateTime(2027, 1, 2, 10);
      await app.show();
      await app.tab('all');
      expect(app.cards, findsWidgets);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await app.wait(25);
      expect(app.web.calls.length, greaterThan(asked));
      expect((await app.goToEnd()).length, greaterThanOrEqualTo(24));
    });

    _testApp('after a search the tab is back as it was', (app) async {
      await app.show();
      await app.wait(25);
      await app.scroll(900);
      final before = app.onScreen;
      await app.tester.enterText(find.byType(TextField), 'red car');
      await app.tester.tap(find.widgetWithText(ElevatedButton, 'Search'));
      await app.wait(20);
      expect(find.text('Results for: red car'), findsOneWidget);
      expect(app.cards, findsNothing, reason: 'a search is not the Feed');
      await app.tester.tap(find.byIcon(Icons.close).first);
      await app.wait(1);
      expect(app.onScreen, before);
    });

    _testApp('Twitch has its own list',
        prepare: (library, _) => library.disabled = {}, (app) async {
      await app.show();
      await app.wait(25);
      await app.tester
          .ensureVisible(find.widgetWithText(ChoiceChip, 'Twitch'));
      await app.tester.tap(find.widgetWithText(ChoiceChip, 'Twitch'));
      await app.wait(20);
      expect(find.textContaining('LIVE: stream'), findsWidgets);
    });

    _testApp('a site turned off leaves at once, and comes back', (app) async {
      await app.show();
      await app.wait(25);
      app.library.disabled = {'twitch', 'youtube'};
      await app.libraryChanged();
      await app.tester.pump();
      expect(app.built.map(_siteOf), isNot(contains('youtube')));
      await app.wait(25);
      final met = await app.goToEnd();
      expect(met.length, greaterThanOrEqualTo(24));
      app.library.disabled = {'twitch'};
      await app.libraryChanged();
      await app.wait(25);
      await app.scroll(-20000);
      await app.wait(25);
      expect((await app.goToEnd()).map(_siteOf), contains('youtube'));
    });
  });

  group('A card', () {
    _testApp('Not Today: another of its site takes the place; Undo',
        (app) async {
      await app.show();
      await app.wait(25);
      final first = app.built.first;
      await app.tester.tap(find.text('👋 Not Today').first);
      await app.wait(0.4);
      expect(app.built, isNot(contains(first)));
      expect(_siteOf(app.built.first), 'youtube');
      await app.tester.tap(find.text('Undo'));
      await app.wait(1);
      expect(app.built.first, first);
      expect(app.library.records.returning(DateTime(2030)), isEmpty);
    });

    _testApp('watched: another of its site takes the place', (app) async {
      await app.show();
      await app.wait(25);
      final first = app.built.first;
      app.library.records
          .watched({'youtube:${Uri.parse(first).queryParameters['v']}'});
      await app.libraryChanged();
      await app.wait(0.4);
      expect(app.built, isNot(contains(first)));
      expect(_siteOf(app.built.first), 'youtube');
      expect((await app.goToEnd()).length, greaterThanOrEqualTo(24));
    });

    _testApp('stopped on and passed by: counted; opened: not', (app) async {
      await app.show();
      await app.wait(25);
      final first = app.onScreen.first;
      Set<String> keys(String url) =>
          {'youtube:${Uri.parse(url).queryParameters['v']}'};
      expect(app.library.records.wasSeen(keys(first)), isFalse);
      await app.scroll(1500);
      expect(app.library.records.wasSeen(keys(first)), isTrue);
      await app.scroll(-3000);
      await app.wait(3);
      await app.tester.tapAt(const Offset(200, 260));
      await app.wait(1);
      expect(app.played, isNotNull);
      final played = LocalLibrary.identityKeys(app.played!);
      await app.scroll(1500);
      expect(app.library.records.wasSeen(played), isFalse);
    });
  });

  group('Nothing comes in', () {
    _testApp('the first time, no internet: it says so', (app) async {
      app.isOnline = false;
      await app.show();
      await app.wait(40);
      expect(find.textContaining('Check your internet connection'),
          findsWidgets);
      app.isOnline = true;
      await app.tester.tap(find.byTooltip('Refresh suggestions'));
      await app.wait(30);
      expect((await app.goToEnd()).length, greaterThanOrEqualTo(24));
    });

    _testApp('Load More without internet: a word, and it can be asked again',
        (app) async {
      await app.show();
      await app.wait(25);
      await app.goToEnd();
      app.isOnline = false;
      // What was found already may still fill one load or two.
      for (var i = 0; i < 12; i++) {
        await app.goToEnd();
        await app.tester.tap(find.text('Load More'));
        await app.wait(30);
      }
      await app.goToEnd();
      expect(find.text('Load More'), findsOneWidget);
    });

    _testApp('a refresh that brings nothing keeps the cards', (app) async {
      await app.show();
      await app.wait(25);
      app.isOnline = false;
      await app.tester.tap(find.byTooltip('Refresh suggestions'));
      await app.wait(30);
      expect((await app.goToEnd()).length, greaterThanOrEqualTo(24));
    });
  });

  testWidgets('phone horizontal: nothing of the Feed is under its buttons',
      (tester) async {
    // JP's phone: 834 wide, its three buttons take 47 on the right.
    tester.view.physicalSize = const Size(834, 400);
    tester.view.padding = const FakeViewPadding(right: 47);
    tester.view.viewPadding = const FakeViewPadding(right: 47);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: ClearOfButtons(
            isOn: true,
            child: SubscriptionsFeedScreen(
              library: _Library(lastFeedStore: _Store().store),
              vault: _Vault(),
              onPlayVideo: (_) {},
            ),
          ),
        ),
      ));
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final search = tester
          .getBottomRight(find.widgetWithText(ElevatedButton, 'Search'))
          .dx;
      expect(search, lessThanOrEqualTo(834 - 47));
      for (final card in find.byType(SeenOnScreen).evaluate()) {
        expect(
          tester.getBottomRight(find.byWidget(card.widget)).dx,
          lessThanOrEqualTo(834 - 47),
        );
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 90));
    }, () => MockClient(FakeWeb().handle));
  });

  _testApp('a new user: the starter subjects, one after the other',
      prepare: _newUser, size: const Size(500, 20000), (app) async {
    await app.show();
    await app.wait(25);
    for (final name in ['News', 'Sports']) {
      expect(find.text('To start: $name'), findsWidgets);
    }
  });
}
