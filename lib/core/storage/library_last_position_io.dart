/// No-op storage for non-web platforms: the last-position store is web only.
Future<Map<String, int>> readAll() async => <String, int>{};

Future<void> writeAll(Map<String, int> all) async {}

Future<void> clearAll() async {}
