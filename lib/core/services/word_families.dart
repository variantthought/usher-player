import '../models/video_item.dart';

/// Subject words that belong together ("quantum physics"), saved as one
/// space-separated topic. A text belongs to a family when it holds at least two
/// of its words, so one shared word alone never counts. Only a family made of a
/// single word is matched by that word.
class WordFamily {
  final Set<String> words;

  /// How many times the user tapped "Less Like This" on this family.
  final int strength;

  WordFamily(String topic, {this.strength = 1}) : words = wordsOf(topic);

  static Set<String> wordsOf(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r"['’]s\b"), '')
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((w) => w.length >= 2)
      .map(_singular)
      .toSet();

  static String _singular(String word) =>
      word.length > 3 && word.endsWith('s') && !word.endsWith('ss')
          ? word.substring(0, word.length - 1)
          : word;

  bool matches(Set<String> textWords) {
    if (words.isEmpty) return false;
    final needed = words.length == 1 ? 1 : 2;
    return words.where(textWords.contains).length >= needed;
  }
}

/// The families the user wants to see less often.
class DislikedFamilies {
  /// Percent of a family's videos that stay in the Feed after 1, 2, 3... taps.
  /// It never reaches 0: only Block Channel removes something completely.
  static const List<int> _keepPercents = [60, 40, 25, 15, 10];
  static const int maxStrength = 5;

  final List<WordFamily> _families;

  DislikedFamilies(
    Iterable<String> topics, {
    int Function(String topic)? strengthOf,
  }) : _families = [
          for (final topic in topics)
            WordFamily(topic, strength: strengthOf?.call(topic) ?? 1),
        ];

  /// Taps on the strongest family that [text] belongs to, or 0 for none.
  int strengthFor(String text) {
    if (_families.isEmpty) return 0;
    final words = WordFamily.wordsOf(text);
    var strongest = 0;
    for (final family in _families) {
      if (family.strength > strongest && family.matches(words)) {
        strongest = family.strength;
      }
    }
    return strongest;
  }

  int strengthForVideo(VideoItem item) =>
      strengthFor('${item.title} ${item.tags.join(' ')}');

  /// How often, in percent, [text] may still come up. 100 when not disliked.
  int keepPercentFor(String text) => _keepPercent(strengthFor(text));

  /// Whether [item] is one of the family's videos left out of the Feed. The
  /// answer stays the same for a video until the user taps again.
  bool leavesOut(VideoItem item) {
    final strength = strengthForVideo(item);
    if (strength == 0) return false;
    var hash = 7;
    for (final unit in item.originalUrl.trim().codeUnits) {
      hash = (hash * 31 + unit) % 1000003;
    }
    return hash % 100 >= _keepPercent(strength);
  }

  static int _keepPercent(int strength) => strength <= 0
      ? 100
      : _keepPercents[strength.clamp(1, _keepPercents.length) - 1];
}
