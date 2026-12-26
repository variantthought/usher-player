import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/screen_awake.dart';
import 'package:usher_player/core/services/share_link.dart';

void main() {
  test('a shared link leads back to the exact video', () {
    const videos = [
      'https://www.youtube.com/watch?v=arj7oStGLkU&t=60s',
      'https://framatube.org/w/kkGMgK9ZtnKfYAgnEtQxbv',
      'https://archive.org/details/his_girl_friday',
      'https://odysee.com/@Some:1/a-video:2',
    ];
    for (final video in videos) {
      final link = ShareLink.forVideo(video);
      expect(link, startsWith('${ShareLink.webAppUrl}?watch='));
      expect(ShareLink.videoIn(Uri.parse(link)), video);
    }
  });

  test('the link uses the address Usher Web runs at', () {
    final link = ShareLink.forVideo(
      'https://youtu.be/arj7oStGLkU',
      webApp: Uri.parse('https://usherplayer.com/?watch=old&x=1#/'),
    );
    expect(link, startsWith('https://usherplayer.com/?watch=https'));
    expect(link, isNot(contains('old')));
  });

  test('other addresses are not taken for a shared video', () {
    for (final address in [
      ShareLink.webAppUrl,
      '${ShareLink.webAppUrl}?watch=',
      '${ShareLink.webAppUrl}?watch=javascript:alert(1)',
      '${ShareLink.webAppUrl}?watch=https://example.com/login',
      'https://www.youtube.com/watch?v=arj7oStGLkU',
    ]) {
      expect(ShareLink.videoIn(Uri.parse(address)), isNull, reason: address);
    }
  });

  test('the screen stays on while playing and may sleep after a pause', () {
    fakeAsync((async) {
      final calls = <bool>[];
      final awake = ScreenAwake(setKeepScreenOn: (on) async => calls.add(on));
      for (var i = 0; i < 120; i++) {
        awake.videoIsPlaying();
        async.elapse(const Duration(seconds: 1));
      }
      expect(calls, [true]);
      async.elapse(const Duration(seconds: 31));
      expect(calls, [true, false]);
      awake.videoIsPlaying();
      awake.release();
      expect(calls, [true, false, true, false]);
      async.elapse(const Duration(minutes: 1));
      expect(calls.length, 4);
    });
  });
}
