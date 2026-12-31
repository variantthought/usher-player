import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

const String _fileName = 'usher_last_position.json';

/// The places by video, once read. The file is behind it: places are saved
/// often, and a new one must not wait for, or lose, the one before.
Map<String, int>? _places;
Future<void> _lastWrite = Future<void>.value();

Future<File> _file() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/$_fileName');
}

Future<Map<String, int>> readAll() async =>
    Map<String, int>.of(_places ??= await _readFile());

Future<Map<String, int>> _readFile() async {
  try {
    final file = await _file();
    if (!await file.exists()) return <String, int>{};
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return <String, int>{};
    return <String, int>{
      for (final e in decoded.entries)
        e.key.toString(): int.tryParse(e.value.toString()) ?? 0,
    };
  } catch (_) {
    // Damaged, or no storage: start without places.
    return <String, int>{};
  }
}

Future<void> writeAll(Map<String, int> all) {
  final places = _places = Map<String, int>.of(all);
  return _lastWrite = _lastWrite.then((_) async {
    try {
      final file = await _file();
      // Written beside it first, so that closing the app in the middle does
      // not damage the places already saved.
      final next = File('${file.path}.new');
      await next.writeAsString(jsonEncode(places), flush: true);
      await next.rename(file.path);
    } catch (_) {}
  });
}

Future<void> clearAll() => writeAll(<String, int>{});

/// Forgets what was read, as when the app starts again. For tests.
void forgetPlacesInMemory() => _places = null;
