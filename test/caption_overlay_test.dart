import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/ui/widgets/native_stream_player.dart';
import 'package:video_player/video_player.dart';

void main() {
  test('finds the foot of the picture', () {
    expect(CaptionOverlay.bandBelow(const Size(360, 202.5), 16 / 9), 0);
    expect(CaptionOverlay.bandBelow(const Size(360, 602.5), 16 / 9), 200);
    expect(CaptionOverlay.bandBelow(const Size(800, 360), 4 / 3), 0);
  });

  for (final box in const [Size(360, 202.5), Size(360, 500)]) {
    testWidgets('the caption is at the foot of the picture in $box',
        (tester) async {
      final controller = VideoPlayerController.networkUrl(
        Uri.parse('https://example.com/a.mp4'),
      );
      controller.value = const VideoPlayerValue(
        duration: Duration(minutes: 1),
        size: Size(1920, 1080),
        isInitialized: true,
        caption: Caption(
          number: 1,
          start: Duration.zero,
          end: Duration(seconds: 5),
          text: 'First line\nSecond line',
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox.fromSize(
              size: box,
              child: CaptionOverlay(controller: controller),
            ),
          ),
        ),
      );
      final pictureFoot = (box.height + 202.5) / 2;
      final caption = tester.getRect(find.text('First line\nSecond line'));
      expect(caption.bottom, closeTo(pictureFoot - 6, 0.5));
      expect(caption.top, greaterThan(pictureFoot - 202.5 / 2));

      controller.value = controller.value.copyWith(caption: Caption.none);
      await tester.pump();
      expect(find.byType(Text), findsNothing);
    });
  }
}
