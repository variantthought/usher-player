import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/feed_return.dart';

void main() {
  group('FeedReturn', () {
    late FeedReturn feedReturn;
    late DateTime now;

    setUp(() {
      feedReturn = FeedReturn();
      now = DateTime.now();
    });

    test('back after 29 minutes: false; after 30 minutes: true', () {
      // Feed is away from the start
      feedReturn.tabVisible = false;
      feedReturn.pageVisible = false;
      feedReturn.update(now: now);

      // Still away after 29 minutes: not yet time to reload
      feedReturn.tabVisible = false;
      feedReturn.pageVisible = false;
      expect(
        feedReturn.update(now: now.add(const Duration(minutes: 29))),
        isFalse,
      );

      // Come back after 30 minutes away: true
      feedReturn.tabVisible = true;
      feedReturn.pageVisible = true;
      expect(
        feedReturn.update(now: now.add(const Duration(minutes: 30))),
        isTrue,
      );
    });

    test('true only once for each return', () {
      feedReturn.tabVisible = false;
      feedReturn.pageVisible = false;
      feedReturn.update(now: now);

      // Come back after 30 minutes: true
      feedReturn.tabVisible = true;
      feedReturn.pageVisible = true;
      expect(
        feedReturn.update(now: now.add(const Duration(minutes: 30))),
        isTrue,
      );

      // Still back: false
      expect(feedReturn.update(now: now.add(const Duration(minutes: 31))),
          isFalse);

      // Go away again for 31 minutes
      feedReturn.tabVisible = false;
      feedReturn.pageVisible = false;
      feedReturn.update(now: now.add(const Duration(minutes: 31)));

      // Come back after 30 minutes: true again
      feedReturn.tabVisible = true;
      feedReturn.pageVisible = true;
      expect(
        feedReturn.update(now: now.add(const Duration(minutes: 61))),
        isTrue,
      );
    });

    test('tab hidden, then page hidden, page back but tab hidden: false; tab back: true', () {
      // Tab hidden first (away starts)
      feedReturn.tabVisible = false;
      feedReturn.pageVisible = true;
      feedReturn.update(now: now);

      // Page hidden later (away continues from tab-hidden time)
      feedReturn.pageVisible = false;
      feedReturn.update(now: now.add(const Duration(minutes: 10)));

      // Page back but tab still hidden: still away, false
      feedReturn.pageVisible = true;
      expect(
        feedReturn.update(now: now.add(const Duration(minutes: 25))),
        isFalse,
      );

      // Tab comes back: true, counted from first moment away (tab hidden)
      feedReturn.tabVisible = true;
      expect(
        feedReturn.update(now: now.add(const Duration(minutes: 30))),
        isTrue,
      );
    });

    test('feed always on screen for 2 hours: false', () {
      feedReturn.tabVisible = true;
      feedReturn.pageVisible = true;

      // Never away: always false
      expect(
        feedReturn.update(now: now.add(const Duration(hours: 2))),
        isFalse,
      );
    });

    test('feed hidden from start, opened after 30 minutes: true', () {
      // Feed hidden from the start (opened on Player tab)
      feedReturn.tabVisible = false;
      feedReturn.pageVisible = false;
      feedReturn.update(now: now);

      // Opened after 30 minutes: true
      feedReturn.tabVisible = true;
      feedReturn.pageVisible = true;
      expect(
        feedReturn.update(now: now.add(const Duration(minutes: 30))),
        isTrue,
      );
    });
  });
}
