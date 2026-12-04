import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../../features/ai_coverage/domain/jwt_utils.dart';

class PlatformUser {
  const PlatformUser({
    required this.userId,
    required this.email,
    required this.credits,
  });

  final String userId;
  final String email;
  final int credits;

  factory PlatformUser.fromJson(Map<String, dynamic> j) => PlatformUser(
    userId: (j['user_id'] ?? j['id'] ?? '') as String,
    email: (j['email'] ?? '') as String,
    credits: (j['credits'] as num?)?.toInt() ?? 0,
  );
}

/// Device + user JWT store for Volward Platform mode.
class PlatformAuthStore {
  PlatformAuthStore._();
  static final PlatformAuthStore instance = PlatformAuthStore._();

  static const _kUserToken = 'volward_platform_token';
  static const _kDeviceUuid = 'volward_device_uuid';
  static const _kDeviceToken = 'volward_device_token';
  static const _kCachedEmail = 'volward_platform_email';

  static const defaultBaseUrl = String.fromEnvironment(
    'VOLWARD_API_BASE',
    defaultValue: 'https://api.volwardapp.com/v1',
  );

  final _secure = const FlutterSecureStorage(
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );

  final http.Client _ownedClient = http.Client();
  http.Client? _client;
  int _sessionEpoch = 0;
  Future<void>? _storageTail;
  Future<String>? _deviceRegistration;

  Future<void> _commit(
    int epoch,
    Future<void> Function() action, {
    bool force = false,
  }) {
    final previous = _storageTail;
    Future<void> run() async {
      if (previous != null) await previous;
      if (force || epoch == _sessionEpoch) await action();
    }

    final result = run();
    final tail = result.catchError((Object _) {});
    _storageTail = tail;
    tail.then((_) {
      if (identical(_storageTail, tail)) _storageTail = null;
    });
    return result;
  }

  String? _baseUrlOverride;

  @visibleForTesting
  String? debugUserToken;

  bool _debugTokenMode = false;

  @visibleForTesting
  void configureForTest({http.Client? client, String? baseUrl}) {
    _client = client;
    _baseUrlOverride = baseUrl;
  }

  @visibleForTesting
  Future<void> debugSetUserToken(String? token) async {
    _sessionEpoch++;
    _debugTokenMode = true;
    debugUserToken = token;
  }

  String get _base {
    final value = _baseUrlOverride ?? defaultBaseUrl;
    if (value.trim().isEmpty) {
      throw StateError('platform_api_unconfigured');
    }
    return value;
  }

  /// Resolved platform API base URL (includes `/v1` suffix when configured).
  String get baseUrl => _base;

  http.Client get _http => _client ?? _ownedClient;

  /// Shared HTTP client for platform API calls (including billing).
  http.Client get httpClient => _http;

  Future<String?> userToken() async {
    if (_debugTokenMode) return debugUserToken;
    return _secure.read(key: _kUserToken);
  }

  int get sessionEpoch => _sessionEpoch;

  Future<void> clearUserTokenIfCurrent(int epoch) async {
    if (epoch == _sessionEpoch) await clearUserToken();
  }

  Future<void> clearUserToken() async {
    final epoch = ++_sessionEpoch;
    debugUserToken = null;
    await _commit(epoch, () async {
      await _secure.delete(key: _kUserToken);
      await _secure.delete(key: _kCachedEmail);
    }, force: true);
  }

  Future<String> ensureDeviceRegistered() {
    final pending = _deviceRegistration;
    if (pending != null) return pending;
    final operation = _registerDevice();
    _deviceRegistration = operation;
    operation.then(
      (_) {
        if (identical(_deviceRegistration, operation)) {
          _deviceRegistration = null;
        }
      },
      onError: (Object _, StackTrace __) {
        if (identical(_deviceRegistration, operation)) {
          _deviceRegistration = null;
        }
      },
    );
    return operation;
  }

  Future<String> _registerDevice() async {
    var uuid = await _secure.read(key: _kDeviceUuid);
    if (uuid == null || uuid.isEmpty) {
      uuid = _newUuidV4();
      await _secure.write(key: _kDeviceUuid, value: uuid);
    }

    final existingDeviceToken = await _secure.read(key: _kDeviceToken);
    final existingUser = await userToken();
    if (existingUser != null && existingUser.isNotEmpty) {
      return existingUser;
    }
    if (existingDeviceToken != null && existingDeviceToken.isNotEmpty) {
      return existingDeviceToken;
    }

    String appVersion = '0.0.0';
    try {
      final info = await PackageInfo.fromPlatform();
      appVersion = info.version;
    } catch (_) {}

    final platform = Platform.isMacOS
        ? 'macos'
        : Platform.isWindows
        ? 'windows'
        : Platform.isLinux
        ? 'linux'
        : 'unknown';

    final res = await _http
        .post(
          Uri.parse('$_base/device/register'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'device_uuid': uuid,
            'platform': platform,
            'app_version': appVersion,
          }),
        )
        .timeout(const Duration(seconds: 30));

    if (res.statusCode != 200) {
      throw Exception('device_register_failed:${res.statusCode}');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final token = body['token'] as String?;
    if (token == null || token.isEmpty) {
      throw Exception('device_register_failed:missing_token');
    }
    await _secure.write(key: _kDeviceToken, value: token);
    return token;
  }

  Future<void> requestOtp(String email) async {
    final deviceToken = await ensureDeviceRegistered();
    final res = await _http
        .post(
          Uri.parse('$_base/auth/request-otp'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $deviceToken',
          },
          body: jsonEncode({'email': email.trim()}),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode == 429) {
      throw Exception('otp_resend_too_soon');
    }
    if (res.statusCode != 200) {
      throw Exception('otp_request_failed:${res.statusCode}');
    }
  }

  Future<PlatformUser> verifyOtp(String email, String code) async {
    final epoch = ++_sessionEpoch;
    final deviceToken = await ensureDeviceRegistered();
    final uuid = await _secure.read(key: _kDeviceUuid);
    final res = await _http
        .post(
          Uri.parse('$_base/auth/verify-otp'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $deviceToken',
          },
          body: jsonEncode({
            'email': email.trim(),
            'code': code.trim(),
            'device_uuid': uuid,
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) {
      throw Exception('otp_verify_failed:${res.statusCode}');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final token = body['token'] as String?;
    if (token == null || token.isEmpty) {
      throw Exception('otp_verify_failed:missing_token');
    }
    await _commit(epoch, () async {
      await _secure.write(key: _kUserToken, value: token);
      await _secure.write(key: _kCachedEmail, value: email.trim());
      if (epoch == _sessionEpoch) debugUserToken = token;
    });
    if (epoch != _sessionEpoch) throw StateError('session_changed');
    return PlatformUser.fromJson(body);
  }

  Future<PlatformUser?> refreshSession() async {
    final epoch = _sessionEpoch;
    final uuid = await _secure.read(key: _kDeviceUuid);
    if (uuid == null || uuid.isEmpty) return null;

    final res = await _http
        .post(
          Uri.parse('$_base/auth/refresh'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'device_uuid': uuid}),
        )
        .timeout(const Duration(seconds: 30));

    if (res.statusCode == 403) return null;
    if (res.statusCode == 404) {
      await ensureDeviceRegistered();
      return null;
    }
    if (res.statusCode == 429) {
      throw Exception('refresh_rate_limited');
    }
    if (res.statusCode != 200) {
      throw Exception('session_expired');
    }
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    final token = body['token'] as String?;
    if (token == null || token.isEmpty) {
      throw Exception('session_expired');
    }
    final email = body['email'] as String? ?? '';
    await _commit(epoch, () async {
      await _secure.write(key: _kUserToken, value: token);
      if (email.isNotEmpty) {
        await _secure.write(key: _kCachedEmail, value: email);
      }
      if (epoch == _sessionEpoch) debugUserToken = token;
    });
    if (epoch != _sessionEpoch) return null;
    return PlatformUser.fromJson(body);
  }

  Future<String?> ensureUserToken() async {
    final epoch = _sessionEpoch;
    final existing = await userToken();
    if (epoch != _sessionEpoch) return null;
    if (existing != null &&
        existing.isNotEmpty &&
        !isJwtExpiringSoon(existing)) {
      return existing;
    }
    try {
      final user = await refreshSession();
      if (epoch != _sessionEpoch) return null;
      if (user == null) return existing;
      final refreshedToken = await userToken();
      return epoch == _sessionEpoch ? refreshedToken : null;
    } on Exception catch (e) {
      if (epoch != _sessionEpoch) return null;
      if (existing != null &&
          existing.isNotEmpty &&
          e.toString().contains('refresh_rate_limited')) {
        return existing;
      }
      rethrow;
    }
  }

  /// Refreshes when needed and returns the linked user profile for settings UI.
  Future<PlatformUser?> restorePlatformUser() async {
    await ensureDeviceRegistered();
    final existing = await userToken();
    final needsRefresh =
        existing == null || existing.isEmpty || isJwtExpiringSoon(existing);

    if (needsRefresh) {
      try {
        final refreshed = await refreshSession();
        if (refreshed != null) return refreshed;
      } on Exception catch (e) {
        if (existing != null &&
            existing.isNotEmpty &&
            e.toString().contains('refresh_rate_limited')) {
          return currentUser();
        }
        rethrow;
      }
    }
    return currentUser();
  }

  Future<PlatformUser?> currentUser() async {
    final epoch = _sessionEpoch;
    final token = await userToken();
    if (token == null || token.isEmpty) return null;
    final res = await _http
        .get(
          Uri.parse('$_base/auth/me'),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 30));
    if (epoch != _sessionEpoch) return null;
    if (res.statusCode == 401) {
      await clearUserToken();
      return null;
    }
    if (res.statusCode != 200) return null;
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    return PlatformUser.fromJson(body);
  }

  static String _newUuidV4() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    String hex(int i) => i.toRadixString(16).padLeft(2, '0');
    final h = b.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}
