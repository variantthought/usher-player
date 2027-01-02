import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/feed_balance.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/core/storage/library_last_feed.dart';
import 'package:usher_player/core/storage/secure_vault.dart';
import 'package:usher_player/router/player_router.dart';
import 'package:usher_player/ui/screens/subscriptions_feed_screen.dart';
import 'package:usher_player/ui/widgets/clear_of_buttons.dart';

const _invidiousHosts = [
  'yewtu.be',
  'invidious.nerdvpn.de',
  'inv.nadeko.net',
  'inv.perditum.com',
  'iv.datura.network',
];

const _pipedHosts = [
  'pipedapi.kavin.rocks',
  'api.piped.private.coffee',
  'pipedapi.adminforge.de',
  'pipedapi.drgns.space',
  'api.piped.projectsegfau.lt',
];

/// In-memory last-feed store used to inject a saved Feed into the screen.
class _TrackingStore {
  String? _json;
  late final LastFeedStore store;

  _TrackingStore() {
    store = LastFeedStore(
      read: () async => _json,
      write: (String json) async => _json = json,
      clear: () async => _json = null,
    );
  }

  void setJson(String? json) => _json = json;
}

/// Serialises [data] into the tracking store, using the real
/// LastFeedStore encoding (schema version, 300-char description cut).
Future<void> _saveIntoStore(_TrackingStore tracking, LastFeedData data) async {
  final encoder = LastFeedStore(
    read: () async => null,
    write: (String json) async => tracking.setJson(json),
    clear: () async => tracking.setJson(null),
  );
  await encoder.writeLastFeed(data);
}

/// Library that never touches disk: empty init / saveFeedMemory /
/// addSourceHealth, taste signals on (a history item), and only YouTube
/// enabled so the screen's network path is a single site.
class _TestLibrary extends LocalLibrary {
  _TestLibrary({LastFeedStore? store}) : super(lastFeedStore: store);
  @override
  List<VideoItem> history = [
    _savedVideo('h0', 'History clip', 'History Chan'),
  ];
  @override
  List<VideoItem> bookmarks = [];
  @override
  List<String> boostedTopics = [];
  @override
  List<String> dislikedTopics = [];
  @override
  List<FavoriteChannel> favoriteChannels = [];
  @override
  bool hideWatchedInFeed = false;
  @override
  bool includeShorts = true;
  final Set<String> disabled = {'peertube', 'odysee', 'archive', 'twitch'};
  @override
  bool isProviderEnabled(String providerKey) =>
      !disabled.contains(providerKey.trim().toLowerCase());
  @override
  Future<void> init() async {}
  @override
  Future<void> saveFeedMemory() async {}
  @override
  Future<void> addSourceHealth(List<String> lines) async {}
}

/// A library as at a real start: empty until its data is loaded, and with a
/// favorite channel after that.
class _LateLibrary extends _TestLibrary {
  _LateLibrary({super.store});

  final Completer<void> gate = Completer<void>();
  static const _favorite = FavoriteChannel(
    id: 'youtube_UCaaaaaaaaaaaaaaaaaaaaaa',
    name: 'My Favorite',
    channelId: 'UCaaaaaaaaaaaaaaaaaaaaaa',
    platform: VideoPlatform.youtube,
  );

  @override
  Future<void> init() => gate.future;
  @override
  List<VideoItem> get history => gate.isCompleted ? super.history : const [];
  @override
  List<FavoriteChannel> get favoriteChannels =>
      gate.isCompleted ? const [_favorite] : const [];
}

/// The videos in its history were watched today.
class _WatchedTodayLibrary extends _TestLibrary {
  _WatchedTodayLibrary({super.store});
  @override
  bool wasWatchedToday(VideoItem item, {DateTime? now}) => true;
}

/// The Twitch toggle on.
class _TwitchLibrary extends _TestLibrary {
  _TwitchLibrary({super.store}) {
    disabled.remove('twitch');
  }
  @override
  Map<String, bool> get enabledProviders => const {'twitch': true};
}

/// Fakes SecureVault so no real plugin channel is needed.
class _FakeVault extends SecureVault {
  _FakeVault() : super(storage: const FlutterSecureStorage());
  @override
  Future<List<AuthTokenRecord>> getAllTokens() async => [];
}

VideoItem _savedVideo(String id, String title, String channel,
    {String? url}) =>
    VideoItem(
      id: id,
      title: title,
      channelName: channel,
      source: VideoPlatform.youtube,
      originalUrl: url ?? 'https://youtube.com/watch?v=$id',
      thumbnailUrl: '',
    );

List<Map<String, dynamic>> _invidiousVideos = [
  {
    'videoId': 'n1111111111',
    'title': 'New clip one',
    'author': 'New Chan 1',
    'authorId': 'UCn1111111111',
    'lengthSeconds': 600,
    'published': 1700000000,
    'videoThumbnails': [
      {'url': 'https://i.ytimg.com/vi/n1111111111/hqdefault.jpg'}
    ],
  },
  {
    'videoId': 'n2222222222',
    'title': 'New clip two',
    'author': 'New Chan 2',
    'authorId': 'UCn2222222222',
    'lengthSeconds': 600,
    'published': 1700000001,
    'videoThumbnails': [
      {'url': 'https://i.ytimg.com/vi/n2222222222/hqdefault.jpg'}
    ],
  },
];

List<Map<String, dynamic>> _pipedVideos = [
  {
    'url': '/watch?v=p1111111111',
    'title': 'Piped clip one',
    'uploaderName': 'Piped Chan 1',
    'uploaderUrl': '/channel/UCp1111111111',
    'duration': 'PT10M',
    'uploaded': 1700000000,
    'shortDescription': 'desc',
    'isShort': false,
    'views': 100,
  },
  {
    'url': '/watch?v=p2222222222',
    'title': 'Piped clip two',
    'uploaderName': 'Piped Chan 2',
    'uploaderUrl': '/channel/UCp2222222222',
    'duration': 'PT10M',
    'uploaded': 1700000001,
    'shortDescription': 'desc',
    'isShort': false,
    'views': 100,
  },
];

Widget _screen(_TestLibrary library, {int libraryRevision = 0}) {
  final screen = SubscriptionsFeedScreen(
    library: library,
    vault: _FakeVault(),
    onPlayVideo: (_) {},
    onLibraryChanged: () {},
    libraryRevision: libraryRevision,
  );
  return MaterialApp(home: screen);
}

/// Pumps the screen with a MockClient held by a [completer], so the test
/// decides when the network answers. Never uses pumpAndSettle.
Future<void> _pumpWithCompleter(
  WidgetTester tester,
  Widget screen,
  Completer<http.Response> completer,
) async {
  return http.runWithClient(
    () async {
      await tester.pumpWidget(screen);
      // Pump repeatedly to flush microtasks and the async openFeed chain.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    },
    () => MockClient((http.Request request) async => completer.future),
  );
}

/// Completes the pending network and pumps so the screen's async chain and
/// the HTTP timeout timers all drain before the test ends.
Future<void> _answerAndDrain(
  WidgetTester tester,
  Completer<http.Response> completer, {
  http.Response? response,
}) async {
  if (!completer.isCompleted) {
    completer.complete(response ?? http.Response('[]', 200));
  }
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SubscriptionsFeedScreen saved Feed (v0.30)', () {
    testWidgets(
      '1. saved cards show, with no wheel, before the network answers',
      (tester) async {
        final tracking = _TrackingStore();
        final v0 = _savedVideo('s0', 'Saved clip 0', 'Saved Chan 0');
        final v1 = _savedVideo('s1', 'Saved clip 1', 'Saved Chan 1');
        await _saveIntoStore(tracking, LastFeedData(
          cards: [
            LastFeedCard(
                video: v0,
                reason: const FeedReason(
                    FeedReasonKind.favorite, detail: 'Favorite channel')),
            LastFeedCard(
                video: v1,
                reason: const FeedReason(
                    FeedReasonKind.favorite, detail: 'Favorite channel')),
          ],
        ));
        final library = _TestLibrary(store: tracking.store);

        final completer = Completer<http.Response>();
        await _pumpWithCompleter(tester, _screen(library), completer);

        // Saved cards show at once, no wheel, before the network answers.
        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.text('Saved clip 1'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('New posts'), findsNothing);

        // Answer the network so its timeout timers drain before teardown.
        await _answerAndDrain(tester, completer);
      },
    );

    testWidgets(
      'No Repeat Cards: a random card seen in the last Feed is remembered, '
      'and is not in it at the next opening',
      (tester) async {
        final tracking = _TrackingStore();
        final data = LastFeedData(
          cards: [
            LastFeedCard(
                video: _savedVideo('s0', 'Saved favorite', 'Saved Chan 0'),
                reason: const FeedReason(FeedReasonKind.favorite)),
            LastFeedCard(
                video: _savedVideo('s1', 'Saved random', 'Saved Chan 1'),
                reason: const FeedReason(
                    FeedReasonKind.popular, detail: 'YouTube')),
          ],
        );
        await _saveIntoStore(tracking, data);
        final library = _TestLibrary(store: tracking.store);

        // First opening: both show.
        final first = Completer<http.Response>();
        await _pumpWithCompleter(tester, _screen(library), first);
        expect(find.text('Saved favorite'), findsOneWidget);
        expect(find.text('Saved random'), findsOneWidget);
        await _answerAndDrain(tester, first);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));

        // Next opening: the favorite stays, the random card is gone.
        await _saveIntoStore(tracking, data);
        final second = Completer<http.Response>();
        await _pumpWithCompleter(tester, _screen(library), second);
        expect(find.text('Saved favorite'), findsOneWidget);
        expect(find.text('Saved random'), findsNothing);
        await _answerAndDrain(tester, second);
      },
    );

    testWidgets(
      'Make Room: only a card really seen, then scrolled past, is counted',
      (tester) async {
        final tracking = _TrackingStore();
        await _saveIntoStore(tracking, LastFeedData(cards: [
          for (var i = 0; i < 8; i++)
            LastFeedCard(
              video: _savedVideo('s$i', 'Saved clip $i', 'Saved Chan $i'),
              reason: const FeedReason(FeedReasonKind.bookmark, detail: 'cars'),
            ),
        ]));
        final library = _TestLibrary(store: tracking.store);
        tester.view.physicalSize = const Size(400, 700);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        bool isPassed(int i) => library.wasGiven(
              LocalRecommendationService.videoIdentityKeys(
                _savedVideo('s$i', '', ''),
              ),
            );

        final completer = Completer<http.Response>();
        await _pumpWithCompleter(tester, _screen(library), completer);
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        // Seen, but he has not scrolled yet.
        expect(isPassed(0), isFalse);

        final list = find.byType(ListView).first;
        await tester.drag(list, const Offset(0, -1500));
        await tester.pump(const Duration(milliseconds: 100));
        expect(isPassed(0), isTrue);
        // Passed too fast, or not reached.
        expect(isPassed(3), isFalse);
        expect(isPassed(7), isFalse);

        await _answerAndDrain(tester, completer);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      },
    );

    testWidgets(
      '2. at the top, new cards replace the saved ones',
      (tester) async {
        final tracking = _TrackingStore();
        final v0 = _savedVideo('s0', 'Saved clip 0', 'Saved Chan 0');
        final v1 = _savedVideo('s1', 'Saved clip 1', 'Saved Chan 1');
        await _saveIntoStore(tracking, LastFeedData(
          cards: [
            LastFeedCard(
                video: v0,
                reason: const FeedReason(
                    FeedReasonKind.favorite, detail: 'Favorite channel')),
            LastFeedCard(
                video: v1,
                reason: const FeedReason(
                    FeedReasonKind.favorite, detail: 'Favorite channel')),
          ],
        ));
        final library = _TestLibrary(store: tracking.store);

        final completer = Completer<http.Response>();
        await _pumpWithCompleter(tester, _screen(library), completer);

        // Saved cards still show while the network is pending.
        expect(find.text('Saved clip 0'), findsOneWidget);

        // The network answers: new cards replace the saved ones.
        await _answerAndDrain(tester, completer,
            response: http.Response(
              jsonEncode(_invidiousVideos),
              200,
              headers: {'content-type': 'application/json'},
            ));

        expect(find.text('Saved clip 0'), findsNothing);
        expect(find.text('Saved clip 1'), findsNothing);
        expect(find.text('New clip one'), findsOneWidget);
        expect(find.text('New clip two'), findsOneWidget);
      },
    );

    testWidgets(
      '3. after scrolling, saved cards stay, and refresh shows the new Feed',
      (tester) async {
        final tracking = _TrackingStore();
        final cards = <LastFeedCard>[
          for (var i = 0; i < 8; i++)
            LastFeedCard(
              video: _savedVideo('s$i', 'Saved clip $i', 'Saved Chan $i'),
              reason: const FeedReason(
                  FeedReasonKind.favorite, detail: 'Favorite channel'),
            ),
        ];
        await _saveIntoStore(tracking, LastFeedData(cards: cards));
        final library = _TestLibrary(store: tracking.store);

        // Narrow, short window: single-column ListView, only ~1 card visible,
        // so the feed is clearly scrollable.
        tester.binding.window.physicalSizeTestValue = const Size(400, 700);
        tester.binding.window.devicePixelRatioTestValue = 1.0;

        final completer = Completer<http.Response>();
        await _pumpWithCompleter(tester, _screen(library), completer);

        // Saved cards show at once, clip 0 at the top.
        expect(find.text('Saved clip 0'), findsOneWidget);

        // Scroll away from the top while the network is pending.
        final list = find.byType(ListView).first;
        await tester.drag(list, const Offset(0, -2000));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        // After dragging, clip 0 should be above the fold (scrolled).
        expect(find.text('Saved clip 0'), findsNothing);

        // Network answers: saved cards stay (scrolled).
        await _answerAndDrain(tester, completer,
            response: http.Response(
              jsonEncode(_invidiousVideos),
              200,
              headers: {'content-type': 'application/json'},
            ));

        expect(find.text('New posts'), findsNothing);
        expect(find.text('New clip one'), findsNothing);

        // Scroll back to the top: saved cards are still there.
        await tester.drag(list, const Offset(0, 2000));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.text('Saved clip 0'), findsOneWidget);

        // Refresh: the new Feed is ready, and is there from the top.
        await tester.tap(find.byTooltip('Refresh suggestions'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(find.text('Saved clip 0'), findsNothing);
        expect(find.text('New clip one'), findsOneWidget);

        await _answerAndDrain(tester, completer);
      },
    );

    testWidgets(
      '4. network failure: saved cards stay, no error page',
      (tester) async {
        final tracking = _TrackingStore();
        final v0 = _savedVideo('s0', 'Saved clip 0', 'Saved Chan 0');
        await _saveIntoStore(tracking, LastFeedData(
          cards: [
            LastFeedCard(
                video: v0,
                reason: const FeedReason(
                    FeedReasonKind.favorite, detail: 'Favorite channel')),
          ],
        ));
        final library = _TestLibrary(store: tracking.store);

        final completer = Completer<http.Response>();
        await _pumpWithCompleter(tester, _screen(library), completer);

        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);

        // The network fails.
        completer.completeError(Exception('network down'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        // Saved cards stay, no error page, no wheel.
        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.text('Error'), findsNothing);

        await _answerAndDrain(tester, completer);
      },
    );

    testWidgets(
      '5. with a favorite, the first libraryRevision keeps the saved cards',
      (tester) async {
        final tracking = _TrackingStore();
        await _saveIntoStore(tracking, LastFeedData(
          cards: [
            LastFeedCard(
                video: _savedVideo('s0', 'Saved clip 0', 'Saved Chan 0'),
                reason: const FeedReason(FeedReasonKind.favorite)),
          ],
        ));
        final library = _LateLibrary(store: tracking.store);
        final completer = Completer<http.Response>();

        await http.runWithClient(
          () async {
            // As UsherHomeShell does: the screen first, the library's data
            // next, then a new libraryRevision.
            await tester.pumpWidget(_screen(library));
            library.gate.complete();
            await tester.idle();
            await tester.pumpWidget(_screen(library, libraryRevision: 1));
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
          },
          () => MockClient((http.Request request) async => completer.future),
        );

        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(
          find.text('Your favorites first, then your topics'),
          findsOneWidget,
        );

        await _answerAndDrain(tester, completer);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 60));
      },
    );

    testWidgets(
      '6. a refresh that brings nothing does not erase the saved Feed',
      (tester) async {
        final tracking = _TrackingStore();
        await _saveIntoStore(tracking, LastFeedData(
          cards: [
            LastFeedCard(
                video: _savedVideo('s0', 'Saved clip 0', 'Saved Chan 0'),
                reason: const FeedReason(FeedReasonKind.favorite)),
          ],
        ));
        final library = _TestLibrary(store: tracking.store);

        await http.runWithClient(
          () async {
            await tester.pumpWidget(_screen(library));
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            // A changed setting loads the Feed again, as Refresh does.
            library.hideWatchedInFeed = true;
            await tester.pumpWidget(_screen(library, libraryRevision: 1));
            for (var i = 0; i < 60; i++) {
              await tester.pump(const Duration(seconds: 1));
            }
          },
          () => MockClient(
            (http.Request request) async => throw http.ClientException('off'),
          ),
        );

        expect(tracking._json, contains('Saved clip 0'));
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 60));
      },
    );

    // Let timers (feed memory save) drain so nothing is left running.
    testWidgets('drain timers', (tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  });

  group('One Long Feed (v0.51)', () {
    Future<void> run(
      WidgetTester tester,
      LastFeedData data,
      Future<void> Function(
        _TestLibrary library,
        Completer<http.Response> gate,
        Future<void> Function([int tenths]) wait,
      ) body, {
      double height = 700,
    }) async {
      tester.view.physicalSize = Size(400, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tracking = _TrackingStore();
      await _saveIntoStore(tracking, data);
      final library = _TestLibrary(store: tracking.store);
      final gate = Completer<http.Response>();
      await http.runWithClient(() async {
        Future<void> wait([int tenths = 10]) async {
          for (var i = 0; i < tenths; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
        }

        await tester.pumpWidget(_screen(library));
        await wait();
        await body(library, gate, wait);
        if (!gate.isCompleted) gate.complete(http.Response('[]', 200));
        await wait(300);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 60));
      }, () => MockClient((_) => gate.future));
    }

    LastFeedData saved(int count) => LastFeedData(cards: [
          for (var i = 0; i < count; i++)
            LastFeedCard(
              video: _savedVideo('s$i', 'Saved clip $i', 'Saved Chan $i'),
              reason: const FeedReason(FeedReasonKind.favorite),
            ),
        ]);
    http.Response videos() => http.Response(
          jsonEncode(_invidiousVideos),
          200,
          headers: {'content-type': 'application/json'},
        );
    final loadMore = find.text('Load More');

    testWidgets('Load More is at the end of the last Feed; the new one goes on '
        'below it, and the cards above stay', (tester) async {
      await run(tester, saved(4), (library, gate, wait) async {
        final list = find.byType(ListView).first;
        await tester.drag(list, const Offset(0, -5000));
        gate.complete(videos());
        await wait(80);
        // He is at the end: nothing changes by itself.
        expect(loadMore, findsOneWidget);
        expect(find.text('New clip one'), findsNothing);
        expect(find.text('New posts'), findsNothing);
        final y = tester.getTopLeft(find.text('Saved clip 3')).dy;

        await tester.tap(loadMore);
        await tester.pump();
        expect(tester.getTopLeft(find.text('Saved clip 3')).dy, closeTo(y, 1));
        await tester.drag(list, const Offset(0, -300));
        await tester.pump();
        expect(find.textContaining('New clip'), findsWidgets);
        expect(
          tester.getTopLeft(find.textContaining('New clip').first).dy,
          greaterThan(tester.getTopLeft(find.text('Saved clip 3')).dy),
        );
        await tester.drag(list, const Offset(0, 9000));
        await tester.pump();
        expect(find.text('Saved clip 0'), findsOneWidget);
      }, height: 900);
    });

    testWidgets('tapped before the new Feed is ready: a small wheel, then it '
        'goes on below', (tester) async {
      await run(tester, saved(2), (library, gate, wait) async {
        await tester.tap(loadMore);
        await tester.pump();
        expect(find.text('Loading more results...'), findsOneWidget);
        expect(find.text('Saved clip 0'), findsOneWidget);
        gate.complete(videos());
        await wait(80);
        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.text('New clip one'), findsOneWidget);
      }, height: 1900);
    });

    testWidgets('the new Feed does not come: Load More stays', (tester) async {
      await run(tester, saved(2), (library, gate, wait) async {
        await tester.tap(loadMore);
        gate.complete(http.Response('[]', 200));
        await wait(400);
        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.text('Loading more results...'), findsNothing);
        expect(loadMore, findsOneWidget);
      }, height: 1900);
    });

    testWidgets('a card that may not come back leaves its place to another',
        (tester) async {
      LastFeedCard random(String id) => LastFeedCard(
            video: _savedVideo(id, 'Random $id', 'Chan $id'),
            reason: const FeedReason(FeedReasonKind.popular, detail: 'YouTube'),
          );
      final data = LastFeedData(
        cards: [saved(1).cards.first, random('r1'), random('r2')],
        spares: [random('r3'), random('r4')],
      );
      final tracking = _TrackingStore();
      await _saveIntoStore(tracking, data);
      final library = _TestLibrary(store: tracking.store);
      library.markRandomSeen(
        LocalRecommendationService.videoIdentityKeys(random('r1').video),
      );
      tester.view.physicalSize = const Size(400, 1900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final completer = Completer<http.Response>();
      await _pumpWithCompleter(tester, _screen(library), completer);
      expect(find.text('Random r1'), findsNothing);
      expect(
        tester.getTopLeft(find.text('Random r3')).dy,
        lessThan(tester.getTopLeft(find.text('Random r2')).dy),
      );
      expect(find.text('Random r4'), findsNothing);
      await _answerAndDrain(tester, completer);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    });
  });

  group('Twitch Tab (v0.45)', () {
    const starred = FavoriteChannel(
      id: 'twitch_mystar',
      name: 'MyStar',
      channelId: 'mystar',
      platform: VideoPlatform.twitch,
    );

    http.Response twitch(http.Request r) {
      if (r.url.host != 'gql.twitch.tv') return http.Response('[]', 200);
      if (r.body.contains('UsherFavoriteTwitchChannel')) {
        return http.Response(
          jsonEncode({
            'data': {
              'user': {
                'login': 'mystar',
                'displayName': 'MyStar',
                'videos': {
                  'edges': [
                    {
                      'node': {
                        'id': '77',
                        'title': 'Star video',
                        'publishedAt': '2026-12-30T10:00:00Z',
                        'lengthSeconds': 3600,
                      },
                    },
                  ],
                },
              },
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'data': {
            'streams': {
              'edges': [
                for (var i = 0; i < 5; i++)
                  {
                    'node': {
                      'title': 'stream $i',
                      'createdAt': '2026-12-31T0$i:00:00Z',
                      'viewersCount': 100 - i,
                      'broadcaster': {'login': 'tw$i', 'displayName': 'TW$i'},
                    },
                  },
              ],
            },
          },
        }),
        200,
      );
    }

    Future<List<String>> tab(
      _TestLibrary library, {
      http.Response Function(http.Request)? answer,
      LocalRecommendationService? service,
      String? query,
    }) =>
        http.runWithClient(
          () async => [
            for (final v
                in await (service ?? LocalRecommendationService(library: library))
                    .fetchFeed(platformFilter: 'twitch', query: query))
              v.title,
          ],
          () => MockClient((r) async => (answer ?? twitch)(r)),
        );

    test('no star: the popular live streams, most watched first', () async {
      final library = _TwitchLibrary();
      expect(await tab(library), [for (var i = 0; i < 5; i++) 'LIVE: stream $i']);
    });

    test('with a star: that channel first, then the popular ones', () async {
      final library = _TwitchLibrary()..favoriteChannels = [starred];
      final titles = await tab(library);
      expect(titles.first, 'Star video');
      expect(titles.skip(1).first, 'LIVE: stream 0');
      expect(titles.length, 6);
    });

    test('a search looks in the popular streams too', () async {
      expect(await tab(_TwitchLibrary(), query: 'tw3'), ['LIVE: stream 3']);
    });

    test('toggle off: Twitch is not asked', () async {
      var asked = false;
      final titles = await tab(_TestLibrary(), answer: (r) {
        asked = true;
        return twitch(r);
      });
      expect(titles, isEmpty);
      expect(asked, isFalse);
    });

    test('Twitch refuses: Usher knows it', () async {
      final library = _TwitchLibrary();
      final service = LocalRecommendationService(library: library);
      expect(
        await tab(library,
            service: service, answer: (_) => http.Response('no', 403)),
        isEmpty,
      );
      expect(service.health.failures['twitch'], 'refused (403)');
    });

    testWidgets('the tab is there with the toggle alone, and is filled',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> run(_TestLibrary library, http.Response Function(http.Request) answer,
          Future<void> Function() body) =>
          http.runWithClient(() async {
            await tester.pumpWidget(_screen(library));
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            await body();
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 30));
          }, () => MockClient((r) async => answer(r)));
      Future<void> tapTab() async {
        await tester.tap(find.widgetWithText(ChoiceChip, 'Twitch'));
        for (var i = 0; i < 10; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
      }

      await run(_TestLibrary(), twitch, () async {
        expect(find.widgetWithText(ChoiceChip, 'Twitch'), findsNothing);
      });
      await run(_TwitchLibrary()..disabled.clear(), twitch, () async {
        // The Twitch tab is the last one.
        double left(String tab) =>
            tester.getTopLeft(find.widgetWithText(ChoiceChip, tab)).dx;
        for (final tab in ['All', 'YouTube', 'PeerTube', 'Odysee', 'Archive']) {
          expect(left('Twitch'), greaterThan(left(tab)), reason: tab);
        }
      });
      await run(_TwitchLibrary(), twitch, () async {
        await tapTab();
        expect(find.text('LIVE: stream 0'), findsOneWidget);
      });
      await run(_TwitchLibrary(), (_) => http.Response('no', 403), () async {
        await tapTab();
        expect(find.textContaining('Nothing from Twitch'), findsOneWidget);
        expect(find.textContaining('Twitch did not answer'), findsOneWidget);
      });
    });
  });

  group('Quick Toggle (v0.47)', () {
    VideoItem odysee(int i) => VideoItem(
          id: 'o$i',
          title: 'Odysee clip $i',
          channelName: 'Ody Chan $i',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/@c:$i/v:$i',
          thumbnailUrl: '',
        );

    /// Opens the saved Feed. Every request is counted and waits for [gate].
    Future<void> run(
      WidgetTester tester,
      Future<void> Function(
        _TestLibrary library,
        List<String> asked,
        Completer<http.Response> gate,
        Future<void> Function() changed,
      ) body,
    ) async {
      final tracking = _TrackingStore();
      await _saveIntoStore(tracking, LastFeedData(cards: [
        LastFeedCard(
            video: _savedVideo('s0', 'Saved clip 0', 'Saved Chan 0'),
            reason: const FeedReason(FeedReasonKind.favorite)),
        LastFeedCard(
            video: odysee(1),
            reason: const FeedReason(FeedReasonKind.favorite)),
      ]));
      final library = _TestLibrary(store: tracking.store);
      library.disabled.remove('odysee');
      final asked = <String>[];
      final gate = Completer<http.Response>();
      var revision = 0;
      await http.runWithClient(() async {
        await tester.pumpWidget(_screen(library));
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await body(library, asked, gate, () async {
          await tester.pumpWidget(_screen(library, libraryRevision: ++revision));
          await tester.pump();
        });
        if (!gate.isCompleted) gate.complete(http.Response('[]', 200));
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 60));
      }, () => MockClient((r) {
            asked.add(r.url.host);
            return gate.future;
          }));
    }

    testWidgets('off: its cards leave at once, the others stay, no wheel',
        (tester) async {
      await run(tester, (library, asked, gate, changed) async {
        expect(find.text('Odysee clip 1'), findsOneWidget);
        library.disabled.add('odysee');
        await changed();
        expect(find.text('Odysee clip 1'), findsNothing);
        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });
    });

    testWidgets('on: the Feed stays while the new one is prepared',
        (tester) async {
      await run(tester, (library, asked, gate, changed) async {
        library.disabled.remove('archive');
        await changed();
        await tester.pump(const Duration(seconds: 2));
        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(asked.any((h) => h.contains('archive.org')), isTrue);
      });
    });

    testWidgets('several toggles in a row prepare the Feed once',
        (tester) async {
      await run(tester, (library, asked, gate, changed) async {
        await tester.pump(const Duration(milliseconds: 200));
        asked.clear();
        for (final site in ['archive', 'peertube', 'twitch']) {
          library.disabled.remove(site);
          await changed();
          await tester.pump(const Duration(milliseconds: 400));
          expect(asked, isEmpty, reason: 'after $site');
        }
        await tester.pump(const Duration(seconds: 1));
        expect(asked, isNotEmpty);
        expect(find.byType(CircularProgressIndicator), findsNothing);
      });
    });

    testWidgets('the new Feed comes in by itself', (tester) async {
      await run(tester, (library, asked, gate, changed) async {
        library.disabled.add('odysee');
        await changed();
        gate.complete(http.Response(
          jsonEncode(_invidiousVideos),
          200,
          headers: {'content-type': 'application/json'},
        ));
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 500));
          expect(find.byType(CircularProgressIndicator), findsNothing);
        }
        expect(find.text('New clip one'), findsOneWidget);
      });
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
    final tracking = _TrackingStore();
    await _saveIntoStore(tracking, LastFeedData(cards: [
      for (var i = 0; i < 4; i++)
        LastFeedCard(
            video: _savedVideo('s$i', 'Saved clip $i', 'Saved Chan $i'),
            reason: const FeedReason(FeedReasonKind.favorite)),
    ]));
    final library = _TestLibrary(store: tracking.store);

    Future<(double, double)> rightSides({required bool isOn}) async {
      final completer = Completer<http.Response>();
      await _pumpWithCompleter(
        tester,
        MaterialApp(
          home: Scaffold(
            body: ClearOfButtons(
              isOn: isOn,
              child: SubscriptionsFeedScreen(
                library: library,
                vault: _FakeVault(),
                onPlayVideo: (_) {},
                onLibraryChanged: () {},
              ),
            ),
          ),
        ),
        completer,
      );
      final search = tester
          .getBottomRight(find.widgetWithText(ElevatedButton, 'Search'))
          .dx;
      final card = tester.getBottomRight(find.text('Saved clip 1')).dx;
      await _answerAndDrain(tester, completer);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
      return (search, card);
    }

    final before = await rightSides(isOn: false);
    expect(before.$1, greaterThan(834 - 47), reason: 'the fault itself');
    final after = await rightSides(isOn: true);
    expect(after.$1, lessThanOrEqualTo(834 - 47));
    expect(after.$2, lessThanOrEqualTo(834 - 47));
  });

  group('Tabs Remember (v0.48)', () {
    VideoItem odysee(int i) => VideoItem(
          id: 'o$i',
          title: 'Odysee clip $i',
          channelName: 'Ody Chan $i',
          source: VideoPlatform.odysee,
          originalUrl: 'https://odysee.com/@c:$i/v:$i',
          thumbnailUrl: '',
        );
    Finder tab(String name) => find.widgetWithText(ChoiceChip, name);
    final wheel = find.byType(CircularProgressIndicator);

    /// The saved Feed holds 8 YouTube cards and 2 of Odysee; Twitch answers.
    Future<void> run(
      WidgetTester tester,
      Future<void> Function(
        List<String> asked,
        Future<void> Function([int seconds]) wait,
        void Function(Duration) later,
        _TwitchLibrary library,
      ) body, {
      double height = 700,
    }) async {
      tester.view.physicalSize = Size(500, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tracking = _TrackingStore();
      await _saveIntoStore(tracking, LastFeedData(cards: [
        for (final v in [
          for (var i = 0; i < 8; i++)
            _savedVideo('s$i', 'Saved clip $i', 'Saved Chan $i'),
          odysee(1),
          odysee(2),
        ])
          LastFeedCard(
              video: v, reason: const FeedReason(FeedReasonKind.favorite)),
      ]));
      final library = _TwitchLibrary(store: tracking.store);
      library.disabled.remove('odysee');
      final asked = <String>[];
      var time = DateTime(2026, 12, 31, 12);
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: SubscriptionsFeedScreen(
            library: library,
            vault: _FakeVault(),
            onPlayVideo: (_) {},
            onLibraryChanged: () {},
            clock: () => time,
          ),
        ));
        Future<void> wait([int seconds = 20]) async {
          for (var i = 0; i < seconds * 2; i++) {
            await tester.pump(const Duration(milliseconds: 500));
          }
        }

        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await body(asked, wait, (d) => time = time.add(d), library);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 60));
      }, () => MockClient((r) async {
            asked.add(r.url.host);
            if (r.url.host == 'gql.twitch.tv') {
              await Future<void>.delayed(const Duration(seconds: 1));
              return http.Response(
                jsonEncode({
                  'data': {
                    'streams': {
                      'edges': [
                        for (var i = 0; i < 20; i++)
                          {
                            'node': {
                              'title': 'stream $i',
                              'viewersCount': 100 - i,
                              'broadcaster': {
                                'login': 'tw$i',
                                'displayName': 'TW$i',
                              },
                            },
                          },
                      ],
                    },
                  },
                }),
                200,
              );
            }
            await Future<void>.delayed(const Duration(milliseconds: 300));
            return http.Response('[]', 200);
          }));
    }

    testWidgets('back to a tab: at once, the same place, nothing asked',
        (tester) async {
      await run(tester, (asked, wait, later, library) async {
        await wait();
        await tester.tap(tab('Twitch'));
        await wait(5);
        await tester.drag(find.byType(ListView).last, const Offset(0, -900));
        await tester.pump(const Duration(milliseconds: 100));
        final titles = find.textContaining('LIVE: stream');
        String first() => tester.widget<Text>(titles.first).data!;
        final place = first();
        expect(place, isNot('LIVE: stream 0'));
        final y = tester.getTopLeft(titles.first).dy;

        await tester.tap(tab('All'));
        await tester.pump();
        expect(wheel, findsNothing);
        await wait();
        asked.clear();

        await tester.tap(tab('Twitch'));
        await tester.pump();
        await tester.pump();
        expect(wheel, findsNothing);
        expect(first(), place);
        expect(tester.getTopLeft(titles.first).dy, closeTo(y, 1));
        await wait(5);
        expect(asked, isEmpty);
        expect(first(), place);
      });
    });

    testWidgets("a site's tab opens with its cards of All, without the wheel",
        (tester) async {
      await run(tester, (asked, wait, later, library) async {
        await tester.tap(tab('Odysee'));
        await tester.pump();
        expect(find.text('Odysee clip 1'), findsOneWidget);
        expect(find.text('Saved clip 0'), findsNothing);
        expect(wheel, findsNothing);
        expect(find.byType(LinearProgressIndicator), findsOneWidget);
      });
    });

    testWidgets('leaving All while it is prepared: its cards are there again',
        (tester) async {
      await run(tester, (asked, wait, later, library) async {
        await tester.tap(tab('Twitch'));
        await wait(3);
        await tester.tap(tab('All'));
        await tester.pump();
        expect(find.text('Saved clip 0'), findsOneWidget);
        expect(wheel, findsNothing);
      });
    });

    testWidgets('older than 30 minutes: shown at once, made new behind',
        (tester) async {
      await run(tester, (asked, wait, later, library) async {
        await tester.tap(tab('Twitch'));
        await wait(3);
        await tester.tap(tab('All'));
        await wait();
        later(const Duration(minutes: 31));
        asked.clear();
        await tester.tap(tab('Twitch'));
        await tester.pump();
        expect(find.text('LIVE: stream 0'), findsOneWidget);
        expect(wheel, findsNothing);
        await wait(3);
        expect(asked, contains('gql.twitch.tv'));
        expect(find.text('LIVE: stream 0'), findsOneWidget);
      });
    });

    testWidgets('refresh keeps the cards until the new ones are ready',
        (tester) async {
      await run(tester, (asked, wait, later, library) async {
        await tester.tap(tab('Twitch'));
        await wait(3);
        asked.clear();
        await tester.tap(find.byTooltip('Refresh suggestions'));
        await tester.pump();
        expect(find.text('LIVE: stream 0'), findsOneWidget);
        expect(wheel, findsNothing);
        await wait(3);
        expect(asked, contains('gql.twitch.tv'));
        expect(find.byType(LinearProgressIndicator), findsNothing);
      });
    });

    testWidgets('after a search, the tab is back as it was', (tester) async {
      await run(tester, (asked, wait, later, library) async {
        await tester.tap(tab('Twitch'));
        await wait(3);
        await tester.enterText(find.byType(TextField), 'tw7');
        await tester.tap(find.widgetWithText(ElevatedButton, 'Search'));
        await wait(3);
        expect(find.text('LIVE: stream 7'), findsOneWidget);
        expect(find.text('LIVE: stream 0'), findsNothing);
        asked.clear();
        await tester.tap(find.byIcon(Icons.close).first);
        await tester.pump();
        expect(find.text('LIVE: stream 0'), findsOneWidget);
        await wait(3);
        expect(asked, isEmpty);
      });
    });
  });

  testWidgets("Same Rules in Every Tab (v0.55): a site's tab, as it opens",
      (tester) async {
    tester.view.physicalSize = const Size(500, 20000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tracking = _TrackingStore();
    await _saveIntoStore(tracking, LastFeedData(cards: [
      LastFeedCard(
        video: _savedVideo('s0', 'Saved clip 0', 'Saved Chan 0'),
        reason: const FeedReason(FeedReasonKind.favorite),
      ),
    ]));
    final library = _WatchedTodayLibrary(store: tracking.store)
      ..history = [_savedVideo('h0', 'Doctor Doom', 'Someone')]
      ..boostedTopics = ['jazz piano'];
    library.disabled.remove('odysee');
    List<Map<String, dynamic>> videos(String name, int page) => [
          for (var i = 0; i < 20; i++)
            {
              'type': 'video',
              'videoId': '${name.hashCode.abs() % 100000}p${page}i$i'
                  .padLeft(11, '0'),
              'title': '$name $page $i',
              'author': '$name $page $i',
              'authorId': 'UC$name$page$i',
              'lengthSeconds': 600,
            },
        ];
    await http.runWithClient(() async {
      Future<void> wait(int seconds) async {
        for (var i = 0; i < seconds * 2; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
      }

      await tester.pumpWidget(_screen(library));
      await wait(1);
      await tester.tap(find.widgetWithText(ChoiceChip, 'YouTube'));
      await tester.pump();
      // The cards of All keep their words while the tab's own are on their way.
      expect(find.textContaining('More My Kind: jazz'), findsWidgets);
      await wait(20);
      expect(find.textContaining('Suggested from'), findsNothing);
      expect(find.textContaining('More My Kind: jazz'), findsWidgets);
      final watched = find.textContaining('From your history');
      expect(watched.evaluate().length, inInclusiveRange(1, 2));
      expect(find.textContaining(' on YouTube'), findsWidgets);
      await tester.tap(find.text('Load More'));
      await wait(20);
      expect(watched.evaluate().length, inInclusiveRange(1, 2));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    }, () => MockClient((r) async {
          final q = r.url.queryParameters;
          if (r.url.host != 'yewtu.be') return http.Response('', 404);
          return http.Response(
            jsonEncode(videos(q['q'] ?? 'popular', int.parse(q['page'] ?? '1'))),
            200,
          );
        }));
  });

  testWidgets('New User (v0.56): the first opening follows the rule too',
      (tester) async {
    tester.view.physicalSize = const Size(500, 20000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final library = _TestLibrary(store: _TrackingStore().store)..history = [];
    await http.runWithClient(() async {
      Future<void> wait(int seconds) async {
        for (var i = 0; i < seconds * 2; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
      }

      await tester.pumpWidget(_screen(library));
      await wait(25);
      // YouTube alone here: 2 blocks of 2 starter cards and 1 random.
      expect(find.text('To start: News'), findsNWidgets(2));
      expect(find.text('To start: Sports'), findsNWidgets(2));
      expect(find.textContaining(' on YouTube'), findsNWidgets(2));
      await tester.tap(find.text('Load More'));
      await wait(25);
      expect(find.text('To start: Science'), findsNWidgets(2));
      expect(find.text('To start: Trailers'), findsNWidgets(2));
      await tester.tap(find.widgetWithText(ChoiceChip, 'YouTube'));
      await wait(25);
      expect(find.textContaining('To start: '), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 60));
    }, () => MockClient((r) async {
          final q = r.url.queryParameters;
          if (r.url.host != 'yewtu.be') return http.Response('', 404);
          final name = q['q'] ?? 'popular';
          return http.Response(
            jsonEncode([
              for (var i = 0; i < 20; i++)
                {
                  'type': 'video',
                  'videoId':
                      '${name.hashCode.abs() % 100000}p${q['page'] ?? 1}i$i'
                          .padLeft(11, '0'),
                  'title': '$name ${q['page']} $i',
                  'author': '$name ${q['page']} $i',
                  'authorId': 'UC$name${q['page']}$i',
                  'lengthSeconds': 600,
                },
            ]),
            200,
          );
        }));
  });
}
