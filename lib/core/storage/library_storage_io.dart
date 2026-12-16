import 'dart:io';
import 'package:path_provider/path_provider.dart';

const String _fileName = 'usher_local_library.json';

Future<File> _resolveLibraryFile() async {
  final dir = await getApplicationDocumentsDirectory();
  return File('${dir.path}/$_fileName');
}

Future<String?> readLibraryJson() async {
  final file = await _resolveLibraryFile();
  if (await file.exists()) {
    final raw = await file.readAsString();
    return raw.isNotEmpty ? raw : null;
  }
  return null;
}

Future<void> writeLibraryJson(String jsonContent) async {
  final file = await _resolveLibraryFile();
  await file.writeAsString(jsonContent, flush: true);
}
