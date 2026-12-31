import 'library_last_position_stub.dart'
    if (dart.library.io) 'library_last_position_io.dart'
    if (dart.library.js_interop) 'library_last_position_web.dart'
    as platform_last_position;

const int _maxSavedPositions = 100;

/// The place (play position in seconds) the user left a video at, keyed by
/// the video's address. Lives under its own localStorage key
/// (`usher_last_position_v1`), never inside the library JSON or the JSON
/// backup. Web only: the io implementation does nothing, and tests can inject
/// a fake store through the constructor.
class LastPositionStore {
  LastPositionStore({
    Future<Map<String, int>> Function()? read,
    Future<void> Function(Map<String, int>)? write,
    Future<void> Function()? clear,
  })  : _read = read ?? platform_last_position.readAll,
        _write = write ?? platform_last_position.writeAll,
        _clear = clear ?? platform_last_position.clearAll;

  final Future<Map<String, int>> Function() _read;
  final Future<void> Function(Map<String, int>) _write;
  final Future<void> Function() _clear;

  /// The saved play position in seconds for [url], or null when none.
  Future<int?> readPosition(String url) async {
    final all = await _read();
    return all[url.trim()] as int?;
  }

  /// Saves the play position in seconds for [url], keeping at most
  /// [_maxSavedPositions] videos. When a place is saved again, that video is
  /// moved to the end of the list, so the oldest is really the one removed
  /// after 100.
  Future<void> writePosition(String url, int seconds) async {
    final key = url.trim();
    if (key.isEmpty || seconds <= 0) return;
    final all = Map<String, int>.from(await _read());
    all.remove(key);
    all[key] = seconds;
    if (all.length > _maxSavedPositions) {
      final oldest = all.keys.first;
      all.remove(oldest);
    }
    try {
      await _write(all);
    } catch (_) {
      // Full storage: ignore it and load as today.
    }
  }

  /// Erases the saved position for [url] (video finished or watched to 95%).
  Future<void> erasePosition(String url) async {
    final all = Map<String, int>.from(await _read());
    all.remove(url.trim());
    try {
      await _write(all);
    } catch (_) {}
  }

  /// Erases every saved position (used by clearHistory).
  Future<void> clearAll() async => _clear();
}
