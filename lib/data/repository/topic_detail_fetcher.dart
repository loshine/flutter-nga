import 'dart:collection';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user_agent_config.dart';
import 'package:flutter_nga/data/parser/topic_web_html_parser.dart';

/// `read.php` 帖子详情获取策略，按优先级依次降级。
enum TopicFetchStrategy {
  /// 默认 `__output=8` 紧凑 GBK JSON，沿用当前配置的 User-Agent。
  compactJsonDefaultUa,

  /// `__output=8` 紧凑 GBK JSON，切换为 Windows Phone User-Agent。
  compactJsonWindowsPhoneUa,

  /// `__output=11` 标准 JSON（Unicode 转义，数组字段为 JSON List）。
  verboseJson,

  /// `lite=js` 传统脚本包装 JSON。
  legacyJs,

  /// 最终兜底：拉取普通网页 HTML 并用 [TopicWebHtmlParser] 解析。
  webHtml,
}

/// 负责 `read.php` 的多 JSON 格式降级、短连接重试与网页 HTML 兜底解析。
class TopicDetailFetcher {
  TopicDetailFetcher(
    this._dio, {
    bool Function()? isCustomUserAgent,
    this.resetConnection,
    this.maxCacheEntries = 64,
  }) : _isCustomUserAgent = isCustomUserAgent ?? _neverCustomUserAgent;

  static bool _neverCustomUserAgent() => false;

  final Dio _dio;
  final bool Function() _isCustomUserAgent;
  final void Function(Dio dio)? resetConnection;
  final int maxCacheEntries;
  final LinkedHashMap<String, TopicFetchStrategy> _preferredStrategyCache =
      LinkedHashMap();

  @visibleForTesting
  TopicFetchStrategy? cachedStrategyFor(String cacheKey) =>
      _preferredStrategyCache[cacheKey];

  /// 获取帖子详情页数据，支持多 JSON 格式降级与网页 HTML 兜底。
  Future<TopicDetailData> fetchTopicDetail({
    required int tid,
    required int page,
    int? authorid,
  }) {
    final baseQuery =
        'tid=$tid&page=$page${authorid == null ? '' : '&authorid=$authorid'}';
    final cacheKey = authorid == null
        ? 'tid:$tid'
        : 'tid:$tid:author:$authorid';
    return _fetchWithFallback(
      cacheKey: cacheKey,
      baseQuery: baseQuery,
      requestedPage: page,
      authorid: authorid,
    );
  }

  /// 获取指定楼层（`read.php?pid=...`）数据，支持多 JSON 格式降级与网页 HTML 兜底。
  Future<TopicDetailData> fetchTopicReplies({required int? pid}) {
    return _fetchWithFallback(
      cacheKey: 'pid:$pid',
      baseQuery: 'pid=$pid',
      requestedPage: null,
      authorid: null,
    );
  }

  /// 只获取主题的主楼，与网页版快速浏览的请求一致；网页兜底时可能返回整页楼层，
  /// 主楼排在第一个。
  Future<TopicDetailData> fetchTopicMainPost({required int tid}) {
    return _fetchWithFallback(
      cacheKey: 'tid:$tid',
      baseQuery: 'tid=$tid&pid=0&opt=2',
      requestedPage: null,
      authorid: null,
    );
  }

  Future<TopicDetailData> _fetchWithFallback({
    required String cacheKey,
    required String baseQuery,
    required int? requestedPage,
    required int? authorid,
  }) async {
    final strategies = _buildStrategies(cacheKey);
    Object? firstError;
    StackTrace? firstStackTrace;

    for (var i = 0; i < strategies.length; i++) {
      final strategy = strategies[i];
      final isRetry = i > 0;
      try {
        final data = await _executeStrategy(
          strategy: strategy,
          baseQuery: baseQuery,
          requestedPage: requestedPage,
          authorid: authorid,
          forceCloseConnection: isRetry,
        );
        _recordPreferredStrategy(cacheKey, strategy);
        return data;
      } on TopicWebErrorException catch (err) {
        // 网页明确返回了业务错误（如找不到主题/无权限），直接透传，不覆盖为解析失败。
        throw NgaDioException(
          requestOptions: RequestOptions(
            path: 'read.php?$baseQuery',
            baseUrl: _dio.options.baseUrl,
          ),
          error: err.message,
          kind: NgaDioErrorKind.serverError,
        );
      } catch (err, stackTrace) {
        if (!_shouldFallback(err)) {
          rethrow;
        }
        firstError ??= err;
        firstStackTrace ??= stackTrace;
        debugPrint(
          'TopicDetailFetcher: strategy=${strategy.name} failed for '
          'read.php?$baseQuery: $err',
        );
        if (i + 1 < strategies.length) {
          resetConnection?.call(_dio);
        }
      }
    }

    Error.throwWithStackTrace(firstError!, firstStackTrace!);
  }

  List<TopicFetchStrategy> _buildStrategies(String cacheKey) {
    final isCustomUa = _isCustomUserAgent();
    final currentUa = _dio.options.headers['User-Agent']?.toString() ?? '';
    final isAlreadyWpUa = currentUa == UserAgentPresets.windowsPhone.userAgent;

    final strategies = <TopicFetchStrategy>[
      TopicFetchStrategy.compactJsonDefaultUa,
      if (!isCustomUa && !isAlreadyWpUa)
        TopicFetchStrategy.compactJsonWindowsPhoneUa,
      TopicFetchStrategy.verboseJson,
      TopicFetchStrategy.legacyJs,
      TopicFetchStrategy.webHtml,
    ];

    final cached = _preferredStrategyCache[cacheKey];
    if (cached != null) {
      final idx = strategies.indexOf(cached);
      if (idx > 0) {
        strategies.removeAt(idx);
        strategies.insert(0, cached);
      }
    }
    return strategies;
  }

  void _recordPreferredStrategy(String cacheKey, TopicFetchStrategy strategy) {
    if (strategy == TopicFetchStrategy.compactJsonDefaultUa) {
      _preferredStrategyCache.remove(cacheKey);
      return;
    }
    _preferredStrategyCache.remove(cacheKey);
    _preferredStrategyCache[cacheKey] = strategy;
    while (_preferredStrategyCache.length > maxCacheEntries) {
      _preferredStrategyCache.remove(_preferredStrategyCache.keys.first);
    }
  }

  Future<TopicDetailData> _executeStrategy({
    required TopicFetchStrategy strategy,
    required String baseQuery,
    required int? requestedPage,
    required int? authorid,
    required bool forceCloseConnection,
  }) async {
    final path = _buildPath(strategy, baseQuery);
    final options = _buildOptions(
      strategy: strategy,
      forceCloseConnection: forceCloseConnection,
    );

    if (strategy == TopicFetchStrategy.webHtml) {
      final response = await _dio.get<dynamic>(path, options: options);
      final html = response.data?.toString() ?? '';
      return TopicWebHtmlParser.parse(
        html,
        requestedPage: requestedPage,
        authorid: authorid,
      );
    }

    final response = await _dio.get<dynamic>(path, options: options);
    final data = response.data;
    if (data is! Map) {
      throw FormatException('帖子详情响应期望 Map，实际是 ${data.runtimeType}');
    }
    return TopicDetailData.fromJson(
      data is Map<String, dynamic> ? data : Map<String, dynamic>.from(data),
    );
  }

  String _buildPath(TopicFetchStrategy strategy, String baseQuery) {
    switch (strategy) {
      case TopicFetchStrategy.compactJsonDefaultUa:
      case TopicFetchStrategy.compactJsonWindowsPhoneUa:
        return 'read.php?__output=8&$baseQuery';
      case TopicFetchStrategy.verboseJson:
        return 'read.php?__output=11&$baseQuery';
      case TopicFetchStrategy.legacyJs:
        return 'read.php?lite=js&$baseQuery';
      case TopicFetchStrategy.webHtml:
        return 'read.php?$baseQuery';
    }
  }

  Options _buildOptions({
    required TopicFetchStrategy strategy,
    required bool forceCloseConnection,
  }) {
    final headers = <String, dynamic>{};
    final extra = <String, dynamic>{};
    final isCustomUa = _isCustomUserAgent();

    if (forceCloseConnection) {
      headers['Connection'] = 'close';
    }

    switch (strategy) {
      case TopicFetchStrategy.compactJsonDefaultUa:
        break;
      case TopicFetchStrategy.compactJsonWindowsPhoneUa:
      case TopicFetchStrategy.verboseJson:
      case TopicFetchStrategy.legacyJs:
        if (!isCustomUa) {
          headers['User-Agent'] = UserAgentPresets.windowsPhone.userAgent;
        }
      case TopicFetchStrategy.webHtml:
        extra[NgaDioConfigurator.textResponseKey] = true;
        if (!isCustomUa) {
          headers['User-Agent'] = UserAgentPresets.desktop.userAgent;
        }
    }

    return Options(
      headers: headers.isEmpty ? null : headers,
      extra: extra.isEmpty ? null : extra,
      persistentConnection: forceCloseConnection ? false : null,
    );
  }

  static bool _shouldFallback(Object error) {
    if (NgaDioConfigurator.isExplicitServerError(error)) {
      return false;
    }
    if (NgaDioConfigurator.isParseFailure(error)) {
      return true;
    }
    if (error is FormatException) {
      return true;
    }
    if (error is DioException) {
      if (error.type == DioExceptionType.badResponse) {
        return true;
      }
      if (error.type == DioExceptionType.receiveTimeout) {
        return true;
      }
    }
    return false;
  }
}
