import 'dart:io';
import 'package:flutter/services.dart';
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

  setUp(() {
    final folder = Directory.systemTemp.createTempSync('usher_test');
    addTearDown(() => folder.deleteSync(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
  });

  final a = _video('aaaaaaaaaaa');
  final b = _video('bbbbbbbbbbb');
  final keys = LocalLibrary.identityKeys(a);
  List<VideoItem> feed(LocalLibrary library) =>
      [a, b].where((v) => !library.isHiddenInFeed(v)).toList();

  test('leaves the Feed today, also after a restart, and comes back tomorrow',
      () async {
    final library = LocalLibrary();
    await library.hideForToday(keys);
    expect(feed(library), [b]);

    final reopened = LocalLibrary();
    await reopened.init();
    expect(feed(reopened), [b]);
    reopened.clock = () => DateTime.now().add(const Duration(days: 1));
    expect(feed(reopened), [a, b]);
  });

  test('tastes do not change, and Undo brings it back', () async {
    final library = LocalLibrary();
    await library.hideForToday(keys);
    expect(library.dislikedTopics, isEmpty);
    expect(library.blockedChannels, isEmpty);
    expect(library.exportToJsonString(), isNot(contains('feedRecords')));
    await library.undoHideForToday(keys);
    expect(feed(library), [a, b]);
  });
}
