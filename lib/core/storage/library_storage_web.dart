import 'package:web/web.dart' as web;

const String _webStorageKey = 'usher_local_library_v1';
String? _inMemoryFallback;

Future<String?> readLibraryJson() async {
  try {
    final stored = web.window.localStorage.getItem(_webStorageKey);
    if (stored != null && stored.isNotEmpty) {
      _inMemoryFallback = stored;
      return stored;
    }
  } catch (_) {}
  return _inMemoryFallback;
}

Future<void> writeLibraryJson(String jsonContent) async {
  _inMemoryFallback = jsonContent;
  try {
    web.window.localStorage.setItem(_webStorageKey, jsonContent);
  } catch (_) {}
}
