import '../models/video_item.dart';
import 'word_families.dart';

/// Where a subject stands in the Feed, after the ★ Favorite channels.
enum InterestTier { bookmark, boosted, history }

/// One subject the user cares about, with the searches that find it.
class FeedSubject {
  final Set<String> words;
  InterestTier tier;

  /// Known from one watched video only, which is a hint and not yet a taste.
  bool isHint;

  FeedSubject(this.words, this.tier, {this.isHint = false});
}

/// The user's subjects, and how much room each may take in the Feed.
class FeedInterests {
  final List<FeedSubject> subjects = [];

  /// Searches in priority order, each with its subject.
  final Map<String, FeedSubject> queries = {};

  /// Adds a search. Searches that share a word are one subject, which keeps
  /// the highest tier it was found in.
  void add(
    List<String> phrase,
    InterestTier tier, {
    bool isHint = false,
    Iterable<String> relatedWords = const [],
  }) {
    if (phrase.isEmpty) return;
    final words = WordFamily.wordsOf(phrase.join(' '));
    if (words.isEmpty) return;
    var subject =
        subjects.where((s) => s.words.any(words.contains)).firstOrNull;
    if (subject == null) {
      subject = FeedSubject({...words}, tier, isHint: isHint);
      subjects.add(subject);
    } else {
      // What is already known needs no hint.
      if (isHint) return;
      subject.isHint = false;
      if (tier.index < subject.tier.index) subject.tier = tier;
      subject.words.addAll(words);
    }
    subject.words.addAll(WordFamily.wordsOf(relatedWords.join(' ')));
    queries.putIfAbsent(phrase.join(' '), () => subject!);
  }

  /// The single words of longer searches, for sources that find nothing for
  /// the whole phrase.
  void addSingleWords() {
    for (final entry in queries.entries.toList()) {
      final words = entry.key.split(' ');
      if (words.length < 2) continue;
      final longest = words.reduce((a, b) => b.length > a.length ? b : a);
      for (final word in entry.value.isHint ? [longest] : words) {
        queries.putIfAbsent(word, () => entry.value);
      }
    }
  }
}

/// Keeps one subject from filling the Feed. Counts the cards of one round of
/// the 2x2 + 4 pattern; [startRound] begins the next.
class FeedBalance {
  static const int maxPerSubject = 2;

  final List<FeedSubject> subjects;

  /// The subject a video was found with, by its address.
  final Map<String, FeedSubject> foundWith;

  final Map<FeedSubject, int> _counts = {};
  final Set<FeedSubject> _usedInInterest = {};

  FeedBalance({required this.subjects, required this.foundWith});

  void startRound() {
    _counts.clear();
    _usedInInterest.clear();
  }

  Set<FeedSubject> subjectsOf(VideoItem item) {
    final words =
        WordFamily.wordsOf('${item.title} ${item.tags.join(' ')}');
    final found = foundWith[item.originalUrl];
    return {
      if (found != null) found,
      for (final subject in subjects)
        if (subject.words.any(words.contains)) subject,
    };
  }

  /// Whether [item] may take a card now. [isInterest] is true for the four
  /// single cards of a round, each of which has its own subject.
  bool hasRoomFor(VideoItem item, {required bool isInterest}) {
    return subjectsOf(item).every((subject) {
      if (isInterest && _usedInInterest.contains(subject)) return false;
      if (subject.isHint && !isInterest) return false;
      final limit = subject.isHint ? 1 : maxPerSubject;
      return (_counts[subject] ?? 0) < limit;
    });
  }

  void count(VideoItem item, {required bool isInterest}) {
    for (final subject in subjectsOf(item)) {
      _counts[subject] = (_counts[subject] ?? 0) + 1;
      if (isInterest) _usedInInterest.add(subject);
    }
  }

  /// "More My Kind" always shows something in a round, if there is anything.
  bool get needsBoosted =>
      subjects.any((s) => s.tier == InterestTier.boosted) &&
      !_counts.keys.any((s) => s.tier == InterestTier.boosted);
}
