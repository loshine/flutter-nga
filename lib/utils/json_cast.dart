import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

/// 把动态 JSON 收成 `Map<String, dynamic>`，失败时打出字段路径便于定位。
Map<String, dynamic> asJsonMap(dynamic value, String path) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    try {
      return Map<String, dynamic>.from(value);
    } catch (error, stack) {
      logJsonTypeMismatch(path, value, error: error, stack: stack);
      throw FormatException(
        'JSON $path 无法转为 Map<String, dynamic>，实际类型 ${value.runtimeType}',
      );
    }
  }
  logJsonTypeMismatch(path, value);
  throw FormatException('JSON $path 期望 Map，实际是 ${value.runtimeType}');
}

/// 值为 null 时返回 null；非 Map 仍会记日志并抛错。
Map<String, dynamic>? asJsonMapOrNull(dynamic value, String path) {
  if (value == null) return null;
  return asJsonMap(value, path);
}

/// 把 `Map` 或 `List`（如 `__output=11` 下 PHP 把 0-based 数组编码成的 JSON
/// Array）统一收成 `Map<String, dynamic>`。
Map<String, dynamic> asJsonIndexedMap(dynamic value, String path) {
  if (value is List) {
    return {for (var i = 0; i < value.length; i++) '$i': value[i]};
  }
  return asJsonMap(value, path);
}

/// 值为 null、空字符串或 `false`（NGA PHP 后端常见空集合占位）时返回 null；
/// 支持 `Map` 和 `List`（包括空数组 `[]`）。非空标量仍会记日志并抛错。
Map<String, dynamic>? asJsonIndexedMapOrNull(dynamic value, String path) {
  if (value == null ||
      value == false ||
      (value is String && value.trim().isEmpty)) {
    return null;
  }
  return asJsonIndexedMap(value, path);
}

/// 弱类型整数转换，兼容 `int`、`num` 与字符串形式的数字。
int? asJsonInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value);
  return null;
}

/// 弱类型文字转换，去掉首尾空白；值为 null 或空白时返回 [fallback]。
String asJsonText(dynamic value, [String fallback = '']) {
  final text = value == null ? '' : '$value'.trim();
  return text.isEmpty ? fallback : text;
}

/// 记录一次 JSON 类型不符（字段路径 + 值预览），供解析代码在容错返回前留痕。
void logJsonTypeMismatch(
  String path,
  dynamic value, {
  Object? error,
  StackTrace? stack,
}) {
  final preview = _preview(value);
  final message =
      '[json] $path 期望 Map<String, dynamic>，实际 ${value.runtimeType}: $preview';
  debugPrint(message);
  developer.log(
    message,
    name: 'nga.json',
    error: error ?? message,
    stackTrace: stack ?? StackTrace.current,
  );
}

String _preview(dynamic value) {
  final text = value.toString().replaceAll(RegExp(r'\s+'), ' ');
  if (text.length <= 200) return text;
  return '${text.substring(0, 200)}…';
}
