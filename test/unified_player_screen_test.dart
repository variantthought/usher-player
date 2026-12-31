import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/real_view_tracker.dart';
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

  group('UnifiedPlayerScreen resume (v0.33 part 2)', () {
    testWidgets(
      '1. saved place: the two buttons show and no player starts',
      (tester) async {
        final positions = <String, int>{
          'https://youtube.com/watch?v=abc123': 250,
        };
        final library =
            _ResumeLibrary(store: _makeStore(positions));
        await tester.pumpWidget(MaterialApp(
          home: UnifiedPlayerScreen(
            initialUrl: 'https://youtube.com/watch?v=abc123',
            library: library,
            isActiveTab: true,
            onExpandedChanged: (_) {},
          ),
        ));
        for (var i = 0; i < 15; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        expect(find.text('Continue at 4:10'), findsOneWidget);
        expect(find.text('Start over'), findsOneWidget);
        expect(find.byType(PrivacyYtPlayer), findsNothing);
        expect(find.byType(NativeStreamPlayer), findsNothing);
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

    testWidgets('Continue starts the player at the saved second',
        (tester) async {
      await open(tester, _makeStore({film: 250}));
      expect(find.byType(NativeStreamPlayer), findsNothing);
      await tester.tap(find.text('Continue at 4:10'));
      await settle(tester);
      expect(player(tester).startAtSeconds, 250);
      expect(find.text('Start over'), findsNothing);
      await close(tester);
    });

    testWidgets('Start over starts at 0 and forgets the place',
        (tester) async {
      final positions = <String, int>{film: 250};
      await open(tester, _makeStore(positions));
      await tester.tap(find.text('Start over'));
      await settle(tester);
      expect(player(tester).startAtSeconds, 0);
      expect(positions, isEmpty);
      await close(tester);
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
      expect(find.text('Continue at 4:10'), findsOneWidget);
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
      final report = player(tester).onPlaybackProgress!;

      // As YouTube does: the length comes once, then only the place.
      report(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 1),
        duration: Duration(seconds: 1000),
      ));
      report(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 120),
      ));
      await settle(tester);
      expect(positions[film], 120);

      report(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 128),
      ));
      report(const PlaybackProgress(isPlaying: false));
      await settle(tester);
      expect(positions[film], 128);

      report(const PlaybackProgress(
        isPlaying: true,
        position: Duration(seconds: 980),
      ));
      report(const PlaybackProgress(isPlaying: false));
      await settle(tester);
      expect(positions, isEmpty);
      await close(tester);
    });
  });
}