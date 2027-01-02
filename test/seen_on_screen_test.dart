import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/ui/widgets/seen_on_screen.dart';

void main() {
  late Set<int> entered;
  late Set<int> stopped;
  late Set<int> flown;
  late bool isActive;

  Future<void> show(WidgetTester tester, {double cardHeight = 300}) async {
    entered = {};
    stopped = {};
    flown = {};
    isActive = true;
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: ListView.builder(
        itemCount: 40,
        itemBuilder: (_, i) => SeenOnScreen(
          key: ValueKey(i),
          isActive: () => isActive,
          onEnter: () => entered.add(i),
          onLeave: ({required hasStopped}) =>
              (hasStopped ? stopped : flown).add(i),
          child: SizedBox(height: cardHeight, child: Text('$i')),
        ),
      ),
    ));
  }

  Future<void> scroll(WidgetTester tester, double by) async {
    await tester.timedDrag(
      find.byType(ListView),
      Offset(0, -by),
      const Duration(milliseconds: 400),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('stopped on for 2 seconds, then gone on: passed by',
      (tester) async {
    await show(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(entered, {0, 1}, reason: 'not the card built below the screen');
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(stopped, isEmpty, reason: 'he still looks at them');
    await scroll(tester, 900);
    expect(stopped, containsAll([0, 1]));
  });

  testWidgets('a fast scroll: every card only flew by, none is missed',
      (tester) async {
    await show(tester);
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 4; i++) {
      await scroll(tester, 500);
    }
    expect(stopped, isEmpty);
    expect(flown, containsAll([0, 1, 2, 3]));
  });

  testWidgets('another tab in front: nothing is seen', (tester) async {
    await show(tester);
    isActive = false;
    await tester.pump(const Duration(seconds: 3));
    expect(entered, isEmpty);
  });

  testWidgets('a card taller than twice the screen can still be seen',
      (tester) async {
    await show(tester, cardHeight: 1500);
    await tester.pump(const Duration(milliseconds: 300));
    expect(entered, {0});
  });
}
