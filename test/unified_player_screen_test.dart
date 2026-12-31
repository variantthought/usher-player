import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/core/storage/library_last_position.dart';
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
}