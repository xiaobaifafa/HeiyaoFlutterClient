import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

/// Converts transport and application errors into short user-facing Chinese.
/// Raw Dio, socket, and process error strings are intentionally never exposed.
String userFacingError(Object error) {
  if (error is DioException) {
    final serverMessage = _serverMessage(error.response?.data);
    if (serverMessage != null) return serverMessage;
    final statusCode = error.response?.statusCode;
    if (statusCode != null && statusCode >= 500) {
      return '服务器暂时不可用，请稍后重试';
    }

    return switch (statusCode) {
      400 => '请求参数有误',
      401 => '登录已过期，请重新登录',
      403 => '当前操作暂不可用',
      404 => '请求的服务不存在',
      429 => '操作过于频繁，请稍后重试',
      _ => switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => '网络连接超时',
        DioExceptionType.connectionError => '网络连接失败，请检查网络设置',
        DioExceptionType.cancel => '操作已取消',
        _ => '网络请求失败，请稍后重试',
      },
    };
  }

  if (error is TimeoutException) return '操作超时，请稍后重试';
  if (error is SocketException) return '网络连接失败，请检查网络设置';
  if (error is FormatException) return '服务返回的数据格式有误，请稍后重试';

  final message = error is StateError ? error.message : error.toString();
  final normalized = message
      .replaceFirst(RegExp(r'^(Exception|StateError):\s*'), '')
      .trim();
  if (normalized.isEmpty ||
      normalized.contains('Bad state:') ||
      normalized.contains('DioException') ||
      normalized.contains(RegExp(r'[A-Za-z]:\\')) ||
      normalized.contains('.exe') ||
      normalized.contains('sing-box') ||
      normalized.contains('\n') ||
      normalized.contains('\r')) {
    if (normalized.contains('找不到内核') || normalized.contains('核心组件')) {
      return '未找到核心组件，请检查安装目录';
    }
    return '操作失败，请稍后重试';
  }

  // Keep short Chinese domain errors from the app, but do not leak arbitrary
  // English process output or filesystem paths.
  if (RegExp(r'[\u4e00-\u9fff]').hasMatch(normalized)) return normalized;
  return '操作失败，请稍后重试';
}

String? _serverMessage(dynamic data) {
  if (data is String) {
    try {
      data = jsonDecode(data);
    } on FormatException {
      return null;
    }
  }
  if (data is! Map) return null;
  final message = _firstText(data['message']) ?? _firstText(data['msg']);
  if (message != null) return message;
  return _firstText(data['errors']) ?? _serverMessage(data['data']);
}

String? _firstText(dynamic value) {
  if (value is String && value.trim().isNotEmpty) return value.trim();
  if (value is List) {
    for (final item in value) {
      final text = _firstText(item);
      if (text != null) return text;
    }
  }
  if (value is Map) {
    for (final item in value.values) {
      final text = _firstText(item);
      if (text != null) return text;
    }
  }
  return null;
}
