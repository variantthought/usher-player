/// Says when the user comes back to the Feed after a while.
class FeedReturn {
  static const Duration minimumAway = Duration(minutes: 30);

  bool _tab = true;
  bool _page = true;
  DateTime? _awaySince;

  bool get tabVisible => _tab;

  /// Returns true once, when the Feed is back after [minimumAway] or more.
  bool setVisible({bool? tab, bool? page, DateTime? now}) {
    _tab = tab ?? _tab;
    _page = page ?? _page;
    final time = now ?? DateTime.now();
    if (!_tab || !_page) {
      _awaySince ??= time;
      return false;
    }
    final since = _awaySince;
    _awaySince = null;
    return since != null && time.difference(since) >= minimumAway;
  }
}
