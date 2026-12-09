// ============================================================================
// TITLE: Usher Phase 3 Step 8 — Dailymotion REST API & OAuth 2.0 Provider
// FILE: lib/providers/dailymotion_provider.dart
// NOTE: Save this note in NotebookLM as: lib/providers/dailymotion_provider.dart
//       Requires dependency: http: ^1.2.1 in pubspec.yaml (already added in Phase 1)
//       Imports:
//         - lib/core/models/video_item.dart (Step 4B)
//         - lib/core/storage/secure_vault.dart (Step 5A)
// ============================================================================
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../core/models/video_item.dart';
import '../core/storage/secure_vault.dart';

class DailymotionApiException implements Exception {
  final String message;
  const DailymotionApiException(this.message);

  @override
  String toString() => 'DailymotionApiException: $message';
}

class DailymotionProvider {
  static const String platformId = 'dailymotion';
  static const String defaultInstanceHost = 'api.dailymotion.com';

  static const String _videoFields =
      'id,title,owner,owner.screenname,owner.username,url,'
      'thumbnail_720_url,thumbnail_480_url,thumbnail_url,'
      'duration,created_time,description,tags';

  final SecureVault _vault;
  final http.Client _client;

  DailymotionProvider({
    required SecureVault vault,
    http.Client? client,
  })  : _vault = vault,
        _client = client ?? http.Client();

  /// Builds the Dailymotion OAuth 2.0 authorization URL for WebView / browser login.
  Uri buildAuthorizationUri({
    required String clientId,
    required String redirectUri,
    String state = 'usher_dm_auth',
  }) {
    return Uri.https(
      'www.dailymotion.com',
      '/oauth/authorize',
      {
        'response_type': 'code',
        'client_id': clientId.trim(),
        'redirect_uri': redirectUri.trim(),
        'scope': 'userinfo feed following',
        'state': state,
      },
    );
  }

  /// Exchanges an OAuth 2.0 authorization code for access and refresh tokens
  /// and saves them securely in SecureVault.
  Future<AuthTokenRecord> exchangeAuthCode({
    required String clientId,
    required String clientSecret,
    required String redirectUri,
    required String code,
  }) async {
    final tokenUri = Uri.https(defaultInstanceHost, '/oauth/token');
    final res = await _client.post(
      tokenUri,
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'authorization_code',
        'client_id': clientId.trim(),
        'client_secret': clientSecret.trim(),
        'redirect_uri': redirectUri.trim(),
        'code': code.trim(),
      },
    );

    if (res.statusCode != 200) {
      throw DailymotionApiException(
        'Dailymotion OAuth exchange failed (HTTP ${res.statusCode}).',
      );
    }

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final accessToken = json['access_token'] as String?;
    final refreshToken = json['refresh_token'] as String?;
    final expiresIn = json['expires_in'] as int?;

    if (accessToken == null || accessToken.isEmpty) {
      throw const DailymotionApiException(
        'Missing access_token in Dailymotion OAuth response.',
      );
    }

    final screenName = await _fetchCurrentScreenName(accessToken);

    final record = AuthTokenRecord(
      platform: platformId,
      instanceHost: defaultInstanceHost,
      accessToken: accessToken,
      refreshToken: refreshToken,
      username: screenName,
      expiresAt: expiresIn != null
          ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
          : null,
    );

    await _vault.saveToken(record);
    return record;
  }

  Future<String?> _fetchCurrentScreenName(String accessToken) async {
    try {
      final uri = Uri.https(
        defaultInstanceHost,
        '/me',
        {'fields': 'screenname,username'},
      );
      final res = await _client.get(
        uri,
        headers: {
          'Authorization': 'Bearer $accessToken',
          'Accept': 'application/json',
        },
      );
      if (res.statusCode != 200) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      return (json['screenname'] ?? json['username'])?.toString();
    } catch (_) {
      return null;
    }
  }

  /// Refreshes an expired Dailymotion access token when client credentials are provided.
  Future<AuthTokenRecord?> refreshTokenIfNeeded({
    required String clientId,
    required String clientSecret,
  }) async {
    final existing = await _vault.getToken(
      platform: platformId,
      instanceHost: defaultInstanceHost,
    );
    if (existing == null) return null;
    if (!existing.isExpired || existing.refreshToken == null) {
      return existing;
    }

    final tokenUri = Uri.https(defaultInstanceHost, '/oauth/token');
    final res = await _client.post(
      tokenUri,
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'grant_type': 'refresh_token',
        'client_id': clientId.trim(),
        'client_secret': clientSecret.trim(),
        'refresh_token': existing.refreshToken!,
      },
    );

    if (res.statusCode != 200) return existing;

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final newAccess = json['access_token'] as String?;
    final newRefresh =
        json['refresh_token'] as String? ?? existing.refreshToken;
    final expiresIn = json['expires_in'] as int?;

    if (newAccess == null || newAccess.isEmpty) return existing;

    final updated = AuthTokenRecord(
      platform: platformId,
      instanceHost: defaultInstanceHost,
      accessToken: newAccess,
      refreshToken: newRefresh,
      username: existing.username,
      expiresAt: expiresIn != null
          ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
          : null,
    );

    await _vault.saveToken(updated);
    return updated;
  }

  /// Fetches the authenticated user's followed-channel subscription feed.
  Future<List<VideoItem>> fetchSubscriptionsFeed({
    int page = 1,
    int limit = 20,
  }) async {
    final record = await _vault.getToken(
      platform: platformId,
      instanceHost: defaultInstanceHost,
    );
    if (record == null) {
      throw const DailymotionApiException(
        'No Dailymotion session found. Connect your Dailymotion account first.',
      );
    }

    final uri = Uri.https(
      defaultInstanceHost,
      '/user/me/subscriptions',
      {
        'fields': _videoFields,
        'page': page.toString(),
        'limit': limit.toString(),
        'sort': 'recent',
      },
    );

    final res = await _client.get(
      uri,
      headers: {
        'Authorization': 'Bearer ${record.accessToken}',
        'Accept': 'application/json',
      },
    );

    if (res.statusCode != 200) {
      throw DailymotionApiException(
        'Failed to load Dailymotion subscriptions (HTTP ${res.statusCode}).',
      );
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final list = body['list'] as List<dynamic>? ?? const [];

    return list
        .map((item) => VideoItem.fromDailymotionJson(
              item as Map<String, dynamic>,
            ))
        .toList();
  }

  /// Searches public Dailymotion videos without requiring an account login.
  Future<List<VideoItem>> searchVideos({
    required String query,
    int page = 1,
    int limit = 20,
  }) async {
    final uri = Uri.https(
      defaultInstanceHost,
      '/videos',
      {
        'search': query.trim(),
        'fields': _videoFields,
        'page': page.toString(),
        'limit': limit.toString(),
        'sort': 'relevance',
      },
    );

    final res = await _client.get(
      uri,
      headers: {'Accept': 'application/json'},
    );

    if (res.statusCode != 200) {
      throw DailymotionApiException(
        'Dailymotion search failed (HTTP ${res.statusCode}).',
      );
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final list = body['list'] as List<dynamic>? ?? const [];

    return list
        .map((item) => VideoItem.fromDailymotionJson(
              item as Map<String, dynamic>,
            ))
        .toList();
  }

  /// Resolves a Dailymotion video's metadata and direct HLS (.m3u8) stream URL.
  Future<VideoItem> getVideoDetails(String videoId) async {
    final cleanId = videoId.trim();
    final infoUri = Uri.https(
      defaultInstanceHost,
      '/video/$cleanId',
      {'fields': _videoFields},
    );

    final infoRes = await _client.get(
      infoUri,
      headers: {'Accept': 'application/json'},
    );

    if (infoRes.statusCode != 200) {
      throw DailymotionApiException(
        'Failed to load Dailymotion video $cleanId (HTTP ${infoRes.statusCode}).',
      );
    }

    final infoJson = jsonDecode(infoRes.body) as Map<String, dynamic>;
    var item = VideoItem.fromDailymotionJson(infoJson);

    final streamUrl = await resolveHlsStreamUrl(cleanId);
    if (streamUrl != null) {
      item = item.copyWith(streamUrl: streamUrl);
    }
    return item;
  }

  /// Extracts the auto-quality HLS (.m3u8) stream URL from Dailymotion player metadata.
  Future<String?> resolveHlsStreamUrl(String videoId) async {
    final metaUri = Uri.https(
      'www.dailymotion.com',
      '/player/metadata/video/${videoId.trim()}',
    );
    final res = await _client.get(
      metaUri,
      headers: {'Accept': 'application/json'},
    );
    if (res.statusCode != 200) return null;

    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final qualities = data['qualities'] as Map<String, dynamic>?;
    final autoList = qualities?['auto'] as List<dynamic>?;
    if (autoList != null && autoList.isNotEmpty) {
      return autoList.first['url'] as String?;
    }
    return null;
  }

  /// Disconnects the saved Dailymotion account from SecureVault.
  Future<void> logout() async {
    await _vault.deleteToken(
      platform: platformId,
      instanceHost: defaultInstanceHost,
    );
  }

  /// Returns the currently connected Dailymotion token record, if any.
  Future<AuthTokenRecord?> getConnectedAccount() async {
    return _vault.getToken(
      platform: platformId,
      instanceHost: defaultInstanceHost,
    );
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/providers/dailymotion_provider.dart
// DEPENDENCIES: http: ^1.2.1 (already in pubspec.yaml from Phase 1)
//               Imports lib/core/models/video_item.dart (Step 4B)
//               Imports lib/core/storage/secure_vault.dart (Step 5A)
// VERIFY:       flutter analyze lib/providers/dailymotion_provider.dart
// NEXT FILE:    Phase 3 Step 9 — lib/ui/screens/library_screen.dart
//               (Local Bookmarks, Watch History & JSON Backup Export/Import UI)
//               Reply "next" or "yes" when ready for me to display Step 9.
// ============================================================================


