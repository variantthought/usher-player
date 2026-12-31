import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/ai_content_detector.dart';
import 'package:usher_player/ui/widgets/ai_reason.dart';

void main() {
  Future<void> tap(WidgetTester tester, String reason) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showAiReason(context, reason),
          child: const Text('label'),
        ),
      ),
    ));
    await tester.tap(find.text('label'));
    await tester.pumpAndSettle();
  }

  testWidgets('a guess says that it is one', (tester) async {
    await tap(tester, 'Found in its title: “made with AI”.');
    expect(find.text('Possible AI content'), findsOneWidget);
    expect(find.textContaining('made with AI'), findsOneWidget);
    expect(find.textContaining('a guess, not proof'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Possible AI content'), findsNothing);
  });

  testWidgets("the creator's own word is not a guess", (tester) async {
    await tap(tester, AiContentDetector.declaredReason);
    expect(find.textContaining('The creator told the site'), findsOneWidget);
    expect(find.textContaining('a guess'), findsNothing);
  });
}
