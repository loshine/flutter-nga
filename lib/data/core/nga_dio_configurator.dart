import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter/foundation.dart';
import 'package:pretty_dio_logger/pretty_dio_logger.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;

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

  /// 响应期望为 JSON 但解析失败（截断/脏数据/非 JSON 页面）时在
  /// [RequestOptions.extra] 中置为 true，供调用方触发降级重试。
  static const String parseFailureKey = 'nga_parse_failure';

  /// 响应疑似为被截断的 JSON 时在 [RequestOptions.extra] 中置为 true。
  static const String truncatedResponseKey = 'nga_truncated_response';

  /// 服务端明确返回了业务错误（`__MESSAGE` 或 `error`）时在
  /// [RequestOptions.extra] 中置为 true，调用方不应将其当作解析失败重试。
  static const String serverErrorKey = 'nga_server_error';

  /// 判断一个错误是否由 JSON 响应解析失败/截断引起。
  static bool isParseFailure(Object error) {
    return error is DioException &&
        error.requestOptions.extra[parseFailureKey] == true;
  }

  /// 判断一个错误是否是服务端明确返回的业务错误。
  static bool isExplicitServerError(Object error) {
    return error is DioException &&
        error.requestOptions.extra[serverErrorKey] == true;
  }

  final Future<CacheUser?> Function() _loadDefaultUser;
  final bool enableLogging;
  final GbkCodec _gbk = const GbkCodec(allowMalformed: true);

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
    if (shouldAttachLoginCookie(options)) {
      if (_findHeader(options.headers, 'Cookie') == null) {
        final user = await _loadDefaultUser();
        if (user != null) {
          options.headers["Cookie"] =
              "$TAG_UID=${user.uid};$TAG_CID=${user.cid}";
        }
      }
      if (_findHeader(options.headers, 'Referer') == null) {
        final referer = _resolveReferer(options);
        if (referer.isNotEmpty) {
          options.headers["Referer"] = referer;
        }
      }
      if (_findHeader(options.headers, 'X-User-Agent') == null) {
        final ua = _findHeader(options.headers, 'User-Agent')?.toString();
        if (ua != null && ua.isNotEmpty) {
          options.headers["X-User-Agent"] = ua;
        }
      }
    }
    handler.next(options);
  }

  static Object? _findHeader(Map<String, dynamic> headers, String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) {
        return entry.value;
      }
    }
    return null;
  }

  static String _resolveReferer(RequestOptions options) {
    if (options.baseUrl.isNotEmpty) {
      return options.baseUrl;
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
        response.data = _gbk.decode(data);
      } else if (data != null && data is! String) {
        response.data = data.toString();
      }
      handler.next(response);
      return;
    }
    response.headers.set('Content-Type', "application/json; charset=GBK");
    final responseBody = _formatResponseBody(response);
    final map = _tryDecodeMap(responseBody);
    if (map == null) {
      if (_expectsJsonResponse(response.requestOptions, responseBody)) {
        final hasLoginCookie =
            _findHeader(response.requestOptions.headers, 'Cookie') != null;
        final isTruncated = _looksLikeTruncatedJson(responseBody);
        response.requestOptions.extra[parseFailureKey] = true;
        response.requestOptions.extra[truncatedResponseKey] = isTruncated;
        final message = isTruncated && !hasLoginCookie
            ? "未登录时服务端返回数据不完整，请登录后重试"
            : "服务端返回数据解析失败，请稍后重试";
        handler.reject(
          DioException(
            requestOptions: response.requestOptions,
            response: response,
            error: message,
            type: DioExceptionType.unknown,
          ),
        );
        return;
      }
      response.data = responseBody;
      handler.next(response);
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
      handler.next(e);
      return;
    }

    final responseBody = _formatResponseBody(e.response!);
    final map = _tryDecodeMap(responseBody);
    if (map == null) {
      handler.next(e);
      return;
    }

    final dioError = _preHandleServerError(e.response, map);
    handler.next(dioError ?? e);
  }

  bool _isRawResponse(RequestOptions options) =>
      options.extra[rawResponseKey] == true;

  bool _isTextResponse(RequestOptions options) =>
      options.extra[textResponseKey] == true;

  /// 判断请求/响应是否期望为 JSON 结构（避免把损坏的 JSON 字符串交给
  /// 期望 `Map<String, dynamic>` 的业务层而触发类型转换异常）。
  bool _expectsJsonResponse(RequestOptions options, String responseBody) {
    final uri = options.uri.toString();
    if (uri.contains('__output=') || uri.contains('lite=js')) return true;
    final trimmed = responseBody.trimLeft();
    return trimmed.startsWith('{');
  }

  bool _looksLikeTruncatedJson(String responseBody) {
    final trimmed = responseBody.trim();
    return trimmed.startsWith('{') && !trimmed.endsWith('}');
  }

  Map<String, dynamic>? _tryDecodeMap(String responseBody) {
    try {
      final decoded = json.decode(responseBody);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (err) {
      debugPrint(err.toString());
      return null;
    }
  }

  String _formatResponseBody(Response response) {
    final bytes = response.data as List<int>;
    var responseBody = _gbk.decode(bytes);
    responseBody = responseBody
        .replaceAll(
          "<html><head><meta http-equiv='Content-Type' content='text/html; charset=GBK'></head><body><script>",
          "",
        )
        .replaceAll("</script></body></html>", "")
        .replaceAll("window.script_muti_get_var_store=", "");
    if (_expectsJsonResponse(response.requestOptions, responseBody)) {
      responseBody = code_utils.sanitizeJsonControlChars(responseBody);
      if (response.requestOptions.path.contains("__lib=noti") &&
          response.requestOptions.path.contains("__act=get_all")) {
        responseBody = code_utils.fixUnquotedJsonKeys(responseBody);
      }
    } else {
      responseBody = code_utils.stripLow(responseBody);
    }
    return responseBody;
  }

  DioException? _preHandleServerError(
    Response? response,
    Map<String, dynamic> map,
  ) {
    if (response == null) return null;
    if (map["data"] is Map<String, dynamic> &&
        map["data"].containsKey("__MESSAGE")) {
      final errorMessage = map["data"]["__MESSAGE"]["1"];
      response.requestOptions.extra[serverErrorKey] = true;
      return DioException(
        requestOptions: response.requestOptions,
        response: response,
        error: errorMessage,
        type: DioExceptionType.unknown,
      );
    }
    if (map["error"] is Map) {
      final err = map["error"] as Map<String, dynamic>;
      if (err["0"] is String) {
        response.requestOptions.extra[serverErrorKey] = true;
        return DioException(
          requestOptions: response.requestOptions,
          response: response,
          error: err["0"],
          type: DioExceptionType.unknown,
        );
      }
    }
    if (map["error"] is String) {
      final errorMessage = map["error"];
      response.requestOptions.extra[serverErrorKey] = true;
      return DioException(
        requestOptions: response.requestOptions,
        response: response,
        error: errorMessage,
        type: DioExceptionType.unknown,
      );
    }
    return null;
  }
}
