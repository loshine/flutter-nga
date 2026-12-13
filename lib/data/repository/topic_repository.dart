import 'package:dio/dio.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart';
import 'package:sembast/sembast.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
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

  Future<String?> getAuthCode(int? fid, int? tid, String action, {int? pid});

  Future<PostDraft> preparePost({
    required PostAction action,
    int? fid,
    int? tid,
    int? pid,
  });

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
    String attachmentsCheck, {
    int? pid,
    PostAction action = PostAction.reply,
  });

  Future<String> modifyPost({
    required int tid,
    int? fid,
    int? pid,
    required String subject,
    required String content,
    String attachments = '',
    String attachmentsCheck = '',
    bool modifyAppend = false,
    bool contentNotModify = false,
    bool subjectNotModify = false,
  });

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
  Future<String?> getAuthCode(
    int? fid,
    int? tid,
    String action, {
    int? pid,
  }) async {
    try {
      final queryParameters = <String, dynamic>{
        '__output': '8',
        'action': action,
        if (fid != null && fid != 0) 'fid': '$fid',
        if (tid != null && tid != 0) 'tid': '$tid',
        if (pid != null && pid != 0) 'pid': '$pid',
      };
      Response<Map<String, dynamic>> response = await _dio.get(
        'post.php',
        queryParameters: queryParameters,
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

  static const _gbk = GbkCodec(allowMalformed: true);

  /// 对齐 NGA 网页版 `ubbcode.unSecureText(txt)`（不替换 `<br/>`）：
  /// 仅单层解码安全 HTML 实体并规范换行，保留 `&#128512;` 等非 GBK 数字实体，
  /// 避免编辑/引用回填后提交 GBK 编码时破坏原帖中的 Emoji 或生僻字符。
  @visibleForTesting
  static String decodeEditorText(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll(RegExp(r'&nbsp;', caseSensitive: false), ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#92;', r'\')
        .replaceAll('&#36;', r'$')
        .replaceAll('&amp;', '&');
  }

  static bool _isLosslessGbk(String text) =>
      _gbk.decode(_gbk.encode(text)) == text;

  /// 将 GBK 无法无损编码的字符（如新输入的 Emoji）转为十进制数字实体，
  /// 避免 `code_utils.urlEncode()`（基于 `fast_gbk`）将其破坏为乱码。
  static String encodeForGbkSubmit(String text) {
    if (text.isEmpty || _isLosslessGbk(text)) return text;
    final buffer = StringBuffer();
    for (final rune in text.runes) {
      if (rune <= 0x7F) {
        buffer.writeCharCode(rune);
        continue;
      }
      final char = String.fromCharCode(rune);
      if (_isLosslessGbk(char)) {
        buffer.write(char);
      } else {
        buffer.write('&#$rune;');
      }
    }
    return buffer.toString();
  }

  static bool _isTruthyFlag(dynamic raw) {
    if (raw == null || raw == false || raw == 0) return false;
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    final text = raw.toString().trim().toLowerCase();
    return text.isNotEmpty && text != '0' && text != 'false';
  }

  static String? _parseDraftTextField(dynamic raw, String fieldName) {
    if (raw == null) return null;
    if (raw is String) return raw;
    if (raw is num) return raw.toString();
    throw FormatException('获取编辑$fieldName格式异常: ${raw.runtimeType}');
  }

  @override
  Future<PostDraft> preparePost({
    required PostAction action,
    int? fid,
    int? tid,
    int? pid,
  }) async {
    final queryParameters = <String, dynamic>{
      '__output': '8',
      'action': action.value,
      if (fid != null && fid != 0) 'fid': '$fid',
      if (tid != null && tid != 0) 'tid': '$tid',
      if (pid != null && pid != 0) 'pid': '$pid',
    };
    final Response<Map<String, dynamic>> response = await _dio.get(
      'post.php',
      queryParameters: queryParameters,
    );
    final data = response.data;
    if (data == null) {
      throw const FormatException('获取编辑内容响应为空');
    }
    final modifyAppend = _isTruthyFlag(data['modify_append']);
    final rawContent = _parseDraftTextField(data['content'], '正文');
    final rawSubjectValue = data['subject'];
    final rawSubject = rawSubjectValue == false
        ? null
        : _parseDraftTextField(rawSubjectValue, '标题');

    final subject = decodeEditorText(rawSubject);
    var content = decodeEditorText(rawContent).trimRight();

    if (action == PostAction.quote && content.isEmpty) {
      throw const FormatException('获取引用内容失败，请重试');
    }
    if (action == PostAction.modify && !modifyAppend && content.isEmpty) {
      throw const FormatException('获取原帖内容失败，请重试');
    }

    if (content.isNotEmpty &&
        (action == PostAction.quote || action == PostAction.reply)) {
      content = '$content\n';
    }
    final rawAuth = data['auth'];
    final auth = (rawAuth is String && rawAuth.trim().isNotEmpty)
        ? rawAuth.trim()
        : null;
    return PostDraft(
      subject: subject,
      content: content,
      fid: asJsonInt(data['fid']) ?? fid,
      auth: auth,
      modifyAppend: modifyAppend,
    );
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
    return _submitPostForm(
      _buildPostFormData(
        action: PostAction.newTopic,
        fid: fid,
        subject: subject,
        content: content,
        isAnonymous: isAnonymous,
        attachments: attachments,
        attachmentsCheck: attachmentsCheck,
      ),
    );
  }

  @override
  Future<String> createReply(
    int? tid,
    int? fid,
    String subject,
    String content,
    bool isAnonymous,
    String attachments,
    String attachmentsCheck, {
    int? pid,
    PostAction action = PostAction.reply,
  }) async {
    return _submitPostForm(
      _buildPostFormData(
        action: action,
        tid: tid,
        fid: fid,
        pid: pid,
        subject: subject,
        content: content,
        isAnonymous: isAnonymous,
        attachments: attachments,
        attachmentsCheck: attachmentsCheck,
      ),
    );
  }

  @override
  Future<String> modifyPost({
    required int tid,
    int? fid,
    int? pid,
    required String subject,
    required String content,
    String attachments = '',
    String attachmentsCheck = '',
    bool modifyAppend = false,
    bool contentNotModify = false,
    bool subjectNotModify = false,
  }) async {
    return _submitPostForm(
      _buildPostFormData(
        action: PostAction.modify,
        tid: tid,
        fid: fid,
        pid: pid,
        subject: subject,
        content: content,
        attachments: attachments,
        attachmentsCheck: attachmentsCheck,
        modifyAppend: modifyAppend,
        contentNotModify: contentNotModify,
        subjectNotModify: subjectNotModify,
      ),
    );
  }

  String _buildPostFormData({
    required PostAction action,
    int? fid,
    int? tid,
    int? pid,
    required String subject,
    required String content,
    bool isAnonymous = false,
    String attachments = '',
    String attachmentsCheck = '',
    bool modifyAppend = false,
    bool contentNotModify = false,
    bool subjectNotModify = false,
  }) {
    final encodedContent = encodeForGbkSubmit(content);
    final encodedSubject = encodeForGbkSubmit(subject);
    final parts = <String>[
      'step=2',
      'post_content=${code_utils.urlEncode(encodedContent)}',
      if (tid != null && tid != 0) 'tid=$tid',
      if (pid != null && pid != 0) 'pid=$pid',
      'action=${action.value}',
      'post_subject=${code_utils.urlEncode(encodedSubject)}',
      if (fid != null) 'fid=$fid',
      if (isAnonymous && action != PostAction.modify) 'anony=1',
      if (modifyAppend && action == PostAction.modify) 'modify_append=1',
      if (contentNotModify && action == PostAction.modify)
        'content_not_modify=1',
      if (subjectNotModify && action == PostAction.modify)
        'subject_not_modify=1',
      if (!code_utils.isStringEmpty(attachments)) 'attachments=$attachments',
      if (!code_utils.isStringEmpty(attachmentsCheck))
        'attachments_check=$attachmentsCheck',
    ];
    return parts.join('&');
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
          filter: Filter.and([
            Filter.equals('tid', history.tid),
            Filter.greaterThanOrEquals('time', dayStart),
            Filter.lessThan('time', nextDayStart),
          ]),
          sortOrders: [SortOrder('time', false)],
        );
        final existingKey = await _store.findKey(txn, finder: finder);
        if (existingKey != null) {
          history.id = existingKey;
          await _store.record(existingKey).update(txn, history.toJson());
          return 1;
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
