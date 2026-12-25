import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/caption_language.dart';
import 'package:usher_player/core/storage/local_library.dart';

void main() {
  test('captions are on and follow the device language by default', () {
    final library = LocalLibrary();
    final saved =
        jsonDecode(library.exportToJsonString()) as Map<String, dynamic>;
    expect(library.captionLanguageOverride, isNull);
    expect(saved['autoCaptionsEnabled'], isTrue);
    expect(saved.containsKey('captionLanguageOverride'), isTrue);
    expect(saved['captionLanguageOverride'], isNull);
  });

  test('the CC choice for YouTube is kept apart in the backup', () async {
    final library = LocalLibrary();
    library.exportToJsonString();
    expect(library.captionsEnabledFor(youTube: true), isTrue);
    expect(library.captionsEnabledFor(youTube: false), isTrue);
    final saved =
        jsonDecode(library.exportToJsonString()) as Map<String, dynamic>;
    expect(saved['youTubeCaptionsEnabled'], isTrue);
  });

  test('resolveCaptionLanguage uses the override and falls back to en', () {
    expect(resolveCaptionLanguage('fr'), 'fr');
    expect(resolveCaptionLanguage('pt-BR'), 'pt');
    expect(resolveCaptionLanguage('und'), 'en');
    expect(resolveCaptionLanguage(''), 'en');
  });

  testWidgets('resolveCaptionLanguage reads the device language',
      (tester) async {
    tester.platformDispatcher.localeTestValue = const Locale('de', 'DE');
    addTearDown(tester.platformDispatcher.clearLocaleTestValue);
    expect(resolveCaptionLanguage(), 'de');
  });

  test('normalizeCaptionLanguage rejects unusable codes', () {
    expect(normalizeCaptionLanguage(null), isNull);
    expect(normalizeCaptionLanguage('null&x=1'), isNull);
    expect(normalizeCaptionLanguage(' FR '), 'fr');
  });
}
