import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/core/storage/session_cache.dart';

class HouseholdMemberModel {
  const HouseholdMemberModel({
    required this.id,
    required this.displayName,
    required this.username,
  });

  final String id;
  final String displayName;
  final String username;

  String get shortName {
    final trimmed = displayName.trim();
    if (trimmed.isEmpty) return username.trim();
    return trimmed.split(RegExp(r'\s+')).first;
  }

  factory HouseholdMemberModel.fromJson(Map<String, dynamic> json) {
    return HouseholdMemberModel(
      id: json['id'] as String,
      displayName: (json['display_name'] as String? ?? '').trim(),
      username: (json['username'] as String? ?? '').trim(),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'display_name': displayName,
      'username': username,
    };
  }
}

class UserProfileModel {
  const UserProfileModel({
    required this.userId,
    required this.sex,
    required this.birthDate,
    required this.heightCm,
    required this.activityLevel,
    required this.goalType,
    required this.targetRateKgPerWeek,
    required this.proteinPreference,
    required this.dietStyle,
    required this.checkinDay,
    required this.initialTdeeKcal,
    required this.currentTdeeKcal,
    required this.currentCalorieTarget,
    required this.currentProteinG,
    required this.currentFatG,
    required this.currentCarbsG,
    this.targetWeightKg,
    this.goalStartWeightKg,
    this.goalStartedAt,
    this.onboardingCompleted = false,
    this.isAdmin = false,
    this.householdId,
    this.householdName,
    this.householdMembersCount = 1,
    this.otherHouseholdMembers = const [],
    this.aiEnabled = true,
    this.maintenanceBanner = '',
    this.weightTrendMode = 'v2',
    this.weightTrendUseGoal = false,
    required this.updatedAt,
  });

  final String userId;
  final String sex;
  final DateTime birthDate;
  final double heightCm;
  final String activityLevel;
  final String goalType;
  final double targetRateKgPerWeek;
  final String proteinPreference;
  final String dietStyle;
  final int checkinDay;
  final double initialTdeeKcal;
  final double currentTdeeKcal;
  final double currentCalorieTarget;
  final double currentProteinG;
  final double currentFatG;
  final double currentCarbsG;
  final double? targetWeightKg;
  final double? goalStartWeightKg;
  final DateTime? goalStartedAt;
  final bool onboardingCompleted;
  final bool isAdmin;
  final int? householdId;
  final String? householdName;
  final int householdMembersCount;
  final List<HouseholdMemberModel> otherHouseholdMembers;
  final bool aiEnabled;
  final String maintenanceBanner;
  final String weightTrendMode;
  final bool weightTrendUseGoal;
  final DateTime updatedAt;

  bool get canShareWithHousehold => householdMembersCount > 1;

  factory UserProfileModel.fromJson(Map<String, dynamic> json) {
    final rawMode = (json['weight_trend_mode'] as String? ?? 'v2').trim().toLowerCase();
    final rawOtherMembers = json['other_household_members'] as List<dynamic>?;
    final otherMembers = rawOtherMembers == null
        ? const <HouseholdMemberModel>[]
        : rawOtherMembers
            .whereType<Map<String, dynamic>>()
            .map(HouseholdMemberModel.fromJson)
            .toList();
    return UserProfileModel(
      userId: json['user_id'] as String,
      sex: json['sex'] as String,
      birthDate: DateTime.parse(json['birth_date'] as String),
      heightCm: (json['height_cm'] as num).toDouble(),
      activityLevel: json['activity_level'] as String,
      goalType: json['goal_type'] as String,
      targetRateKgPerWeek: (json['target_rate_kg_per_week'] as num).toDouble(),
      proteinPreference: json['protein_preference'] as String,
      dietStyle: json['diet_style'] as String,
      checkinDay: (json['checkin_day'] as num).toInt(),
      initialTdeeKcal: (json['initial_tdee_kcal'] as num).toDouble(),
      currentTdeeKcal: (json['current_tdee_kcal'] as num).toDouble(),
      currentCalorieTarget:
          (json['current_calorie_target'] as num).toDouble(),
      currentProteinG: (json['current_protein_g'] as num).toDouble(),
      currentFatG: (json['current_fat_g'] as num).toDouble(),
      currentCarbsG: (json['current_carbs_g'] as num).toDouble(),
      targetWeightKg: (json['target_weight_kg'] as num?)?.toDouble(),
      goalStartWeightKg: (json['goal_start_weight_kg'] as num?)?.toDouble(),
      goalStartedAt: json['goal_started_at'] != null
          ? DateTime.parse(json['goal_started_at'] as String)
          : null,
      onboardingCompleted: json['onboarding_completed'] as bool? ?? false,
      isAdmin: (json['is_admin'] as bool?) ?? false,
      householdId: (json['household_id'] as num?)?.toInt(),
      householdName: json['household_name'] as String?,
      householdMembersCount:
          (json['household_members_count'] as num?)?.toInt() ?? 1,
      otherHouseholdMembers: otherMembers,
      aiEnabled: (json['ai_enabled'] as bool?) ?? true,
      maintenanceBanner: (json['maintenance_banner'] as String? ?? '').trim(),
      weightTrendMode: rawMode == 'v1' ? 'v1' : 'v2',
      weightTrendUseGoal: (json['weight_trend_use_goal'] as bool?) ?? false,
      updatedAt: DateTime.parse(json['updated_at'] as String),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'user_id': userId,
      'sex': sex,
      'birth_date': DateFormat('yyyy-MM-dd').format(birthDate),
      'height_cm': heightCm,
      'activity_level': activityLevel,
      'goal_type': goalType,
      'target_rate_kg_per_week': targetRateKgPerWeek,
      'protein_preference': proteinPreference,
      'diet_style': dietStyle,
      'checkin_day': checkinDay,
      'initial_tdee_kcal': initialTdeeKcal,
      'current_tdee_kcal': currentTdeeKcal,
      'current_calorie_target': currentCalorieTarget,
      'current_protein_g': currentProteinG,
      'current_fat_g': currentFatG,
      'current_carbs_g': currentCarbsG,
      'target_weight_kg': targetWeightKg,
      'goal_start_weight_kg': goalStartWeightKg,
      'goal_started_at': goalStartedAt != null
          ? DateFormat('yyyy-MM-dd').format(goalStartedAt!)
          : null,
      'onboarding_completed': onboardingCompleted,
      'is_admin': isAdmin,
      'household_id': householdId,
      'household_name': householdName,
      'household_members_count': householdMembersCount,
      'other_household_members':
          otherHouseholdMembers.map((m) => m.toJson()).toList(),
      'ai_enabled': aiEnabled,
      'maintenance_banner': maintenanceBanner,
      'weight_trend_mode': weightTrendMode,
      'weight_trend_use_goal': weightTrendUseGoal,
      'updated_at': updatedAt.toIso8601String(),
    };
  }
}

class ProfileRepository {
  ProfileRepository(this._dio);

  final Dio _dio;

  Future<UserProfileModel> fetchProfile() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/v1/profile');
    final profile = UserProfileModel.fromJson(res.data!);
    await SessionCache.saveProfileJson(profile.toJson());
    return profile;
  }

  Future<UserProfileModel?> readCachedProfile() async {
    final json = await SessionCache.readProfileJson();
    if (json == null) return null;
    try {
      return UserProfileModel.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  Future<UserProfileModel> updateProfile({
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
    bool recalculateTargets = true,
    double? referenceWeightKg,
  }) async {
    final payload = <String, dynamic>{
      'sex': sex,
      'birth_date': DateFormat('yyyy-MM-dd').format(birthDate),
      'height_cm': heightCm,
      'activity_level': activityLevel,
      'goal_type': goalType,
      'target_rate_kg_per_week': targetRateKgPerWeek,
      'protein_preference': proteinPreference,
      'diet_style': dietStyle,
      'checkin_day': checkinDay,
      if (sendTargetWeight) 'target_weight_kg': targetWeightKg,
      'recalculate_targets': recalculateTargets,
      if (referenceWeightKg != null) 'reference_weight_kg': referenceWeightKg,
    };

    final res = await _dio.put<Map<String, dynamic>>(
      '/api/v1/profile',
      data: payload,
    );
    final profile = UserProfileModel.fromJson(res.data!);
    await SessionCache.saveProfileJson(profile.toJson());
    return profile;
  }

  Future<UserProfileModel> completeOnboarding({
    required String displayName,
    required String sex,
    required DateTime birthDate,
    required double heightCm,
    required double weightKg,
    double? bodyFatPct,
    required String neatLevel,
    required int workoutsPerWeek,
    required String workoutType,
    int? manualInitialTdeeKcal,
    required String goalType,
    required double targetRateKgPerWeek,
    double? targetWeightKg,
    required String proteinPreference,
    required String dietStyle,
    required int checkinDay,
  }) async {
    final payload = <String, dynamic>{
      'display_name': displayName.trim(),
      'sex': sex,
      'birth_date': DateFormat('yyyy-MM-dd').format(birthDate),
      'height_cm': heightCm,
      'weight_kg': weightKg,
      if (bodyFatPct != null) 'body_fat_pct': bodyFatPct,
      'neat_level': neatLevel,
      'workouts_per_week': workoutsPerWeek,
      'workout_type': workoutType,
      if (manualInitialTdeeKcal != null && manualInitialTdeeKcal > 0)
        'manual_initial_tdee_kcal': manualInitialTdeeKcal,
      'goal_type': goalType,
      'target_rate_kg_per_week': targetRateKgPerWeek,
      if (targetWeightKg != null) 'target_weight_kg': targetWeightKg,
      'protein_preference': proteinPreference,
      'diet_style': dietStyle,
      'checkin_day': checkinDay,
      'onboarding_completed': true,
      'recalculate_targets': true,
    };

    final res = await _dio.put<Map<String, dynamic>>(
      '/api/v1/profile',
      data: payload,
    );
    final profile = UserProfileModel.fromJson(res.data!);
    await SessionCache.saveProfileJson(profile.toJson());
    return profile;
  }

  Future<UserProfileModel> updateWeightTrendSettings({
    required String mode,
    required bool useGoal,
  }) async {
    final normalizedMode = mode.trim().toLowerCase() == 'v1' ? 'v1' : 'v2';
    final res = await _dio.put<Map<String, dynamic>>(
      '/api/v1/profile',
      data: <String, dynamic>{
        'weight_trend_mode': normalizedMode,
        'weight_trend_use_goal': useGoal,
      },
    );
    final profile = UserProfileModel.fromJson(res.data!);
    await SessionCache.saveProfileJson(profile.toJson());
    return profile;
  }
}

final profileRepositoryProvider = Provider<ProfileRepository>(
  (ref) => ProfileRepository(ref.watch(dioProvider)),
);
