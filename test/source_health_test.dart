import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/services/source_health.dart';
import 'package:usher_player/providers/odysee_provider.dart';

void main() {
  test('one answer outweighs a failed request, and a new load starts fresh',
      () {
    final health = SourceHealth()..beginLoad();
    health.failed('youtube', 'too slow');
    health.answered('youtube');
    health.failed('odysee', 'refused (403)');
    expect(health.failures, {'odysee': 'refused (403)'});

    // Not asked again yet: still the last known state.
    health.beginLoad();
    expect(health.failures, {'odysee': 'refused (403)'});
    health.answered('odysee');
    expect(health.failures, isEmpty);
  });

  Future<(SourceHealth, List<Map<String, dynamic>>)> ask(
    Future<http.Response> Function() answer, {
    bool hold = false,
  }) async {
    final health = SourceHealth()..beginLoad();
    final asked = <Map<String, dynamic>>[];
    final provider = OdyseeProvider(
      health: health,
      httpClient: MockClient((r) {
        asked.add(
          (jsonDecode(r.body) as Map<String, dynamic>)['params']
              as Map<String, dynamic>,
        );
        return answer();
      }),
    );
    expect(
      await provider.searchVideos('', holdNewUploads: hold),
      isEmpty,
    );
    return (health, asked);
  }

  test('Odysee failures are told apart from an empty answer', () async {
    final (refused, _) = await ask(() async => http.Response('', 403));
    expect(refused.failures, {'odysee': 'refused (403)'});
    final (slow, _) = await ask(() => throw TimeoutException('slow'));
    expect(slow.failures, {'odysee': 'too slow'});
    final (empty, _) = await ask(
      () async => http.Response('{"result":{"items":[]}}', 200),
    );
    expect(empty.failures, isEmpty);
    expect(empty.hasAnswered('odysee'), isTrue);
  });

  test('the Feed asks Odysee only for videos at least an hour old', () async {
    Future<http.Response> none() async =>
        http.Response('{"result":{"items":[]}}', 200);
    final (_, held) = await ask(none, hold: true);
    final limit = int.parse((held.single['release_time'] as String).substring(1));
    final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - limit;
    expect(age, inInclusiveRange(3600, 3661));
    final (_, typed) = await ask(none);
    expect(typed.single.containsKey('release_time'), isFalse);
  });
}
