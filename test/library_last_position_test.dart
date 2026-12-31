import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/storage/library_last_position.dart';

/// An in-memory fake backing store for tests.
Map<String, int> _makeFakeStore() => <String, int>{};

LastPositionStore _storeWithBacking(Map<String, int> backing) =>
    LastPositionStore(
      read: () async => Map<String, int>.from(backing),
      write: (Map<String, int> all) async {
        backing.clear();
        backing.addAll(all);
      },
      clear: () async => backing.clear(),
    );

void main() {
  group('LastPositionStore', () {
    test('readPosition returns null for an unknown video', () async {
      final store = _storeWithBacking(_makeFakeStore());
      expect(await store.readPosition('https://youtube.com/watch?v=1'), isNull);
    });

    test('writePosition then readPosition round-trips', () async {
      final backing = <String, int>{};
      final store = _storeWithBacking(backing);
      await store.writePosition('https://youtube.com/watch?v=1', 42);
      expect(await store.readPosition('https://youtube.com/watch?v=1'), 42);
    });

    test('ignores empty url and non-positive seconds', () async {
      final backing = <String, int>{};
      final store = _storeWithBacking(backing);
      await store.writePosition('', 42);
      await store.writePosition('https://youtube.com/watch?v=1', 0);
      await store.writePosition('https://youtube.com/watch?v=1', -5);
      expect(backing, isEmpty);
    });

    test('saving again moves the video to the end (LRU)', () async {
      final backing = <String, int>{};
      final store = _storeWithBacking(backing);
      await store.writePosition('a', 1);
      await store.writePosition('b', 2);
      await store.writePosition('c', 3);
      // Re-saving 'a' moves it to the end.
      await store.writePosition('a', 10);
      expect(backing.keys.toList(), ['b', 'c', 'a']);
      expect(await store.readPosition('a'), 10);
      expect(await store.readPosition('b'), 2);
    });

    test('keeps at most 100 videos, evicting the oldest', () async {
      final backing = <String, int>{};
      final store = _storeWithBacking(backing);
      for (var i = 0; i < 101; i++) {
        await store.writePosition('v$i', i);
      }
      expect(backing.length, 100);
      expect(await store.readPosition('v0'), isNull); // oldest evicted
      expect(await store.readPosition('v100'), 100);
    });

    test('erasePosition removes one video', () async {
      final backing = <String, int>{'a': 1, 'b': 2};
      final store = _storeWithBacking(backing);
      await store.erasePosition('a');
      expect(await store.readPosition('a'), isNull);
      expect(await store.readPosition('b'), 2);
    });

    test('clearAll removes every saved position', () async {
      final backing = <String, int>{'a': 1, 'b': 2};
      final store = _storeWithBacking(backing);
      await store.clearAll();
      expect(backing, isEmpty);
      expect(await store.readPosition('a'), isNull);
    });
  });
}
