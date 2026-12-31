import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/ui/screens/unified_player_screen.dart';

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
}
