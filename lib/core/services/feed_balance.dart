import 'word_families.dart';

/// Where a topic stands in the Feed, after the ★ Favorite channels.
enum InterestTier { bookmark, boosted, history }

/// One topic the user cares about, with the searches that find it.
class FeedSubject {
  final Set<String> words;
  InterestTier tier;

  /// The searches, each a family of words kept together ("red car").
  final List<String> queries = [];

  /// The watched videos behind a history topic, by address.
  final Set<String> sources = {};

  FeedSubject(this.words, this.tier);

  /// Stays the same while the Feed runs, also when the topics are read again.
  String get key => queries.first;
}

/// The user's topics, in the order the Feed serves them.
class FeedInterests {
  final List<FeedSubject> subjects = [];

  /// Adds a search. Searches that share a word are one topic, which keeps the
  /// highest tier it was found in.
  void add(List<String> phrase, InterestTier tier, {String? source}) {
    final words = WordFamily.wordsOf(phrase.join(' '));
    if (words.isEmpty) return;
    var subject =
        subjects.where((s) => s.words.any(words.contains)).firstOrNull;
    if (subject == null) {
      subject = FeedSubject({...words}, tier);
      subjects.add(subject);
    } else {
      if (tier.index < subject.tier.index) subject.tier = tier;
      subject.words.addAll(words);
    }
    final query = phrase.join(' ');
    if (!subject.queries.contains(query)) subject.queries.add(query);
    if (source != null) subject.sources.add(source);
  }
}

enum FeedReasonKind {
  favorite,
  bookmark,
  moreMyKind,
  history,

  /// A subject close to one of the user's own.
  related,
  popular,
  fresh,

  /// A starter subject (News, Sports, Science, Trailers), for a new user who
  /// has no favorites and no topics yet.
  starter;

  /// Not one of the user's preferences.
  bool get isRandom => this == popular || this == fresh || this == starter;

  /// "Make Room", JP's rule of 2026-12-31: how many days a card that the user
  /// passes by keeps its place. Only days on which he passed it count. Null for
  /// random cards, which have their own rule (No Repeat Cards).
  int? get daysInPlace => switch (this) {
        favorite => 7,
        moreMyKind => 4,
        history => 3,
        bookmark || related => 1,
        popular || fresh || starter => null,
      };
}

/// Why a card is in the Feed.
class FeedReason {
  final FeedReasonKind kind;

  /// The topic, or the name of the site for popular and new videos.
  final String detail;

  /// The watched videos behind a history card, by address.
  final Set<String> sources;

  const FeedReason(this.kind, {this.detail = '', this.sources = const {}});

  /// The small words on the card.
  String get text => switch (kind) {
        FeedReasonKind.favorite => 'Favorite',
        FeedReasonKind.bookmark => 'From your bookmarks: $detail',
        FeedReasonKind.moreMyKind => 'More My Kind: $detail',
        FeedReasonKind.history => 'From your history: $detail',
        FeedReasonKind.related => 'Close to: $detail',
        FeedReasonKind.popular => 'Popular on $detail',
        FeedReasonKind.fresh => 'New on $detail',
        FeedReasonKind.starter => 'To start: $detail',
      };
}
