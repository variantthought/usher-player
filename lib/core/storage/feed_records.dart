import '../services/feed_reason.dart';

/// What happened to one video in the Feed.
class _VideoRecord {
  /// When the user first stopped on it and went on without picking it.
  int passedAt = 0;

  /// Visits in which it only flew by, and the last of them.
  int flown = 0;
  int flownAt = 0;

  /// The day of "Not Today", or 0.
  int notToday = 0;

  /// Watched more than half, or tried for more than a minute and left.
  bool isWatched = false;

  /// Refused twice.
  bool isGone = false;

  bool get isEmpty =>
      passedAt == 0 &&
      flown == 0 &&
      notToday == 0 &&
      !isWatched &&
      !isGone;

  List<int> toJson() => [
        passedAt,
        flown,
        flownAt,
        notToday,
        (isWatched ? 1 : 0) + (isGone ? 2 : 0),
      ];

  static _VideoRecord? fromJson(Object? raw) {
    if (raw is! List || raw.length < 5 || raw.any((v) => v is! num)) {
      return null;
    }
    final v = [for (final n in raw) (n as num).toInt()];
    return _VideoRecord()
      ..passedAt = v[0]
      ..flown = v[1]
      ..flownAt = v[2]
      ..notToday = v[3]
      ..isWatched = v[4] & 1 != 0
      ..isGone = v[4] & 2 != 0;
  }
}

/// The Feed's memory: one record for each video, and small ones for watched
/// subjects and for channels. It stays on the device and out of the backup.
///
/// A video is known by its identity keys, which are the same for all of its
/// addresses.
class FeedRecords {
  /// JP's rule: a video the user stopped on and did not pick may still show
  /// for a day, one of a favorite channel for 2 days. Then never again.
  static const Duration passedTime = Duration(hours: 24);
  static const Duration favoriteTime = Duration(hours: 48);

  /// A card that flew by in this many visits counts as passed.
  static const int flownVisits = 3;

  /// Less than this between two looks is the same visit.
  static const Duration visitGap = Duration(minutes: 30);

  /// A watched subject gives 2 cards in all, in the 24 hours after.
  static const int cardsPerWatchedSubject = 2;

  static const int _maxVideos = 8000;
  static const int _maxReturning = 50;
  static const int _maxChannels = 300;

  final Map<String, _VideoRecord> _videos = {};

  /// Cards that come back once after "Not Today".
  final List<({int day, Set<String> keys, FeedCard card})> _returning = [];

  /// For a watched subject: when it was watched, and the cards it gave.
  final Map<String, ({int watchedAt, List<String> cards})> _subjects = {};

  /// Words that come back in most titles of a channel.
  final Map<String, List<String>> _channels = {};

  static int _dayOf(DateTime t) =>
      DateTime.utc(t.year, t.month, t.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;

  /// A video ID covers all addresses, so these are kept only without one.
  static Iterable<String> _ids(Set<String> keys) {
    final ids = keys.where((k) => !k.startsWith('url:'));
    return ids.isEmpty ? keys : ids;
  }

  _VideoRecord? _find(Set<String> keys) {
    for (final key in keys) {
      final record = _videos[key];
      if (record != null) return record;
    }
    return null;
  }

  void _change(Set<String> keys, void Function(_VideoRecord record) change) {
    if (keys.isEmpty) return;
    final record = _find(keys) ?? _VideoRecord();
    change(record);
    for (final key in _ids(keys)) {
      // Again at the end: the oldest are the first to be forgotten.
      _videos.remove(key);
      if (!record.isEmpty) _videos[key] = record;
    }
  }

  // ----------------------------------------------------------------- Videos

  /// Whether the video may not show now. A watched one may, when the user
  /// turned "Hide Watched" off.
  bool isHidden(
    Set<String> keys, {
    required bool isFavorite,
    required bool hideWatched,
    required DateTime now,
  }) {
    final record = _find(keys);
    if (record == null) return false;
    if (record.isGone) return true;
    if (record.isWatched && hideWatched) return true;
    // Later than today: the clock went back, as when he travels west.
    if (record.notToday >= _dayOf(now) && record.notToday > 0) return true;
    if (record.passedAt == 0) return false;
    final limit = isFavorite ? favoriteTime : passedTime;
    return now.millisecondsSinceEpoch - record.passedAt >=
        limit.inMilliseconds;
  }

  /// Seen before, so it comes after the new ones.
  bool wasSeen(Set<String> keys) {
    final record = _find(keys);
    return record != null && (record.passedAt > 0 || record.flown > 0);
  }

  bool isNotToday(Set<String> keys, DateTime now) =>
      (_find(keys)?.notToday ?? 0) >= _dayOf(now);

  /// The user stopped on the card and went on without picking it.
  void passed(Set<String> keys, DateTime now) => _change(keys, (r) {
        // It was back once after "Not Today".
        if (r.notToday > 0 && r.notToday < _dayOf(now)) r.isGone = true;
        if (r.passedAt == 0) r.passedAt = now.millisecondsSinceEpoch;
      });

  /// The card only flew by. Once for each visit.
  void flewBy(Set<String> keys, DateTime now) => _change(keys, (r) {
        final time = now.millisecondsSinceEpoch;
        if (r.flown > 0 && time - r.flownAt < visitGap.inMilliseconds) return;
        r.flown++;
        r.flownAt = time;
        if (r.flown >= flownVisits && r.passedAt == 0) r.passedAt = time;
      });

  /// The user picked it after all.
  void chosen(Set<String> keys) {
    if (_find(keys) == null) return;
    _change(keys, (r) {
      r
        ..passedAt = 0
        ..flown = 0
        ..flownAt = 0;
    });
  }

  void watched(Set<String> keys) => _change(keys, (r) => r.isWatched = true);

  void notToday(Set<String> keys, DateTime now, {FeedCard? card}) {
    _change(keys, (r) {
      // The second time is an answer.
      if (r.notToday > 0 && r.notToday < _dayOf(now)) r.isGone = true;
      r
        ..notToday = _dayOf(now)
        ..passedAt = 0
        ..flown = 0
        ..flownAt = 0;
    });
    _returning.removeWhere((c) => c.keys.any(keys.contains));
    if (card == null || (_find(keys)?.isGone ?? true)) return;
    _returning.add((day: _dayOf(now), keys: keys, card: card));
    if (_returning.length > _maxReturning) _returning.removeAt(0);
  }

  void undoNotToday(Set<String> keys) {
    _change(keys, (r) {
      r
        ..notToday = 0
        ..isGone = false;
    });
    _returning.removeWhere((c) => c.keys.any(keys.contains));
  }

  /// The cards of "Not Today" on an earlier day.
  List<FeedCard> returning(DateTime now) => [
        for (final c in _returning)
          if (c.day < _dayOf(now)) c.card,
      ];

  // --------------------------------------------------------------- Subjects

  /// The cards a watched subject gave since it was watched at [watchedAt].
  List<String> cardsOfSubject(String subject, int watchedAt) {
    final record = _subjects[subject];
    return record == null || record.watchedAt < watchedAt
        ? const []
        : record.cards;
  }

  void noteSubjectCard(String subject, int watchedAt, Set<String> keys) {
    final id = _ids(keys).firstOrNull;
    if (id == null) return;
    final cards = cardsOfSubject(subject, watchedAt);
    if (cards.contains(id)) return;
    _subjects[subject] = (watchedAt: watchedAt, cards: [...cards, id]);
  }

  static String? idOf(Set<String> keys) => _ids(keys).firstOrNull;

  // --------------------------------------------------------------- Channels

  Set<String> repeatedWords(String channel) =>
      _channels[channel]?.toSet() ?? const {};

  void setRepeatedWords(String channel, Set<String> words) {
    _channels.remove(channel);
    if (words.isNotEmpty) _channels[channel] = words.take(12).toList();
  }

  // ---------------------------------------------------------------- Keeping

  void clear() {
    _videos.clear();
    _returning.clear();
    _subjects.clear();
    _channels.clear();
  }

  /// Drops what no longer counts.
  void tidy(DateTime now) {
    final old = _videos.length - _maxVideos;
    if (old > 0) _videos.keys.take(old).toList().forEach(_videos.remove);
    final more = _channels.length - _maxChannels;
    if (more > 0) _channels.keys.take(more).toList().forEach(_channels.remove);
    final yesterday = now.subtract(passedTime).millisecondsSinceEpoch;
    _subjects.removeWhere((_, s) => s.watchedAt < yesterday);
    _returning.removeWhere(
      (c) =>
          _dayOf(now) - c.day > 30 ||
          isHidden(c.keys, isFavorite: true, hideWatched: true, now: now) &&
              c.day < _dayOf(now),
    );
  }

  Map<String, dynamic> toJson() => {
        'videos': {
          for (final MapEntry(:key, :value) in _videos.entries)
            key: value.toJson(),
        },
        'returning': [
          for (final c in _returning)
            {'day': c.day, 'keys': c.keys.toList(), 'card': c.card.toJson()},
        ],
        'subjects': {
          for (final MapEntry(:key, :value) in _subjects.entries)
            key: {'at': value.watchedAt, 'cards': value.cards},
        },
        'channels': _channels,
      };

  void read(Object? raw) {
    clear();
    if (raw is! Map) return;
    if (raw['videos'] case final Map videos) {
      for (final MapEntry(:key, :value) in videos.entries) {
        final record = _VideoRecord.fromJson(value);
        if (record != null) _videos[key.toString()] = record;
      }
    }
    if (raw['returning'] case final List cards) {
      for (final c in cards) {
        if (c is! Map || c['day'] is! num || c['keys'] is! List) continue;
        final card = FeedCard.fromJson(c['card']);
        if (card == null) continue;
        _returning.add((
          day: (c['day'] as num).toInt(),
          keys: {for (final k in c['keys'] as List) k.toString()},
          card: card,
        ));
      }
    }
    if (raw['subjects'] case final Map subjects) {
      for (final MapEntry(:key, :value) in subjects.entries) {
        if (value is! Map || value['at'] is! num || value['cards'] is! List) {
          continue;
        }
        _subjects[key.toString()] = (
          watchedAt: (value['at'] as num).toInt(),
          cards: [for (final c in value['cards'] as List) c.toString()],
        );
      }
    }
    if (raw['channels'] case final Map channels) {
      for (final MapEntry(:key, :value) in channels.entries) {
        if (value is List) {
          _channels[key.toString()] = [for (final w in value) w.toString()];
        }
      }
    }
  }

  /// Reads what the versions before the new Feed kept, so that nothing the
  /// user passed by comes back with the update: [passed] by video, the days and
  /// the last day; [randomSeen] and [shown] the time.
  void readOld({Object? passed, Object? randomSeen, Object? shown}) {
    if (shown is Map) {
      for (final MapEntry(:key, :value) in shown.entries) {
        if (value is! num) continue;
        _change({key.toString()}, (r) {
          r
            ..flown = 1
            ..flownAt = value.toInt();
        });
      }
    }
    if (randomSeen is Map) {
      for (final MapEntry(:key, :value) in randomSeen.entries) {
        if (value is! num) continue;
        _change({key.toString()}, (r) => r.passedAt = value.toInt());
      }
    }
    if (passed is Map) {
      for (final MapEntry(:key, :value) in passed.entries) {
        if (value case [final num days, final num last] when days > 0) {
          _change({key.toString()}, (r) {
            r.passedAt = last.toInt() * Duration.millisecondsPerDay;
          });
        }
      }
    }
  }
}
