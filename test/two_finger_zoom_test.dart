import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/ui/widgets/two_finger_zoom.dart';

void main() {
  late ScrollController controller;
  late List<int> opened;
  late int scrolls;

  Future<void> show(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    controller = ScrollController();
    addTearDown(controller.dispose);
    opened = [];
    scrolls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NotificationListener<UserScrollNotification>(
          onNotification: (_) {
            scrolls++;
            return false;
          },
          child: TwoFingerZoom(
            controller: controller,
            child: ListView.builder(
              controller: controller,
              itemCount: 24,
              itemBuilder: (_, i) => InkWell(
                onTap: () => opened.add(i),
                child: SizedBox(height: 300, child: Text('card $i')),
              ),
            ),
          ),
        ),
      ),
    ));
  }

  double widthOf(WidgetTester tester) =>
      tester.getRect(find.byType(InkWell).first).width;

  /// Two fingers around [middle], from [from] to [to] apart.
  Future<void> pinch(WidgetTester tester, Offset middle, double from,
      double to) async {
    final a = await tester.startGesture(middle - Offset(from / 2, 0));
    final b = await tester.startGesture(middle + Offset(from / 2, 0));
    for (var i = 1; i <= 10; i++) {
      final half = (from + (to - from) * i / 10) / 2;
      await a.moveTo(middle - Offset(half, 0));
      await b.moveTo(middle + Offset(half, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
  }

  testWidgets('two fingers enlarge the cards, around the fingers, and open none',
      (tester) async {
    await show(tester);
    controller.jumpTo(1500);
    await tester.pump();
    // Card 6 starts at 1800, so 300 down the screen.
    await pinch(tester, const Offset(200, 300), 100, 200);
    expect(widthOf(tester), closeTo(800, 1));
    final card = tester.getRect(find.ancestor(
        of: find.text('card 6'), matching: find.byType(InkWell)));
    expect(card.top, closeTo(300, 1));
    expect(card.left, closeTo(-200, 1));
    expect(opened, isEmpty);
    expect(scrolls, 0, reason: 'a pinch is not a scroll past the cards');
  });

  testWidgets('enlarged: one finger moves to the side, and never past the edge',
      (tester) async {
    await show(tester);
    await pinch(tester, const Offset(200, 300), 100, 200);
    await tester.dragFrom(const Offset(300, 300), const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(InkWell).first).right, closeTo(400, 1));
    await tester.dragFrom(const Offset(100, 300), const Offset(2000, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(InkWell).first).left, closeTo(0, 1));
    expect(opened, isEmpty);
  });

  testWidgets('enlarged: one finger still scrolls, to the very last card, and '
      'a tap still opens the right one', (tester) async {
    await show(tester);
    await pinch(tester, const Offset(200, 300), 100, 300);
    final before = controller.offset;
    await tester.dragFrom(const Offset(200, 500), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(before));
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    final last = tester.getRect(find.ancestor(
        of: find.text('card 23'), matching: find.byType(InkWell)));
    expect(last.bottom, closeTo(800, 1));
    await tester.tapAt(const Offset(200, 700));
    await tester.pumpAndSettle();
    expect(opened, [23]);
  });

  testWidgets('pinching back gives the normal size, never smaller',
      (tester) async {
    await show(tester);
    await pinch(tester, const Offset(200, 300), 100, 200);
    await pinch(tester, const Offset(200, 300), 300, 60);
    final card = tester.getRect(find.byType(InkWell).first);
    expect(card.width, 400);
    expect(card.left, 0);
    await tester.dragFrom(const Offset(300, 300), const Offset(-200, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(InkWell).first).left, 0);
  });

  testWidgets('a pinch that starts during a scroll takes over', (tester) async {
    await show(tester);
    controller.jumpTo(1500);
    await tester.pump();
    final a = await tester.startGesture(const Offset(150, 400));
    await a.moveBy(const Offset(0, -40));
    await a.moveBy(const Offset(0, -40));
    await tester.pump();
    final b = await tester.startGesture(const Offset(250, 320));
    await b.moveBy(const Offset(100, 0));
    await tester.pump();
    final offset = controller.offset;
    expect(widthOf(tester), greaterThan(700));
    await b.up();
    await a.moveBy(const Offset(0, -100));
    await tester.pump();
    expect(controller.offset, closeTo(offset, 1));
    await a.up();
    await tester.pumpAndSettle();
    // And the next finger scrolls as always.
    await tester.dragFrom(const Offset(200, 500), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(offset));
    expect(opened, isEmpty);
  });

  testWidgets('normal size: one finger scrolls and a tap opens, as before',
      (tester) async {
    await show(tester);
    await tester.tapAt(const Offset(200, 100));
    await tester.pumpAndSettle();
    expect(opened, [0]);
    await tester.dragFrom(const Offset(200, 600), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(200));
  });
}
