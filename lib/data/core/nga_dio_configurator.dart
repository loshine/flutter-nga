import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;

/// NGA 请求层区分响应解析失败与服务端明确业务错误的类型枚举。
enum NgaDioErrorKind {
  /// 响应期望为 JSON 但解析失败（截断/脏数据/非 JSON 页面），可触发降级重试。
  parseFailure,

  /// 服务端明确返回了业务错误（`__MESSAGE` / `error` / 网页错误页），不应重试。
  serverError,
}

/// 携带 [NgaDioErrorKind] 分类信息的 [DioException]，供调用方精准决定是否重试。
class NgaDioException extends DioException {
  NgaDioException({
    required super.requestOptions,
    required this.kind,
    super.response,
    super.error,
    super.type = DioExceptionType.unknown,
  });

  final NgaDioErrorKind kind;
}

class NgaDioConfigurator {
  /// [enableLogging] 默认仅在 debug 构建开启：PrettyDioLogger 会把请求头
  /// （含 uid/cid 登录 Cookie）打印到 logcat / 系统日志，release 下必须关闭。
  NgaDioConfigurator(this._loadDefaultUser, {this.enableLogging = kDebugMode});

  /// 在 [RequestOptions.extra] 中置为 true 时，响应拦截器跳过 GBK 解码与
  /// JSON 解包，原样返回字节（用于下载图片等二进制资源）。
  static const String rawResponseKey = 'nga_raw_response';

  /// 在 [RequestOptions.extra] 中置为 true 时，响应拦截器只做 GBK 解码，
  /// 跳过 JSON 清洗与解析，直接返回原始文本（用于网页 HTML 兜底解析）。
  static const String textResponseKey = 'nga_text_response';

  /// 超过该字节数（32KB）的响应把 GBK 解码与 JSON 清洗/反序列化卸载到
  /// 后台 Isolate（通过 [compute]，Web 端自动同步执行），避免长帖翻页阻塞 UI 线程。
  static const int isolateDecodeThresholdBytes = 32 * 1024;

  /// 判断一个错误是否由 JSON 响应解析失败/截断引起。
  static bool isParseFailure(Object error) {
    return error is NgaDioException &&
        error.kind == NgaDioErrorKind.parseFailure;
  }

  /// 判断一个错误是否是服务端明确返回的业务错误。
  static bool isExplicitServerError(Object error) {
    return error is NgaDioException &&
        error.kind == NgaDioErrorKind.serverError;
  }

  final Future<CacheUser?> Function() _loadDefaultUser;
  final bool enableLogging;

  void configure(Dio dio) {
    dio.options.connectTimeout = const Duration(milliseconds: 10000);
    dio.options.receiveTimeout = const Duration(milliseconds: 10000);
    dio.options.responseType = ResponseType.bytes;
    dio.options.headers["Accept-Encoding"] = "gzip";
    dio.options.headers["Cache-Control"] = "max-age=0";
    dio.options.headers["Connection"] = "Keep-Alive";

    dio.interceptors.add(_createMainInterceptor());
    if (enableLogging) {
      dio.interceptors.add(PrettyDioLogger(responseBody: false));
    }
  }

  InterceptorsWrapper _createMainInterceptor() {
    return InterceptorsWrapper(
      onRequest: _handleRequest,
      onResponse: _handleResponse,
      onError: _handleError,
    );
  }

  Future<void> _handleRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    // Dio 的 RequestOptions.headers 内部使用 caseInsensitiveKeyMap，可直接 O(1) 访问。
    if (shouldAttachLoginCookie(options)) {
      if (options.headers['Cookie'] == null) {
        final user = await _loadDefaultUser();
        if (user != null) {
          options.headers['Cookie'] =
              '$TAG_UID=${user.uid};$TAG_CID=${user.cid}';
        }
      }
      if (options.headers['Referer'] == null) {
        final referer = _resolveReferer(options);
        if (referer.isNotEmpty) {
          options.headers['Referer'] = referer;
        }
      }
      if (options.headers['X-User-Agent'] == null) {
        final ua = options.headers['User-Agent']?.toString();
        if (ua != null && ua.isNotEmpty) {
          options.headers['X-User-Agent'] = ua;
        }
      }
    }
    handler.next(options);
  }

  static String _resolveReferer(RequestOptions options) {
    final baseUri = Uri.tryParse(options.baseUrl);
    if (baseUri != null && baseUri.hasScheme && baseUri.host.isNotEmpty) {
      return '${baseUri.origin}/';
    }
    final uri = options.uri;
    if (uri.hasScheme && uri.host.isNotEmpty) {
      return '${uri.origin}/';
    }
    return '';
  }

  /// 只有请求 NGA 自有域名或当前 baseUrl（含用户自定义地址）时才携带登录
  /// Cookie，避免把凭据发给帖子中引用的第三方图床等外部站点。
  @visibleForTesting
  static bool shouldAttachLoginCookie(RequestOptions options) {
    final host = options.uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (isNgaHost(host)) return true;
    final baseHost = Uri.tryParse(options.baseUrl)?.host.toLowerCase() ?? '';
    return baseHost.isNotEmpty && host == baseHost;
  }

  Future<void> _handleResponse(
    Response response,
    ResponseInterceptorHandler handler,
  ) async {
    if (_isRawResponse(response.requestOptions)) {
      handler.next(response);
      return;
    }
    if (_isTextResponse(response.requestOptions)) {
      final data = response.data;
      if (data is List<int>) {
        response.data = await _decodeGbkText(data);
      } else if (data != null && data is! String) {
        response.data = data.toString();
      }
      handler.next(response);
      return;
    }
    response.headers.set('Content-Type', "application/json; charset=GBK");
    final decoded = await _decodeResponse(response);
    if (!decoded.expectsJson) {
      response.data = decoded.rawBody ?? '';
      handler.next(response);
      return;
    }

    final map = decoded.map;
    if (map == null) {
      final hasLoginCookie = response.requestOptions.headers['Cookie'] != null;
      final message = decoded.isTruncatedJson && !hasLoginCookie
          ? "未登录时服务端返回数据不完整，请登录后重试"
          : "服务端返回数据解析失败，请稍后重试";
      handler.reject(
        NgaDioException(
          requestOptions: response.requestOptions,
          response: response,
          error: message,
          kind: NgaDioErrorKind.parseFailure,
        ),
      );
      return;
    }

    final dioError = _preHandleServerError(response, map);
    if (dioError != null) {
      handler.reject(dioError);
      return;
    }

    response.data = map.containsKey("data") ? map["data"] : map;
    handler.next(response);
  }

  Future<void> _handleError(
    DioException e,
    ErrorInterceptorHandler handler,
  ) async {
    debugPrint(e.toString());
    if (e.error is IOException) {
      handler.next(
        DioException(
          requestOptions: e.requestOptions,
          error: "网络错误，请稍候重试。",
          type: DioExceptionType.unknown,
        ),
      );
      return;
    }
    if (_isRawResponse(e.requestOptions) ||
        _isTextResponse(e.requestOptions) ||
        e.response == null ||
        e.response!.data == null) {
      handler.next(_withReadableMessage(e));
      return;
    }

    final decoded = await _decodeResponse(e.response!);
    final map = decoded.expectsJson ? decoded.map : null;
    final dioError = map == null
        ? null
        : _preHandleServerError(e.response, map);
    handler.next(dioError ?? _withReadableMessage(e));
  }

  /// 为 dio 自身产生的超时与状态码错误补上中文提示，否则界面会显示 dio 的英文调试说明。
  /// 保留原 type 与 response，帖子详情据此判断是否降级重试。
  static DioException _withReadableMessage(DioException e) {
    if (e.error != null) return e;
    final statusCode = e.response?.statusCode;
    final message = switch (e.type) {
      DioExceptionType.connectionTimeout => '连接服务器超时，请检查网络后重试',
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => '服务器响应超时，请稍后重试',
      DioExceptionType.badResponse when statusCode != null =>
        statusCode >= 500
            ? '服务器暂时不可用（$statusCode），请稍后重试'
            : '请求失败（$statusCode），请稍后重试',
      _ => null,
    };
    return message == null ? e : e.copyWith(error: message);
  }

  bool _isRawResponse(RequestOptions options) =>
      options.extra[rawResponseKey] == true;

  bool _isTextResponse(RequestOptions options) =>
      options.extra[textResponseKey] == true;

  Future<String> _decodeGbkText(List<int> bytes) async {
    if (bytes.length >= isolateDecodeThresholdBytes) {
      return compute(_decodeGbkBytes, bytes);
    }
    return _decodeGbkBytes(bytes);
  }

  Future<_DecodedNgaResponse> _decodeResponse(Response response) async {
    final requestExpectsJson = _requestExpectsJson(response.requestOptions);
    final data = response.data;
    final _DecodedNgaResponse decoded;
    if (data is List<int>) {
      final input = (bytes: data, requestExpectsJson: requestExpectsJson);
      decoded = data.length >= isolateDecodeThresholdBytes
          ? await compute(_decodeNgaResponsePayload, input)
          : _decodeNgaResponsePayload(input);
    } else {
      decoded = _decodeNgaResponseText(
        data?.toString() ?? '',
        requestExpectsJson: requestExpectsJson,
      );
    }
    if (decoded.decodeError != null) {
      debugPrint(decoded.decodeError);
    }
    return decoded;
  }

  /// 判断请求路径/参数是否明确期望 JSON 响应。
  static bool _requestExpectsJson(RequestOptions options) {
    final path = options.path;
    return path.contains('__output=') ||
        path.contains('lite=js') ||
        options.queryParameters.containsKey('__output') ||
        options.queryParameters['lite'] == 'js';
  }

  DioException? _preHandleServerError(
    Response? response,
    Map<String, dynamic> map,
  ) {
    if (response == null) return null;
    final data = map['data'];
    final hasNestedMessage = data is Map && data.containsKey('__MESSAGE');
    final hasTopLevelMessage = map.containsKey('__MESSAGE');
    if (hasNestedMessage || hasTopLevelMessage) {
      final rawMessage = hasNestedMessage
          ? data['__MESSAGE']
          : map['__MESSAGE'];
      final errorMessage = _extractMessageField(rawMessage);
      if (errorMessage != null) {
        return NgaDioException(
          requestOptions: response.requestOptions,
          response: response,
          error: errorMessage,
          kind: NgaDioErrorKind.serverError,
        );
      }
    }
    final errorMessage = _extractErrorFieldMessage(map['error']);
    if (errorMessage != null) {
      return NgaDioException(
        requestOptions: response.requestOptions,
        response: response,
        error: errorMessage,
        kind: NgaDioErrorKind.serverError,
      );
    }
    return null;
  }

  static bool _isZeroCode(Object? value) => value == 0 || value == '0';

  static bool _isNumericText(String text) => num.tryParse(text.trim()) != null;

  static Object? _extractMessageField(dynamic rawMessage) {
    if (rawMessage == null || rawMessage == false) return null;
    if (rawMessage is Map) {
      if (_isZeroCode(rawMessage['code'])) return null;
      final value =
          rawMessage['1'] ?? rawMessage[1] ?? rawMessage['0'] ?? rawMessage[0];
      if (value is String && value.trim().isEmpty) return null;
      return value;
    }
    if (rawMessage is List) {
      if (rawMessage.isEmpty) return null;
      if (_isZeroCode(rawMessage.first)) return null;
      if (rawMessage.length > 1 &&
          rawMessage[1] is String &&
          (rawMessage[1] as String).trim().isNotEmpty) {
        return rawMessage[1];
      }
      for (final item in rawMessage) {
        if (item is String && item.trim().isNotEmpty && !_isNumericText(item)) {
          return item;
        }
      }
      if (rawMessage.length > 1 && rawMessage[1] != null) return rawMessage[1];
      return rawMessage[0];
    }
    if (rawMessage is String) {
      return rawMessage.trim().isNotEmpty ? rawMessage : null;
    }
    return null;
  }

  static String? _extractErrorFieldMessage(dynamic rawError) {
    if (rawError == null || rawError == false || _isZeroCode(rawError)) {
      return null;
    }
    if (rawError is String) {
      final trimmed = rawError.trim();
      return trimmed.isEmpty || trimmed == '0' ? null : rawError;
    }
    if (rawError is Map) {
      final rawCode = rawError['code'];
      final isExplicitZeroCode = _isZeroCode(rawCode);
      final primary = rawError['0'] ?? rawError[0];
      if (primary is String) {
        final trimmed = primary.trim();
        if (trimmed.isNotEmpty && trimmed != '0') return primary;
      }
      if (isExplicitZeroCode) return null;

      // 优先提取非纯数字的可读错误文案（排除 code 字段），避免数字码覆盖导致无法识别登录提示
      for (final entry in rawError.entries) {
        if (entry.key?.toString() == 'code') continue;
        final value = entry.value;
        if (value is String &&
            value.trim().isNotEmpty &&
            !_isNumericText(value)) {
          return value;
        }
      }
      for (final entry in rawError.entries) {
        if (entry.key?.toString() == 'code') continue;
        final value = entry.value;
        if (value is String && value.trim().isNotEmpty && value.trim() != '0') {
          return value;
        }
      }
      if (primary is num && primary != 0) return primary.toString();
      if (rawCode is num && rawCode != 0) return rawCode.toString();
      if (rawCode is String &&
          rawCode.trim().isNotEmpty &&
          rawCode.trim() != '0') {
        return rawCode;
      }
      for (final entry in rawError.entries) {
        final value = entry.value;
        if (value is num && value != 0) return value.toString();
      }
      return null;
    }
    if (rawError is List) {
      for (final item in rawError) {
        if (item is String && item.trim().isNotEmpty && !_isNumericText(item)) {
          return item;
        }
      }
      for (final item in rawError) {
        if (item is String && item.trim().isNotEmpty && item.trim() != '0') {
          return item;
        }
        if (item is num && item != 0) return item.toString();
      }
    }
    return null;
  }
}

typedef _NgaResponseDecodeInput = ({List<int> bytes, bool requestExpectsJson});

typedef _DecodedNgaResponse = ({
  bool expectsJson,
  String? rawBody,
  Map<String, dynamic>? map,
  bool isTruncatedJson,
  String? decodeError,
});

String _decodeGbkBytes(List<int> bytes) => code_utils.ngaGbk.decode(bytes);

_DecodedNgaResponse _decodeNgaResponsePayload(_NgaResponseDecodeInput input) {
  final rawText = code_utils.ngaGbk.decode(input.bytes);
  return _decodeNgaResponseText(
    rawText,
    requestExpectsJson: input.requestExpectsJson,
  );
}

_DecodedNgaResponse _decodeNgaResponseText(
  String rawText, {
  required bool requestExpectsJson,
}) {
  final responseBody = rawText
      .replaceAll(
        "<html><head><meta http-equiv='Content-Type' content='text/html; charset=GBK'></head><body><script>",
        "",
      )
      .replaceAll("</script></body></html>", "")
      .replaceAll("window.script_muti_get_var_store=", "");

  final expectsJson = requestExpectsJson || _startsWithJsonObject(responseBody);
  if (!expectsJson) {
    return (
      expectsJson: false,
      rawBody: code_utils.stripLow(responseBody),
      map: null,
      isTruncatedJson: false,
      decodeError: null,
    );
  }

  final sanitized = code_utils.sanitizeJsonControlChars(responseBody);
  final (:map, :error) = _tryDecodeMapWithError(sanitized);
  // JSON 场景无需把超大原始字符串传回主 Isolate，仅保留解析结果与截断标记。
  return (
    expectsJson: true,
    rawBody: null,
    map: map,
    isTruncatedJson: map == null && _looksLikeTruncatedJson(sanitized),
    decodeError: error,
  );
}

bool _startsWithJsonObject(String responseBody) {
  for (var i = 0; i < responseBody.length; i++) {
    final code = responseBody.codeUnitAt(i);
    if (code <= 0x20) continue;
    return code == 0x7B; // '{'
  }
  return false;
}

bool _looksLikeTruncatedJson(String responseBody) {
  final trimmed = responseBody.trim();
  return trimmed.startsWith('{') && !trimmed.endsWith('}');
}

bool _looksLikeJsonObject(String responseBody) {
  var start = 0;
  while (start < responseBody.length &&
      responseBody.codeUnitAt(start) <= 0x20) {
    start++;
  }
  if (start >= responseBody.length || responseBody.codeUnitAt(start) != 0x7B) {
    return false;
  }
  var end = responseBody.length - 1;
  while (end > start && responseBody.codeUnitAt(end) <= 0x20) {
    end--;
  }
  return responseBody.codeUnitAt(end) == 0x7D;
}

Map<String, dynamic>? _decodeJsonMap(String source) {
  final decoded = json.decode(source);
  if (decoded is Map<String, dynamic>) return decoded;
  if (decoded is Map) return Map<String, dynamic>.from(decoded);
  return null;
}

({Map<String, dynamic>? map, String? error}) _tryDecodeMapWithError(
  String responseBody,
) {
  try {
    try {
      return (map: _decodeJsonMap(responseBody), error: null);
    } on FormatException {
      if (!_looksLikeJsonObject(responseBody)) rethrow;
      final fixed = code_utils.fixUnquotedJsonKeys(responseBody);
      if (fixed == responseBody) rethrow;
      return (map: _decodeJsonMap(fixed), error: null);
    }
  } catch (err) {
    return (map: null, error: err.toString());
  }
}
