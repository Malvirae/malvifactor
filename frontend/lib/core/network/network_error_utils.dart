import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

/// Extract a human-readable detail message from a FastAPI error payload.
String? extractApiErrorDetail(dynamic data) {
  if (data is Map) {
    final detail = data['detail'];
    if (detail is String && detail.trim().isNotEmpty) {
      return detail.trim();
    }
    if (detail is Map) {
      final message = detail['message'];
      if (message is String && message.trim().isNotEmpty) {
        return message.trim();
      }
    }
  }
  return null;
}

/// Returns true ONLY when the server explicitly returned HTTP 403 indicating
/// that the user's account has been deactivated by an administrator.
///
/// Generic 403 responses (e.g. non-admin hitting an admin endpoint, or editing
/// another household's food) MUST NOT log the user out.
bool isExplicitAccountDisabledError(DioException err) {
  if (err.response?.statusCode != 403) return false;
  final data = err.response?.data;
  if (data is Map) {
    final detail = data['detail'];
    if (detail is Map) {
      final code = detail['code']?.toString().toLowerCase() ?? '';
      if (code == 'account_disabled' ||
          code == 'user_inactive' ||
          code == 'account_inactive') {
        return true;
      }
    }
  }
  final detailText = extractApiErrorDetail(data)?.toLowerCase() ?? '';
  if (detailText.isEmpty) return false;
  return detailText.contains('désactivé') ||
      detailText.contains('desactive') ||
      detailText.contains('account_disabled') ||
      detailText.contains('account disabled') ||
      detailText.contains('compte inactif');
}

/// Absolute logout rule:
/// Clear stored tokens and redirect to login ONLY on explicit HTTP 401
/// Unauthorized OR explicit HTTP 403 account-disabled responses.
///
/// NEVER log out on network errors, timeouts, SocketException, or 5xx errors.
bool shouldForceLogoutOnError(Object error) {
  if (error is! DioException) return false;
  final statusCode = error.response?.statusCode;
  if (statusCode == 401) return true;
  if (isExplicitAccountDisabledError(error)) return true;
  return false;
}

/// Returns true for connectivity failures (offline, DNS, timeouts, SocketException)
/// and temporary server outages (500, 502, 503, 504).
bool isTransientConnectivityError(Object error) {
  if (error is SocketException || error is TimeoutException) {
    return true;
  }
  if (error is! DioException) {
    return false;
  }
  switch (error.type) {
    case DioExceptionType.connectionError:
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return true;
    case DioExceptionType.unknown:
      if (error.response == null) return true;
      break;
    default:
      break;
  }
  final statusCode = error.response?.statusCode;
  if (statusCode == 503) {
    final data = error.response?.data;
    if (data is Map) {
      final detail = data['detail'];
      if (detail is Map) {
        final code = detail['code']?.toString().toLowerCase() ?? '';
        if (code == 'ai_disabled' ||
            code == 'ai_not_configured' ||
            code == 'vision_not_configured') {
          return false;
        }
      }
    }
  }
  if (statusCode != null && statusCode >= 500) {
    return true;
  }
  return false;
}
