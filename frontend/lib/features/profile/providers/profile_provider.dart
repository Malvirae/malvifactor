import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/features/analytics/providers/analytics_provider.dart';
import 'package:malvifactor/features/auth/providers/auth_provider.dart';
import 'package:malvifactor/features/dashboard/providers/dashboard_provider.dart';
import 'package:malvifactor/features/journal/providers/journal_providers.dart';
import 'package:malvifactor/features/profile/data/profile_repository.dart';
import 'package:malvifactor/features/strategy/presentation/strategy_screen.dart';

class ProfileNotifier extends StateNotifier<AsyncValue<UserProfileModel>> {
  ProfileNotifier(
    this._ref,
    this._repo, {
    bool autoLoad = true,
  }) : super(const AsyncValue.loading()) {
    if (autoLoad) {
      load();
    }
  }

  final Ref _ref;
  final ProfileRepository _repo;

  Future<void> load({bool silent = false}) async {
    if (!silent || !state.hasValue) {
      state = const AsyncValue.loading();
    }
    try {
      final profile = await _repo.fetchProfile();
      state = AsyncValue.data(profile);
    } catch (e, st) {
      if (state.hasValue) {
        // Keep last known profile intact during transient/silent errors.
        return;
      }
      if (!shouldForceLogoutOnError(e)) {
        final cached = await _repo.readCachedProfile();
        if (cached != null) {
          state = AsyncValue.data(cached);
          return;
        }
      }
      if (!silent || !state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    }
  }

  void setProfile(UserProfileModel profile) {
    state = AsyncValue.data(profile);
  }

  Future<String?> saveAndRecalculate({
    required String sex,
    required DateTime birthDate,
    required double heightCm,
    required String activityLevel,
    required String goalType,
    required double targetRateKgPerWeek,
    required String proteinPreference,
    required String dietStyle,
    required int checkinDay,
    double? targetWeightKg,
    bool sendTargetWeight = false,
    double? referenceWeightKg,
  }) async {
    try {
      final updated = await _repo.updateProfile(
        sex: sex,
        birthDate: birthDate,
        heightCm: heightCm,
        activityLevel: activityLevel,
        goalType: goalType,
        targetRateKgPerWeek: targetRateKgPerWeek,
        proteinPreference: proteinPreference,
        dietStyle: dietStyle,
        checkinDay: checkinDay,
        targetWeightKg: targetWeightKg,
        sendTargetWeight: sendTargetWeight,
        recalculateTargets: true,
        referenceWeightKg: referenceWeightKg,
      );
      state = AsyncValue.data(updated);
      final container = _ref.container;
      container.invalidate(dashboardProvider);
      container.invalidate(strategyProvider);
      container.invalidate(journalDayByDateProvider);
      container.invalidate(fullMetricContextProvider);
      return null;
    } on DioException catch (e) {
      final detail = e.response?.data is Map<String, dynamic>
          ? (e.response?.data['detail'] as String?)
          : null;
      return detail ?? 'Erreur lors de la mise à jour du profil.';
    } catch (_) {
      return 'Erreur inattendue lors de la mise à jour.';
    }
  }
}

final profileProvider =
    StateNotifierProvider<ProfileNotifier, AsyncValue<UserProfileModel>>((ref) {
  final repo = ref.watch(profileRepositoryProvider);
  final isAuthenticated = ref.watch(
    authProvider.select((s) => s.status == AuthStatus.authenticated),
  );
  return ProfileNotifier(ref, repo, autoLoad: isAuthenticated);
});
