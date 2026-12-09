// ============================================================================
// TITLE: Usher Phase 2 Step 5A — Encrypted OAuth Token Vault
// FILE: lib/core/storage/secure_vault.dart
// NOTE: Save this note in NotebookLM as: lib/core/storage/secure_vault.dart
//       Requires dependency: flutter_secure_storage: ^9.2.2 in pubspec.yaml
// ============================================================================
import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AuthTokenRecord {
  final String platform;
  final String instanceHost;
  final String accessToken;
  final String? refreshToken;
  final String? username;
  final DateTime? expiresAt;

  const AuthTokenRecord({
    required this.platform,
    required this.instanceHost,
    required this.accessToken,
    this.refreshToken,
    this.username,
    this.expiresAt,
  });

  bool get isExpired =>
      expiresAt != null && DateTime.now().toUtc().isAfter(expiresAt!);

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'instanceHost': instanceHost,
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'username': username,
        'expiresAt': expiresAt?.toIso8601String(),
      };

  factory AuthTokenRecord.fromJson(Map<String, dynamic> json) {
    final rawExpiry = json['expiresAt'] as String?;
    return AuthTokenRecord(
      platform: json['platform'] as String? ?? '',
      instanceHost: json['instanceHost'] as String? ?? '',
      accessToken: json['accessToken'] as String? ?? '',
      refreshToken: json['refreshToken'] as String?,
      username: json['username'] as String?,
      expiresAt: rawExpiry != null ? DateTime.tryParse(rawExpiry) : null,
    );
  }
}

class SecureVault {
  static const String _indexKey = 'usher_vault_account_index';

  final FlutterSecureStorage _storage;

  SecureVault({FlutterSecureStorage? storage})
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
              iOptions: IOSOptions(
                accessibility: KeychainAccessibility.first_unlock,
              ),
            );

  String _accountKey(String platform, String instanceHost) {
    final normalizedHost = instanceHost.trim().toLowerCase();
    return 'usher_token_${platform.toLowerCase()}_$normalizedHost';
  }

  Future<void> saveToken(AuthTokenRecord record) async {
    final key = _accountKey(record.platform, record.instanceHost);
    await _storage.write(key: key, value: jsonEncode(record.toJson()));

    final keys = await _readAccountKeys();
    if (!keys.contains(key)) {
      keys.add(key);
      await _storage.write(key: _indexKey, value: jsonEncode(keys));
    }
  }

  Future<AuthTokenRecord?> getToken({
    required String platform,
    required String instanceHost,
  }) async {
    final key = _accountKey(platform, instanceHost);
    final raw = await _storage.read(key: key);
    if (raw == null || raw.isEmpty) return null;
    try {
      return AuthTokenRecord.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<AuthTokenRecord>> getAllTokens() async {
    final keys = await _readAccountKeys();
    final records = <AuthTokenRecord>[];
    for (final key in keys) {
      final raw = await _storage.read(key: key);
      if (raw != null && raw.isNotEmpty) {
        try {
          records.add(
            AuthTokenRecord.fromJson(jsonDecode(raw) as Map<String, dynamic>),
          );
        } catch (_) {}
      }
    }
    return records;
  }

  Future<void> deleteToken({
    required String platform,
    required String instanceHost,
  }) async {
    final key = _accountKey(platform, instanceHost);
    await _storage.delete(key: key);

    final keys = await _readAccountKeys();
    if (keys.remove(key)) {
      await _storage.write(key: _indexKey, value: jsonEncode(keys));
    }
  }

  Future<void> clearAll() async {
    final keys = await _readAccountKeys();
    for (final key in keys) {
      await _storage.delete(key: key);
    }
    await _storage.delete(key: _indexKey);
  }

  Future<List<String>> _readAccountKeys() async {
    final raw = await _storage.read(key: _indexKey);
    if (raw == null || raw.isEmpty) return <String>[];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => e.toString())
          .toList();
    } catch (_) {
      return <String>[];
    }
  }
}

// ============================================================================
// ENDING COMMENT — SAVE INSTRUCTIONS & NEXT STEP
// SAVE NOTE AS: lib/core/storage/secure_vault.dart
// DEPENDENCY:   flutter_secure_storage: ^9.2.2 in pubspec.yaml
// VERIFY:       flutter pub get && flutter analyze lib/core/storage/secure_vault.dart
// NEXT FILE:    Phase 2 Step 5B — lib/core/storage/local_library.dart
//               Reply "yes" or "next" when ready for me to display File 2.
// ============================================================================


