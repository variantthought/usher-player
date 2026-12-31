/// In-memory storage for tests: a fake last-position store that never touches
/// disk.
Map<String, int> _positionStore = <String, int>{};

Future<Map<String, int>> readAll() async => Map<String, int>.from(_positionStore);

Future<void> writeAll(Map<String, int> all) async {
  _positionStore = Map<String, int>.from(all);
}

Future<void> clearAll() async {
  _positionStore = <String, int>{};
}
