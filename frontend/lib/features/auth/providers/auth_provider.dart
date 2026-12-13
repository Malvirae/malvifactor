import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/core/config/server_config_provider.dart';
import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/core/services/health_connect_service.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/auth/data/auth_repository.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/food_logger/data/food_repository.dart';
import 'package:malvifactor/features/food_logger/providers/food_basket_provider.dart';
import 'package:malvifactor/features/journal/providers/journal_providers.dart';
import 'package:malvifactor/features/profile/providers/profile_provider.dart';
import 'package:malvifactor/features/recipes/data/recipe_repository.dart';
import 'package:malvifactor/features/strategy/presentation/strategy_screen.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthState {
  const AuthState({
    required this.status,
    this.user,
    this.isLoading = false,
    this.isOffline = false,
    this.errorMessage,
  });

  const AuthState.unknown()
      : status = AuthStatus.unknown,
        user = null,
        isLoading = false,
        isOffline = false,
        errorMessage = null;

  const AuthState.unauthenticated({this.errorMessage})
      : status = AuthStatus.unauthenticated,
        user = null,
        isLoading = false,
        isOffline = false;

  const AuthState.authenticated(
    UserModel this.user, {
    this.isOffline = false,
  })  : status = AuthStatus.authenticated,
        isLoading = false,
        errorMessage = null;

  final AuthStatus status;
  final UserModel? user;
  final bool isLoading;
  final bool isOffline;
  final String? errorMessage;

  AuthState copyWith({
    AuthStatus? status,
    UserModel? user,
    bool? isLoading,
    bool? isOffline,
    String? errorMessage,
  }) {
    return AuthState(
      status: status ?? this.status,
      user: user ?? this.user,
      isLoading: isLoading ?? this.isLoading,
      isOffline: isOffline ?? this.isOffline,
      errorMessage: errorMessage,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier(this._ref, this._repo) : super(const AuthState.unknown()) {
    _ref.listen<SessionExpiredEvent>(sessionExpiredProvider, (_, event) {
      _ref.read(isOfflineProvider.notifier).setOffline(false);
      _invalidateUserScopedProviders();
      state = AuthState.unauthenticated(
        errorMessage:
            event.message ?? 'Session expirée. Veuillez vous reconnecter.',
      );
    });
    _ref.listen<bool>(isOfflineProvider, (_, offline) {
      if (state.status == AuthStatus.authenticated &&
          state.isOffline != offline) {
        state = state.copyWith(isOffline: offline);
      }
    });
    restoreSession();
  }

  final Ref _ref;
  final AuthRepository _repo;

  Future<void> restoreSession() async {
    await _ref.read(serverConfigProvider.notifier).load();
    final hasToken = await _repo.hasStoredAccessToken();
    if (!hasToken) {
      _ref.read(isOfflineProvider.notifier).setOffline(false);
      state = const AuthState.unauthenticated();
      return;
    }

    try {
      final user = await _repo.fetchCurrentUser();
      _ref.read(isOfflineProvider.notifier).setOffline(false);
      state = AuthState.authenticated(user, isOffline: false);
      _triggerSilentHealthConnectSync();
    } catch (e) {
      if (shouldForceLogoutOnError(e)) {
        await _repo.clearTokens();
        _ref.read(isOfflineProvider.notifier).setOffline(false);
        String? reason;
        if (e is DioException && isExplicitAccountDisabledError(e)) {
          reason = extractApiErrorDetail(e.response?.data) ??
              'Ce compte a été désactivé par l’administrateur.';
        }
        state = AuthState.unauthenticated(errorMessage: reason);
        return;
      }

      // Network / timeout / temporary 5xx outage:
      // NEVER clear tokens or kick user back to login.
      _ref.read(isOfflineProvider.notifier).setOffline(true);
      final cachedUser = await _repo.readCachedUser();
      state = AuthState.authenticated(
        cachedUser ?? UserModel.offlineFallback(),
        isOffline: true,
      );
    }
  }

  void _invalidateUserScopedProviders() {
    final container = _ref.container;
    container.invalidate(profileProvider);
    container.invalidate(dashboardProvider);
    container.invalidate(strategyProvider);
    container.invalidate(fullMetricContextProvider);
    container.invalidate(journalDayByDateProvider);
    container.invalidate(journalWeekLoggedDaysProvider);
    container.invalidate(customFoodsProvider);
    container.invalidate(foodSuggestionsProvider);
    container.invalidate(recipesListProvider);
  }

  void refreshActiveDataProviders() {
    final container = _ref.container;
    container.read(profileProvider.notifier).load(silent: true);
    container.invalidate(dashboardProvider);
    container.invalidate(strategyProvider);
    container.invalidate(fullMetricContextProvider);
    container.invalidate(journalDayByDateProvider);
    container.invalidate(journalWeekLoggedDaysProvider);
  }

  Future<bool> retryConnection() async {
    try {
      final user = await _repo.fetchCurrentUser();
      _ref.read(isOfflineProvider.notifier).setOffline(false);
      state = AuthState.authenticated(user, isOffline: false);
      refreshActiveDataProviders();
      _triggerSilentHealthConnectSync();
      return true;
    } catch (e) {
      if (shouldForceLogoutOnError(e)) {
        await _repo.clearTokens();
        _ref.read(isOfflineProvider.notifier).setOffline(false);
        String? reason;
        if (e is DioException && isExplicitAccountDisabledError(e)) {
          reason = extractApiErrorDetail(e.response?.data) ??
              'Ce compte a été désactivé par l’administrateur.';
        } else {
          reason = 'Session expirée. Veuillez vous reconnecter.';
        }
        _invalidateUserScopedProviders();
        state = AuthState.unauthenticated(errorMessage: reason);
        return false;
      }

      _ref.read(isOfflineProvider.notifier).setOffline(true);
      return false;
    }
  }

  Future<bool> login({
    required String identifier,
    required String password,
  }) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final user = await _repo.login(
        identifier: identifier,
        password: password,
      );
      _ref.read(isOfflineProvider.notifier).setOffline(false);
      _invalidateUserScopedProviders();
      state = AuthState.authenticated(user, isOffline: false);
      _triggerSilentHealthConnectSync();
      return true;
    } on DioException catch (e) {
      final detail = extractApiErrorDetail(e.response?.data);
      final message = detail ??
          (e.type == DioExceptionType.connectionTimeout ||
                  e.type == DioExceptionType.connectionError
              ? 'Serveur inaccessible. Vérifiez l’URL dans la configuration.'
              : 'Identifiants invalides.');
      state = AuthState.unauthenticated(errorMessage: message);
      return false;
    } catch (_) {
      state = const AuthState.unauthenticated(
        errorMessage: 'Une erreur inattendue est survenue.',
      );
      return false;
    }
  }

  Future<bool> register({
    required String username,
    String? email,
    String? displayName,
    required String password,
  }) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      final user = await _repo.register(
        username: username,
        email: email,
        displayName: displayName,
        password: password,
      );
      _ref.read(isOfflineProvider.notifier).setOffline(false);
      _invalidateUserScopedProviders();
      state = AuthState.authenticated(user, isOffline: false);
      return true;
    } on DioException catch (e) {
      final detail = extractApiErrorDetail(e.response?.data);
      final statusCode = e.response?.statusCode;
      final message = detail ??
          (statusCode == 403
              ? 'Les inscriptions publiques sont désactivées. Demandez un compte à l’administrateur.'
              : (e.type == DioExceptionType.connectionTimeout ||
                      e.type == DioExceptionType.connectionError
                  ? 'Serveur inaccessible. Vérifiez l’URL dans la configuration.'
                  : 'Impossible de créer le compte.'));
      state = AuthState.unauthenticated(errorMessage: message);
      return false;
    } catch (_) {
      state = const AuthState.unauthenticated(
        errorMessage: 'Une erreur inattendue est survenue.',
      );
      return false;
    }
  }

  Future<void> refreshCurrentUser() async {
    if (state.status != AuthStatus.authenticated) return;
    try {
      final user = await _repo.fetchCurrentUser();
      _ref.read(isOfflineProvider.notifier).setOffline(false);
      state = AuthState.authenticated(user, isOffline: false);
    } catch (_) {
      // Keep existing state on silent refresh error.
    }
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(errorMessage: null);
    }
  }

  Future<void> logout() async {
    await _repo.clearTokens();
    _ref.read(isOfflineProvider.notifier).setOffline(false);
    _invalidateUserScopedProviders();
    state = const AuthState.unauthenticated();
  }

  Future<void> _triggerSilentHealthConnectSync() async {
    final hcState = _ref.read(healthConnectProvider);
    if (!hcState.isSupported || !hcState.autoSyncEnabled) return;
    final synced = await _ref
        .read(healthConnectProvider.notifier)
        .syncWeights(interactive: false);
    if (synced) {
      final container = _ref.container;
      container.invalidate(dashboardProvider);
      container.invalidate(fullMetricContextProvider);
    }
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  return AuthNotifier(ref, repo);
});
