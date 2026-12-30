/// In-memory storage for tests: a fake last-feed store that never touches disk.
String? _lastFeedJson;

Future<String?> readLastFeedJson() async => _lastFeedJson;

Future<void> writeLastFeedJson(String jsonContent) async {
  _lastFeedJson = jsonContent;
}

Future<void> clearLastFeed() async {
  _lastFeedJson = null;
}
