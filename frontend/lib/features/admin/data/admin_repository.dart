import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/core/network/dio_client.dart';

class AppConfigModel {
  const AppConfigModel({
    required this.allowPublicRegistration,
    required this.aiEnabled,
    required this.maintenanceBanner,
  });

  static const AppConfigModel defaults = AppConfigModel(
    allowPublicRegistration: false,
    aiEnabled: true,
    maintenanceBanner: '',
  );

  final bool allowPublicRegistration;
  final bool aiEnabled;
  final String maintenanceBanner;

  bool get hasMaintenanceBanner => maintenanceBanner.trim().isNotEmpty;

  factory AppConfigModel.fromJson(Map<String, dynamic> json) {
    return AppConfigModel(
      allowPublicRegistration:
          (json['allow_public_registration'] as bool?) ?? false,
      aiEnabled: (json['ai_enabled'] as bool?) ?? true,
      maintenanceBanner: (json['maintenance_banner'] as String? ?? '').trim(),
    );
  }
}

class AdminSystemHealthModel {
  const AdminSystemHealthModel({
    required this.dbStatus,
    required this.dbLatencyMs,
    required this.dbSizeBytes,
    required this.uptimeSeconds,
    required this.pythonVersion,
    required this.fastapiVersion,
    required this.geminiConfigured,
    required this.geminiModel,
  });

  final String dbStatus;
  final double dbLatencyMs;
  final int dbSizeBytes;
  final int uptimeSeconds;
  final String pythonVersion;
  final String fastapiVersion;
  final bool geminiConfigured;
  final String geminiModel;

  factory AdminSystemHealthModel.fromJson(Map<String, dynamic> json) {
    return AdminSystemHealthModel(
      dbStatus: (json['db_status'] as String?) ?? 'ok',
      dbLatencyMs: (json['db_latency_ms'] as num?)?.toDouble() ?? 0.0,
      dbSizeBytes: (json['db_size_bytes'] as num?)?.toInt() ?? 0,
      uptimeSeconds: (json['uptime_seconds'] as num?)?.toInt() ?? 0,
      pythonVersion: (json['python_version'] as String?) ?? '',
      fastapiVersion: (json['fastapi_version'] as String?) ?? '',
      geminiConfigured: (json['gemini_configured'] as bool?) ?? false,
      geminiModel: (json['gemini_model'] as String?) ?? '',
    );
  }
}

class AdminVolumetryCountsModel {
  const AdminVolumetryCountsModel({
    required this.usersTotal,
    required this.usersActive,
    required this.householdsTotal,
    required this.foodsCiqual,
    required this.foodsOff,
    required this.foodsCustom,
    required this.recipesTotal,
    required this.foodLogsTotal,
    required this.weighInsTotal,
  });

  final int usersTotal;
  final int usersActive;
  final int householdsTotal;
  final int foodsCiqual;
  final int foodsOff;
  final int foodsCustom;
  final int recipesTotal;
  final int foodLogsTotal;
  final int weighInsTotal;

  factory AdminVolumetryCountsModel.fromJson(Map<String, dynamic> json) {
    return AdminVolumetryCountsModel(
      usersTotal: (json['users_total'] as num?)?.toInt() ?? 0,
      usersActive: (json['users_active'] as num?)?.toInt() ?? 0,
      householdsTotal: (json['households_total'] as num?)?.toInt() ?? 0,
      foodsCiqual: (json['foods_ciqual'] as num?)?.toInt() ?? 0,
      foodsOff: (json['foods_off'] as num?)?.toInt() ?? 0,
      foodsCustom: (json['foods_custom'] as num?)?.toInt() ?? 0,
      recipesTotal: (json['recipes_total'] as num?)?.toInt() ?? 0,
      foodLogsTotal: (json['food_logs_total'] as num?)?.toInt() ?? 0,
      weighInsTotal: (json['weigh_ins_total'] as num?)?.toInt() ?? 0,
    );
  }
}

class AdminAiFeatureStatModel {
  const AdminAiFeatureStatModel({
    required this.feature,
    required this.callsToday,
    required this.calls7d,
    required this.calls30d,
    required this.errors7d,
    required this.avgLatencyMs,
  });

  final String feature;
  final int callsToday;
  final int calls7d;
  final int calls30d;
  final int errors7d;
  final int avgLatencyMs;

  factory AdminAiFeatureStatModel.fromJson(Map<String, dynamic> json) {
    return AdminAiFeatureStatModel(
      feature: (json['feature'] as String?) ?? 'unknown',
      callsToday: (json['calls_today'] as num?)?.toInt() ?? 0,
      calls7d: (json['calls_7d'] as num?)?.toInt() ?? 0,
      calls30d: (json['calls_30d'] as num?)?.toInt() ?? 0,
      errors7d: (json['errors_7d'] as num?)?.toInt() ?? 0,
      avgLatencyMs: (json['avg_latency_ms'] as num?)?.toInt() ?? 0,
    );
  }
}

class AdminAiTelemetryModel {
  const AdminAiTelemetryModel({
    required this.aiEnabled,
    required this.callsToday,
    required this.calls7d,
    required this.calls30d,
    required this.errors7d,
    required this.quotaBlocked7d,
    required this.errorRate7d,
    required this.tokens7d,
    required this.promptTokens7d,
    required this.responseTokens7d,
    required this.globalDailyLimit,
    this.globalRemainingToday,
    required this.byFeature,
  });

  final bool aiEnabled;
  final int callsToday;
  final int calls7d;
  final int calls30d;
  final int errors7d;
  final int quotaBlocked7d;
  final double errorRate7d;
  final int tokens7d;
  final int promptTokens7d;
  final int responseTokens7d;
  final int globalDailyLimit;
  final int? globalRemainingToday;
  final List<AdminAiFeatureStatModel> byFeature;

  factory AdminAiTelemetryModel.fromJson(Map<String, dynamic> json) {
    return AdminAiTelemetryModel(
      aiEnabled: (json['ai_enabled'] as bool?) ?? true,
      callsToday: (json['calls_today'] as num?)?.toInt() ?? 0,
      calls7d: (json['calls_7d'] as num?)?.toInt() ?? 0,
      calls30d: (json['calls_30d'] as num?)?.toInt() ?? 0,
      errors7d: (json['errors_7d'] as num?)?.toInt() ?? 0,
      quotaBlocked7d: (json['quota_blocked_7d'] as num?)?.toInt() ?? 0,
      errorRate7d: (json['error_rate_7d'] as num?)?.toDouble() ?? 0.0,
      tokens7d: (json['tokens_7d'] as num?)?.toInt() ?? 0,
      promptTokens7d: (json['prompt_tokens_7d'] as num?)?.toInt() ?? 0,
      responseTokens7d: (json['response_tokens_7d'] as num?)?.toInt() ?? 0,
      globalDailyLimit: (json['global_daily_limit'] as num?)?.toInt() ?? 150,
      globalRemainingToday:
          (json['global_remaining_today'] as num?)?.toInt(),
      byFeature: (json['by_feature'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AdminAiFeatureStatModel.fromJson)
          .toList(),
    );
  }
}

class AdminAiLogModel {
  const AdminAiLogModel({
    required this.id,
    this.userId,
    this.username,
    this.displayName,
    required this.feature,
    required this.model,
    this.promptTokens,
    this.responseTokens,
    required this.latencyMs,
    required this.status,
    this.errorMessage,
    required this.createdAt,
  });

  final String id;
  final String? userId;
  final String? username;
  final String? displayName;
  final String feature;
  final String model;
  final int? promptTokens;
  final int? responseTokens;
  final int latencyMs;
  final String status; // 'ok' | 'error' | 'quota_blocked'
  final String? errorMessage;
  final DateTime createdAt;

  factory AdminAiLogModel.fromJson(Map<String, dynamic> json) {
    return AdminAiLogModel(
      id: json['id'] as String,
      userId: json['user_id'] as String?,
      username: json['username'] as String?,
      displayName: json['display_name'] as String?,
      feature: (json['feature'] as String?) ?? 'unknown',
      model: (json['model'] as String?) ?? '',
      promptTokens: (json['prompt_tokens'] as num?)?.toInt(),
      responseTokens: (json['response_tokens'] as num?)?.toInt(),
      latencyMs: (json['latency_ms'] as num?)?.toInt() ?? 0,
      status: (json['status'] as String?) ?? 'error',
      errorMessage: json['error_message'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

class AdminAiLogsPageModel {
  const AdminAiLogsPageModel({
    required this.total,
    required this.items,
  });

  final int total;
  final List<AdminAiLogModel> items;

  factory AdminAiLogsPageModel.fromJson(Map<String, dynamic> json) {
    return AdminAiLogsPageModel(
      total: (json['total'] as num?)?.toInt() ?? 0,
      items: (json['items'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AdminAiLogModel.fromJson)
          .toList(),
    );
  }
}

class AdminSettingsModel {
  const AdminSettingsModel({
    required this.allowPublicRegistration,
    required this.aiEnabled,
    required this.aiDailyLimitDefault,
    required this.aiGlobalDailyLimit,
    required this.maintenanceBanner,
  });

  final bool allowPublicRegistration;
  final bool aiEnabled;
  final int aiDailyLimitDefault;
  final int aiGlobalDailyLimit;
  final String maintenanceBanner;

  factory AdminSettingsModel.fromJson(Map<String, dynamic> json) {
    return AdminSettingsModel(
      allowPublicRegistration:
          (json['allow_public_registration'] as bool?) ?? false,
      aiEnabled: (json['ai_enabled'] as bool?) ?? true,
      aiDailyLimitDefault:
          (json['ai_daily_limit_default'] as num?)?.toInt() ?? 15,
      aiGlobalDailyLimit:
          (json['ai_global_daily_limit'] as num?)?.toInt() ?? 150,
      maintenanceBanner: (json['maintenance_banner'] as String? ?? '').trim(),
    );
  }
}

class AdminHouseholdModel {
  const AdminHouseholdModel({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.membersCount,
    required this.recipesCount,
    required this.customFoodsCount,
  });

  final int id;
  final String name;
  final DateTime createdAt;
  final int membersCount;
  final int recipesCount;
  final int customFoodsCount;

  int get memberCount => membersCount;

  factory AdminHouseholdModel.fromJson(Map<String, dynamic> json) {
    final members = (json['members_count'] as num?)?.toInt() ??
        (json['member_count'] as num?)?.toInt() ??
        0;
    return AdminHouseholdModel(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      membersCount: members,
      recipesCount: (json['recipes_count'] as num?)?.toInt() ?? 0,
      customFoodsCount: (json['custom_foods_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class AdminUserModel {
  const AdminUserModel({
    required this.id,
    required this.username,
    required this.email,
    required this.displayName,
    required this.isAdmin,
    required this.isActive,
    this.householdId,
    this.householdName,
    required this.createdAt,
    required this.onboardingCompleted,
    this.lastActivityDate,
    this.lastActiveAt,
    this.aiCallsToday = 0,
    this.aiCalls7d = 0,
    this.aiDailyLimitOverride,
    this.foodLogsCount = 0,
    this.tokenVersion = 1,
  });

  final String id;
  final String username;
  final String email;
  final String displayName;
  final bool isAdmin;
  final bool isActive;
  final int? householdId;
  final String? householdName;
  final DateTime createdAt;
  final bool onboardingCompleted;
  final DateTime? lastActivityDate;
  final DateTime? lastActiveAt;
  final int aiCallsToday;
  final int aiCalls7d;
  final int? aiDailyLimitOverride;
  final int foodLogsCount;
  final int tokenVersion;

  factory AdminUserModel.fromJson(Map<String, dynamic> json) {
    return AdminUserModel(
      id: json['id'] as String,
      username: json['username'] as String,
      email: json['email'] as String,
      displayName: json['display_name'] as String,
      isAdmin: (json['is_admin'] as bool?) ?? false,
      isActive: (json['is_active'] as bool?) ?? true,
      householdId: (json['household_id'] as num?)?.toInt(),
      householdName: json['household_name'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
      onboardingCompleted: (json['onboarding_completed'] as bool?) ?? false,
      lastActivityDate: json['last_activity_date'] != null
          ? DateTime.parse(json['last_activity_date'] as String)
          : null,
      lastActiveAt: json['last_active_at'] != null
          ? DateTime.parse(json['last_active_at'] as String)
          : null,
      aiCallsToday: (json['ai_calls_today'] as num?)?.toInt() ?? 0,
      aiCalls7d: (json['ai_calls_7d'] as num?)?.toInt() ?? 0,
      aiDailyLimitOverride:
          (json['ai_daily_limit_override'] as num?)?.toInt(),
      foodLogsCount: (json['food_logs_count'] as num?)?.toInt() ?? 0,
      tokenVersion: (json['token_version'] as num?)?.toInt() ?? 1,
    );
  }
}

class AdminOverviewModel {
  const AdminOverviewModel({
    required this.system,
    required this.counts,
    required this.aiTelemetry,
    required this.settings,
    required this.households,
    required this.users,
  });

  final AdminSystemHealthModel system;
  final AdminVolumetryCountsModel counts;
  final AdminAiTelemetryModel aiTelemetry;
  final AdminSettingsModel settings;
  final List<AdminHouseholdModel> households;
  final List<AdminUserModel> users;

  bool get allowPublicRegistration => settings.allowPublicRegistration;

  factory AdminOverviewModel.fromJson(Map<String, dynamic> json) {
    final settingsJson = json['settings'] as Map<String, dynamic>?;
    final parsedSettings = settingsJson != null
        ? AdminSettingsModel.fromJson(settingsJson)
        : AdminSettingsModel(
            allowPublicRegistration:
                (json['allow_public_registration'] as bool?) ?? false,
            aiEnabled: true,
            aiDailyLimitDefault: 15,
            aiGlobalDailyLimit: 150,
            maintenanceBanner: '',
          );

    return AdminOverviewModel(
      system: AdminSystemHealthModel.fromJson(
        (json['system'] as Map<String, dynamic>?) ?? const {},
      ),
      counts: AdminVolumetryCountsModel.fromJson(
        (json['counts'] as Map<String, dynamic>?) ?? const {},
      ),
      aiTelemetry: AdminAiTelemetryModel.fromJson(
        (json['ai_telemetry'] as Map<String, dynamic>?) ?? const {},
      ),
      settings: parsedSettings,
      households: (json['households'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AdminHouseholdModel.fromJson)
          .toList(),
      users: (json['users'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(AdminUserModel.fromJson)
          .toList(),
    );
  }
}

String extractAdminErrorMessage(Object error) {
  if (error is DioException) {
    final data = error.response?.data;
    if (data is Map<String, dynamic>) {
      final detail = data['detail'];
      if (detail is String && detail.trim().isNotEmpty) {
        return detail.trim();
      }
      if (detail is Map<String, dynamic> && detail['message'] != null) {
        return detail['message'].toString();
      }
    }
    if (error.type == DioExceptionType.connectionError ||
        error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout) {
      return 'Serveur inaccessible. Vérifiez votre connexion.';
    }
  }
  return 'Une erreur est survenue ($error).';
}

class AdminRepository {
  AdminRepository(this._dio);

  final Dio _dio;

  Future<AppConfigModel> fetchAppConfig() async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/v1/app-config',
      options: Options(extra: const {'skipAuth': true}),
    );
    return AppConfigModel.fromJson(res.data ?? const {});
  }

  Future<AdminOverviewModel> fetchOverview() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/v1/admin/overview');
    return AdminOverviewModel.fromJson(res.data!);
  }

  Future<AdminAiLogsPageModel> fetchAiLogs({
    int limit = 50,
    String? feature,
    String? status,
  }) async {
    final res = await _dio.get<Map<String, dynamic>>(
      '/api/v1/admin/ai-logs',
      queryParameters: {
        'limit': limit,
        if (feature != null && feature.isNotEmpty) 'feature': feature,
        if (status != null && status.isNotEmpty) 'status': status,
      },
    );
    return AdminAiLogsPageModel.fromJson(res.data ?? const {});
  }

  Future<({int deletedCount, String message})> purgeAiLogs({
    int olderThanDays = 30,
  }) async {
    final res = await _dio.delete<Map<String, dynamic>>(
      '/api/v1/admin/ai-logs',
      queryParameters: {'older_than_days': olderThanDays},
    );
    final data = res.data ?? const {};
    return (
      deletedCount: (data['deleted_count'] as num?)?.toInt() ?? 0,
      message: (data['message'] as String?) ?? 'Journal IA purgé.',
    );
  }

  Future<AdminUserModel> createUser({
    required String username,
    String? email,
    String? displayName,
    required String password,
    int? householdId,
    String? newHouseholdName,
    bool isAdmin = false,
    int? aiDailyLimitOverride,
  }) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/admin/users',
      data: {
        'username': username.trim(),
        if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
        if (displayName != null && displayName.trim().isNotEmpty)
          'display_name': displayName.trim(),
        'password': password,
        if (newHouseholdName != null && newHouseholdName.trim().isNotEmpty)
          'new_household_name': newHouseholdName.trim()
        else if (householdId != null)
          'household_id': householdId,
        'is_admin': isAdmin,
        if (aiDailyLimitOverride != null)
          'ai_daily_limit_override': aiDailyLimitOverride,
      },
    );
    return AdminUserModel.fromJson(res.data!);
  }

  Future<AdminUserModel> updateUser(
    String userId, {
    String? displayName,
    String? username,
    String? email,
    int? householdId,
    bool? isActive,
    bool? isAdmin,
    int? aiDailyLimitOverride,
    bool includeAiDailyLimitOverride = false,
  }) async {
    final payload = <String, dynamic>{
      if (displayName != null) 'display_name': displayName.trim(),
      if (username != null) 'username': username.trim(),
      if (email != null) 'email': email.trim(),
      if (householdId != null) 'household_id': householdId,
      if (isActive != null) 'is_active': isActive,
      if (isAdmin != null) 'is_admin': isAdmin,
      if (includeAiDailyLimitOverride)
        'ai_daily_limit_override': aiDailyLimitOverride,
    };
    final res = await _dio.patch<Map<String, dynamic>>(
      '/api/v1/admin/users/$userId',
      data: payload,
    );
    return AdminUserModel.fromJson(res.data!);
  }

  Future<String> resetPassword(String userId, String newPassword) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/admin/users/$userId/reset-password',
      data: {'new_password': newPassword},
    );
    return (res.data?['message'] as String?) ??
        'Mot de passe réinitialisé et sessions révoquées.';
  }

  Future<String> revokeSessions(String userId) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/admin/users/$userId/revoke-sessions',
    );
    return (res.data?['message'] as String?) ?? 'Sessions révoquées.';
  }

  Future<void> deleteUser(String userId) async {
    await _dio.delete<void>('/api/v1/admin/users/$userId');
  }

  Future<AdminHouseholdModel> createHousehold(String name) async {
    final res = await _dio.post<Map<String, dynamic>>(
      '/api/v1/admin/households',
      data: {'name': name.trim()},
    );
    return AdminHouseholdModel.fromJson(res.data!);
  }

  Future<AdminHouseholdModel> renameHousehold(
    int householdId,
    String name,
  ) async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '/api/v1/admin/households/$householdId',
      data: {'name': name.trim()},
    );
    return AdminHouseholdModel.fromJson(res.data!);
  }

  Future<void> deleteHousehold(int householdId) async {
    await _dio.delete<void>('/api/v1/admin/households/$householdId');
  }

  Future<AdminSettingsModel> updateSettings({
    bool? allowPublicRegistration,
    bool? aiEnabled,
    int? aiDailyLimitDefault,
    int? aiGlobalDailyLimit,
    String? maintenanceBanner,
  }) async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '/api/v1/admin/settings',
      data: {
        if (allowPublicRegistration != null)
          'allow_public_registration': allowPublicRegistration,
        if (aiEnabled != null) 'ai_enabled': aiEnabled,
        if (aiDailyLimitDefault != null)
          'ai_daily_limit_default': aiDailyLimitDefault,
        if (aiGlobalDailyLimit != null)
          'ai_global_daily_limit': aiGlobalDailyLimit,
        if (maintenanceBanner != null)
          'maintenance_banner': maintenanceBanner.trim(),
      },
    );
    return AdminSettingsModel.fromJson(res.data!);
  }

  Future<({String filename, Uint8List bytes})> downloadBackupArchive({
    bool includePasswordHashes = false,
  }) async {
    final res = await _dio.get<List<int>>(
      '/api/v1/admin/backup/export',
      queryParameters: {
        if (includePasswordHashes) 'include_password_hashes': true,
      },
      options: Options(
        responseType: ResponseType.bytes,
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
    final rawBytes = res.data ?? const <int>[];
    final disposition = res.headers.value('content-disposition') ?? '';
    final match = RegExp(r'filename="?([^";]+)"?').firstMatch(disposition);
    final now = DateTime.now();
    final fallbackName =
        'malvifactor-backup-${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}-${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}.json.gz';
    final filename = match?.group(1)?.trim() ?? fallbackName;
    return (filename: filename, bytes: Uint8List.fromList(rawBytes));
  }
}

final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => AdminRepository(ref.watch(dioProvider)),
);

final adminOverviewProvider = FutureProvider.autoDispose<AdminOverviewModel>(
  (ref) => ref.watch(adminRepositoryProvider).fetchOverview(),
);

final appConfigProvider = FutureProvider<AppConfigModel>((ref) async {
  try {
    return await ref.watch(adminRepositoryProvider).fetchAppConfig();
  } catch (_) {
    return AppConfigModel.defaults;
  }
});

/// Tracks the exact banner message dismissed by the user during the current app session.
/// If an admin later updates the banner text, the new banner automatically reappears.
final dismissedMaintenanceBannerProvider = StateProvider<String?>((ref) => null);
