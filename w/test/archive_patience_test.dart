import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/services/archive_patience.dart';
import 'package:usher_player/ui/widgets/playback_restriction_overlay.dart';

void main() {
  test('only a refusal counts as blocked', () {
    expect([401, 403, 451].every(ArchivePatience.isRefusal), isTrue);
    expect([null, 200, 404, 500, 503].any(ArchivePatience.isRefusal), isFalse);
  });

  test('a slow or busy Archive is tried again, a missing film is not', () {
    for (final status in [null, 429, 500, 503]) {
      expect(ArchivePatience.isHopeless(status, failures: 20), isFalse);
    }
    expect(ArchivePatience.isHopeless(404, failures: 1), isTrue);
    expect(ArchivePatience.isHopeless(206, failures: 1), isFalse);
    expect(ArchivePatience.isHopeless(206, failures: 3), isTrue);
  });

  test('the film is asked for its first byte only', () async {
    final film = Uri.parse('https://archive.org/download/a/a.mp4');
    final status = await ArchivePatience.statusOf(
      film,
      client: MockClient((request) async {
        expect(request.headers['Range'], 'bytes=0-0');
        return http.Response('', 403);
      }),
    );
    expect(status, 403);
    expect(
      await ArchivePatience.statusOf(
        film,
        client: MockClient((_) async => throw http.ClientException('down')),
      ),
      isNull,
    );
  });

  test('knows Archive addresses and the page of a film', () {
    expect(
      ArchivePatience.isArchiveUrl('https://ia800.us.archive.org/1/a.mp4'),
      isTrue,
    );
    expect(
      ArchivePatience.isArchiveUrl('https://notarchive.org/a.mp4'),
      isFalse,
    );
    expect(
      ArchivePatience.pageFor('https://archive.org/download/some_film/a.mp4'),
      'https://archive.org/details/some_film',
    );
  });

  testWidgets('"Keep waiting" is offered only for a slow film', (tester) async {
    var waits = 0;
    var notices = 0;
    Widget overlay({VoidCallback? onKeepWaiting}) => MaterialApp(
          home: NotificationListener<PlaybackKeepWaitingNotification>(
            onNotification: (_) {
              notices++;
              return true;
            },
            child: SizedBox(
              width: 360,
              height: 203,
              child: PlaybackRestrictionOverlay(
                externalUrl: 'https://archive.org/details/a',
                title: ArchivePatience.tooSlowTitle,
                message: ArchivePatience.tooSlowMessage,
                onKeepWaiting: onKeepWaiting,
                onRetry: () {},
              ),
            ),
          ),
        );
    await tester.pumpWidget(overlay());
    expect(find.text('Keep waiting'), findsNothing);
    await tester.pumpWidget(overlay(onKeepWaiting: () => waits++));
    expect(find.text(ArchivePatience.tooSlowTitle), findsOneWidget);
    await tester.tap(find.text('Keep waiting'));
    expect([waits, notices], [1, 1]);
  });
}
