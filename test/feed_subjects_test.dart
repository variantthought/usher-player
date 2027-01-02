import 'package:flutter_test/flutter_test.dart';
import 'package:usher_player/core/services/feed_reason.dart';
import 'package:usher_player/core/services/feed_subjects.dart';

String _find(
  String title, {
  String channel = '',
  List<String> tags = const [],
  Set<String> repeated = const {},
  String language = 'en',
}) =>
    SubjectFinder.find(
      title,
      channel: channel,
      tags: tags,
      repeated: repeated,
      language: language,
    ).join(' ');

void main() {
  test('2 or 3 words that stand together, never 1', () {
    expect(_find('How to build a red car'), 'red car');
    expect(_find("Trump's tariffs explained", channel: 'Vox'), 'trump tariffs');
    expect(_find('Dr Doom: The Movie That Changed Marvel'), 'dr doom');
    expect(_find('Jazz'), '');
  });

  test('a date, an episode or the name of the show is no subject', () {
    expect(
      _find('PBS News Hour full episode, Dec. 30, 2026', channel: 'PBS NewsHour'),
      '',
    );
    expect(_find('Journal de 20 heures du 30 décembre', language: 'fr'), '');
    expect(_find('Top 10 Funny Moments of 2026'), '');
    expect(
      _find('Morning Joe: Ukraine peace talks', repeated: {'morning', 'joe'}),
      'ukraine peace',
    );
  });

  test('a number that is a name stays', () {
    expect(_find('Boeing 747: why it was so good'), 'boeing 747');
    expect(_find('Apollo 11: the full story'), 'apollo 11');
    expect(_find('Lakers vs Celtics Highlights | January 2, 2027'),
        'lakers celtics');
  });

  test('the name of the channel stays when nothing else is left', () {
    expect(_find('Wooden Boats', channel: 'Wooden Boats'), 'wooden boats');
  });

  test('French, with its accents and apostrophes', () {
    expect(
      _find("L'histoire de la tour Eiffel expliquée", language: 'fr'),
      'tour eiffel',
    );
    expect(_find("Les secrets de l'océan Atlantique | ARTE", channel: 'ARTE'),
        'océan atlantique');
  });

  test('no list for the language: no subject rather than a wrong one', () {
    expect(_find('Jak zbudować dom w 30 dni'), '');
    expect(_find('科学 ドキュメンタリー'), '');
  });

  test('3 words first, then 2 of the same 3', () {
    final topic = FeedTopic(['iphone', '17', 'pro'], InterestTier.bookmark);
    expect(topic.queries, ['iphone 17 pro', 'iphone 17']);
    expect(FeedTopic(['red', 'car'], InterestTier.boosted).queries, ['red car']);
  });

  test('a score is not a name', () {
    expect(_find('Al Ahli 1 - 3 Al Nassr All Goals'), isNot(contains('1')));
  });

  test('the title tells another language', () {
    const own = ['en'];
    expect(SubjectFinder.isOther('The war and the peace', own), isFalse);
    expect(SubjectFinder.isOther('Hannah Montana', own), isFalse);
    expect(
      SubjectFinder.isOther("Faut-il craindre les ingérences de l'été ?", own),
      isTrue,
    );
    expect(
      SubjectFinder.isOther('Les secrets de la tour', ['en', 'fr']),
      isFalse,
    );
  });

  test('words far apart in a text are not a subject', () {
    final words = SubjectFinder.keysOf('electric bike');
    expect(
      SubjectFinder.holdsTogether('I ride my electric mountain bike', words),
      isTrue,
    );
    expect(
      SubjectFinder.holdsTogether(
        'electric guitars are loud and my brother has a bike',
        words,
      ),
      isFalse,
    );
  });
}
