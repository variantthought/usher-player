/// Tracks whether the user has been away from the Feed and signals when they
/// return after 30 minutes or more, so the Feed can reload with fresh content.
///
/// "Away" means the Feed tab is not visible or the page is hidden. The away
/// timer starts when either condition first becomes true and is not restarted
/// if the other becomes true later. The check uses saved times, not a Timer,
/// so nothing runs while the user is away.
class FeedReturn {
  /// True when the Feed tab is visible (user can see it).
  bool tabVisible = true;

  /// True when the browser page is visible (not backgrounded/minimized).
  bool pageVisible = true;

  /// When the Feed first became away (tab hidden OR page hidden), or null when
  /// not away. Once set, it is not updated if the other condition also becomes
  /// true while already away.
  DateTime? _awaySince;

  /// Times when each away period began, keyed by a monotonically increasing
  /// counter so returns can be detected even across rapid hide/show cycles.
  final List<DateTime> _awayStartTimes = [];

  /// The number of away periods that have already been reported as returned.
  int _reportedReturns = 0;

  /// Update visibility state. Returns true once when the Feed comes back after
  /// being away for 30 minutes or more. Returns false otherwise.
  ///
  /// [now] is injected for testing; defaults to DateTime.now().
  bool update({DateTime? now}) {
    final time = now ?? DateTime.now();
    final wasAway = _awaySince != null;
    final isAway = !tabVisible || !pageVisible;

    if (isAway) {
      if (_awaySince == null) {
        _awaySince = time;
        _awayStartTimes.add(time);
      }
      return false;
    }

    // Coming back: was away and now not away.
    if (wasAway) {
      final awayStart = _awaySince;
      _awaySince = null;

      if (awayStart != null) {
        final awayDuration = time.difference(awayStart);
        if (awayDuration >= const Duration(minutes: 30)) {
          _reportedReturns++;
          return true;
        }
      }
    }

    return false;
  }

  /// Whether the Feed is currently away (tab hidden or page hidden).
  bool get isAway => _awaySince != null;

  /// How long the Feed has been away, or null if not away.
  Duration? get awayDuration {
    if (_awaySince == null) return null;
    return DateTime.now().difference(_awaySince!);
  }

  /// Reset all state. Used between test scenarios.
  void reset() {
    tabVisible = true;
    pageVisible = true;
    _awaySince = null;
    _awayStartTimes.clear();
    _reportedReturns = 0;
  }
}
