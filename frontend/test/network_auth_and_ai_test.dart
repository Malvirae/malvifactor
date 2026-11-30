import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/features/food_logger/presentation/meal_ai_estimate_sheet.dart';

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Map<String, dynamic> body, int statusCode) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  group('Offline & logout error classification', () {
    final req = RequestOptions(path: '/api/v1/auth/me');

    test('never forces logout on network, timeout, or 5xx errors', () {
      final transientErrors = <DioException>[
        DioException(
          requestOptions: req,
          type: DioExceptionType.connectionError,
          error: const SocketException('Network unreachable'),
        ),
        DioException(
          requestOptions: req,
          type: DioExceptionType.connectionTimeout,
        ),
        DioException(
          requestOptions: req,
          type: DioExceptionType.sendTimeout,
        ),
        DioException(
          requestOptions: req,
          type: DioExceptionType.receiveTimeout,
        ),
        DioException(
          requestOptions: req,
          type: DioExceptionType.unknown,
          error: const SocketException('Connection reset'),
        ),
        for (final code in [500, 502, 503, 504])
          DioException(
            requestOptions: req,
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: req,
              statusCode: code,
              data: {'detail': 'Server unavailable'},
            ),
          ),
      ];

      for (final err in transientErrors) {
        expect(shouldForceLogoutOnError(err), isFalse);
        expect(isTransientConnectivityError(err), isTrue);
      }
    });

    test('forces logout ONLY on 401 or explicit 403 account disabled', () {
      final err401 = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: req,
          statusCode: 401,
          data: {'detail': 'Could not validate credentials'},
        ),
      );
      final err403Disabled = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: req,
          statusCode: 403,
          data: {'detail': "Ce compte a été désactivé par l'administrateur."},
        ),
      );
      final err403Generic = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(
          requestOptions: req,
          statusCode: 403,
          data: {'detail': "Accès réservé à l'administrateur."},
        ),
      );

      expect(shouldForceLogoutOnError(err401), isTrue);
      expect(shouldForceLogoutOnError(err403Disabled), isTrue);
      expect(isExplicitAccountDisabledError(err403Disabled), isTrue);
      expect(shouldForceLogoutOnError(err403Generic), isFalse);
      expect(isExplicitAccountDisabledError(err403Generic), isFalse);
    });
  });

  group('AuthInterceptor offline resilience vs explicit 401 logout', () {
    late Map<String, String> tokenStore;
    late bool sessionExpiredCalled;
    late String? expiredReason;
    late bool? lastOfflineFlag;
    late bool cacheCleared;

    Dio buildDio({
      required Future<ResponseBody> Function(RequestOptions) mainHandler,
      Future<ResponseBody> Function(RequestOptions)? refreshHandler,
    }) {
      tokenStore = {
        accessTokenStorageKey: 'access-123',
        refreshTokenStorageKey: 'refresh-456',
      };
      sessionExpiredCalled = false;
      expiredReason = null;
      lastOfflineFlag = null;
      cacheCleared = false;

      final dio = Dio(BaseOptions(baseUrl: 'https://macro.example.com'));
      dio.httpClientAdapter = _StubAdapter(mainHandler);
      dio.interceptors.add(
        AuthInterceptor(
          dio: dio,
          storage: const FlutterSecureStorage(),
          readBaseUrl: () => 'https://macro.example.com',
          onSessionExpired: ({String? message}) {
            sessionExpiredCalled = true;
            expiredReason = message;
          },
          onOfflineChanged: (offline) => lastOfflineFlag = offline,
          readStorage: (key) async => tokenStore[key],
          writeStorage: (key, val) async => tokenStore[key] = val,
          deleteStorage: (key) async => tokenStore.remove(key),
          clearCachedSession: () async => cacheCleared = true,
          refreshDioBuilder: (baseUrl) {
            final refreshDio = Dio(BaseOptions(baseUrl: baseUrl));
            refreshDio.httpClientAdapter = _StubAdapter(
              refreshHandler ??
                  (opts) async => _jsonBody({'detail': 'Invalid token'}, 401),
            );
            return refreshDio;
          },
        ),
      );
      return dio;
    }

    test('preserves tokens and marks offline on connectionError', () async {
      final dio = buildDio(
        mainHandler: (opts) async {
          throw DioException(
            requestOptions: opts,
            type: DioExceptionType.connectionError,
            error: const SocketException('No internet'),
          );
        },
      );

      await expectLater(
        () => dio.get<dynamic>('/api/v1/auth/me'),
        throwsA(isA<DioException>()),
      );

      expect(sessionExpiredCalled, isFalse);
      expect(cacheCleared, isFalse);
      expect(tokenStore[accessTokenStorageKey], equals('access-123'));
      expect(tokenStore[refreshTokenStorageKey], equals('refresh-456'));
      expect(lastOfflineFlag, isTrue);
    });

    test('preserves tokens when 401 refresh fails due to network outage', () async {
      final dio = buildDio(
        mainHandler: (opts) async => _jsonBody({'detail': 'Expired'}, 401),
        refreshHandler: (opts) async {
          throw DioException(
            requestOptions: opts,
            type: DioExceptionType.connectionTimeout,
          );
        },
      );

      await expectLater(
        () => dio.get<dynamic>('/api/v1/profile'),
        throwsA(isA<DioException>()),
      );

      expect(sessionExpiredCalled, isFalse);
      expect(cacheCleared, isFalse);
      expect(tokenStore[accessTokenStorageKey], equals('access-123'));
      expect(tokenStore[refreshTokenStorageKey], equals('refresh-456'));
      expect(lastOfflineFlag, isTrue);
    });

    test('clears tokens and logs out on explicit 401 + 401 refresh failure', () async {
      final dio = buildDio(
        mainHandler: (opts) async => _jsonBody({'detail': 'Expired'}, 401),
        refreshHandler: (opts) async =>
            _jsonBody({'detail': 'Refresh revoked'}, 401),
      );

      await expectLater(
        () => dio.get<dynamic>('/api/v1/profile'),
        throwsA(isA<DioException>()),
      );

      expect(sessionExpiredCalled, isTrue);
      expect(cacheCleared, isTrue);
      expect(tokenStore[accessTokenStorageKey], isNull);
      expect(tokenStore[refreshTokenStorageKey], isNull);
      expect(lastOfflineFlag, isFalse);
    });

    test('clears tokens and logs out on explicit 403 disabled account', () async {
      final dio = buildDio(
        mainHandler: (opts) async => _jsonBody(
          {'detail': "Ce compte a été désactivé par l'administrateur."},
          403,
        ),
      );

      await expectLater(
        () => dio.get<dynamic>('/api/v1/auth/me'),
        throwsA(isA<DioException>()),
      );

      expect(sessionExpiredCalled, isTrue);
      expect(expiredReason, contains('désactivé'));
      expect(cacheCleared, isTrue);
      expect(tokenStore[accessTokenStorageKey], isNull);
      expect(tokenStore[refreshTokenStorageKey], isNull);
    });

    test('clears offline flag automatically once any request succeeds', () async {
      var failFirst = true;
      final dio = buildDio(
        mainHandler: (opts) async {
          if (failFirst) {
            failFirst = false;
            throw DioException(
              requestOptions: opts,
              type: DioExceptionType.connectionError,
            );
          }
          return _jsonBody({'ok': true}, 200);
        },
      );

      await expectLater(
        () => dio.get<dynamic>('/api/v1/profile'),
        throwsA(isA<DioException>()),
      );
      expect(lastOfflineFlag, isTrue);

      final res = await dio.get<Map<String, dynamic>>('/api/v1/profile');
      expect(res.statusCode, equals(200));
      expect(lastOfflineFlag, isFalse);
    });
  });

  group('Voice dictation text merge helper', () {
    test('appends dictated text with space without overwriting existing text', () {
      expect(mergeDictatedText('', '200 g de poulet'), equals('200 g de poulet'));
      expect(
        mergeDictatedText('Assiette de riz', 'avec 150 g de saumon'),
        equals('Assiette de riz avec 150 g de saumon'),
      );
      expect(
        mergeDictatedText('Assiette de riz   ', '  et brocolis  '),
        equals('Assiette de riz et brocolis'),
      );
      expect(
        mergeDictatedText('Déjà écrit', '   '),
        equals('Déjà écrit'),
      );
    });
  });
}
