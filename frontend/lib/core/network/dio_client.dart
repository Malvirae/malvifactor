import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:malvifactor/core/config/server_config_provider.dart';
import 'package:malvifactor/core/network/network_error_utils.dart';
import 'package:malvifactor/core/storage/session_cache.dart';

export 'package:malvifactor/core/network/network_error_utils.dart';

const String accessTokenStorageKey = 'malvifactor_access_token';
const String refreshTokenStorageKey = 'malvifactor_refresh_token';

class SessionExpiredEvent {
  const SessionExpiredEvent({
    required this.count,
    this.message,
  });

  final int count;
  final String? message;
}

class SessionExpiredNotifier extends StateNotifier<SessionExpiredEvent> {
  SessionExpiredNotifier() : super(const SessionExpiredEvent(count: 0));

  void notifyExpired({String? message}) {
    state = SessionExpiredEvent(
      count: state.count + 1,
      message: message,
    );
  }
}

final sessionExpiredProvider =
    StateNotifierProvider<SessionExpiredNotifier, SessionExpiredEvent>(
  (ref) => SessionExpiredNotifier(),
);

class OfflineStateNotifier extends StateNotifier<bool> {
  OfflineStateNotifier() : super(false);

  void setOffline(bool offline) {
    if (state != offline) {
      state = offline;
    }
  }
}

final isOfflineProvider = StateNotifierProvider<OfflineStateNotifier, bool>(
  (ref) => OfflineStateNotifier(),
);

enum _RefreshStatus { refreshed, unauthorized, disabled, transientError }

class _RefreshOutcome {
  const _RefreshOutcome(this.status, {this.reason});

  final _RefreshStatus status;
  final String? reason;
}

class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required this.dio,
    required this.storage,
    required this.readBaseUrl,
    required this.onSessionExpired,
    this.onOfflineChanged,
    Future<String?> Function(String key)? readStorage,
    Future<void> Function(String key, String value)? writeStorage,
    Future<void> Function(String key)? deleteStorage,
    Future<void> Function()? clearCachedSession,
    Dio Function(String baseUrl)? refreshDioBuilder,
  })  : _readStorage = readStorage ?? ((key) => storage.read(key: key)),
        _writeStorage =
            writeStorage ?? ((key, val) => storage.write(key: key, value: val)),
        _deleteStorage = deleteStorage ?? ((key) => storage.delete(key: key)),
        _clearCachedSession = clearCachedSession ?? SessionCache.clearAll,
        _refreshDioBuilder = refreshDioBuilder ?? _defaultRefreshDio;

  final Dio dio;
  final FlutterSecureStorage storage;
  final String Function() readBaseUrl;
  final void Function({String? message}) onSessionExpired;
  final void Function(bool isOffline)? onOfflineChanged;

  final Future<String?> Function(String key) _readStorage;
  final Future<void> Function(String key, String value) _writeStorage;
  final Future<void> Function(String key) _deleteStorage;
  final Future<void> Function() _clearCachedSession;
  final Dio Function(String baseUrl) _refreshDioBuilder;

  Completer<_RefreshOutcome>? _refreshCompleter;

  static Dio _defaultRefreshDio(String baseUrl) {
    return Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
        headers: {'Content-Type': 'application/json'},
      ),
    );
  }

  Future<void> _expireAndClearSession({String? message}) async {
    await _deleteStorage(accessTokenStorageKey);
    await _deleteStorage(refreshTokenStorageKey);
    await _clearCachedSession();
    onOfflineChanged?.call(false);
    onSessionExpired(message: message);
  }

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    options.baseUrl = readBaseUrl();
    final skipAuth = options.extra['skipAuth'] == true;
    if (!skipAuth) {
      final token = await _readStorage(accessTokenStorageKey);
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $token';
      }
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    onOfflineChanged?.call(false);
    handler.next(response);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    // 1. NEVER log out on connectivity failures or 5xx outages.
    if (isTransientConnectivityError(err)) {
      onOfflineChanged?.call(true);
      handler.next(err);
      return;
    }

    final statusCode = err.response?.statusCode;
    final options = err.requestOptions;
    final skipAuth = options.extra['skipAuth'] == true;
    final alreadyRetried = options.extra['retried'] == true;

    // Server replied cleanly with a non-5xx status -> we are online.
    if (statusCode != null && statusCode < 500) {
      onOfflineChanged?.call(false);
    }

    // 2. Explicit HTTP 403 account disabled -> force logout with server reason.
    if (!skipAuth && isExplicitAccountDisabledError(err)) {
      await _expireAndClearSession(
        message: extractApiErrorDetail(err.response?.data) ??
            'Ce compte a été désactivé par l’administrateur.',
      );
      handler.next(err);
      return;
    }

    // 3. Non-401 or skipAuth requests are passed through untouched.
    if (statusCode != 401 || skipAuth) {
      handler.next(err);
      return;
    }

    // 4. Already retried after refresh and STILL received explicit 401 -> expire.
    if (alreadyRetried) {
      await _expireAndClearSession();
      handler.next(err);
      return;
    }

    // 5. Try token refresh before concluding the session expired.
    final outcome = await _refreshTokens();
    switch (outcome.status) {
      case _RefreshStatus.transientError:
        // Network/5xx error during refresh: keep tokens and switch to offline mode.
        onOfflineChanged?.call(true);
        handler.next(err);
        return;
      case _RefreshStatus.unauthorized:
      case _RefreshStatus.disabled:
        await _expireAndClearSession(message: outcome.reason);
        handler.next(err);
        return;
      case _RefreshStatus.refreshed:
        break;
    }

    final newAccessToken = await _readStorage(accessTokenStorageKey);
    if (newAccessToken == null || newAccessToken.isEmpty) {
      await _expireAndClearSession();
      handler.next(err);
      return;
    }

    final retryOptions = options.copyWith(
      baseUrl: readBaseUrl(),
      headers: {
        ...options.headers,
        'Authorization': 'Bearer $newAccessToken',
      },
      extra: {
        ...options.extra,
        'retried': true,
      },
    );

    try {
      final response = await dio.fetch<dynamic>(retryOptions);
      onOfflineChanged?.call(false);
      handler.resolve(response);
    } on DioException catch (retryErr) {
      if (isTransientConnectivityError(retryErr)) {
        onOfflineChanged?.call(true);
      } else if (shouldForceLogoutOnError(retryErr)) {
        await _expireAndClearSession(
          message: extractApiErrorDetail(retryErr.response?.data),
        );
      }
      handler.next(retryErr);
    }
  }

  Future<_RefreshOutcome> _refreshTokens() async {
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    final completer = Completer<_RefreshOutcome>();
    _refreshCompleter = completer;

    try {
      final refreshToken = await _readStorage(refreshTokenStorageKey);
      if (refreshToken == null || refreshToken.isEmpty) {
        const res = _RefreshOutcome(_RefreshStatus.unauthorized);
        completer.complete(res);
        return res;
      }

      final refreshDio = _refreshDioBuilder(readBaseUrl());
      final response = await refreshDio.post<Map<String, dynamic>>(
        '/api/v1/auth/refresh',
        data: {'refresh_token': refreshToken},
      );

      final data = response.data;
      final newAccess = data?['access_token'] as String?;
      final newRefresh = data?['refresh_token'] as String?;
      if (newAccess == null || newRefresh == null) {
        const res = _RefreshOutcome(_RefreshStatus.transientError);
        completer.complete(res);
        return res;
      }

      await _writeStorage(accessTokenStorageKey, newAccess);
      await _writeStorage(refreshTokenStorageKey, newRefresh);
      const res = _RefreshOutcome(_RefreshStatus.refreshed);
      completer.complete(res);
      return res;
    } on DioException catch (e) {
      final _RefreshOutcome outcome;
      if (isExplicitAccountDisabledError(e)) {
        outcome = _RefreshOutcome(
          _RefreshStatus.disabled,
          reason: extractApiErrorDetail(e.response?.data) ??
              'Ce compte a été désactivé par l’administrateur.',
        );
      } else if (e.response?.statusCode == 401) {
        outcome = const _RefreshOutcome(_RefreshStatus.unauthorized);
      } else {
        // Network error, timeout, or 5xx -> NEVER wipe stored tokens.
        outcome = const _RefreshOutcome(_RefreshStatus.transientError);
      }
      completer.complete(outcome);
      return outcome;
    } catch (_) {
      const res = _RefreshOutcome(_RefreshStatus.transientError);
      completer.complete(res);
      return res;
    } finally {
      _refreshCompleter = null;
    }
  }
}

final dioProvider = Provider<Dio>((ref) {
  final storage = ref.watch(secureStorageProvider);
  final dio = Dio(
    BaseOptions(
      baseUrl: ref.read(serverConfigProvider),
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
      headers: {'Content-Type': 'application/json'},
    ),
  );

  dio.interceptors.add(
    AuthInterceptor(
      dio: dio,
      storage: storage,
      readBaseUrl: () => ref.read(serverConfigProvider),
      onSessionExpired: ({String? message}) => ref
          .read(sessionExpiredProvider.notifier)
          .notifyExpired(message: message),
      onOfflineChanged: (isOffline) =>
          ref.read(isOfflineProvider.notifier).setOffline(isOffline),
    ),
  );

  return dio;
});
