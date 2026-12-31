import 'dart:io';

import 'package:path_provider/path_provider.dart';

const String _fileName = 'usher_last_feed.json';

Future<File> _file() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/$_fileName');
}

/// The phone's copy of the last Feed. A problem with the file never stops the
/// Feed: it then opens as if there were none.
Future<String?> readLastFeedJson() async {
  try {
    final file = await _file();
    return await file.exists() ? await file.readAsString() : null;
  } catch (_) {
    return null;
  }
}

Future<void> writeLastFeedJson(String jsonContent) async {
  try {
    await (await _file()).writeAsString(jsonContent, flush: true);
  } catch (_) {}
}

Future<void> clearLastFeed() async {
  try {
    final file = await _file();
    if (await file.exists()) await file.delete();
  } catch (_) {}
}
