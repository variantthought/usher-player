import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/embed_captions.dart';

String _list(List<List<String>> tracks) => jsonEncode({
      'id': (jsonDecode(PeerTubeEmbedCaptions.listRequest()) as Map)['id'],
      'result': [
        for (final t in tracks) {'id': t[0], 'mode': t[1]},
      ],
    });

void main() {
  test('PeerTube: captions off asks for a track that does not exist', () {
    final off =
        jsonDecode(PeerTubeEmbedCaptions.selectRequest(null)) as Map;
    expect(off['method'], 'peertube::setCaption');
    expect(off['params'], 'usher-off');
  });

  test('PeerTube: both greetings are answered, other messages are not', () {
    expect(
      PeerTubeEmbedCaptions.handshakeReply(
          '{"method":"peertube::__ready","params":"ping"}'),
      contains('pong'),
    );
    expect(
      PeerTubeEmbedCaptions.handshakeReply(
          '{"method":"peertube::__ready","params":{"type":"publish-request","publish":[]}}'),
      contains('publish-reply'),
    );
    expect(PeerTubeEmbedCaptions.handshakeReply('not json'), isNull);
    expect(PeerTubeEmbedCaptions.isReady('{"method":"peertube::ready"}'), isTrue);
  });

  test('PeerTube: picks the wanted language, else the first track', () {
    const off = 'disabled';
    expect(
      PeerTubeEmbedCaptions.trackToShow(
          _list([['en', off], ['fr', off]]), 'fr'),
      'fr',
    );
    expect(
      PeerTubeEmbedCaptions.trackToShow(
          _list([['en', off], ['zh-Hans', off]]), 'zh'),
      'zh-Hans',
    );
    expect(
      PeerTubeEmbedCaptions.trackToShow(_list([['es', off]]), 'fr'),
      'es',
    );
    expect(
      PeerTubeEmbedCaptions.trackToShow(
          _list([['en', 'showing'], ['fr', off]]), 'fr'),
      isNull,
    );
    expect(PeerTubeEmbedCaptions.trackToShow(_list([]), 'fr'), isNull);
    expect(PeerTubeEmbedCaptions.trackToShow('{"id":1}', 'fr'), isNull);
  });
}
