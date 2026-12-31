import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/ui/widgets/seen_on_screen.dart';

void main() {
  late Set<int> seen;
  late bool isActive;

  Future<void> show(WidgetTester tester, {double cardHeight = 300}) async {
    seen = {};
    isActive = true;
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: ListView.builder(
        itemCount: 20,
        itemBuilder: (_, i) => SeenOnScreen(
          key: ValueKey(i),
          isActive: () => isActive,
          onSeen: () => seen.add(i),
          child: SizedBox(height: cardHeight, child: Text('$i')),
        ),
      ),
    ));
  }

  testWidgets('only the cards on the screen, after a second', (tester) async {
    await show(tester);
    await tester.pump(const Duration(milliseconds: 900));
    expect(seen, isEmpty);
    await tester.pump(const Duration(milliseconds: 600));
    // The list has also built card 2, just below the screen.
    expect(find.text('2', skipOffstage: false), findsOneWidget);
    expect(seen, {0, 1});
  });

  testWidgets('a fast scroll does not count', (tester) async {
    await show(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 300));
    expect(seen, isEmpty);
  });

  testWidgets('another tab in front: nothing is seen', (tester) async {
    await show(tester);
    isActive = false;
    await tester.pump(const Duration(seconds: 3));
    expect(seen, isEmpty);
  });

  testWidgets('a card taller than twice the screen can still be seen',
      (tester) async {
    await show(tester, cardHeight: 1500);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(seen, {0});
  });
}
