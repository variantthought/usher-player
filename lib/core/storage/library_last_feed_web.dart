import 'package:web/web.dart' as web;

const String _lastFeedStorageKey = 'usher_last_feed_v1';

Future<String?> readLastFeedJson() async {
  try {
    return web.window.localStorage.getItem(_lastFeedStorageKey);
  } catch (_) {
    return null;
  }
}

Future<void> writeLastFeedJson(String jsonContent) async {
  try {
    web.window.localStorage.setItem(_lastFeedStorageKey, jsonContent);
  } catch (_) {}
}

Future<void> clearLastFeed() async {
  try {
    web.window.localStorage.removeItem(_lastFeedStorageKey);
  } catch (_) {}
}
