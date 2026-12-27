import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';

VideoItem _video(String id) => VideoItem(
      id: id,
      title: 'Video $id',
      channelName: 'Channel',
      source: VideoPlatform.youtube,
      originalUrl: 'https://www.youtube.com/watch?v=$id',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a video tried and left is hidden, marked, and not a taste', () async {
    final library = LocalLibrary();
    await library.init();
    final video = _video('aaaaaaaaaaa');
    try {
      await library.recordNotFinished(video);
    } catch (_) {
      // No storage in tests; the library keeps it in memory.
    }
    expect(library.watchedKeys, contains('youtube:aaaaaaaaaaa'));
    expect(library.history, isEmpty);
    expect(library.isNotFinished(video), isTrue);
    expect(library.historyWithNotFinished, [video]);

    try {
      await library.recordWatch(video);
    } catch (_) {}
    expect(library.isNotFinished(video), isFalse);
    expect(library.historyWithNotFinished, [video]);
    expect(library.wasWatchedToday(video), isTrue);
    expect(
      library.wasWatchedToday(
        video,
        now: DateTime.now().add(const Duration(hours: 25)),
      ),
      isFalse,
    );
  });
}
