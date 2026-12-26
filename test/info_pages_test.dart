import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/info_texts.dart';
import 'package:usher_player/core/services/share_link.dart';
import 'package:usher_player/ui/screens/info_screen.dart';
import 'package:usher_player/ui/widgets/info_button.dart';

void main() {
  test('addresses open their page, and sharing leaves the page out', () {
    final help = Uri.parse('https://usherplayer.com/app/help/');
    expect(InfoPage.fromAddress(help), InfoPage.help);
    expect(
      InfoPage.fromAddress(Uri.parse('https://a.io/app/pro-con')),
      InfoPage.proCon,
    );
    expect(InfoPage.fromAddress(Uri.parse('https://a.io/app/')), isNull);
    expect(
      ShareLink.forVideo('https://youtu.be/arj7oStGLkU', webApp: help),
      startsWith('https://usherplayer.com/app/?watch='),
    );
  });

  test('every bold mark is closed', () {
    for (final page in InfoPage.values) {
      for (final s in page.sections) {
        for (final line in [...s.lines, ...s.pros, ...s.cons, ...s.after]) {
          expect('**'.allMatches(line).length.isEven, isTrue, reason: line);
        }
      }
    }
  });

  for (final width in const [320.0, 1000.0]) {
    testWidgets('all pages fit a screen $width wide', (tester) async {
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final page in InfoPage.values) {
        await tester.pumpWidget(MaterialApp(home: InfoScreen(page: page)));
        expect(tester.takeException(), isNull);
        expect(find.text(page.sections.first.title), findsOneWidget);
      }
    });
  }

  testWidgets('the phone menu has two pages, the web menu three',
      (tester) async {
    for (final onWeb in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(actions: [InfoButton(onWeb: onWeb)]),
          ),
        ),
      );
      await tester.tap(find.byType(InfoButton));
      await tester.pumpAndSettle();
      expect(find.text('Pro and Con'), findsOneWidget);
      expect(
        find.text('Get the Android app'),
        onWeb ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text('Help'));
      await tester.pumpAndSettle();
      expect(find.text('What Usher is'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('What Usher is'), findsNothing);
    }
  });
}
