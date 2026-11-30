import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:malvifactor/core/network/dio_client.dart';

class AdminHouseholdModel {
  const AdminHouseholdModel({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.memberCount,
    required this.recipesCount,
    required this.customFoodsCount,
  });

  final int id;
  final String name;
  final DateTime createdAt;
  final int memberCount;
  final int recipesCount;
  final int customFoodsCount;

  factory AdminHouseholdModel.fromJson(Map<String, dynamic> json) {
    return AdminHouseholdModel(
      id: (json['id'] as num).toInt(),
      name: json['name'] as String,
      createdAt: DateTime.parse(json['created_at'] as String),
      memberCount: (json['member_count'] as num?)?.toInt() ?? 0,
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
    );
  }
}

class AdminOverviewModel {
  const AdminOverviewModel({
    required this.allowPublicRegistration,
    required this.households,
    required this.users,
  });

  final bool allowPublicRegistration;
  final List<AdminHouseholdModel> households;
  final List<AdminUserModel> users;

  factory AdminOverviewModel.fromJson(Map<String, dynamic> json) {
    return AdminOverviewModel(
      allowPublicRegistration:
          (json['allow_public_registration'] as bool?) ?? false,
      households: (json['households'] as List<dynamic>? ?? const [])
          .map((e) => AdminHouseholdModel.fromJson(e as Map<String, dynamic>))
          .toList(),
      users: (json['users'] as List<dynamic>? ?? const [])
          .map((e) => AdminUserModel.fromJson(e as Map<String, dynamic>))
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

  Future<AdminOverviewModel> fetchOverview() async {
    final res = await _dio.get<Map<String, dynamic>>('/api/v1/admin/overview');
    return AdminOverviewModel.fromJson(res.data!);
  }

  Future<AdminUserModel> createUser({
    required String username,
    String? email,
    String? displayName,
    required String password,
    int? householdId,
    String? newHouseholdName,
    bool isAdmin = false,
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
      },
    );
    return AdminUserModel.fromJson(res.data!);
  }

  Future<AdminUserModel> updateUser(
    String userId, {
    int? householdId,
    bool? isActive,
    bool? isAdmin,
  }) async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '/api/v1/admin/users/$userId',
      data: {
        if (householdId != null) 'household_id': householdId,
        if (isActive != null) 'is_active': isActive,
        if (isAdmin != null) 'is_admin': isAdmin,
      },
    );
    return AdminUserModel.fromJson(res.data!);
  }

  Future<void> resetPassword(String userId, String newPassword) async {
    await _dio.post<Map<String, dynamic>>(
      '/api/v1/admin/users/$userId/reset-password',
      data: {'new_password': newPassword},
    );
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

  Future<bool> updateAllowPublicRegistration(bool allow) async {
    final res = await _dio.patch<Map<String, dynamic>>(
      '/api/v1/admin/settings',
      data: {'allow_public_registration': allow},
    );
    return (res.data?['allow_public_registration'] as bool?) ?? allow;
  }
}

final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => AdminRepository(ref.watch(dioProvider)),
);

final adminOverviewProvider = FutureProvider.autoDispose<AdminOverviewModel>(
  (ref) => ref.watch(adminRepositoryProvider).fetchOverview(),
);
