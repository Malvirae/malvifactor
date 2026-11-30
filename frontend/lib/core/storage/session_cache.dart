import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const String cachedUserStorageKey = 'malvifactor_cached_user_json';
const String cachedProfileStorageKey = 'malvifactor_cached_profile_json';

/// Lightweight JSON cache in SharedPreferences so the app can restore an
/// authenticated session cleanly when launched offline without kicking the user
/// back to the login screen.
class SessionCache {
  const SessionCache._();

  static Future<void> saveUserJson(Map<String, dynamic> json) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cachedUserStorageKey, jsonEncode(json));
    } catch (_) {
      // Never fail login/startup on cache write issues.
    }
  }

  static Future<Map<String, dynamic>?> readUserJson() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cachedUserStorageKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveProfileJson(Map<String, dynamic> json) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(cachedProfileStorageKey, jsonEncode(json));
    } catch (_) {
      // Never fail profile load on cache write issues.
    }
  }

  static Future<Map<String, dynamic>?> readProfileJson() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cachedProfileStorageKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(cachedUserStorageKey);
      await prefs.remove(cachedProfileStorageKey);
    } catch (_) {
      // Ignore cleanup errors.
    }
  }
}
