import 'dart:convert';

import 'package:web/web.dart' as web;

const String _lastPositionStorageKey = 'usher_last_position_v1';

Future<Map<String, int>> readAll() async {
  try {
    // Also inside: a browser that blocks storage throws here.
    final raw = web.window.localStorage.getItem(_lastPositionStorageKey);
    if (raw == null || raw.isEmpty) return <String, int>{};
    final decoded = jsonDecode(raw);
    if (decoded is! Map) return <String, int>{};
    return <String, int>{
      for (final e in decoded.entries)
        e.key.toString(): int.tryParse(e.value.toString()) ?? 0,
    };
  } catch (_) {
    return <String, int>{};
  }
}

Future<void> writeAll(Map<String, int> all) async {
  try {
    web.window.localStorage.setItem(_lastPositionStorageKey, jsonEncode(all));
  } catch (_) {}
}

Future<void> clearAll() async {
  try {
    web.window.localStorage.removeItem(_lastPositionStorageKey);
  } catch (_) {}
}
