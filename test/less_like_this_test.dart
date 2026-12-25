import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/models/video_item.dart';
import 'package:usher_player/core/services/local_recommendation_service.dart';
import 'package:usher_player/core/services/word_families.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/router/player_router.dart';

VideoItem _video(String title, [int n = 0]) => VideoItem(
      id: 'v$n',
      title: title,
      channelName: 'Some Creator',
      source: VideoPlatform.youtube,
      originalUrl: 'https://www.youtube.com/watch?v=video$n',
    );

int _shown(DislikedFamilies families, String title) => [
      for (var i = 0; i < 1000; i++)
        if (!families.leavesOut(_video(title, i))) i,
    ].length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // A new empty folder per test, in place of the phone's storage.
  setUp(() async {
    final folder = await Directory.systemTemp.createTemp('usher_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => folder.path,
    );
    addTearDown(() => folder.delete(recursive: true));
  });

  const family = ['quantum', 'physics', 'black', 'holes'];

  test('one shared word does not lower a video, two do', () {
    final families = DislikedFamilies([family.join(' ')]);
    expect(_shown(families, 'Black bean soup'), 1000);
    expect(families.strengthForVideo(_video('A Black Hole explained')), 1);
    expect(families.strengthForVideo(_video('Quantum Physics today')), 1);
  });

  test('each tap shows the family a bit less, never zero', () {
    var last = 1000;
    for (var taps = 1; taps <= 5; taps++) {
      final shown = _shown(
        DislikedFamilies([family.join(' ')], strengthOf: (_) => taps),
        'Quantum Physics today',
      );
      expect(shown, lessThan(last));
      expect(shown, greaterThan(0));
      last = shown;
    }
  });

  test('a tap on a similar video lowers the same family further', () async {
    final library = LocalLibrary();
    final service = LocalRecommendationService(library: library);
    final first = _video('Quantum Physics and Black Holes');
    await library.dislikeFamily(service.extractWordFamilyForVideo(first));
    expect(library.dislikedTopics, ['quantum physics black holes']);
    expect(library.dislikeStrength(library.dislikedTopics.single), 1);

    final similar = _video('Quantum Physics Lecture', 2);
    await library.dislikeFamily(service.extractWordFamilyForVideo(similar));
    expect(library.dislikedTopics, hasLength(1));
    expect(library.dislikeStrength(library.dislikedTopics.single), 2);

    final other = _video('Black Bean Soup', 3);
    await library.dislikeFamily(service.extractWordFamilyForVideo(other));
    expect(library.dislikedTopics, hasLength(2));
  });

  test('a backup keeps the taps', () async {
    final library = LocalLibrary();
    await library.dislikeFamily(family);
    await library.dislikeFamily(family);
    final restored = LocalLibrary();
    await restored.importFromJsonString(
      library.exportToJsonString(),
      merge: false,
    );
    expect(restored.dislikeStrength(restored.dislikedTopics.single), 2);
  });

  test('liking the family again ends it; one shared word does not', () async {
    final library = LocalLibrary();
    await library.dislikeFamily(family);
    await library.boostTopics(['black', 'coffee']);
    expect(library.dislikedTopics, hasLength(1));
    await library.boostTopics(['quantum', 'physics']);
    expect(library.dislikedTopics, isEmpty);
  });

  test('disliking a family keeps a liked topic that shares one word', () async {
    final library = LocalLibrary();
    await library.boostTopics(['black', 'coffee']);
    await library.dislikeFamily(family);
    expect(library.boostedTopics, containsAll(['black', 'coffee']));
  });
}
