import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:volward/ai/platform_auth_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const baseUrl = 'https://example.test/v1';
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final storage = <String, String>{};

  // exp = 2000000000 (2033-05-18)
  const validToken = 'eyJhbGciOiJub25lIn0.eyJleHAiOjIwMDAwMDAwMDB9.sig';

  setUp(() async {
    storage.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments as Map;
          final key = args['key'] as String;
          switch (call.method) {
            case 'read':
              return storage[key];
            case 'write':
              storage[key] = args['value'] as String;
              return null;
            case 'delete':
              storage.remove(key);
              return null;
            default:
              return null;
          }
        });
    PlatformAuthStore.instance.configureForTest(baseUrl: baseUrl);
    await PlatformAuthStore.instance.debugSetUserToken(null);
  });

  tearDown(() async {
    PlatformAuthStore.instance.configureForTest();
    await PlatformAuthStore.instance.debugSetUserToken(null);
    storage.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  void seedDeviceUuid([String uuid = 'dev-uuid']) {
    storage['volward_device_uuid'] = uuid;
  }

  test('logout during rate-limited refresh cannot return old token', () async {
    final auth = PlatformAuthStore.instance;
    seedDeviceUuid();
    await auth.debugSetUserToken('expired-token');
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    auth.configureForTest(
      baseUrl: baseUrl,
      client: MockClient((_) {
        entered.complete();
        return response.future;
      }),
    );
    final pending = auth.ensureUserToken();
    await entered.future;
    await auth.clearUserToken();
    response.complete(http.Response('{}', 429));
    expect(await pending, isNull);
  });

  test('token read cannot return a superseded session', () async {
    final auth = PlatformAuthStore.instance;
    await auth.debugSetUserToken(validToken);
    final pending = auth.ensureUserToken();
    await auth.debugSetUserToken(null);
    expect(await pending, isNull);
  });

  test(
    'device initialization shares one registration through persistence',
    () async {
      seedDeviceUuid();
      final entered = Completer<void>();
      final response = Completer<http.Response>();
      var requests = 0;
      PlatformAuthStore.instance.configureForTest(
        baseUrl: baseUrl,
        client: MockClient((_) {
          requests++;
          if (!entered.isCompleted) entered.complete();
          return response.future;
        }),
      );
      final first = PlatformAuthStore.instance.ensureDeviceRegistered();
      final second = PlatformAuthStore.instance.ensureDeviceRegistered();
      await entered.future;
      expect(identical(first, second), isTrue);
      response.complete(http.Response(jsonEncode({'token': 'device'}), 200));
      expect(await first, 'device');
      expect(await second, 'device');
      expect(requests, 1);
    },
  );

  test(
    'logout waits behind a blocked credential write then deletes it',
    () async {
      seedDeviceUuid();
      final writing = Completer<void>();
      final release = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            final args = call.arguments as Map;
            final key = args['key'] as String;
            if (call.method == 'read') return storage[key];
            if (call.method == 'write') {
              if (key == 'volward_platform_token') {
                writing.complete();
                await release.future;
              }
              storage[key] = args['value'] as String;
            }
            if (call.method == 'delete') storage.remove(key);
            return null;
          });
      PlatformAuthStore.instance.configureForTest(
        baseUrl: baseUrl,
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'token': validToken, 'email': 'old@example.com'}),
            200,
          ),
        ),
      );
      final refresh = PlatformAuthStore.instance.refreshSession();
      await writing.future;
      final logout = PlatformAuthStore.instance.clearUserToken();
      release.complete();
      expect(await refresh, isNull);
      await logout;
      expect(await PlatformAuthStore.instance.userToken(), isNull);
      expect(storage['volward_platform_token'], isNull);
      expect(storage['volward_platform_email'], isNull);
    },
  );

  test('logout fences an in-flight refresh response', () async {
    seedDeviceUuid();
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    PlatformAuthStore.instance.configureForTest(
      baseUrl: baseUrl,
      client: MockClient((_) {
        entered.complete();
        return response.future;
      }),
    );
    final pending = PlatformAuthStore.instance.refreshSession();
    await entered.future;
    await PlatformAuthStore.instance.clearUserToken();
    response.complete(http.Response(jsonEncode({'token': validToken}), 200));
    expect(await pending, isNull);
    expect(await PlatformAuthStore.instance.userToken(), isNull);
    expect(storage['volward_platform_token'], isNull);
  });

  test('old me 401 cannot clear a newer login', () async {
    await PlatformAuthStore.instance.debugSetUserToken('old');
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    PlatformAuthStore.instance.configureForTest(
      baseUrl: baseUrl,
      client: MockClient((_) {
        entered.complete();
        return response.future;
      }),
    );
    final pending = PlatformAuthStore.instance.currentUser();
    await entered.future;
    await PlatformAuthStore.instance.debugSetUserToken(validToken);
    response.complete(http.Response('{}', 401));
    expect(await pending, isNull);
    expect(await PlatformAuthStore.instance.userToken(), validToken);
  });

  test('refreshSession 200 stores token and returns user', () async {
    seedDeviceUuid();
    final client = MockClient((req) async {
      expect(req.url.toString(), '$baseUrl/auth/refresh');
      expect(jsonDecode(req.body), {'device_uuid': 'dev-uuid'});
      return http.Response(
        jsonEncode({
          'token': validToken,
          'user_id': 'u1',
          'email': 'a@b.com',
          'credits': 5,
        }),
        200,
      );
    });
    PlatformAuthStore.instance.configureForTest(
      client: client,
      baseUrl: baseUrl,
    );

    final user = await PlatformAuthStore.instance.refreshSession();
    expect(user?.userId, 'u1');
    expect(user?.email, 'a@b.com');
    expect(user?.credits, 5);
    expect(await PlatformAuthStore.instance.userToken(), validToken);
  });

  test('refreshSession 403 returns null', () async {
    seedDeviceUuid();
    final client = MockClient((req) async => http.Response('{}', 403));
    PlatformAuthStore.instance.configureForTest(
      client: client,
      baseUrl: baseUrl,
    );

    expect(await PlatformAuthStore.instance.refreshSession(), isNull);
  });

  test(
    'refreshSession 404 calls ensureDeviceRegistered and returns null',
    () async {
      seedDeviceUuid();
      var registerCalled = false;
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/auth/refresh')) {
          return http.Response('{}', 404);
        }
        if (req.url.path.endsWith('/device/register')) {
          registerCalled = true;
          return http.Response(jsonEncode({'token': 'device-token'}), 200);
        }
        fail('unexpected request: ${req.url}');
      });
      PlatformAuthStore.instance.configureForTest(
        client: client,
        baseUrl: baseUrl,
      );

      expect(await PlatformAuthStore.instance.refreshSession(), isNull);
      expect(registerCalled, isTrue);
    },
  );

  test('refreshSession 429 throws refresh_rate_limited', () async {
    seedDeviceUuid();
    final client = MockClient((req) async => http.Response('{}', 429));
    PlatformAuthStore.instance.configureForTest(
      client: client,
      baseUrl: baseUrl,
    );

    await expectLater(
      PlatformAuthStore.instance.refreshSession(),
      throwsA(predicate((e) => e.toString().contains('refresh_rate_limited'))),
    );
  });

  test('refreshSession 500 throws session_expired', () async {
    seedDeviceUuid();
    final client = MockClient((req) async => http.Response('{}', 500));
    PlatformAuthStore.instance.configureForTest(
      client: client,
      baseUrl: baseUrl,
    );

    await expectLater(
      PlatformAuthStore.instance.refreshSession(),
      throwsA(predicate((e) => e.toString().contains('session_expired'))),
    );
  });

  test('refreshSession returns null when device uuid missing', () async {
    var called = false;
    final client = MockClient((req) async {
      called = true;
      return http.Response('{}', 200);
    });
    PlatformAuthStore.instance.configureForTest(
      client: client,
      baseUrl: baseUrl,
    );

    expect(await PlatformAuthStore.instance.refreshSession(), isNull);
    expect(called, isFalse);
  });

  test(
    'ensureUserToken returns existing token when not expiring soon',
    () async {
      await PlatformAuthStore.instance.debugSetUserToken(validToken);
      var called = false;
      final client = MockClient((req) async {
        called = true;
        return http.Response('{}', 200);
      });
      PlatformAuthStore.instance.configureForTest(
        client: client,
        baseUrl: baseUrl,
      );

      final token = await PlatformAuthStore.instance.ensureUserToken();
      expect(token, validToken);
      expect(called, isFalse);
    },
  );

  test('ensureUserToken keeps existing token on refresh 429', () async {
    seedDeviceUuid();
    const expiringToken = 'eyJhbGciOiJub25lIn0.eyJleHAiOjE.sig';
    await PlatformAuthStore.instance.debugSetUserToken(expiringToken);
    final client = MockClient((req) async => http.Response('{}', 429));
    PlatformAuthStore.instance.configureForTest(
      client: client,
      baseUrl: baseUrl,
    );

    final token = await PlatformAuthStore.instance.ensureUserToken();
    expect(token, expiringToken);
  });

  test(
    'restorePlatformUser falls back to currentUser on refresh 429',
    () async {
      seedDeviceUuid();
      const expiringToken = 'eyJhbGciOiJub25lIn0.eyJleHAiOjE.sig';
      await PlatformAuthStore.instance.debugSetUserToken(expiringToken);
      storage['volward_device_token'] = 'device-token';

      final client = MockClient((req) async {
        if (req.url.path.endsWith('/auth/refresh')) {
          return http.Response('{}', 429);
        }
        if (req.url.path.endsWith('/auth/me')) {
          return http.Response(
            jsonEncode({'user_id': 'u1', 'email': 'a@b.com', 'credits': 3}),
            200,
          );
        }
        fail('unexpected request: ${req.url}');
      });
      PlatformAuthStore.instance.configureForTest(
        client: client,
        baseUrl: baseUrl,
      );

      final user = await PlatformAuthStore.instance.restorePlatformUser();
      expect(user?.email, 'a@b.com');
      expect(user?.credits, 3);
    },
  );

  test('ensureUserToken refreshes when token expiring soon', () async {
    seedDeviceUuid();
    // exp = 1 (1970) — always expiring soon
    const expiredToken = 'eyJhbGciOiJub25lIn0.eyJleHAiOjE.sig';
    await PlatformAuthStore.instance.debugSetUserToken(expiredToken);

    final client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'token': validToken,
          'user_id': 'u1',
          'email': 'a@b.com',
          'credits': 0,
        }),
        200,
      );
    });
    PlatformAuthStore.instance.configureForTest(
      client: client,
      baseUrl: baseUrl,
    );

    final token = await PlatformAuthStore.instance.ensureUserToken();
    expect(token, validToken);
  });
}
