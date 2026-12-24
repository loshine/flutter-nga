import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sembast/sembast.dart';

import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/data/entity/post_options.dart';
import 'package:flutter_nga/data/entity/toggle_like_reaction.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/data/parser/topic_web_html_parser.dart';
import 'package:flutter_nga/data/repository/topic_detail_fetcher.dart';
import 'package:flutter_nga/utils/attachment_utils.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/error_utils.dart';
import 'package:flutter_nga/utils/json_cast.dart';

/// 通过 `read.php?pid=...&to=1` 服务端重定向定位到的帖子与页码。
typedef LocatedReplyTarget = ({int tid, int page});

abstract class TopicRepository {
  Future<TopicListData> getTopicList({
    int? fid,
    int? authorid,
    int? page,
    bool recommend = false,
    int? type = 0,
  });

  Future<TopicListData> getUserReplies(int authorid, int page);

  Future<TopicDetailData> getTopicDetail(int tid, int page, int? authorid);

  Future<TopicDetailData> getTopicReplies(int? pid);

  /// 探测指定 [pid] 在原帖中的真实 `tid` 与 1-based `page`。
  ///
  /// 对齐官方网页 `read.php?pid=<pid>&to=1` 服务端 302 重定向机制，
  /// 不下载目标页 HTML，天然兼容删楼引起的页码偏移；回复不存在或无重定向时返回 null。
  Future<LocatedReplyTarget?> locateReplyPage(int pid);

  /// 当前账号的全部帖子收藏夹。
  Future<List<FavouriteFolder>> getFavouriteFolders();

  Future<TopicListData> getFavouriteTopicList(int folderId, int page);

  /// 收藏到 [folderId]；传 [FavouriteFolder.createNewId] 时由服务端新建收藏夹。
  /// 收藏单条回复时传入 [pid]。
  Future<String?> addFavouriteTopic(int tid, int folderId, {int? pid});

  /// 从 [folderId] 移除。帖子不在该收藏夹时服务端同样返回「操作成功」，
  /// 调用方需确保 [folderId] 是帖子实际所在的收藏夹；收藏的是单条回复时必须传入
  /// [pid]，否则同样提示成功而没有移除。
  Future<String?> deleteFavouriteTopic(
    int tid,
    int folderId, {
    required int? pid,
  });

  /// 将 [folder] 设为默认收藏夹，保持其名称与公开状态不变。
  Future<void> setDefaultFavouriteFolder(FavouriteFolder folder);

  /// 重命名收藏夹，默认和公开状态按 [folder] 的当前值保留。
  Future<void> renameFavouriteFolder(FavouriteFolder folder, String name);

  /// 切换公开状态，保持其名称与默认状态不变。
  Future<void> setFavouriteFolderPublic(
    FavouriteFolder folder, {
    required bool isPublic,
  });

  /// 删除收藏夹，夹内收藏一并删除且无法恢复。删除默认夹时，服务端会把
  /// 剩余收藏夹中最新建的一个设为默认。
  Future<void> deleteFavouriteFolder(int folderId);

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
    String filePath, {
    String? fileName,
    Uint8List? bytes,
    bool? isImage,
  });

  Future<String?> checkCreateTopic(int fid);

  Future<String> createTopic(
    int? fid,
    String subject,
    String content,
    bool isAnonymous,
    String attachments,
    String attachmentsCheck, {
    PostOptions options = const PostOptions(),
  });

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
    PostOptions options = const PostOptions(),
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
    PostOptions options = const PostOptions(),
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

  /// 浏览历史本地保留上限，避免重度使用后记录无限增长拖慢冷启动查重与列表加载。
  static const int defaultMaxHistoryCount = 5000;

  TopicDataRepository(
    this.database,
    this._dio, {
    TopicDetailFetcher? detailFetcher,
    this.maxHistoryCount = defaultMaxHistoryCount,
  }) : assert(maxHistoryCount > 0),
       _detailFetcher = detailFetcher ?? TopicDetailFetcher(_dio);

  final Database database;
  final Dio _dio;
  final TopicDetailFetcher _detailFetcher;
  final int maxHistoryCount;

  StoreRef<int, dynamic> get _store {
    _lateInitStore ??= intMapStoreFactory.store('topic_histories');
    return _lateInitStore!;
  }

  StoreRef<int, dynamic>? _lateInitStore;

  static const _emptyTopicListData = TopicListData(
    forum: ForumInfo(),
    rows: 0,
    topicList: {},
    currentRows: 0,
    topicRows: 35,
    rRows: 20,
  );

  @override
  Future<TopicListData> getTopicList({
    int? fid,
    int? authorid,
    int? page,
    bool recommend = false,
    int? type = 0,
  }) async {
    final isStid = fid != null && type == 1;
    final isStidDigest = isStid && recommend;
    final queryParameters = <String, Object>{
      '__output': 8,
      if (isStidDigest) ...{
        // 对齐 NGA 网页版 __API.digest(fid, stid)：
        // 合集（stid）不支持 recommend=1（缺少 fid 时会退化为全站精华），
        // 需走 v2 搜索接口（content = 32|4 = 36）且保留空 key=。
        'key': '',
        'content': 36,
        'stid': fid,
      } else ...{
        (isStid ? 'stid' : 'fid'): ?fid,
        if (recommend) ...{'recommend': 1, 'order_by': 'postdatedesc'},
      },
      'authorid': ?authorid,
      'page': ?page,
    };
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        'thread.php',
        queryParameters: queryParameters,
      );
      return TopicListData.fromJson(response.data!, page);
    } on DioException catch (err) {
      if (isStidDigest && _isEmptySearchResultError(err)) {
        return _emptyTopicListData;
      }
      rethrow;
    }
  }

  /// 合集精华区走搜索接口，无结果或翻页越界时 NGA 返回 HTTP 410/200 及
  /// `__MESSAGE`「没有符合条件的结果」。因业务码 2048 亦用于未登录等错误，
  /// 此处仅在明确命中无结果文案时视为空列表，避免误吞鉴权或权限异常。
  static bool _isEmptySearchResultError(DioException err) {
    if (!NgaDioConfigurator.isExplicitServerError(err)) return false;
    final statusCode = err.response?.statusCode;
    if (statusCode != null && statusCode != 200 && statusCode != 410) {
      return false;
    }
    final message = err.error?.toString().trim() ?? '';
    return message == '没有符合条件的结果' || message.endsWith(':没有符合条件的结果');
  }

  @override
  Future<TopicListData> getUserReplies(int authorid, int page) async {
    try {
      Response<Map<String, dynamic>> response = await _dio.get(
        "thread.php?__output=8&searchpost=1&authorid=$authorid&page=$page",
      );
      return TopicListData.fromJson(response.data!, page);
    } catch (err) {
      rethrow;
    }
  }

  /// 收藏夹翻页保护上限，避免服务端持续返回「还有下一页」时无限请求。
  static const int _maxFavouriteFolderPages = 20;

  @override
  Future<List<FavouriteFolder>> getFavouriteFolders() async {
    final folders = <int, FavouriteFolder>{};
    for (var page = 1; page <= _maxFavouriteFolderPages; page++) {
      final response = await _postTopicFavor('list_folder', {'page': page});
      final data = asJsonIndexedMap(response.data, 'FavouriteFolders');
      if (!data.containsKey('0')) {
        throw const FormatException('收藏夹列表响应缺少 "0" 字段');
      }
      final items =
          asJsonIndexedMapOrNull(data['0'], 'FavouriteFolders.0') ?? const {};
      final countBefore = folders.length;
      for (final MapEntry(:key, :value) in items.entries) {
        final folder = FavouriteFolder.tryFromJson(
          asJsonMap(value, 'FavouriteFolders.0.$key'),
        );
        if (folder != null) folders.putIfAbsent(folder.id, () => folder);
      }
      // "1" 非零表示还有下一页；没有新增条目时也停止。
      final hasMore = (asJsonInt(data['1']) ?? 0) != 0;
      if (!hasMore || folders.length == countBefore) break;
    }
    if (folders.isEmpty) await _ensureLoggedInForFavourites();
    return folders.values.toList();
  }

  /// 未登录或登录失效时 `list_folder` 只返回空列表而不报错，与「没有收藏夹」
  /// 无法区分；改用会明确返回「尚未登录」的收藏列表接口确认一次。
  Future<void> _ensureLoggedInForFavourites() async {
    try {
      await _dio.get<dynamic>('thread.php?favor=1&__output=8&page=1');
    } on DioException catch (err) {
      // 其他服务端错误（如没有收藏夹）说明登录有效，按空列表处理。
      if (!NgaDioConfigurator.isExplicitServerError(err) ||
          isAuthRequiredError(err)) {
        rethrow;
      }
    }
  }

  /// `topic_favor_v2` 只接受真实收藏夹 id。旧版 `topic_favor` 与 `favor=1`
  /// 指向的不一定是默认收藏夹，存在多个收藏夹时会操作错误的收藏夹，不要使用。
  Future<Response<dynamic>> _postTopicFavor(
    String act,
    Map<String, Object> form,
  ) {
    return _dio.post<dynamic>(
      'nuke.php?__lib=topic_favor_v2&__act=$act&__output=3',
      // 服务端按 GBK 解析表单，而 Dio 会把 Map 编码为 UTF-8，因此自行拼接。
      data: [
        for (final MapEntry(:key, :value) in form.entries)
          '$key=${code_utils.urlEncode('$value')}',
      ].join('&'),
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
  }

  @override
  Future<TopicListData> getFavouriteTopicList(int folderId, int page) async {
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        'thread.php?favor=$folderId&__output=8&page=$page',
      );
      return TopicListData.fromJson(response.data!, page);
    } on DioException catch (err) {
      // 取消收藏后总页数可能减少，此时加载下一页会越界，按没有更多内容处理。
      if (page > 1 &&
          NgaDioConfigurator.isExplicitServerError(err) &&
          err.error?.toString().trim() == '无此页') {
        return _emptyTopicListData;
      }
      rethrow;
    }
  }

  /// 取写操作响应 `{"0": "操作成功"}` 中的提示文案，缺失或为空时抛错。
  String _requireWriteResponseText(dynamic response, String action) {
    final data = asJsonIndexedMapOrNull(response, action);
    if (data == null || !data.containsKey('0')) {
      throw FormatException('$action响应缺少 "0" 字段');
    }
    final raw = data['0'];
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
  Future<String?> addFavouriteTopic(int tid, int folderId, {int? pid}) async {
    final response = await _postTopicFavor('add', {
      'folder': folderId,
      'tid': tid,
      'pid': pid ?? 0,
    });
    return _requireWriteResponseText(response.data, '收藏帖子');
  }

  @override
  Future<String?> deleteFavouriteTopic(
    int tid,
    int folderId, {
    required int? pid,
  }) async {
    final response = await _postTopicFavor('del', {
      'folder': folderId,
      'tidarray': pid == null ? '$tid' : '${tid}_$pid',
    });
    return _requireWriteResponseText(response.data, '取消收藏帖子');
  }

  @override
  Future<void> setDefaultFavouriteFolder(FavouriteFolder folder) =>
      _modifyFavouriteFolder(folder, isDefault: true, action: '设置默认收藏夹');

  @override
  Future<void> setFavouriteFolderPublic(
    FavouriteFolder folder, {
    required bool isPublic,
  }) => _modifyFavouriteFolder(folder, isPublic: isPublic, action: '修改收藏夹公开状态');

  @override
  Future<void> renameFavouriteFolder(FavouriteFolder folder, String name) =>
      _modifyFavouriteFolder(folder, name: name, action: '重命名收藏夹');

  /// 只修改传入的字段；[name] 留空表示不改名。
  Future<void> _modifyFavouriteFolder(
    FavouriteFolder folder, {
    String name = '',
    bool? isDefault,
    bool? isPublic,
    required String action,
  }) async {
    // opt 是会整体覆盖的位掩码：1 公开，2 默认。
    final opt =
        ((isPublic ?? folder.isPublic) ? 1 : 0) |
        ((isDefault ?? folder.isDefault) ? 2 : 0);
    final response = await _postTopicFavor('modify_folder', {
      'folder': folder.id,
      'name': name,
      'opt': opt,
    });
    _requireWriteResponseText(response.data, action);
  }

  @override
  Future<void> deleteFavouriteFolder(int folderId) async {
    final response = await _postTopicFavor('del_folder', {'folder': folderId});
    _requireWriteResponseText(response.data, '删除收藏夹');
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
  Future<LocatedReplyTarget?> locateReplyPage(int pid) async {
    if (pid <= 0) return null;
    const maxRedirects = 3;
    var currentUrl = 'read.php?pid=$pid&to=1';
    final options = Options(
      followRedirects: false,
      validateStatus: (status) =>
          status != null && status >= 200 && status < 400,
      extra: const {NgaDioConfigurator.rawResponseKey: true},
    );

    for (var hop = 0; hop <= maxRedirects; hop++) {
      final response = await _dio.get<dynamic>(currentUrl, options: options);
      final status = response.statusCode ?? 0;
      if (status >= 300 && status < 400) {
        final location = response.headers.value('location')?.trim();
        if (location == null || location.isEmpty) return null;
        final nextUri = response.realUri.resolve(location);
        final located = parseLocatedReplyUri(nextUri);
        if (located != null) return located;
        if (!_isAllowedLocateRedirectHost(nextUri)) return null;
        currentUrl = nextUri.toString();
        continue;
      }
      return parseLocatedReplyUri(response.realUri);
    }
    return null;
  }

  bool _isAllowedLocateRedirectHost(Uri uri) {
    final baseHost = Uri.tryParse(_dio.options.baseUrl)?.host;
    return isAllowedNgaHost(uri.host, extraAllowedHost: baseHost);
  }

  /// 从 `read.php?pid=...&to=1` 的重定向目标 URL 提取 `(tid, page)`。
  ///
  /// 仅当路径为 `read.php`、含正整数 `tid` 且不再含 `to=1` 时视为最终落地地址
  /// （避免把跨域名跳转到 `https://bbs.nga.cn/read.php?pid=...&to=1` 误判为结果）。
  @visibleForTesting
  static LocatedReplyTarget? parseLocatedReplyUri(Uri uri) {
    final normalizedPath = uri.path.trim().toLowerCase().replaceFirst(
      RegExp(r'^/+'),
      '',
    );
    if (normalizedPath != 'read.php') return null;
    final params = uri.queryParameters;
    if (params['to'] == '1') return null;
    final tid = int.tryParse(params['tid'] ?? '');
    if (tid == null || tid <= 0) return null;
    final parsedPage = int.tryParse(params['page'] ?? '');
    final page = (parsedPage != null && parsedPage > 0) ? parsedPage : 1;
    return (tid: tid, page: page);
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

  Future<Map<String, dynamic>?> _fetchPostPageData({
    required String action,
    int? fid,
    int? tid,
    int? pid,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      'post.php',
      queryParameters: <String, dynamic>{
        '__output': '8',
        'action': action,
        if (fid != null && fid != 0) 'fid': '$fid',
        if (tid != null && tid != 0) 'tid': '$tid',
        if (pid != null && pid != 0) 'pid': '$pid',
      },
    );
    return response.data;
  }

  @override
  Future<String?> getAuthCode(
    int? fid,
    int? tid,
    String action, {
    int? pid,
  }) async {
    final data = await _fetchPostPageData(
      action: action,
      fid: fid,
      tid: tid,
      pid: pid,
    );
    final raw = data?['auth'];
    if (raw is! String || raw.trim().isEmpty) {
      throw FormatException('获取上传凭证格式异常: ${raw.runtimeType}');
    }
    return raw;
  }

  static final _editorEntityRegex = RegExp(
    r'\r\n?|&(?:[nN][bB][sS][pP]|lt|gt|quot|#39|#92|#36|amp);',
  );

  /// 对齐 NGA 网页版 `ubbcode.unSecureText(txt)`（不替换 `<br/>`）：
  /// 单遍解码安全 HTML 实体并规范换行，保留 `&#128512;` 等非 GBK 数字实体，
  /// 避免编辑/引用回填后提交 GBK 编码时破坏原帖中的 Emoji 或生僻字符。
  @visibleForTesting
  static String decodeEditorText(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw.replaceAllMapped(_editorEntityRegex, (match) {
      final token = match.group(0)!;
      if (token.startsWith('\r')) return '\n';
      return switch (token) {
        '&lt;' => '<',
        '&gt;' => '>',
        '&quot;' => '"',
        '&#39;' => "'",
        '&#92;' => r'\',
        '&#36;' => r'$',
        '&amp;' => '&',
        _ => ' ', // 大小写不敏感的 &nbsp;
      };
    });
  }

  static bool _isTruthyFlag(dynamic raw) {
    if (raw == null) return false;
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
    final data = await _fetchPostPageData(
      action: action.value,
      fid: fid,
      tid: tid,
      pid: pid,
    );
    if (data == null) {
      throw const FormatException('获取编辑内容响应为空');
    }
    final modifyAppend = _isTruthyFlag(data['modify_append']);
    // 发新主题时没有原文。
    final rawContent = action == PostAction.newTopic
        ? null
        : _parseDraftTextField(data['content'], '正文');
    final rawSubjectValue = data['subject'];
    final rawSubject = rawSubjectValue == false
        ? null
        : _parseDraftTextField(rawSubjectValue, '标题');

    final subject = decodeEditorText(rawSubject);
    var content = decodeEditorText(rawContent).trimRight();

    if (action == PostAction.quote && content.isEmpty) {
      throw const FormatException('获取引用内容失败，请重试');
    }
    if (action == PostAction.reply &&
        pid != null &&
        pid > 0 &&
        content.isEmpty) {
      throw const FormatException('获取回复内容失败，请重试');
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
      hidden:
          action == PostAction.modify &&
          (asJsonInt(data['post_type']) ?? 0) & _hiddenPostBit != 0,
      isModerator: _isTruthyFlag(data['if_moderator']),
      questions: _parseQuestions(data['__T']),
    );
  }

  @override
  Future<Map<String, dynamic>> uploadAttachment(
    int? fid,
    String? authCode,
    String filePath, {
    String? fileName,
    Uint8List? bytes,
    bool? isImage,
  }) async {
    final resolvedName = resolveLocalAttachmentFileName(
      fileName: fileName,
      filePath: filePath,
      fallback: 'attachment',
    );
    final treatAsImage =
        isImage ??
        resolveNgaAttachmentKind(pathOrUrl: resolvedName) ==
            NgaAttachmentKind.image;
    final multipartFile = bytes != null
        ? MultipartFile.fromBytes(bytes, filename: resolvedName)
        : await MultipartFile.fromFile(filePath, filename: resolvedName);
    final formMap = <String, dynamic>{
      "attachment_file1": multipartFile,
      "attachment_file1_url_utf8_name": encodeNgaAttachmentFileName(
        resolvedName,
      ),
      "fid": "$fid",
      "auth": authCode,
      "func": "upload",
      // "v2": "1",
      "__output": "11",
      "attachment_file1_dscp": "",
      "origin_domain": _resolveUploadOriginDomain(),
      "noprefix": "",
      if (treatAsImage) ...{
        // 1 是自动缩图
        "attachment_file1_auto_size": "",
        // 水印位置 tl/tr/bl/br 左上右上左下右下，不设为无水印
        "attachment_file1_watermark": "",
        "attachment_file1_img": "1",
      },
    };
    final formData = FormData.fromMap(formMap);
    final Response<Map<String, dynamic>> response = await _dio.post(
      "https://img8.nga.cn/attach.php",
      data: formData,
      options: Options(
        sendTimeout: const Duration(seconds: 60),
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
    final data = response.data;
    if (data == null) {
      throw const FormatException('附件上传响应为空');
    }
    final rawUrl = data['url']?.toString().trim() ?? '';
    if (rawUrl.isEmpty) {
      final serverError =
          mapNgaAttachUploadErrorCode(asJsonInt(data['error_code'])) ??
          data['error']?.toString().trim();
      if (serverError != null && serverError.isNotEmpty) {
        throw NgaDioException(
          requestOptions: response.requestOptions,
          response: response,
          error: serverError,
          kind: NgaDioErrorKind.serverError,
        );
      }
      throw const FormatException('附件上传结果缺少文件地址');
    }
    return data;
  }

  String _resolveUploadOriginDomain() {
    final host = Uri.tryParse(_dio.options.baseUrl)?.host.trim() ?? '';
    return host.isNotEmpty ? host : 'bbs.nga.cn';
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
    String attachmentsCheck, {
    PostOptions options = const PostOptions(),
  }) async {
    return _submitPostForm(
      _buildPostFormData(
        action: PostAction.newTopic,
        fid: fid,
        subject: subject,
        content: content,
        isAnonymous: isAnonymous,
        attachments: attachments,
        attachmentsCheck: attachmentsCheck,
        options: options,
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
    PostOptions options = const PostOptions(),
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
        options: options,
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
    PostOptions options = const PostOptions(),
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
        options: options,
        modifyAppend: modifyAppend,
        contentNotModify: contentNotModify,
        subjectNotModify: subjectNotModify,
      ),
    );
  }

  /// 网页版 `postBit._POST_IF_HIDDEN`。
  static const _hiddenPostBit = 2;

  /// 网页版 `tmBit1._TM_BIT1_REPLY_ONCE`。参数名 `tpic_misc_bit1` 的拼写与网页版一致。
  static const _replyOnceBit = 1 << 30;

  static final _questionPattern = RegExp(
    r'\[question\]([\s\S]*?)\[/question\]',
  );

  /// 主题的回帖模板在 `__T.post_misc_var[18]`，只支持问答模板。
  static List<String> _parseQuestions(dynamic topic) {
    final misc = topic is Map ? topic['post_misc_var'] : null;
    final raw = switch (misc) {
      Map() => misc['18'],
      List() => misc.elementAtOrNull(18),
      _ => null,
    };
    if (raw is! String || !raw.contains('[template=chartqa')) return const [];
    return [
      for (final m in _questionPattern.allMatches(raw))
        if (decodeEditorText(m.group(1)).trim() case final question
            when question.isNotEmpty)
          question,
    ];
  }

  static final _mentionPattern = RegExp(r'\[@([^\]\r\n]{2,30})\]');

  /// 正文里 `[@用户]` 的用户名，以 Tab 分隔；与网页版一致，去重后最多 5 个。
  static String _mentionsOf(String content) => _mentionPattern
      .allMatches(content)
      .map((m) => m.group(1)!.trim())
      .where((name) => name.isNotEmpty)
      .toSet()
      .take(5)
      .join('\t');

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
    PostOptions options = const PostOptions(),
  }) {
    final mentions = _mentionsOf(content);
    final parts = <String>[
      'step=2',
      'post_content=${code_utils.gbkFormEncode(content)}',
      if (tid != null && tid != 0) 'tid=$tid',
      if (pid != null && pid != 0) 'pid=$pid',
      'action=${action.value}',
      'post_subject=${code_utils.gbkFormEncode(subject)}',
      if (fid != null) 'fid=$fid',
      // 网页版提交时靠这个字段发送 @ 提醒。
      if (mentions.isNotEmpty) 'mention=${code_utils.gbkFormEncode(mentions)}',
      if (isAnonymous && action != PostAction.modify) 'anony=1',
      // 1 隐藏，2 取消隐藏。
      if (options.hidden case final hidden?) 'hidden=${hidden ? 1 : 2}',
      if (action == PostAction.newTopic) ...[
        if (options.selfReply) 'self_reply=1',
        if (options.replyOnce) 'tpic_misc_bit1=$_replyOnceBit',
        if (options.replyAnonymous) 'reply_anony=1',
      ],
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
    final Response<String> response;
    try {
      response = await _dio.post(
        "post.php",
        data: postData,
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
    } on DioException catch (err) {
      if (err.type != DioExceptionType.receiveTimeout) rethrow;
      // 请求已发出，服务端可能已处理完，只是响应没有及时返回。
      throw err.copyWith(error: '服务器响应超时，内容可能已提交，请先刷新确认，避免重复发布');
    }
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
      final insertedKey = await _store.add(txn, history.toJson());
      final totalCount = await _store.count(txn);
      if (totalCount > maxHistoryCount) {
        final overflow = totalCount - maxHistoryCount;
        if (overflow == 1) {
          // 达到上限后的常态单条淘汰走 O(N) 线性扫描，避免每次点击都对全表做 O(N log N) 排序。
          final oldestKey = await _findOldestHistoryKey(txn);
          if (oldestKey != null) {
            await _store.record(oldestKey).delete(txn);
          }
        } else {
          final oldestKeys = await _store.findKeys(
            txn,
            finder: Finder(
              sortOrders: [SortOrder('time', true), SortOrder(Field.key, true)],
              limit: overflow,
            ),
          );
          if (oldestKeys.isNotEmpty) {
            await _store.records(oldestKeys).delete(txn);
          }
        }
      }
      return insertedKey;
    });
  }

  Future<int?> _findOldestHistoryKey(Transaction txn) async {
    final records = await _store.find(txn);
    int? oldestKey;
    num? oldestTime;
    for (final record in records) {
      final rawTime = record.value is Map ? record.value['time'] : null;
      final time = rawTime is num ? rawTime : null;
      if (oldestKey == null ||
          _isOlderHistoryRecord(time, record.key, oldestTime, oldestKey)) {
        oldestKey = record.key;
        oldestTime = time;
      }
    }
    return oldestKey;
  }

  static bool _isOlderHistoryRecord(
    num? timeA,
    int keyA,
    num? timeB,
    int keyB,
  ) {
    if (timeA == null && timeB == null) return keyA < keyB;
    if (timeA == null) return true;
    if (timeB == null) return false;
    if (timeA != timeB) return timeA < timeB;
    return keyA < keyB;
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
