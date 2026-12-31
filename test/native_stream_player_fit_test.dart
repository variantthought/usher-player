import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/ui/widgets/fit_mode.dart';
import 'package:usher_player/ui/widgets/native_stream_player.dart';

void main() {
  group('NativeStreamPlayer fit positions', () {
    for (final fit in const [FitMode.fit, FitMode.zoom, FitMode.fill]) {
      testWidgets('renders $fit as a distinct player layout', (tester) async {
        final chewie = const Text('CHEWIE');
        final zoom = const Text('ZOOM');
        final cover = const Text('COVER');

        await tester.pumpWidget(
          MaterialApp(
            home: NativeStreamPlayer.fitModePlayer(
              fit: fit,
              chewie: chewie,
              zoomPlayer: zoom,
              coverModePlayer: cover,
            ),
          ),
        );

        switch (fit) {
          case FitMode.fit:
            // Fit: the plain Chewie player, not enlarged, not cover-cropped.
            expect(find.text('CHEWIE'), findsOneWidget);
            expect(find.text('COVER'), findsNothing);
            expect(find.byType(Transform), findsNothing);
            break;
          case FitMode.zoom:
            // Zoom: its own player. Nothing here enlarges the controls.
            expect(find.text('ZOOM'), findsOneWidget);
            expect(find.text('CHEWIE'), findsNothing);
            expect(find.text('COVER'), findsNothing);
            expect(find.byType(Transform), findsNothing);
            break;
          case FitMode.fill:
            // Fill: the cover-mode player alone, enlarging to fill.
            expect(find.text('COVER'), findsOneWidget);
            expect(find.text('CHEWIE'), findsNothing);
            expect(find.byType(Transform), findsNothing);
            break;
        }
      });
    }
  });
}
