import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart';
import 'package:sembast/sembast.dart';
import 'package:flutter_nga/data/entity/toggle_like_reaction.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/data/parser/topic_web_html_parser.dart';
import 'package:flutter_nga/data/repository/topic_detail_fetcher.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';

abstract class TopicRepository {
  Future<TopicListData> getTopicList({
    int? fid,
    int? authorid,
    int? page,
    bool recommend = false,
    int? type = 0,
  });

  Future<dynamic> getUserReplies(int authorid, int page);

  Future<TopicDetailData> getTopicDetail(int tid, int page, int? authorid);

  Future<TopicDetailData> getTopicReplies(int? pid);

  Future<TopicListData> getFavouriteTopicList(int page);

  Future<String?> addFavouriteTopic(int? tid);

  Future<String?> deleteFavouriteTopic(int? tid, int? page);

  Future<List<TopicTag>> getTopicTagList(int fid);

  Future<String?> getAuthCode(int? fid, int? tid, String action);

  Future<Map<String, dynamic>> uploadAttachment(
    int? fid,
    String? authCode,
    String filePath,
  );

  Future<String?> checkCreateTopic(int fid);

  Future<String> createTopic(
    int? fid,
    String subject,
    String content,
    bool isAnonymous,
    String attachments,
    String attachmentsCheck,
  );

  Future<String> createReply(
    int? tid,
    int? fid,
    String subject,
    String content,
    bool isAnonymous,
    String attachments,
    String attachmentsCheck,
  );

  Future<ToggleLikeReaction> likeReply(int? tid, int? pid);

  Future<ToggleLikeReaction> dislikeReply(int? tid, int? pid);

  Future<TopicListData> searchTopic(
    String keyword,
    int? fid,
    bool content,
    int? page,
  );

  Future<int> insertTopicHistory(TopicHistory history);

  Future<List<TopicHistory>> getTopicHistories(int limit, int offset);

  /// 浏览历史中出现过的全部 tid，用于列表标记已读
  Future<Set<int>> getHistoryTopicIds();

  Future deleteTopicHistoryById(int id);

  Future<int> deleteAllTopicHistory();
}

class TopicDataRepository implements TopicRepository {
  static final _msgInfoPattern = TopicWebHtmlParser.msgInfoPattern;
  static final _msgCodePattern = TopicWebHtmlParser.msgCodePattern;
  static final _spanMessagePattern = RegExp(
    r'<span[^>]*>&gt;</span>\s*([\s\S]*?)<br\s*/?>',
    caseSensitive: false,
  );
  static final _titlePattern = RegExp(
    r'<title>([\s\S]*?)</title>',
    caseSensitive: false,
  );
  static final _titleSuccessPattern = RegExp(
    r'(?<![未不没无非])(发[贴帖]完毕|发表成功|修改完毕|回复成功|操作成功)',
  );
  static final _htmlCommentOrTagPattern =
      TopicWebHtmlParser.htmlCommentOrTagPattern;

  TopicDataRepository(
    this.database,
    this._dio, {
    TopicDetailFetcher? detailFetcher,
  }) : _detailFetcher = detailFetcher ?? TopicDetailFetcher(_dio);

  final Database database;
  final Dio _dio;
  final TopicDetailFetcher _detailFetcher;

  StoreRef<int, dynamic> get _store {
    _lateInitStore ??= intMapStoreFactory.store('topic_histories');
    return _lateInitStore!;
  }

  StoreRef<int, dynamic>? _lateInitStore;

  @override
  Future<TopicListData> getTopicList({
    int? fid,
    int? authorid,
    int? page,
    bool recommend = false,
    int? type = 0,
  }) async {
    try {
      var params = "__output=8";
      if (fid != null) {
        params += type == 1 ? "&stid=$fid" : "&fid=$fid";
      }
      if (authorid != null) {
        params += "&authorid=$authorid";
      }
      if (page != null) {
        params += "&page=$page";
      }
      if (recommend) {
        params += "&recommend=1&order_by=postdatedesc";
      }
      Response<Map<String, dynamic>> response = await _dio.get(
        "thread.php?$params",
      );
      return TopicListData.fromJson(response.data!, page);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<dynamic> getUserReplies(int authorid, int page) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        "thread.php?__output=8&searchpost=1&authorid=$authorid&page=$page",
      );
      return TopicListData.fromJson(response.data!, page);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<TopicListData> getFavouriteTopicList(int page) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        "thread.php?favor=1&__output=8&page=$page",
      );
      return TopicListData.fromJson(response.data!, page);
    } catch (err) {
      rethrow;
    }
  }

  String _requireWriteResponseText(
    Map<String, dynamic>? data,
    String key,
    String action,
  ) {
    if (data == null || !data.containsKey(key)) {
      throw FormatException('$action响应缺少 "$key" 字段');
    }
    final raw = data[key];
    if (raw == null || raw == false || raw is Map || raw is List) {
      throw FormatException('$action响应格式异常: ${raw.runtimeType}');
    }
    final text = raw.toString();
    if (text.trim().isEmpty) {
      throw FormatException('$action响应为空');
    }
    return text;
  }

  @override
  Future<String?> addFavouriteTopic(int? tid) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.post(
        "nuke.php?__lib=topic_favor&__output=8&__act=topic_favor&action=add&tid=$tid",
      );
      return _requireWriteResponseText(response.data, '0', '收藏帖子');
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<String?> deleteFavouriteTopic(int? tid, int? page) async {
    try {
      final postData =
          "__output=8"
          "&__lib=topic_favor"
          "&__act=topic_favor"
          "&action=del"
          "&page=$page"
          "&tidarray=$tid";
      final options = Options()
        ..contentType = Headers.formUrlEncodedContentType;
      Response<Map<String, dynamic>> response = await _dio.post(
        "nuke.php",
        data: postData,
        options: options,
      );
      return _requireWriteResponseText(response.data, '0', '取消收藏帖子');
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<TopicDetailData> getTopicDetail(
    int tid,
    int page,
    int? authorid,
  ) async {
    return _detailFetcher.fetchTopicDetail(
      tid: tid,
      page: page,
      authorid: authorid,
    );
  }

  @override
  Future<TopicDetailData> getTopicReplies(int? pid) async {
    return _detailFetcher.fetchTopicReplies(pid: pid);
  }

  @override
  Future<List<TopicTag>> getTopicTagList(int fid) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        "nuke.php?fid=$fid&__output=8&__lib=topic_key&__act=get",
      );
      final raw = response.data?["0"];
      if (raw is! Map && raw is! List) return const [];
      final tagMap = asJsonIndexedMap(raw, 'TopicDataRepository.topicTags');
      final list = <TopicTag>[];
      tagMap.forEach((k, v) {
        final id = int.tryParse(k);
        if (id == null) return;
        String? content;
        if (v is Map) {
          content = (v["0"] ?? v[0])?.toString();
        } else if (v is List && v.isNotEmpty) {
          content = v[0]?.toString();
        } else if (v is String) {
          content = v;
        }
        if (content != null && content.isNotEmpty) {
          list.add((id: id, content: content));
        }
      });
      return list;
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<String?> getAuthCode(int? fid, int? tid, String action) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        "post.php?__output=8&fid=$fid${tid != null ? "&tid=$tid" : ""}&action=$action",
      );
      final raw = response.data?["auth"];
      if (raw is! String || raw.trim().isEmpty) {
        throw FormatException('获取上传凭证格式异常: ${raw.runtimeType}');
      }
      return raw;
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<Map<String, dynamic>> uploadAttachment(
    int? fid,
    String? authCode,
    String filePath,
  ) async {
    try {
      final fileName = basename(filePath);
      final formData = FormData.fromMap({
        "attachment_file1": await MultipartFile.fromFile(
          filePath,
          filename: fileName,
        ),
        "attachment_file1_url_utf8_name": fileName,
        "fid": "$fid",
        "auth": authCode,
        "func": "upload",
        // "v2": "1",
        "__output": "11",
        // 1 是自动缩图
        "attachment_file1_auto_size": "",
        //水印位置tl/tr/bl/br 左上右上左下右下 不设为无水印
        "attachment_file1_watermark": "",
        "attachment_file1_dscp": "",
        "attachment_file1_img": "1",
        "origin_domain": "bbs.ngacn.cc",
        "noprefix": "",
      });
      Response<Map<String, dynamic>> response = await _dio.post(
        "https://img8.nga.cn/attach.php",
        data: formData,
      );
      debugPrint(response.toString());
      return response.data!;
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<String?> checkCreateTopic(int fid) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        "nuke.php?fid=$fid&__output=8&action=new",
      );
      return response.data!['auth'];
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<String> createTopic(
    int? fid,
    String subject,
    String content,
    bool isAnonymous,
    String attachments,
    String attachmentsCheck,
  ) async {
    final postData =
        "step=2"
        "&post_content=${code_utils.urlEncode(content)}"
        "&action=new"
        "&post_subject=${code_utils.urlEncode(subject)}"
        "&fid=$fid${isAnonymous ? "&anony=1" : ""}"
        "${!code_utils.isStringEmpty(attachments) ? "&attachments=$attachments" : ""}"
        "${!code_utils.isStringEmpty(attachmentsCheck) ? "&attachments_check=$attachmentsCheck" : ""}";
    return _submitPostForm(postData);
  }

  @override
  Future<String> createReply(
    int? tid,
    int? fid,
    String subject,
    String content,
    bool isAnonymous,
    String attachments,
    String attachmentsCheck,
  ) async {
    final postData =
        "step=2"
        "&post_content=${code_utils.urlEncode(content)}"
        "&tid=$tid"
        "&action=reply"
        "&post_subject=${code_utils.urlEncode(subject)}"
        "&fid=$fid${isAnonymous ? "&anony=1" : ""}"
        "${!code_utils.isStringEmpty(attachments) ? "&attachments=$attachments" : ""}"
        "${!code_utils.isStringEmpty(attachmentsCheck) ? "&attachments_check=$attachmentsCheck" : ""}";
    return _submitPostForm(postData);
  }

  Future<String> _submitPostForm(String postData) async {
    final options = Options()..contentType = Headers.formUrlEncodedContentType;
    final Response<String> response = await _dio.post(
      "post.php",
      data: postData,
      options: options,
    );
    final result = parsePostResultHtml(response.data ?? '');
    if (result.isError) {
      throw DioException(
        requestOptions: response.requestOptions,
        response: response,
        error: result.message,
        type: DioExceptionType.unknown,
      );
    }
    return result.message;
  }

  /// 解析 `post.php` 返回的 HTML 结果页：
  /// - 兼容新版 `<!--msginfostart-->...<!--msginfoend-->`、`<span class='sub'>&gt;</span>`
  ///   与旧版 `<span style='color:#aaa'>&gt;</span>`，以及 `<title>` 兜底；
  /// - 检测到 `(ERROR:` 或非 0 的 `<!--msgcodestart-->` 时标记为错误；
  /// - 仅命中 `<title>` 兜底（无结构化结果标记）时，只有明确包含已知成功文案才视为成功，
  ///   避免登录跳转/验证码等非结果 HTML 页被误判为发帖成功。
  @visibleForTesting
  static ({bool isError, String message}) parsePostResultHtml(String html) {
    String? clean(String? raw) {
      if (raw == null) return null;
      final stripped = code_utils
          .unescapeHtml(raw.replaceAll(_htmlCommentOrTagPattern, ''))
          .trim();
      return stripped.isEmpty ? null : stripped;
    }

    final msgInfo = clean(_msgInfoPattern.firstMatch(html)?.group(1));
    final spanMessage = clean(_spanMessagePattern.firstMatch(html)?.group(1));
    final titleMessage = clean(_titlePattern.firstMatch(html)?.group(1));
    final structuredMessage = msgInfo ?? spanMessage;
    final message = structuredMessage ?? titleMessage;

    if (message == null) {
      return (isError: true, message: '发帖失败');
    }

    final code = _msgCodePattern.firstMatch(html)?.group(1);
    final hasErrorPrefix = html.contains('(ERROR:');
    // 缺少新版 msginfostart 且无明确状态码时，仅命中已知成功文案才视为成功。
    final hasVerifiedSuccessMarker = msgInfo != null || code == '0';
    final isUnverifiedFallback =
        !hasVerifiedSuccessMarker && !_titleSuccessPattern.hasMatch(message);
    final isError =
        hasErrorPrefix || (code != null && code != '0') || isUnverifiedFallback;
    return (isError: isError, message: message);
  }

  @override
  Future<ToggleLikeReaction> likeReply(int? tid, int? pid) async {
    final postData =
        "__output=8&__lib=topic_recommend&__act=add&raw=3&pid=$pid&value=1&tid=$tid";
    try {
      final options = Options();
      options.contentType = Headers.formUrlEncodedContentType;
      Response<Map<String, dynamic>> response = await _dio.post(
        "nuke.php",
        data: postData,
        options: options,
      );
      return ToggleLikeReaction.fromJson(response.data!);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<ToggleLikeReaction> dislikeReply(int? tid, int? pid) async {
    final postData =
        "__output=8&__lib=topic_recommend&__act=add&raw=3&pid=$pid&value=-1&tid=$tid";
    try {
      final options = Options();
      options.contentType = Headers.formUrlEncodedContentType;
      Response<Map<String, dynamic>> response = await _dio.post(
        "nuke.php",
        data: postData,
        options: options,
      );
      return ToggleLikeReaction.fromJson(response.data!);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<TopicListData> searchTopic(
    String keyword,
    int? fid,
    bool content,
    int? page,
  ) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        'thread.php',
        queryParameters: {
          'fid': ?fid,
          'key': keyword,
          'page': ?page,
          if (content) 'content': 1,
          '__output': 8,
        },
      );
      return TopicListData.fromJson(response.data!, page);
    } catch (err) {
      rethrow;
    }
  }

  @override
  Future<int> insertTopicHistory(TopicHistory history) async {
    return database.transaction((txn) async {
      final historyTime = history.time;
      if (historyTime != null) {
        final historyDate = DateTime.fromMillisecondsSinceEpoch(historyTime);
        final dayStart = DateTime(
          historyDate.year,
          historyDate.month,
          historyDate.day,
        ).millisecondsSinceEpoch;
        final nextDayStart = DateTime(
          historyDate.year,
          historyDate.month,
          historyDate.day + 1,
        ).millisecondsSinceEpoch;
        final finder = Finder(
          limit: 1,
          offset: 0,
          filter: Filter.and([
            Filter.equals('tid', history.tid),
            Filter.greaterThanOrEquals('time', dayStart),
            Filter.lessThan('time', nextDayStart),
          ]),
          sortOrders: [SortOrder('time', false)],
        );
        final record = await _store.findFirst(txn, finder: finder);
        if (record != null) {
          history.id = record.key;
          return _store.update(
            txn,
            history.toJson(),
            finder: Finder(filter: Filter.byKey(record.key)),
          );
        }
      }
      return _store.add(txn, history.toJson());
    });
  }

  @override
  Future<List<TopicHistory>> getTopicHistories(int limit, int offset) async {
    List<RecordSnapshot<int, dynamic>> results = await _store.find(
      database,
      finder: Finder(
        limit: limit,
        offset: offset,
        sortOrders: [SortOrder('time', false)],
      ),
    );
    return results
        .map((map) => TopicHistory.fromJson(map.value)..id = map.key)
        .toList();
  }

  @override
  Future<Set<int>> getHistoryTopicIds() async {
    final records = await _store.find(database);
    return {
      for (final record in records)
        if (record.value is Map && record.value['tid'] is int)
          record.value['tid'] as int,
    };
  }

  @override
  Future deleteTopicHistoryById(int id) async {
    return _store.record(id).delete(database);
  }

  @override
  Future<int> deleteAllTopicHistory() {
    return _store.delete(database);
  }
}
