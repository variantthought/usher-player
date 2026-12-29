import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:usher_player/core/storage/local_library.dart';
import 'package:usher_player/providers/odysee_provider.dart';

void main() {
  Future<List<Map<String, String>>> headersSent({required bool onWeb}) async {
    final sent = <Map<String, String>>[];
    final provider = OdyseeProvider(
      onWeb: onWeb,
      httpClient: MockClient((request) async {
        sent.add({
          for (final e in request.headers.entries) e.key.toLowerCase(): e.value,
        });
        return http.Response('{"result": {"items": []}}', 200);
      }),
    );
    await provider.fetchPopular();
    await provider.fetchLatestForChannel('@channel');
    await provider.resolveVideo(claimName: 'video', claimId: 'a');
    return sent;
  }

  test('on the web, no request needs the permission of Odysee', () async {
    final sent = await headersSent(onWeb: true);
    // Popular, channel, resolve and its fallback.
    expect(sent.length, 4);
    for (final headers in sent) {
      expect(headers.keys.toSet(), {'content-type', 'accept'});
      expect(headers['content-type'], startsWith('text/plain'));
    }
  });

  test('the phone still sends JSON', () async {
    for (final headers in await headersSent(onWeb: false)) {
      expect(headers['content-type'], startsWith('application/json'));
      expect(headers.containsKey('user-agent'), isTrue);
    }
  });

  group('saved Odysee switch', () {
    bool? odysee(bool saved, Object? version, {required bool onWeb}) =>
        LocalLibrary.savedProviders(
          {'odysee': saved, 'youtube': false},
          {if (version != null) 'schemaVersion': version},
          onWeb: onWeb,
        )['odysee'];

    test('an old "off" on the web was not a choice', () {
      expect(odysee(false, 4, onWeb: true), isTrue);
      expect(odysee(false, null, onWeb: true), isTrue);
    });

    test('a later "off" is kept, also by later versions', () {
      expect(odysee(false, 5, onWeb: true), isFalse);
      expect(odysee(false, 6, onWeb: true), isFalse);
    });

    test('the phone keeps what was saved', () {
      expect(odysee(false, 4, onWeb: false), isFalse);
      expect(odysee(true, 4, onWeb: false), isTrue);
    });

    test('the other sources are not changed', () {
      expect(
        LocalLibrary.savedProviders(
          {'youtube': false, 'twitch': true, 'unknown': true},
          {'schemaVersion': 4},
          onWeb: true,
        ),
        {'youtube': false, 'twitch': true},
      );
    });
  });
}
