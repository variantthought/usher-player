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
      feedReturn.setVisible(tab: false, page: false, now: now);

      // Still away after 29 minutes: not yet time to reload
      expect(
        feedReturn.setVisible(tab: false, page: false, now: now.add(const Duration(minutes: 29))),
        isFalse,
      );

      // Come back after 30 minutes away: true
      expect(
        feedReturn.setVisible(tab: true, page: true, now: now.add(const Duration(minutes: 30))),
        isTrue,
      );
    });

    test('true only once for each return', () {
      feedReturn.setVisible(tab: false, page: false, now: now);

      // Come back after 30 minutes: true
      expect(
        feedReturn.setVisible(tab: true, page: true, now: now.add(const Duration(minutes: 30))),
        isTrue,
      );

      // Still back: false
      expect(
        feedReturn.setVisible(tab: true, page: true, now: now),
        isFalse,
      );

      // Go away again
      feedReturn.setVisible(tab: false, page: false, now: now.add(const Duration(minutes: 1)));

      // Come back after 30 minutes: true again
      expect(
        feedReturn.setVisible(tab: true, page: true, now: now.add(const Duration(minutes: 31))),
        isTrue,
      );
    });

    test('tab hidden, then page hidden, page back but tab hidden: false; tab back: true', () {
      // Tab hidden first
      feedReturn.setVisible(tab: false, page: true, now: now);

      // Page hidden later
      feedReturn.setVisible(tab: false, page: false, now: now.add(const Duration(minutes: 10)));

      // Page back but tab still hidden: still away, false
      expect(
        feedReturn.setVisible(tab: false, page: true, now: now.add(const Duration(minutes: 25))),
        isFalse,
      );

      // Tab comes back: true, counted from first moment away (tab hidden)
      expect(
        feedReturn.setVisible(tab: true, page: true, now: now.add(const Duration(minutes: 30))),
        isTrue,
      );
    });

    test('feed always on screen for 2 hours: false', () {
      feedReturn.setVisible(tab: true, page: true, now: now);

      // Never away: always false
      expect(
        feedReturn.setVisible(tab: true, page: true, now: now.add(const Duration(hours: 2))),
        isFalse,
      );
    });

    test('feed hidden from start, opened after 30 minutes: true', () {
      // Feed hidden from the start (opened on Player tab)
      feedReturn.setVisible(tab: false, page: false, now: now);

      // Opened after 30 minutes: true
      expect(
        feedReturn.setVisible(tab: true, page: true, now: now.add(const Duration(minutes: 30))),
        isTrue,
      );
    });
  });
}
