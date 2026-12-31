import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../core/models/video_item.dart';
import '../core/services/source_health.dart';

class OdyseeProvider {
  static const String _claimSearchUrl =
      'https://api.na-backend.odysee.com/api/v1/proxy?m=claim_search';
  static const String _resolveUrl =
      'https://api.na-backend.odysee.com/api/v1/proxy?m=resolve';
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-N986B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// Odysee needs some time to get a new upload ready to play.
  static const Duration newUploadHold = Duration(hours: 1);

  final http.Client _httpClient;
  final SourceHealth? _health;
  final bool onWeb;

  OdyseeProvider({
    http.Client? httpClient,
    SourceHealth? health,
    bool? onWeb,
  })  : _httpClient = httpClient ?? http.Client(),
        _health = health,
        onWeb = onWeb ?? kIsWeb;

  /// Asks for videos released at least [newUploadHold] ago.
  static String _releasedBeforeHold() {
    final latest = DateTime.now().subtract(newUploadHold);
    return '<${latest.millisecondsSinceEpoch ~/ 60000 * 60}';
  }

  /// A browser first asks a site for permission to send JSON, and Odysee does
  /// not answer that. Plain text needs no permission.
  Map<String, String> get _headers {
    if (onWeb) {
      return const {
        'Content-Type': 'text/plain',
        'Accept': 'application/json',
      };
    }
    return const {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': _browserUserAgent,
    };
  }

  /// Fetches recent ongoing video uploads across Odysee, sorted newest-first
  /// by release_time, paginated by [page]. [holdNewUploads] leaves out videos
  /// newer than [newUploadHold].
  Future<List<VideoItem>> fetchRecentVideos({
    int limit = 10,
    int page = 1,
    bool holdNewUploads = false,
  }) async {
    if (limit <= 0) return const [];
    final safePage = page < 1 ? 1 : page;
    final params = <String, dynamic>{
      'page': safePage,
      'page_size': limit,
      'claim_type': const ['stream'],
      'stream_types': const ['video'],
      'order_by': const ['release_time'],
      if (holdNewUploads) 'release_time': _releasedBeforeHold(),
      'has_source': true,
      'no_totals': true,
    };

    return _executeClaimSearch(params, maxItems: limit);
  }

  /// Trending videos of the last 30 days, in [languages] when given.
  Future<List<VideoItem>> fetchPopular({
    int limit = 10,
    int page = 1,
    List<String> languages = const [],
  }) async {
    final now = DateTime.now();
    final since = now.subtract(const Duration(days: 30));
    final items = await _executeClaimSearch(
      {
        'page': page,
        'page_size': limit,
        'claim_type': const ['stream'],
        'stream_types': const ['video'],
        'order_by': const ['trending_mixed'],
        'release_time': '>${since.millisecondsSinceEpoch ~/ 60000 * 60}',
        if (languages.isNotEmpty) 'any_languages': languages,
        'not_tags': const ['mature', 'nsfw', 'porn', 'xxx', 'sex'],
        'has_source': true,
        'no_totals': true,
      },
      maxItems: limit,
    );
    final latest = now.subtract(newUploadHold);
    return items
        .where((v) => v.publishedAt?.isBefore(latest) ?? true)
        .toList();
  }

  /// Searches Odysee videos by keyword, sorted newest-first by release_time.
  Future<List<VideoItem>> searchVideos(
    String query, {
    int limit = 10,
    int page = 1,
    bool holdNewUploads = false,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return fetchRecentVideos(
        limit: limit,
        page: page,
        holdNewUploads: holdNewUploads,
      );
    }

    final safePage = page < 1 ? 1 : page;
    final params = <String, dynamic>{
      'text': trimmed,
      'page': safePage,
      'page_size': limit,
      'claim_type': const ['stream'],
      'stream_types': const ['video'],
      'order_by': const ['release_time'],
      if (holdNewUploads) 'release_time': _releasedBeforeHold(),
      'has_source': true,
      'no_totals': true,
    };

    return _executeClaimSearch(params, maxItems: limit);
  }

  /// Fetches the latest video uploads for a starred Odysee channel by either
  /// its 40-character hex claim ID or `@channel` name, sorted newest-first.
  Future<List<VideoItem>> fetchLatestForChannel(
    String channelNameOrClaimId, {
    int limit = 2,
  }) async {
    final clean = channelNameOrClaimId.trim();
    if (clean.isEmpty || limit <= 0) return const [];

    final isFullClaimId = RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(clean);
    final params = <String, dynamic>{
      if (isFullClaimId)
        'channel_ids': [clean]
      else
        'channel': clean.startsWith('@') ? clean : '@$clean',
      'page': 1,
      'page_size': limit,
      'claim_type': const ['stream'],
      'stream_types': const ['video'],
      'order_by': const ['release_time'],
      'has_source': true,
      'no_totals': true,
    };

    return _executeClaimSearch(params, maxItems: limit);
  }

  /// Resolves metadata for a single Odysee video by claimName and claimId
  /// (works with both short claim prefixes and full 40-char claim IDs).
  Future<VideoItem?> resolveVideo({
    required String claimName,
    required String claimId,
  }) async {
    final cleanName = claimName.trim();
    final cleanId = claimId.trim();
    if (cleanName.isEmpty || cleanId.isEmpty) return null;

    // 1. Primary lookup via unauthenticated LBRY resolve RPC
    try {
      final lbryUrl = 'lbry://$cleanName#$cleanId';
      final body = jsonEncode({
        'jsonrpc': '2.0',
        'id': DateTime.now().millisecondsSinceEpoch,
        'method': 'resolve',
        'params': {
          'urls': [lbryUrl],
        },
      });

      final res = await _httpClient
          .post(Uri.parse(_resolveUrl), headers: _headers, body: body)
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final result = decoded['result'];
          if (result is Map<String, dynamic>) {
            final direct = result[lbryUrl];
            final candidate = (direct is Map<String, dynamic>)
                ? direct
                : result.values
                    .whereType<Map<String, dynamic>>()
                    .cast<Map<String, dynamic>?>()
                    .firstWhere(
                      (m) => m != null && m['error'] == null && m['claim_id'] != null,
                      orElse: () => null,
                    );
            if (candidate != null &&
                candidate['error'] == null &&
                (candidate['claim_id']?.toString().trim().isNotEmpty ?? false)) {
              return VideoItem.fromOdyseeJson(candidate);
            }
          }
        }
      }
    } catch (_) {}

    // 2. Fallback via claim_search
    try {
      final isFullClaimId = RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(cleanId);
      final params = <String, dynamic>{
        if (isFullClaimId)
          'claim_ids': [cleanId]
        else ...{
          'name': cleanName,
          'claim_id': cleanId,
        },
        'page': 1,
        'page_size': 1,
        'claim_type': const ['stream'],
        'stream_types': const ['video'],
        'has_source': true,
        'no_totals': true,
      };
      final items = await _executeClaimSearch(params, maxItems: 1);
      if (items.isNotEmpty) return items.first;
    } catch (_) {}

    return null;
  }

  Future<List<VideoItem>> _executeClaimSearch(
    Map<String, dynamic> params, {
    required int maxItems,
  }) async {
    try {
      final body = jsonEncode({
        'jsonrpc': '2.0',
        'id': DateTime.now().millisecondsSinceEpoch,
        'method': 'claim_search',
        'params': params,
      });

      final res = await _httpClient
          .post(Uri.parse(_claimSearchUrl), headers: _headers, body: body)
          .timeout(const Duration(seconds: 8));

      if (res.statusCode != 200) {
        _health?.failed('odysee', SourceHealth.reasonForStatus(res.statusCode));
        return const [];
      }

      final decoded = jsonDecode(res.body);
      final result = decoded is Map<String, dynamic>
          ? decoded['result'] as Map<String, dynamic>?
          : null;
      if (result == null) {
        _health?.failed('odysee', 'unexpected answer');
        return const [];
      }
      _health?.answered('odysee');
      final items = result['items'] as List<dynamic>? ?? const [];

      final parsed = <VideoItem>[];
      final seenUrls = <String>{};
      for (final raw in items) {
        if (raw is! Map<String, dynamic>) continue;
        final claimName = raw['name']?.toString().trim() ?? '';
        final claimId = raw['claim_id']?.toString().trim() ?? '';
        if (claimName.isEmpty || claimId.isEmpty) continue;

        final item = VideoItem.fromOdyseeJson(raw);
        if (item.originalUrl.isNotEmpty && seenUrls.add(item.originalUrl)) {
          parsed.add(item);
        }
        if (parsed.length >= maxItems) break;
      }

      return parsed;
    } catch (e) {
      _health?.failed('odysee', SourceHealth.reasonFor(e));
      return const [];
    }
  }
}
