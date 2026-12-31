/// No-op storage for non-web platforms: the last-feed store is web only.
Future<String?> readLastFeedJson() async => null;
Future<void> writeLastFeedJson(String jsonContent) async {}
Future<void> clearLastFeed() async {}
