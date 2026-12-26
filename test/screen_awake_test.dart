import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/screen_awake.dart';

void main() {
  late List<bool> calls;
  late ScreenAwake awake;

  setUp(() {
    calls = [];
    awake = ScreenAwake(setKeepScreenOn: (on) async => calls.add(on));
  });

  testWidgets('stays on while a slow film loads for minutes', (tester) async {
    awake.videoIsPlaying();
    await tester.pump(const Duration(minutes: 4));
    expect(calls, [true]);
    awake.videoIsPlaying();
    await tester.pump(const Duration(minutes: 4));
    expect(calls, [true]);
    awake.release();
  });

  testWidgets('lets the phone sleep 30 seconds after a pause', (tester) async {
    awake.videoIsPlaying();
    awake.videoIsPaused();
    await tester.pump(const Duration(seconds: 20));
    awake.videoIsPaused();
    expect(calls, [true]);
    await tester.pump(const Duration(seconds: 10));
    expect(calls, [true, false]);
  });

  testWidgets('playing again after a pause keeps it on', (tester) async {
    awake.videoIsPlaying();
    awake.videoIsPaused();
    await tester.pump(const Duration(seconds: 20));
    awake.videoIsPlaying();
    await tester.pump(const Duration(minutes: 2));
    expect(calls, [true]);
    awake.release();
    expect(calls, [true, false]);
  });

  testWidgets('lets the phone sleep after 5 silent minutes',
      (tester) async {
    awake.videoIsPlaying();
    await tester.pump(const Duration(minutes: 5));
    expect(calls, [true, false]);
  });
}
