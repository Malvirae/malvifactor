import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'package:malvifactor/core/config/server_config_provider.dart';
import 'package:malvifactor/core/network/dio_client.dart';
import 'package:malvifactor/core/storage/session_cache.dart';

class UserModel {
  const UserModel({
    required this.id,
    required this.email,
    required this.username,
    required this.displayName,
    this.isAdmin = false,
    required this.isActive,
    this.householdId,
    this.householdName,
    required this.createdAt,
  });

  final String id;
  final String email;
  final String username;
  final String displayName;
  final bool isAdmin;
  final bool isActive;
  final int? householdId;
  final String? householdName;
  final DateTime createdAt;

  factory UserModel.offlineFallback() {
    return UserModel(
      id: 'offline-session',
      email: '',
      username: 'hors-ligne',
      displayName: 'Mode hors-ligne',
      isAdmin: false,
      isActive: true,
      createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'email': email,
      'username': username,
      'display_name': displayName,
      'is_admin': isAdmin,
      'is_active': isActive,
      'household_id': householdId,
      'household_name': householdName,
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'] as String,
      email: json['email'] as String,
      username: json['username'] as String,
      displayName: json['display_name'] as String,
      isAdmin: (json['is_admin'] as bool?) ?? false,
      isActive: json['is_active'] as bool,
      householdId: (json['household_id'] as num?)?.toInt(),
      householdName: json['household_name'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

class AuthRepository {
  AuthRepository({required this.dio, required this.storage});

  final Dio dio;
  final FlutterSecureStorage storage;

  Future<UserModel> login({
    required String identifier,
    required String password,
  }) async {
    final trimmed = identifier.trim();
    final payload = <String, dynamic>{
      if (trimmed.contains('@')) 'email': trimmed else 'username': trimmed,
      'password': password,
    };

    final response = await dio.post<Map<String, dynamic>>(
      '/api/v1/auth/login',
      data: payload,
      options: Options(extra: const {'skipAuth': true}),
    );

    final data = response.data!;
    await storage.write(
      key: accessTokenStorageKey,
      value: data['access_token'] as String,
    );
    await storage.write(
      key: refreshTokenStorageKey,
      value: data['refresh_token'] as String,
    );

    return fetchCurrentUser();
  }

  Future<UserModel> register({
    required String username,
    String? email,
    String? displayName,
    required String password,
  }) async {
    final cleanEmail = email?.trim();
    final cleanDisplay = displayName?.trim();
    final payload = <String, dynamic>{
      'username': username.trim(),
      if (cleanEmail != null && cleanEmail.isNotEmpty) 'email': cleanEmail,
      if (cleanDisplay != null && cleanDisplay.isNotEmpty)
        'display_name': cleanDisplay,
      'password': password,
    };

    final response = await dio.post<Map<String, dynamic>>(
      '/api/v1/auth/register',
      data: payload,
      options: Options(extra: const {'skipAuth': true}),
    );

    final data = response.data!;
    await storage.write(
      key: accessTokenStorageKey,
      value: data['access_token'] as String,
    );
    await storage.write(
      key: refreshTokenStorageKey,
      value: data['refresh_token'] as String,
    );

    return fetchCurrentUser();
  }

  Future<bool> fetchPublicRegistrationAllowed() async {
    try {
      final response = await dio.get<Map<String, dynamic>>(
        '/api/v1/auth/registration-status',
        options: Options(extra: const {'skipAuth': true}),
      );
      return (response.data?['allow_public_registration'] as bool?) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<UserModel> fetchCurrentUser() async {
    final response = await dio.get<Map<String, dynamic>>('/api/v1/auth/me');
    final user = UserModel.fromJson(response.data!);
    await SessionCache.saveUserJson(user.toJson());
    return user;
  }

  Future<UserModel?> readCachedUser() async {
    final json = await SessionCache.readUserJson();
    if (json == null) return null;
    try {
      return UserModel.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasStoredAccessToken() async {
    final access = await storage.read(key: accessTokenStorageKey);
    if (access != null && access.isNotEmpty) return true;
    final refresh = await storage.read(key: refreshTokenStorageKey);
    return refresh != null && refresh.isNotEmpty;
  }

  Future<void> clearTokens() async {
    await storage.delete(key: accessTokenStorageKey);
    await storage.delete(key: refreshTokenStorageKey);
    await SessionCache.clearAll();
  }
}

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository(
    dio: ref.watch(dioProvider),
    storage: ref.watch(secureStorageProvider),
  );
});
