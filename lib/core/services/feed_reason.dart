import '../models/video_item.dart';
import 'feed_subjects.dart';

/// Where a topic stands in the Feed, after the ★ Favorite channels.
enum InterestTier { bookmark, boosted, history }

/// One subject the user cares about: 2 or 3 words kept together.
class FeedTopic {
  final List<String> words;
  final InterestTier tier;
  final Set<String> keys;

  /// The last time a video on it was watched, for [InterestTier.history].
  final int watchedAt;

  FeedTopic(this.words, this.tier, {this.watchedAt = 0})
      : keys = SubjectFinder.keysOf(words.join(' '));

  String get name => words.join(' ');

  /// The same words in any order are the same subject.
  String get key => (keys.toList()..sort()).join(' ');

  /// The searches, the narrow one first: 3 words, then 2 of these same 3.
  List<String> get queries => [
        name,
        if (words.length > 2) SubjectFinder.closestPair(words).join(' '),
      ];

  bool isSameAs(Set<String> other) =>
      SubjectFinder.isSame(keys, other) ||
      keys.length == other.length && keys.containsAll(other);
}

enum FeedReasonKind {
  favorite,
  bookmark,
  moreMyKind,
  history,

  /// A subject close to what usually interests the user.
  related,
  popular,
  fresh,

  /// A starter subject (News, Sports, Science, Trailers), for a new user who
  /// has no favorites and no topics yet.
  starter,
}

/// Why a card is in the Feed.
class FeedReason {
  final FeedReasonKind kind;

  /// The topic, or the name of the site for popular and new videos.
  final String detail;

  const FeedReason(this.kind, {this.detail = ''});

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

  Map<String, dynamic> toJson() => {'kind': kind.name, 'detail': detail};

  static FeedReason fromJson(Object? raw) => raw is Map
      ? FeedReason(
          FeedReasonKind.values.asNameMap()[raw['kind']] ??
              FeedReasonKind.fresh,
          detail: raw['detail']?.toString() ?? '',
        )
      : const FeedReason(FeedReasonKind.fresh);
}

/// One card of the Feed: a video and why it is there.
class FeedCard {
  final VideoItem video;
  final FeedReason reason;

  const FeedCard(this.video, this.reason);

  static const int _maxDescription = 300;

  Map<String, dynamic> toJson() {
    final json = video.toJson();
    final text = json['description'];
    if (text is String && text.length > _maxDescription) {
      json['description'] = text.substring(0, _maxDescription);
    }
    return {
      'video': json,
      'reason': reason.toJson(),
      if (video.viewCount != null) 'views': video.viewCount,
    };
  }

  static FeedCard? fromJson(Object? raw) {
    if (raw is! Map || raw['video'] is! Map) return null;
    final video =
        VideoItem.fromJson(Map<String, dynamic>.from(raw['video'] as Map));
    if (video.originalUrl.isEmpty) return null;
    final views = raw['views'];
    return FeedCard(
      views is num ? video.copyWith(viewCount: views.toInt()) : video,
      FeedReason.fromJson(raw['reason']),
    );
  }
}
