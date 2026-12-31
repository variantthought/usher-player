import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/pip_controller.dart';
import 'package:usher_player/core/services/playback_remote.dart';
import 'package:usher_player/core/services/real_view_tracker.dart';
import 'package:usher_player/core/services/stall_watch.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/core/storage/library_last_position.dart';
import 'package:usher_player/router/player_router.dart';
import 'package:usher_player/ui/screens/unified_player_screen.dart';
import 'package:usher_player/ui/widgets/native_stream_player.dart';
import 'package:usher_player/ui/widgets/privacy_yt_player.dart';

class _TestLibrary extends LocalLibrary {
  _TestLibrary() : super();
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
  @override
  bool hideWatchedInFeed = false;
  @override
  bool includeShorts = true;
  final Set<String> disabled = {'peertube', 'odysee', 'archive', 'twitch'};
  @override
  bool isProviderEnabled(String providerKey) =>
      !disabled.contains(providerKey.trim().toLowerCase());
}

void _mockPathProvider() {
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  channel.setMockMethodCallHandler((call) async => Directory.systemTemp.path);
}

void _setSize(WidgetTester tester, int w, {int h = 1400}) {
  tester.binding.window.physicalSizeTestValue = Size(w.toDouble(), h.toDouble());
  tester.binding.window.devicePixelRatioTestValue = 1.0;
}

Widget _player(WidgetTester tester, int w, {bool libraryNull = true}) {
  _setSize(tester, w);
  return MaterialApp(
    home: UnifiedPlayerScreen(
      library: libraryNull ? null : _TestLibrary(),
      onExpandedChanged: (_) {},
    ),
  );
}

/// The large yellow Play / Load button in the normal (not enlarged) player.
RenderBox _playButtonSize(WidgetTester tester) {
  final button = find.byType(ElevatedButton).first;
  final renderObject = button.evaluate().first.renderObject;
  return renderObject as RenderBox;
}

double _expectedWidth(int width) => (width / 3).clamp(0.0, 160.0);

/// An in-memory last-position store for test isolation.
LastPositionStore _makeStore(Map<String, int> positions) =>
    LastPositionStore(
      read: () async => Map<String, int>.from(positions),
      write: (Map<String, int> all) async {
        positions.clear();
        positions.addAll(all);
      },
      clear: () async {
        positions.clear();
      },
    );

/// Library with an empty init() and an injected last-position store.
class _ResumeLibrary extends LocalLibrary {
  _ResumeLibrary({required LastPositionStore store})
      : super(lastPositionStore: store);

  @override
  Future<void> init() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('UnifiedPlayerScreen Play button size (v0.31)', () {
    setUp(() {
      _mockPathProvider();
    });

    testWidgets(
      'the button is 1/3 of the display width (160 at most) and 42 high',
      (tester) async {
        for (final width in [320, 400, 850, 1400]) {
          await tester.pumpWidget(_player(tester, width));
          await tester.pump(const Duration(milliseconds: 200));
          await tester.pump(const Duration(milliseconds: 200));

          final size = _playButtonSize(tester).size;
          print('width=$width button=${size.width}x${size.height}');
          expect(size.width, closeTo(_expectedWidth(width), 1.5));
          expect(size.height, 42.0);
        }
      },
    );

    testWidgets(
      'the fit / zoom / fill mode cycles on tap',
      (tester) async {
        await tester.pumpWidget(_player(tester, 850));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.byTooltip('Fit mode — switch to Zoom'), findsOneWidget);

        await tester.tap(find.byTooltip('Fit mode — switch to Zoom'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byTooltip('Zoom mode — switch to Fill'), findsOneWidget);

        await tester.tap(find.byTooltip('Zoom mode — switch to Fill'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byTooltip('Fill mode — switch to Fit (black bars)'),
            findsOneWidget);

        await tester.tap(find.byTooltip('Fill mode — switch to Fit (black bars)'));
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byTooltip('Fit mode — switch to Zoom'), findsOneWidget);
      },
    );

    testWidgets(
      'the small button of the enlarged player does not change',
      (tester) async {
        await tester.pumpWidget(_player(tester, 850));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 200));

        // Enlarge the player: the normal button row disappears and the
        // expanded bar shows its small button.
        await tester.tap(find.byTooltip('Expand player'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.pump(const Duration(milliseconds: 200));

        final size = _playButtonSize(tester).size;
        print('enlarged button=${size.width}x${size.height}');
        // Still the small button (height 38), not the new 42-high large one.
        expect(size.height, 38.0);
      },
    );
  });

  group('Audit fixes (v0.33 part 3)', () {
    const film = 'https://example.com/film.mp4';

    setUp(_mockPathProvider);

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> open(WidgetTester tester, LastPositionStore store) async {
      _setSize(tester, 850);
      await tester.pumpWidget(MaterialApp(
        home: UnifiedPlayerScreen(
          initialUrl: film,
          library: _ResumeLibrary(store: store),
          isActiveTab: true,
          onExpandedChanged: (_) {},
        ),
      ));
      await settle(tester);
    }

    /// Takes the screen away and lets every timer end.
    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    }

    NativeStreamPlayer player(WidgetTester tester) =>
        tester.widget<NativeStreamPlayer>(find.byType(NativeStreamPlayer));

    testWidgets('all the buttons fit at every width', (tester) async {
      for (final width in [320, 360, 390, 412, 480, 500, 1400]) {
        _setSize(tester, width);
        await tester.pumpWidget(MaterialApp(
          home: UnifiedPlayerScreen(
            library: _ResumeLibrary(store: _makeStore({})),
            onExpandedChanged: (_) {},
          ),
        ));
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.takeException(), isNull, reason: 'width $width');
        expect(
          _playButtonSize(tester).size.width,
          lessThanOrEqualTo(_expectedWidth(width) + 0.5),
          reason: 'width $width',
        );
      }
      await close(tester);
    });

    void report(WidgetTester tester, int second, {bool isPlaying = true}) =>
        player(tester).onPlaybackProgress!(PlaybackProgress(
          isPlaying: isPlaying,
          position: Duration(seconds: second),
          duration: const Duration(seconds: 1000),
        ));

    testWidgets('a video opened again goes on where it was left, no buttons',
        (tester) async {
      await open(tester, _makeStore({film: 250}));
      expect(player(tester).startAtSeconds, 250);
      expect(find.textContaining('Continue at'), findsNothing);
      expect(find.text('Start over'), findsNothing);
      await close(tester);
    });

    testWidgets('paused in the middle: Play goes on from there',
        (tester) async {
      await open(tester, _makeStore({}));
      report(tester, 42);
      report(tester, 43, isPlaying: false);
      await tester.tap(find.byType(ElevatedButton).first);
      await settle(tester);
      expect(player(tester).startAtSeconds, 43);
      await close(tester);
    });

    testWidgets('Play starts again from 0 when the video has ended',
        (tester) async {
      await open(tester, _makeStore({}));
      report(tester, 990);
      report(tester, 1000, isPlaying: false);
      await tester.tap(find.byType(ElevatedButton).first);
      await settle(tester);
      expect(player(tester).startAtSeconds, 0);
      await close(tester);
    });

    testWidgets('closing keeps the exact second; opening again goes on there',
        (tester) async {
      final positions = <String, int>{};
      await open(tester, _makeStore(positions));
      report(tester, 30);
      report(tester, 37); // Too soon after the last save.
      await close(tester);
      expect(positions, {film: 37});
      await open(tester, _makeStore(positions));
      expect(player(tester).startAtSeconds, 37);
      await close(tester);
    });

    testWidgets('going back to the start forgets the place; 0 at first does not',
        (tester) async {
      final positions = <String, int>{film: 250};
      await open(tester, _makeStore(positions));
      report(tester, 0);
      await settle(tester);
      expect(positions, {film: 250});
      report(tester, 251);
      await settle(tester);
      expect(positions, {film: 251});
      report(tester, 2);
      await settle(tester);
      expect(positions, isEmpty);
      await close(tester);
      expect(positions, isEmpty);
    });

    test("PeerTube's own player says where the video is", () {
      PlaybackProgress? read(String state, Object? duration) =>
          PlaybackProgress.tryParsePeerTubeMessage(jsonEncode({
            'method': 'peertube::playbackStatusUpdate',
            'params': {
              'position': 83.4,
              'volume': 1,
              'duration': duration,
              'playbackState': state,
            },
          }));
      final playing = read('playing', 655)!;
      expect(playing.isPlaying, isTrue);
      expect(playing.isLive, isFalse);
      expect(playing.position, const Duration(milliseconds: 83400));
      expect(playing.duration, const Duration(seconds: 655));
      expect(read('paused', 655)!.isPlaying, isFalse);
      expect(read('playing', null)!.isLive, isTrue);
      expect(
        PlaybackProgress.tryParsePeerTubeMessage(
            '{"method":"peertube::ready","params":true}'),
        isNull,
      );
      expect(PlaybackProgress.tryParsePeerTubeMessage('hello'), isNull);
    });

    testWidgets(
        "the place is kept under the video's own page, not under its stream",
        (tester) async {
      const page = 'https://pt.example/w/abcdefgh';
      const item = VideoItem(
        id: 'pt',
        title: 'A film from the Feed',
        channelName: 'Someone',
        source: VideoPlatform.peertube,
        originalUrl: page,
        streamUrl: film,
      );
      final positions = <String, int>{};
      Future<void> openFromFeed() async {
        _setSize(tester, 850);
        await tester.pumpWidget(MaterialApp(
          home: UnifiedPlayerScreen(
            initialUrl: film,
            initialVideoItem: item,
            library: _ResumeLibrary(store: _makeStore(positions)),
            isActiveTab: true,
            onExpandedChanged: (_) {},
          ),
        ));
        await settle(tester);
      }

      await openFromFeed();
      player(tester).onPlaybackProgress!(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 250),
        duration: Duration(seconds: 1000),
      ));
      await settle(tester);
      expect(positions, {page: 250});
      await close(tester);

      await openFromFeed();
      expect(player(tester).startAtSeconds, 250);
      await close(tester);
    });

    testWidgets('a blocked storage does not stop the video', (tester) async {
      await open(
        tester,
        LastPositionStore(
          read: () async => throw StateError('blocked'),
          write: (_) async {},
          clear: () async {},
        ),
      );
      expect(find.byType(NativeStreamPlayer), findsOneWidget);
      await close(tester);
    });

    testWidgets(
        'pause without a place saves the last one; the end erases it',
        (tester) async {
      final positions = <String, int>{};
      await open(tester, _makeStore(positions));
      final say = player(tester).onPlaybackProgress!;

      // As YouTube does: the length comes once, then only the place.
      say(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 1),
        duration: Duration(seconds: 1000),
      ));
      say(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 120),
      ));
      await settle(tester);
      expect(positions[film], 120);

      say(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 128),
      ));
      say(const PlaybackProgress(isPlaying: false));
      await settle(tester);
      expect(positions[film], 128);

      say(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 980),
      ));
      say(const PlaybackProgress(isPlaying: false));
      await settle(tester);
      expect(positions, isEmpty);
      await close(tester);
    });
  });

  group('Small Window (v1.0.5.1)', () {
    const film = 'https://example.com/film.mp4';
    const pip = MethodChannel('com.usherplayer/pip');
    late List<bool> smallWindow;

    setUp(() {
      _mockPathProvider();
      smallWindow = [];
      pip.setMockMethodCallHandler((call) async {
        if (call.method == 'setAutoPipEnabled') {
          smallWindow.add((call.arguments as Map)['enabled'] as bool);
        }
        return true;
      });
    });
    tearDown(() {
      PipController.instance.isInPipMode.value = false;
      pip.setMockMethodCallHandler(null);
    });

    NativeStreamPlayer player(WidgetTester tester) =>
        tester.widget<NativeStreamPlayer>(find.byType(NativeStreamPlayer));

    Future<void> open(WidgetTester tester, {bool isActiveTab = true}) async {
      _setSize(tester, 411);
      await tester.pumpWidget(MaterialApp(
        home: UnifiedPlayerScreen(
          initialUrl: film,
          library: _ResumeLibrary(store: _makeStore({})),
          isActiveTab: isActiveTab,
          onExpandedChanged: (_) {},
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    }

    Future<void> say(WidgetTester tester, int second,
        {bool isPlaying = true}) async {
      player(tester).onPlaybackProgress!(PlaybackProgress(
        isPlaying: isPlaying,
        position: Duration(seconds: second),
        duration: const Duration(seconds: 1000),
      ));
      await tester.pump();
    }

    testWidgets('on while a video plays, off when paused or closed',
        (tester) async {
      await open(tester);
      await say(tester, 1);
      expect(smallWindow.last, isTrue);
      await say(tester, 2, isPlaying: false);
      expect(smallWindow.last, isFalse);
      await say(tester, 3);
      expect(smallWindow.last, isTrue);
      await close(tester);
      expect(smallWindow.last, isFalse);
    });

    testWidgets('also when the Feed is in front', (tester) async {
      await open(tester, isActiveTab: false);
      await say(tester, 1);
      expect(smallWindow.last, isTrue);
      await close(tester);
    });

    testWidgets('the warning after 5 seconds, in the small window too',
        (tester) async {
      await open(tester);
      expect(find.textContaining('taking a while'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(find.textContaining('taking a while'), findsOneWidget);
      PipController.instance.isInPipMode.value = true;
      await tester.pump();
      expect(find.textContaining('is loading'), findsOneWidget);
      await say(tester, 1);
      expect(find.textContaining('is loading'), findsNothing);
      await close(tester);
    });

    testWidgets('a video that stops to load in the middle', (tester) async {
      await open(tester);
      await say(tester, 100);
      await tester.pump(const Duration(seconds: 3));
      await say(tester, 103);
      await tester.pump(const Duration(seconds: 3));
      await say(tester, 103);
      expect(find.textContaining('has stopped to load'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      expect(find.textContaining('has stopped to load'), findsOneWidget);
      await say(tester, 104);
      expect(find.textContaining('has stopped to load'), findsNothing);
      // His own pause is not a stop.
      await say(tester, 105, isPlaying: false);
      await tester.pump(const Duration(seconds: 20));
      expect(find.textContaining('has stopped to load'), findsNothing);
      await close(tester);
    });

    testWidgets('it hangs right where he had paused', (tester) async {
      final said = <bool>[];
      final watch = StallWatch(said.add);
      PlaybackProgress at({required bool isPlaying}) => PlaybackProgress(
          isPlaying: isPlaying, position: const Duration(seconds: 42));
      watch.report(at(isPlaying: true));
      watch.report(at(isPlaying: false));
      watch.report(at(isPlaying: true));
      await tester.pump(const Duration(seconds: 5));
      expect(said, [true]);
      watch.dispose();
    });

    testWidgets("YouTube says when it waits; its ads are no stop",
        (tester) async {
      final said = <bool>[];
      final watch = StallWatch(said.add);
      const ad = PlaybackProgress(isPlaying: true);
      const waits = PlaybackProgress(isPlaying: false, isWaiting: true);
      watch.report(ad, saysWhenWaiting: true);
      await tester.pump(const Duration(seconds: 30));
      expect(said, isEmpty);
      watch.report(waits, saysWhenWaiting: true);
      await tester.pump(const Duration(seconds: 3));
      watch.report(waits, saysWhenWaiting: true);
      await tester.pump(const Duration(seconds: 2));
      expect(said, [true]);
      watch.report(ad, saysWhenWaiting: true);
      expect(said, [true, false]);
      watch.dispose();
    });
  });

  test('Phone: the words that pause YouTube and PeerTube', () {
    expect(youTubePagePlayJs(play: false), contains("'pauseVideo'"));
    expect(youTubePagePlayJs(play: true), contains("'playVideo'"));
    expect(youTubePagePlayJs(play: false), isNot(contains("'playVideo'")));
    expect(pageVideoPlayJs(play: false), contains('video.pause()'));
    expect(pageVideoPlayJs(play: true), contains('video.play()'));
  });

  group('Straight Rows (v0.39)', () {
    setUp(_mockPathProvider);

    Future<void> open(WidgetTester tester, int width) async {
      _setSize(tester, width);
      await tester.pumpWidget(MaterialApp(
        home: UnifiedPlayerScreen(
          key: ValueKey(width),
          initialUrl: 'https://example.com/film.mp4',
          library: _ResumeLibrary(store: _makeStore({})),
          isActiveTab: true,
          onExpandedChanged: (_) {},
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Finder buttonWith(Finder child) => find
        .ancestor(
          of: child,
          matching: find.byWidgetPredicate((w) => w is OutlinedButton),
        )
        .first;

    testWidgets('Play on the left, the icons against the right edge',
        (tester) async {
      for (final width in [320, 360, 411, 480, 850, 1400]) {
        await open(tester, width);
        expect(tester.takeException(), isNull, reason: 'width $width');
        final play = tester.getRect(find.byType(ElevatedButton).first);
        final fit = tester.getRect(find.byTooltip('Fit mode — switch to Zoom'));
        final bookmark = tester.getRect(
          buttonWith(find.byIcon(Icons.bookmark_border)),
        );
        expect(play.left, lessThan(20), reason: 'width $width');
        expect(fit.left, greaterThan(play.right), reason: 'width $width');
        expect(width - bookmark.right, closeTo(play.left, 1),
            reason: 'width $width');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    });

    testWidgets('the enlarged bar fits 320 wide with very large text',
        (tester) async {
      _setSize(tester, 320);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: UnifiedPlayerScreen(
          initialUrl: 'https://example.com/film.mp4',
          library: _ResumeLibrary(store: _makeStore({})),
          isActiveTab: true,
          onExpandedChanged: (_) {},
        ),
      ));
      await tester.pump(const Duration(milliseconds: 500));
      tester.takeException(); // Only the enlarged bar is looked at here.
      await tester.tap(find.byTooltip('Expand player'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    });

    testWidgets('the second row is always one line, Share on the right',
        (tester) async {
      for (final width in [320, 360, 411, 480, 850, 1400]) {
        await open(tester, width);
        final centers = {
          for (final text in ['👍 More My Kind', "👎 Don't Like", '👋 Not Today'])
            tester.getRect(buttonWith(find.text(text))).center.dy.round(),
        };
        final share = tester.getRect(
          buttonWith(find.byIcon(Icons.share_rounded)),
        );
        expect(centers.length, 1, reason: 'width $width');
        expect(share.center.dy, closeTo(centers.first, 1.5),
            reason: 'width $width');
        final today = tester.getRect(buttonWith(find.text('👋 Not Today')));
        expect(today.right, lessThan(share.left), reason: 'width $width');
        final bookmark = tester.getRect(
          buttonWith(find.byIcon(Icons.bookmark_border)),
        );
        expect(share.right, closeTo(bookmark.right, 1), reason: 'width $width');
        expect(
          find.text('Share'),
          width >= 480 ? findsOneWidget : findsNothing,
          reason: 'width $width',
        );
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    });
  });

  group('Play and Pause (v0.40)', () {
    const film = 'https://example.com/film.mp4';
    setUp(_mockPathProvider);

    late List<String> told;
    final fakePlayer = Object();

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    NativeStreamPlayer player(WidgetTester tester) =>
        tester.widget<NativeStreamPlayer>(find.byType(NativeStreamPlayer));

    /// Opens a film in a player that obeys the button.
    Future<void> open(WidgetTester tester, {bool obeys = true}) async {
      told = [];
      _setSize(tester, 411);
      await tester.pumpWidget(MaterialApp(
        home: UnifiedPlayerScreen(
          initialUrl: film,
          library: _ResumeLibrary(store: _makeStore({})),
          isActiveTab: true,
          onExpandedChanged: (_) {},
        ),
      ));
      await settle(tester);
      player(tester).remote!.attach(fakePlayer, (play) {
        if (!obeys) return false;
        told.add(play ? 'play' : 'pause');
        return true;
      });
    }

    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 6));
    }

    Future<void> say(
      WidgetTester tester,
      int second, {
      bool isPlaying = true,
      bool isWaiting = false,
    }) async {
      player(tester).onPlaybackProgress!(PlaybackProgress(
        isPlaying: isPlaying,
        isWaiting: isWaiting,
        position: Duration(seconds: second),
        duration: const Duration(seconds: 1000),
      ));
      await tester.pump();
    }

    void expectButton(String word) {
      for (final w in ['Play', 'Pause', 'Load']) {
        expect(find.text(w), w == word ? findsOneWidget : findsNothing);
      }
    }

    testWidgets('Play before, Pause while it runs, Play at the end',
        (tester) async {
      await open(tester);
      expectButton('Play');
      await say(tester, 1);
      expectButton('Pause');
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      // Paused on the picture itself.
      await say(tester, 5, isPlaying: false);
      expectButton('Play');
      await say(tester, 6);
      expectButton('Pause');
      await say(tester, 1000, isPlaying: false);
      expectButton('Play');
      expect(told, isEmpty, reason: 'nothing starts by itself');
      await close(tester);
    });

    testWidgets('one tap pauses, the next goes on in the same player',
        (tester) async {
      await open(tester);
      final before = tester.element(find.byType(NativeStreamPlayer));
      await say(tester, 42);
      await tester.tap(find.byType(ElevatedButton).first);
      await tester.pump();
      expectButton('Play');
      // A message sent before the pause does not bring "Pause" back.
      await say(tester, 42);
      expectButton('Play');
      await say(tester, 42, isPlaying: false);
      await tester.tap(find.byType(ElevatedButton).first);
      await tester.pump();
      expectButton('Pause');
      expect(told, ['pause', 'play']);
      expect(tester.element(find.byType(NativeStreamPlayer)), same(before),
          reason: 'the video is not loaded again');
      await close(tester);
    });

    testWidgets('waiting for data does not change the button', (tester) async {
      await open(tester);
      await say(tester, 42);
      await say(tester, 42, isPlaying: false, isWaiting: true);
      expectButton('Pause');
      await close(tester);
    });

    testWidgets('a player that does not obey keeps the button as it was',
        (tester) async {
      await open(tester);
      player(tester).remote!.detach(fakePlayer);
      await say(tester, 42);
      expectButton('Play');
      await close(tester);
    });

    testWidgets('the enlarged player has the same button', (tester) async {
      await open(tester);
      await say(tester, 42);
      await tester.tap(find.byTooltip('Expand player'));
      await settle(tester);
      expectButton('Pause');
      await close(tester);
    });

    test('a tap is believed for a second, then the player is', () {
      var now = DateTime(2027);
      final state = RunningState(clock: () => now);
      expect(state.reported(isPlaying: true), isTrue);
      state.tapped(play: false);
      expect(state.reported(isPlaying: true), isFalse);
      expect(state.isRunning, isFalse);
      now = now.add(const Duration(seconds: 2));
      expect(state.reported(isPlaying: true), isTrue);
      expect(state.isRunning, isTrue);
    });

    test('an older player that closes does not take the button away', () {
      final remote = PlaybackRemote();
      final older = Object();
      remote.attach(older, (_) => true);
      remote.attach(fakePlayer, (_) => true);
      remote.detach(older);
      expect(remote.isAttached, isTrue);
      remote.detach(fakePlayer);
      expect(remote.isAttached, isFalse);
      expect(remote.pause(), isFalse);
    });

    test("PeerTube's own player is told in its own words", () {
      expect(jsonDecode(peerTubePlayRequest(play: false))['method'],
          'peertube::pause');
      expect(jsonDecode(peerTubePlayRequest(play: true))['method'],
          'peertube::play');
    });
  });
}
