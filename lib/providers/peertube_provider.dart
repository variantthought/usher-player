// ============================================================================
// TITLE: Usher Phase 2 Step 6 — PeerTube OAuth 2.0 & API Provider
// FILE: lib/providers/peertube_provider.dart
// NOTE: Save this note in NotebookLM as: lib/providers/peertube_provider.dart
//       Requires dependency: http: ^1.2.1 in pubspec.yaml (already added in Phase 1)
//       Imports:
//         - lib/core/models/video_item.dart (Step 4B)
//         - lib/core/storage/secure_vault.dart (Step 5A)
// ============================================================================
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../core/models/video_item.dart';
import '../core/storage/secure_vault.dart';

class PeerTubeAuthException implements Exception {
  final String message;
  const PeerTubeAuthException(this.message);

  @override
  String toString() => 'PeerTubeAuthException: $message';
}

class PeerTubeProvider {
  static const String platformId = 'peertube';

  final SecureVault _vault;
  final http.Client _client;

  PeerTubeProvider({
    required SecureVault vault,
    http.Client? client,
  })  : _vault = vault,
        _client = client ?? http.Client();

  String _normalizeHost(String rawHost) {
    var host = rawHost.trim().toLowerCase();
    host = host.replaceFirst(RegExp(r'^https?://'), '');
    if (host.endsWith('/')) {
      host = host.substring(0, host.length - 1);
    }
    return host;
  }

  /// Authenticates against any European/federated PeerTube instance using
  /// dynamic OAuth 2.0 client registration + password grant, and stores tokens
  /// in SecureVault.
  Future<AuthTokenRecord> login({
    required String instanceHost,
    required String username,
    required String password,
  }) async {
    final host = _normalizeHost(instanceHost);
    if (host.isEmpty) {
      throw const PeerTubeAuthException('PeerTube instance host is required.');
    }

    // 1. Dynamically register OAuth client credentials on the target instance
    final clientUri = Uri.https(host, '/api/v1/oauth-clients/local');
    final clientRes = await _client.get(clientUri);
    if (clientRes.statusCode != 200) {
      throw PeerTubeAuthException(
        'Failed to fetch OAuth client from $host (HTTP ${clientRes.statusCode}).',
      );
    }

    final clientJson = jsonDecode(clientRes.body) as Map<String, dynamic>;
    final clientId = clientJson['client_id'] as String?;
    final clientSecret = clientJson['client_secret'] as String?;
    if (clientId == null || clientSecret == null) {
      throw PeerTubeAuthException('Invalid OAuth client payload from $host.');
    }

    // 2. Exchange credentials for OAuth 2.0 Bearer access & refresh tokens
    final tokenUri = Uri.https(host, '/api/v1/users/token');
    final tokenRes = await _client.post(
      tokenUri,
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'client_id': clientId,
        'client_secret': clientSecret,
        'grant_type': 'password',
        'response_type': 'code',
        'username': username.trim(),
        'password': password,
      },
    );

    if (tokenRes.statusCode != 200) {
      throw PeerTubeAuthException(
        'Login rejected by $host (HTTP ${tokenRes.statusCode}). Check credentials.',
      );
    }

    final tokenJson = jsonDecode(tokenRes.body) as Map<String, dynamic>;
    final accessToken = tokenJson['access_token'] as String?;
    final refreshToken = tokenJson['refresh_token'] as String?;
    final expiresIn = tokenJson['expires_in'] as int?;

    if (accessToken == null || accessToken.isEmpty) {
      throw PeerTubeAuthException('Missing access_token in response from $host.');
    }

    final record = AuthTokenRecord(
      platform: platformId,
      instanceHost: host,
      accessToken: accessToken,
      refreshToken: refreshToken,
      username: username.trim(),
      expiresAt: expiresIn != null
          ? DateTime.now().toUtc().add(Duration(seconds: expiresIn))
          : null,
    );

    await _vault.saveToken(record);
    return record;
  }

  /// Refreshes an expired access token using the stored refresh token.
  Future<AuthTokenRecord?> refreshTokenIfNeeded(String instanceHost) async {
    final host = _normalizeHost(instanceHost);
    final existing = await _vault.getToken(
      platform: platformId,
      instanceHost: host,
    );
    if (existing == null) return null;
    if (!existing.isExpired || existing.refreshToken == null) {
      return existing;
    }

    final clientUri = Uri.https(host, '/api/v1/oauth-clients/local');
    final clientRes = await _client.get(clientUri);
    if (clientRes.statusCode != 200) return existing;

    final clientJson = jsonDecode(clientRes.body) as Map<String, dynamic>;
    final clientId = clientJson['client_id'] as String?;
    final clientSecret = clientJson['client_secret'] as String?;
    if (clientId == null || clientSecret == null) return existing;

    final tokenUri = Uri.https(host, '/api/v1/users/token');
    final tokenRes = await _client.post(
      tokenUri,
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: {
        'client_id': clientId,
        'client_secret': clientSecret,
        'grant_type': 'refresh_token',
        'refresh_token': existing.refreshToken!,
      },
    );

    if (tokenRes.statusCode != 200) return existing;

    final tokenJson = jsonDecode(tokenRes.body) as Map<String, dynamic>;
    final newAccess = tokenJson['access_token'] as String?;
    final newRefresh = tokenJson['refresh_token'] as String? ?? existing.refreshToken;
    final expiresIn = tokenJson['expires_in'] as int?;

    if (newAccess == null || newAccess.isEmpty) return existing;

    final updated = AuthTokenRecord(
      platform: platformId,
      instanceHost: host,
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

  /// Fetches authenticated subscription feed videos from a logged-in PeerTube instance.
  Future<List<VideoItem>> fetchSubscriptionsFeed({
    required String instanceHost,
    int count = 20,
    int start = 0,
  }) async {
    final host = _normalizeHost(instanceHost);
    final record = await refreshTokenIfNeeded(host);
    if (record == null) {
      throw PeerTubeAuthException('No saved session found for $host.');
    }

    final uri = Uri.https(
      host,
      '/api/v1/users/me/subscriptions/videos',
      {
        'count': count.toString(),
        'start': start.toString(),
        'sort': '-publishedAt',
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
      throw PeerTubeAuthException(
        'Failed to load subscriptions from $host (HTTP ${res.statusCode}).',
      );
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final data = body['data'] as List<dynamic>? ?? const [];

    return data
        .map((item) => VideoItem.fromPeerTubeJson(
              item as Map<String, dynamic>,
              instanceHost: host,
            ))
        .toList();
  }

  /// Searches public videos on any PeerTube instance without requiring an account.
  Future<List<VideoItem>> searchVideos({
    required String instanceHost,
    required String query,
    int count = 20,
    int start = 0,
  }) async {
    final host = _normalizeHost(instanceHost);
    final uri = Uri.https(
      host,
      '/api/v1/search/videos',
      {
        'search': query.trim(),
        'count': count.toString(),
        'start': start.toString(),
        'sort': '-match',
      },
    );

    final res = await _client.get(
      uri,
      headers: {'Accept': 'application/json'},
    );

    if (res.statusCode != 200) {
      throw PeerTubeAuthException(
        'Search failed on $host (HTTP ${res.statusCode}).',
      );
    }

    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final data = body['data'] as List<dynamic>? ?? const [];

    return data
        .map((item) => VideoItem.fromPeerTubeJson(
              item as Map<String, dynamic>,
              instanceHost: host,
            ))
        .toList();
  }

  /// Resolves a single PeerTube video's full details and direct HLS/MP4 streamUrl.
  Future<VideoItem> getVideoDetails({
    required String instanceHost,
    required String videoId,
  }) async {
    final host = _normalizeHost(instanceHost);
    final uri = Uri.https(host, '/api/v1/videos/$videoId');
    final res = await _client.get(
      uri,
      headers: {'Accept': 'application/json'},
    );

    if (res.statusCode != 200) {
      throw PeerTubeAuthException(
        'Failed to load video $videoId from $host (HTTP ${res.statusCode}).',
      );
    }

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return VideoItem.fromPeerTubeJson(json, instanceHost: host);
  }

  /// Logs out of a specific PeerTube instance and deletes its stored tokens.
  Future<void> logout(String instanceHost) async {
    final host = _normalizeHost(instanceHost);
    await _vault.deleteToken(platform: platformId, instanceHost: host);
  }

  /// Returns all currently connected PeerTube accounts from SecureVault.
  Future<List<AuthTokenRecord>> getConnectedAccounts() async {
    final all = await _vault.getAllTokens();
    return all.where((r) => r.platform == platformId).toList();
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/providers/peertube_provider.dart
// DEPENDENCIES: http: ^1.2.1 (already in pubspec.yaml from Phase 1)
//               Imports lib/core/models/video_item.dart (Step 4B)
//               Imports lib/core/storage/secure_vault.dart (Step 5A)
// VERIFY:       flutter analyze lib/providers/peertube_provider.dart
// NEXT FILE:    Phase 2 Step 7 — lib/ui/screens/server_login_screen.dart
//               (PeerTube Multi-Server Login & Connected Accounts UI)
//               Reply "next" or "yes" when ready for me to display Step 7.
// ============================================================================


