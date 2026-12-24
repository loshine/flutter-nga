import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:enough_convert/gbk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sembast/sembast_memory.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/core/nga_dio_configurator.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/data/entity/post_options.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/topic_history.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/utils/code_utils.dart';

import '../../test_utils/recording_http_client_adapter.dart';

/// 创建以 GBK 返回 [respond] 内容的仓库，并记录全部请求。
Future<({TopicDataRepository repo, RecordingHttpClientAdapter adapter})>
_createRepo(
  String Function(RequestOptions options) respond, {
  int statusCode = 200,
}) async {
  final database = await databaseFactoryMemory.openDatabase(
    'topic-repo-${DateTime.now().microsecondsSinceEpoch}.db',
  );
  addTearDown(database.close);
  final adapter = RecordingHttpClientAdapter(
    (options) =>
        ResponseBody.fromBytes(gbk.encode(respond(options)), statusCode),
  );
  final dio = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
    ..httpClientAdapter = adapter;
  NgaDioConfigurator(() async => null, enableLogging: false).configure(dio);
  return (repo: TopicDataRepository(database, dio), adapter: adapter);
}

void main() {
  group('TopicDataRepository.parsePostResultHtml', () {
    test('解析新版成功页的 msginfostart / msginfoend 文案', () {
      const html = '''
<!DOCTYPE HTML PUBLIC '-//W3C//DTD HTML 4.0 Transitional//EN'>
<html>
<head><title>发贴完毕 ...</title></head>
<body><span class='sub'>&gt;</span> <!--msginfostart-->发贴完毕 ...<!--msginfoend--><br/><br/></body>
</html>
''';

      expect(TopicDataRepository.parsePostResultHtml(html), (
        isError: false,
        message: '发贴完毕 ...',
      ));
    });

    test('解析新版报错页的 ERROR / msgcodestart 与错误文案', () {
      const html = '''
<html>
<head><title>你没有登录</title></head>
<body>(ERROR:<!--msgcodestart-->2048<!--msgcodeend-->) <span class='sub'>&gt;</span> <!--msginfostart-->你没有登录<!--msginfoend--><br/><br/></body>
</html>
''';

      expect(TopicDataRepository.parsePostResultHtml(html), (
        isError: true,
        message: '你没有登录',
      ));
    });

    test('兼容旧版 span#aaa 与 title 兜底', () {
      const legacy =
          "<html><body><span style='color:#aaa'>&gt;</span>发贴完毕 ...<br/></body></html>";
      expect(TopicDataRepository.parsePostResultHtml(legacy), (
        isError: false,
        message: '发贴完毕 ...',
      ));

      const titleOnly =
          '<html><head><title>发表成功</title></head><body></body></html>';
      expect(TopicDataRepository.parsePostResultHtml(titleOnly), (
        isError: false,
        message: '发表成功',
      ));
    });

    test('非结果 HTML 页的未知 title 兜底返回错误，避免误报成功', () {
      const redirectHtml =
          '<html><head><title>NGA玩家社区</title></head><body><div>请重新登录</div></body></html>';
      expect(TopicDataRepository.parsePostResultHtml(redirectHtml), (
        isError: true,
        message: 'NGA玩家社区',
      ));

      const loginTitleHtml =
          '<html><head><title>登录</title></head><body></body></html>';
      expect(TopicDataRepository.parsePostResultHtml(loginTitleHtml), (
        isError: true,
        message: '登录',
      ));

      const negatedTitleHtml =
          '<html><head><title>未发表成功</title></head><body></body></html>';
      expect(TopicDataRepository.parsePostResultHtml(negatedTitleHtml), (
        isError: true,
        message: '未发表成功',
      ));

      const legacyErrorSpanHtml =
          "<html><body><span style='color:#aaa'>&gt;</span>请先登录<br/></body></html>";
      expect(TopicDataRepository.parsePostResultHtml(legacyErrorSpanHtml), (
        isError: true,
        message: '请先登录',
      ));
    });

    test('空响应或无法识别结构返回错误', () {
      expect(
        TopicDataRepository.parsePostResultHtml('<html><body></body></html>'),
        (isError: true, message: '发帖失败'),
      );
    });
  });

  group('TopicDataRepository.createReply / createTopic', () {
    late Database database;
    late Dio dio;
    late String responseHtml;
    String? capturedData;

    setUp(() async {
      database = await databaseFactoryMemory.openDatabase(
        'topic-repo-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      capturedData = null;
      responseHtml = '';
      dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              capturedData = options.data?.toString();
              handler.resolve(
                Response<String>(requestOptions: options, data: responseHtml),
              );
            },
          ),
        );
    });

    tearDown(() async {
      await database.close();
    });

    test('回帖成功返回服务端提示，且匿名参数带 & 分隔', () async {
      responseHtml = "<html><head><title>发贴完毕 ...</title></head><body><span class='sub'>&gt;</span> <!--msginfostart-->发贴完毕 ...<!--msginfoend--><br/></body></html>";
      final repo = TopicDataRepository(database, dio);

      final message = await repo.createReply(
        100,
        -7,
        '',
        '测试回帖内容',
        true,
        '',
        '',
      );

      expect(message, '发贴完毕 ...');
      expect(capturedData, contains('&fid=-7&anony=1'));
    });

    test('正文里的 [@用户] 去重后最多 5 个放进 mention 字段', () async {
      responseHtml = '<!--msginfostart-->发贴完毕 ...<!--msginfoend-->';
      final repo = TopicDataRepository(database, dio);
      Future<String?> submit(String content) async {
        await repo.createReply(100, -7, '', content, false, '', '');
        return Uri.splitQueryString(capturedData!, encoding: ngaGbk)['mention'];
      }

      expect(await submit('没有提醒任何人'), isNull);
      expect(await submit('[@张三] 你好 [@UID123][@张三]'), '张三\tUID123');
      expect(
        await submit([for (var i = 0; i < 7; i++) '[@用户$i]'].join()),
        '用户0\t用户1\t用户2\t用户3\t用户4',
      );

      await repo.modifyPost(
        tid: 100,
        fid: -7,
        subject: '',
        content: '编辑后提醒 [@李四]',
      );
      expect(
        Uri.splitQueryString(capturedData!, encoding: ngaGbk)['mention'],
        '李四',
      );
    });

    test('发帖选项按网页版字段提交，仅发新主题的选项不随回帖提交', () async {
      responseHtml = '<!--msginfostart-->发贴完毕 ...<!--msginfoend-->';
      final repo = TopicDataRepository(database, dio);
      Map<String, String> fields() =>
          Uri.splitQueryString(capturedData!, encoding: ngaGbk);
      const all = PostOptions(
        hidden: true,
        selfReply: true,
        replyOnce: true,
        replyAnonymous: true,
      );
      const topicOnly = ['self_reply', 'tpic_misc_bit1', 'reply_anony'];

      await repo.createTopic(-7, '标题', '正文内容测试', false, '', '', options: all);
      expect(fields(), containsPair('hidden', '1'));
      expect(fields(), containsPair('self_reply', '1'));
      expect(fields(), containsPair('tpic_misc_bit1', '1073741824'));
      expect(fields(), containsPair('reply_anony', '1'));

      await repo.createTopic(-7, '标题', '正文内容测试', false, '', '');
      for (final key in ['hidden', ...topicOnly]) {
        expect(fields(), isNot(contains(key)));
      }

      await repo.createReply(100, -7, '', '回复内容', false, '', '', options: all);
      expect(fields(), containsPair('hidden', '1'));
      for (final key in topicOnly) {
        expect(fields(), isNot(contains(key)));
      }

      await repo.modifyPost(
        tid: 100,
        subject: '',
        content: '回复内容',
        options: const PostOptions(hidden: false),
      );
      expect(fields(), containsPair('hidden', '2'));
    });

    test('服务端返回 ERROR 页时抛出带提示文案的 DioException', () async {
      responseHtml = "<html><head><title>发表过于频繁</title></head><body>(ERROR:<!--msgcodestart-->31<!--msgcodeend-->) <span class='sub'>&gt;</span> <!--msginfostart-->发表过于频繁<!--msginfoend--><br/></body></html>";
      final repo = TopicDataRepository(database, dio);

      await expectLater(
        repo.createTopic(-7, '标题', '正文内容测试', false, '', ''),
        throwsA(isA<DioException>().having((e) => e.error, 'error', '发表过于频繁')),
      );
    });

    test('发帖放宽接收超时；仍超时则提示可能已发布，避免直接重试造成重复', () async {
      final (:repo, :adapter) = await _createRepo(
        (options) => throw DioException.receiveTimeout(
          timeout: const Duration(seconds: 60),
          requestOptions: options,
        ),
      );

      await expectLater(
        repo.createTopic(-7, '标题', '正文内容测试', false, '', ''),
        throwsA(
          isA<DioException>()
              .having((e) => e.error, 'error', '服务器响应超时，内容可能已提交，请先刷新确认，避免重复发布')
              .having((e) => e.type, 'type', DioExceptionType.receiveTimeout),
        ),
      );
      expect(
        adapter.requests.single.receiveTimeout,
        const Duration(seconds: 60),
      );
    });

    test('引用回复提交携带 action=quote 与 pid，且不包含字面 <br/>', () async {
      responseHtml = "<html><head><title>发贴完毕 ...</title></head><body><!--msginfostart-->发贴完毕 ...<!--msginfoend--></body></html>";
      final repo = TopicDataRepository(database, dio);

      final message = await repo.createReply(
        100,
        -7,
        '',
        '[quote]第一行\n第二行[/quote]\n回复正文',
        false,
        '',
        '',
        pid: 888,
        action: PostAction.quote,
      );

      expect(message, '发贴完毕 ...');
      expect(capturedData, contains('action=quote'));
      expect(capturedData, contains('tid=100'));
      expect(capturedData, contains('pid=888'));
      expect(capturedData, isNot(contains('%3Cbr')));
      expect(capturedData, contains('%0A'));
    });

    test('modifyPost 提交 action=modify、支持 modify_append 且不携带 anony', () async {
      responseHtml = "<html><head><title>修改完毕 ...</title></head><body><!--msginfostart-->修改完毕 ...<!--msginfoend--></body></html>";
      final repo = TopicDataRepository(database, dio);

      final message = await repo.modifyPost(
        tid: 100,
        fid: -7,
        pid: 888,
        subject: '原标题',
        content: '追加内容测试',
        modifyAppend: true,
        subjectNotModify: true,
      );

      expect(message, '修改完毕 ...');
      expect(capturedData, contains('action=modify'));
      expect(capturedData, contains('tid=100'));
      expect(capturedData, contains('pid=888'));
      expect(capturedData, contains('modify_append=1'));
      expect(capturedData, contains('subject_not_modify=1'));
      expect(capturedData, isNot(contains('anony=')));
    });

    test('modifyPost 编辑主楼（pid=0）时省略 pid 参数', () async {
      responseHtml = "<html><head><title>修改完毕 ...</title></head><body><!--msginfostart-->修改完毕 ...<!--msginfoend--></body></html>";
      final repo = TopicDataRepository(database, dio);

      await repo.modifyPost(
        tid: 100,
        fid: -7,
        pid: 0,
        subject: '新标题',
        content: '新正文内容',
      );

      expect(capturedData, contains('action=modify'));
      expect(capturedData, contains('tid=100'));
      expect(capturedData, isNot(contains('pid=')));
    });

    test('modifyPost 提交新输入的 Emoji 会自动转为数字实体，不产生 GBK 乱码', () async {
      responseHtml = '<html><head><title>修改完毕 ...</title></head><body><!--msginfostart-->修改完毕 ...<!--msginfoend--></body></html>';
      final repo = TopicDataRepository(database, dio);

      await repo.modifyPost(
        tid: 100,
        fid: -7,
        pid: 888,
        subject: '标题😀',
        content: '原帖保留&#128512;加上新😀',
      );

      expect(capturedData, contains('%26%23128512%3B'));
      expect(capturedData, isNot(contains('%F6')));
    });
  });

  group('TopicDataRepository.preparePost / decodeEditorText', () {
    Future<
      ({
        TopicDataRepository repo,
        RequestOptions? Function() lastRequest,
        void Function(Map<String, dynamic>) setResponseData,
      })
    >
    createPrepareRepo(String dbTag, Map<String, dynamic> initialData) async {
      final database = await databaseFactoryMemory.openDatabase(
        '$dbTag-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      addTearDown(database.close);
      var responseData = initialData;
      RequestOptions? capturedRequest;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              capturedRequest = options;
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  data: responseData,
                ),
              );
            },
          ),
        );
      return (
        repo: TopicDataRepository(database, dio),
        lastRequest: () => capturedRequest,
        setResponseData: (Map<String, dynamic> next) => responseData = next,
      );
    }

    test('decodeEditorText 单层解码安全实体、保留非 GBK 数字实体与真实换行且不替换字面 <br/>', () {
      expect(
        TopicDataRepository.decodeEditorText(
          '第一行\r\n第二行&nbsp;&lt;tag&gt;&amp;lt;&quot;&#39;&#92;&#36;',
        ),
        '第一行\n第二行 <tag>&lt;"\'\\\$',
      );
      expect(
        TopicDataRepository.decodeEditorText('字面&lt;br/&gt;不转换行'),
        '字面<br/>不转换行',
      );
      expect(
        TopicDataRepository.decodeEditorText('A&#128512;B&#x1F602;C'),
        'A&#128512;B&#x1F602;C',
      );
    });

    test('encodeForGbkSubmit 无损保留 GBK 字符并将 Emoji 转为十进制数字实体', () {
      expect(encodeForGbkSubmit('普通中文ABC123'), '普通中文ABC123');
      expect(encodeForGbkSubmit('A😀B😂C'), 'A&#128512;B&#128514;C');
    });

    test('preparePost 拒绝缺失或非法的正文并忽略非字符串 auth，追加模式允许空正文', () async {
      final harness = await createPrepareRepo('topic-prepare-invalid', {});

      // 仅含 auth 的残缺响应在非追加修改下必须报错，避免打开空白框覆盖原帖
      harness.setResponseData({'auth': 'only_auth'});
      await expectLater(
        harness.repo.preparePost(action: PostAction.modify, tid: 100, pid: 2),
        throwsFormatException,
      );

      // content: false 或定向回复空正文必须报错
      harness.setResponseData({'auth': 'ok', 'content': false});
      await expectLater(
        harness.repo.preparePost(action: PostAction.quote, tid: 100, pid: 2),
        throwsFormatException,
      );
      harness.setResponseData({'auth': 'ok', 'content': ''});
      await expectLater(
        harness.repo.preparePost(action: PostAction.reply, tid: 100, pid: 2),
        throwsFormatException,
      );

      // 追加模式允许空正文，且 auth: false 被视为无凭证 null
      harness.setResponseData({
        'auth': false,
        'modify_append': 1,
        'subject': false,
      });
      final appendDraft = await harness.repo.preparePost(
        action: PostAction.modify,
        tid: 100,
        pid: 2,
      );
      expect(appendDraft.modifyAppend, isTrue);
      expect(appendDraft.content, '');
      expect(appendDraft.subject, '');
      expect(appendDraft.auth, isNull);
    });

    test('TopicDetailData.fromJson 为缺少 tid/fid 的楼层补齐帖子级标识', () {
      final data = TopicDetailData.fromJson({
        '__T': {'tid': 777, 'fid': -7, 'subject': '帖子标题'},
        '__U': {
          '123': {'uid': 123, 'username': '测试用户'},
        },
        '__R': {
          '0': {'pid': 0, 'lou': 0, 'authorid': 123, 'content': '主楼'},
          '1': {'pid': 999, 'lou': 1, 'authorid': 123, 'content': '二楼'},
        },
      });
      expect(data.replyList['0']?.tid, 777);
      expect(data.replyList['0']?.fid, -7);
      expect(data.replyList['1']?.tid, 777);
      expect(data.replyList['1']?.fid, -7);
    });

    test('preparePost 解析版主权限、隐藏状态与问答模板', () async {
      const template =
          '[template=chartqa]\r\n[question] 职业 &amp; 专精 [/question]\r\n'
          '[question]种族[/question]\r\n[/template]';
      final harness = await createPrepareRepo('topic-prepare-options', {
        'content': false,
        'if_moderator': 14,
        'post_type': 2,
      });
      final topic = await harness.repo.preparePost(
        action: PostAction.newTopic,
        fid: 7,
      );
      expect(topic.isModerator, isTrue);
      expect(topic.hidden, isFalse);
      expect(topic.questions, isEmpty);

      harness.setResponseData({'content': '原文', 'post_type': '1026'});
      final modify = await harness.repo.preparePost(
        action: PostAction.modify,
        tid: 100,
      );
      expect(modify.hidden, isTrue);
      expect(modify.isModerator, isFalse);

      for (final misc in [
        {'18': template},
        [...List<Object?>.filled(18, null), template],
      ]) {
        harness.setResponseData({
          '__T': {'post_misc_var': misc},
        });
        final reply = await harness.repo.preparePost(
          action: PostAction.reply,
          tid: 100,
        );
        expect(reply.questions, ['职业 & 专精', '种族']);
      }
    });

    test('preparePost 引用模式请求 post.php 并返回真实换行与 auth', () async {
      final harness = await createPrepareRepo('topic-prepare-quote', {
        'fid': -7,
        'auth': 'auth_token_123',
        'subject': '',
        'content': '[quote][pid=888,100,1]Reply[/pid]\r\n\r\n第一行&nbsp;第二行\r\n第三行[/quote]\r\n',
      });

      final draft = await harness.repo.preparePost(
        action: PostAction.quote,
        fid: -7,
        tid: 100,
        pid: 888,
      );

      expect(harness.lastRequest()?.path, 'post.php');
      expect(harness.lastRequest()?.queryParameters, {
        '__output': '8',
        'action': 'quote',
        'fid': '-7',
        'tid': '100',
        'pid': '888',
      });
      expect(
        draft.content,
        '[quote][pid=888,100,1]Reply[/pid]\n\n第一行 第二行\n第三行[/quote]\n',
      );
      expect(draft.content, isNot(contains('<br')));
      expect(draft.fid, -7);
      expect(draft.auth, 'auth_token_123');
      expect(draft.modifyAppend, isFalse);
    });

    test('preparePost 编辑主楼（pid=0）省略 pid 并解析 subject 与 modify_append', () async {
      final harness = await createPrepareRepo('topic-prepare-modify', {
        'fid': 335,
        'auth': 'edit_auth',
        'subject': '主楼&amp;标题',
        'content': '原正文第一行\n原正文第二行   ',
        'modify_append': 1,
      });

      final draft = await harness.repo.preparePost(
        action: PostAction.modify,
        tid: 200,
        pid: 0,
      );

      expect(harness.lastRequest()?.queryParameters, {
        '__output': '8',
        'action': 'modify',
        'tid': '200',
      });
      expect(draft.subject, '主楼&标题');
      expect(draft.content, '原正文第一行\n原正文第二行');
      expect(draft.fid, 335);
      expect(draft.auth, 'edit_auth');
      expect(draft.modifyAppend, isTrue);
    });

    test('getAuthCode 携带 pid 时正确透传给 post.php', () async {
      final harness = await createPrepareRepo('topic-auth-pid', {
        'auth': 'pid_auth_token',
      });

      final auth = await harness.repo.getAuthCode(-7, 200, 'modify', pid: 888);

      expect(auth, 'pid_auth_token');
      expect(harness.lastRequest()?.path, 'post.php');
      expect(harness.lastRequest()?.queryParameters, {
        '__output': '8',
        'action': 'modify',
        'fid': '-7',
        'tid': '200',
        'pid': '888',
      });
    });
  });

  group('TopicDataRepository.getTopicList', () {
    test('普通版块与合集版块的最新/精华请求参数分别对齐 NGA 网页版', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => '{"data":{"__F":{"fid":784},"__ROWS":1,"__T__ROWS":1,"__T__ROWS_PAGE":35,"__T":{"0":{"tid":39579365,"fid":784,"subject":"精华帖"}}}}',
      );

      await repo.getTopicList(fid: 784, page: 1, recommend: false, type: 0);
      await repo.getTopicList(fid: 784, page: 2, recommend: true, type: 0);
      await repo.getTopicList(
        fid: 27472488,
        page: 1,
        recommend: false,
        type: 1,
      );
      await repo.getTopicList(fid: 27472488, page: 2, recommend: true, type: 1);

      expect(adapter.requests, hasLength(4));
      expect(
        adapter.requests[0].uri.toString(),
        'https://bbs.nga.cn/thread.php?__output=8&fid=784&page=1',
      );
      expect(
        adapter.requests[1].uri.toString(),
        'https://bbs.nga.cn/thread.php?__output=8&fid=784&recommend=1&order_by=postdatedesc&page=2',
      );
      expect(
        adapter.requests[2].uri.toString(),
        'https://bbs.nga.cn/thread.php?__output=8&stid=27472488&page=1',
      );
      expect(
        adapter.requests[3].uri.toString(),
        'https://bbs.nga.cn/thread.php?__output=8&key=&content=36&stid=27472488&page=2',
      );
    });

    test('合集精华区无结果返回 HTTP 410 与 2048 提示时视为空列表', () async {
      final (:repo, adapter: _) = await _createRepo(
        (_) => '{"data":{"__MESSAGE":{"0":2048,"1":"没有符合条件的结果","2":"","3":410}},"error":{"0":"2048:没有符合条件的结果"}}',
        statusCode: 410,
      );

      final result = await repo.getTopicList(
        fid: 46265028,
        page: 1,
        recommend: true,
        type: 1,
      );

      expect(result.rows, 0);
      expect(result.topicList, isEmpty);
      expect(result.currentRows, 0);
      expect(result.maxPage, 1);
    });

    test('合集精华区遇到未登录等非空结果 2048 错误时仍继续抛出异常', () async {
      final (:repo, adapter: _) = await _createRepo(
        (_) => '{"data":{"__MESSAGE":{"0":2048,"1":"你没有登录","2":"","3":403}}}',
        statusCode: 403,
      );

      await expectLater(
        () =>
            repo.getTopicList(fid: 27472488, page: 1, recommend: true, type: 1),
        throwsA(
          isA<NgaDioException>().having((e) => e.error, 'error', '你没有登录'),
        ),
      );
    });
  });

  group('TopicDataRepository 收藏夹', () {
    String wrap(String json) =>
        "<html><head><meta http-equiv='Content-Type' content='text/html; charset=GBK'></head>"
        '<body><script>window.script_muti_get_var_store=$json</script></body></html>';

    test('解析 Map 形式的收藏夹并识别默认夹', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => wrap(
          '{"data":{"0":{"0":{"id":22,"type":1,"name":"攻略","bytes":0,"length":0},'
          '"1":{"id":11,"type":2,"name":"默认夹","bytes":800,"length":50,"default":1}},"1":0},"time":1}',
        ),
      );
      final folders = await repo.getFavouriteFolders();
      expect(folders.map((f) => (f.id, f.name, f.isDefault, f.isPublic)), [
        (22, '攻略', false, true),
        (11, '默认夹', true, false),
      ]);

      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(
        request.uri.toString(),
        'https://bbs.nga.cn/nuke.php?__lib=topic_favor_v2&__act=list_folder&__output=3',
      );
      expect(request.data, 'page=1');
    });

    test('兼容数组与字符串字段，并按标记继续翻页', () async {
      final (:repo, :adapter) = await _createRepo((options) {
        return options.data == 'page=1'
            ? '{"data":[[{"id":"1001","name":"A","length":"3","default":"1"}],1]}'
            : '{"data":[[{"id":"1002","name":""}],0]}';
      });
      final folders = await repo.getFavouriteFolders();
      expect(folders.map((f) => (f.id, f.name, f.isDefault)), [
        (1001, 'A', true),
        (1002, '收藏夹 1002', false),
      ]);
      expect(adapter.requests, hasLength(2));
    });

    test('服务端重复返回同一页时停止翻页', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => '{"data":{"0":{"0":{"id":1,"name":"A"}},"1":1}}',
      );
      expect(await repo.getFavouriteFolders(), hasLength(1));
      expect(adapter.requests, hasLength(2));
    });

    test('空收藏夹列表区分未登录与没有收藏夹', () async {
      const emptyFolders = '{"data":{"0":{},"1":0}}';
      final (repo: guest, adapter: _) = await _createRepo(
        (options) => options.path.startsWith('nuke.php') ? emptyFolders : '{"error":{"0":"2048:尚未登录"},"data":{"__MESSAGE":{"0":2048,"1":"尚未登录","3":200}}}',
      );
      await expectLater(
        guest.getFavouriteFolders(),
        throwsA(isA<NgaDioException>().having((e) => e.error, 'e', '尚未登录')),
      );

      final (repo: member, adapter: _) = await _createRepo(
        (options) => options.path.startsWith('nuke.php')
            ? emptyFolders
            : '{"data":{"__MESSAGE":{"0":2048,"1":"没有找到收藏夹","3":200}}}',
      );
      expect(await member.getFavouriteFolders(), isEmpty);
    });

    test('收藏与取消收藏使用指定收藏夹 id', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => wrap('{"data":{"0":"操作成功"},"time":1}'),
      );
      expect(await repo.addFavouriteTopic(9, 11), '操作成功');
      expect(await repo.deleteFavouriteTopic(9, 22, pid: null), '操作成功');

      final [add, del] = adapter.requests;
      expect(add.uri.queryParameters['__lib'], 'topic_favor_v2');
      expect(add.uri.queryParameters['__act'], 'add');
      expect(add.contentType, Headers.formUrlEncodedContentType);
      expect(add.data, 'folder=11&tid=9&pid=0');
      expect(del.uri.queryParameters['__act'], 'del');
      expect(del.data, 'folder=22&tidarray=9');
    });

    test('收藏的单条回复按 tid_pid 移除', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => wrap('{"data":{"0":"操作成功"},"time":1}'),
      );
      await repo.addFavouriteTopic(9, 11, pid: 88);
      await repo.deleteFavouriteTopic(9, 22, pid: 88);

      final [add, del] = adapter.requests;
      expect(add.data, 'folder=11&tid=9&pid=88');
      expect(del.data, 'folder=22&tidarray=9_88');
    });

    test('设为默认时保留名称与公开状态', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => wrap('{"data":{"0":"操作成功"},"time":1}'),
      );
      await repo.setDefaultFavouriteFolder(
        const FavouriteFolder(id: 11, name: '私密'),
      );
      await repo.setDefaultFavouriteFolder(
        const FavouriteFolder(id: 22, name: '公开', isPublic: true),
      );

      final [private, public] = adapter.requests;
      expect(private.uri.queryParameters['__act'], 'modify_folder');
      expect(private.data, 'folder=11&name=&opt=2');
      expect(public.data, 'folder=22&name=&opt=3');
    });

    test('重命名按 GBK 提交名称，并保留默认与公开状态', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => wrap('{"data":{"0":"操作成功"},"time":1}'),
      );
      await repo.renameFavouriteFolder(
        const FavouriteFolder(id: 11, name: '旧', isDefault: true),
        '测试&夹',
      );
      await repo.renameFavouriteFolder(
        const FavouriteFolder(id: 22, name: '旧', isPublic: true),
        'a b',
      );

      final [first, second] = adapter.requests;
      expect(first.uri.queryParameters['__act'], 'modify_folder');
      expect(first.contentType, Headers.formUrlEncodedContentType);
      expect(first.data, 'folder=11&name=%B2%E2%CA%D4%26%BC%D0&opt=2');
      expect(second.data, 'folder=22&name=a+b&opt=1');
    });

    test('切换公开状态时保留名称与默认状态', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => wrap('{"data":{"0":"操作成功"},"time":1}'),
      );
      await repo.setFavouriteFolderPublic(
        const FavouriteFolder(id: 11, name: '夹', isDefault: true),
        isPublic: true,
      );
      await repo.setFavouriteFolderPublic(
        const FavouriteFolder(id: 22, name: '夹', isPublic: true),
        isPublic: false,
      );

      expect(adapter.requests.map((request) => request.data), [
        'folder=11&name=&opt=3',
        'folder=22&name=&opt=0',
      ]);
    });

    test('删除收藏夹', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => wrap('{"data":{"0":"操作成功"},"time":1}'),
      );
      await repo.deleteFavouriteFolder(22);
      final request = adapter.requests.single;
      expect(request.uri.queryParameters['__act'], 'del_folder');
      expect(request.data, 'folder=22');
    });

    test('收藏夹名称还原 HTML 转义', () {
      final folder = FavouriteFolder.tryFromJson({
        'id': 1,
        'name': '&lt;b&gt;&amp;&quot;&#39;&#92;',
      });
      expect(folder?.name, '<b>&"\'\\');
    });

    test('收藏夹不存在时抛出服务端提示', () async {
      final (:repo, adapter: _) = await _createRepo(
        (_) => wrap('{"error":{"0":"未找到指定的收藏夹"},"time":1}'),
      );
      await expectLater(
        repo.addFavouriteTopic(9, 1),
        throwsA(
          isA<NgaDioException>().having((e) => e.error, 'e', '未找到指定的收藏夹'),
        ),
      );
    });

    test('按收藏夹读取帖子，翻页越界视为没有更多', () async {
      final (:repo, :adapter) = await _createRepo(
        (_) => '{"data":{"__MESSAGE":{"0":2048,"1":"无此页","3":200}}}',
      );
      final result = await repo.getFavouriteTopicList(22, 3);
      expect(result.topicList, isEmpty);
      expect(result.maxPage, 1);
      final query = adapter.requests.single.uri.queryParameters;
      expect(query['favor'], '22');
      expect(query['page'], '3');

      // 首页报同样的错误不属于翻页越界，仍需抛出
      await expectLater(
        repo.getFavouriteTopicList(22, 1),
        throwsA(isA<NgaDioException>()),
      );
    });
  });

  group('TopicDataRepository.searchTopic', () {
    test('通过 queryParameters 编码特殊字符并省略空参数', () async {
      final database = await databaseFactoryMemory.openDatabase(
        'topic-search-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      addTearDown(database.close);

      final adapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromString(
          '{"__ROWS":0,"__T__ROWS":0,"__R__ROWS_PAGE":20,"__T":{}}',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        ),
      );
      final dio = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
        ..httpClientAdapter = adapter;
      final repo = TopicDataRepository(database, dio);

      await repo.searchTopic('C++ & #1', -7, true, 2);
      await repo.searchTopic('abc', null, false, null);

      expect(adapter.requests, hasLength(2));
      expect(
        adapter.requests[0].uri.toString(),
        'https://bbs.nga.cn/thread.php?fid=-7&key=C%2B%2B+%26+%231&page=2&content=1&__output=8',
      );
      expect(
        adapter.requests[1].uri.toString(),
        'https://bbs.nga.cn/thread.php?key=abc&__output=8',
      );
    });
  });

  group('TopicDataRepository.insertTopicHistory', () {
    late Database database;
    late TopicDataRepository repo;

    setUp(() async {
      database = await databaseFactoryMemory.openDatabase(
        'topic-history-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      repo = TopicDataRepository(database, Dio());
    });

    tearDown(() async {
      await database.close();
    });

    TopicHistory history({
      required int tid,
      String? subject,
      required DateTime time,
    }) {
      return TopicHistory(
        tid: tid,
        fid: -7,
        subject: subject ?? '帖子 $tid',
        author: '作者',
        type: 0,
        time: time.millisecondsSinceEpoch,
      );
    }

    test('同一自然日重复访问同一帖子会覆盖当天记录而非新增', () async {
      final first = history(
        tid: 1001,
        subject: '旧标题',
        time: DateTime(2026, 5, 2, 9, 0),
      );
      final second = history(
        tid: 1001,
        subject: '新标题',
        time: DateTime(2026, 5, 2, 18, 30),
      );

      final firstId = await repo.insertTopicHistory(first);
      await repo.insertTopicHistory(second);

      final records = await repo.getTopicHistories(20, 0);
      expect(records, hasLength(1));
      expect(records.single.id, firstId);
      expect(second.id, firstId);
      expect(records.single.subject, '新标题');
      expect(
        records.single.time,
        DateTime(2026, 5, 2, 18, 30).millisecondsSinceEpoch,
      );
    });

    test('跨自然日访问（即使间隔不足 24 小时）会新增新日期记录', () async {
      final night = history(
        tid: 1002,
        subject: '昨晚访问',
        time: DateTime(2026, 5, 1, 23, 30),
      );
      final morning = history(
        tid: 1002,
        subject: '今早访问',
        time: DateTime(2026, 5, 2, 8, 0),
      );

      await repo.insertTopicHistory(night);
      await repo.insertTopicHistory(morning);

      final records = await repo.getTopicHistories(20, 0);
      expect(records, hasLength(2));
      expect(records[0].subject, '今早访问');
      expect(
        records[0].time,
        DateTime(2026, 5, 2, 8, 0).millisecondsSinceEpoch,
      );
      expect(records[1].subject, '昨晚访问');
      expect(
        records[1].time,
        DateTime(2026, 5, 1, 23, 30).millisecondsSinceEpoch,
      );
    });

    test('跨天后再次于当天访问仅更新当天记录，保留更早日期记录', () async {
      final day1 = history(
        tid: 1003,
        subject: '第一天',
        time: DateTime(2026, 5, 1, 20, 0),
      );
      final day2Morning = history(
        tid: 1003,
        subject: '第二天上午',
        time: DateTime(2026, 5, 2, 9, 0),
      );
      final day2Evening = history(
        tid: 1003,
        subject: '第二天晚上',
        time: DateTime(2026, 5, 2, 21, 0),
      );

      final day1Id = await repo.insertTopicHistory(day1);
      final day2Id = await repo.insertTopicHistory(day2Morning);
      await repo.insertTopicHistory(day2Evening);

      final records = await repo.getTopicHistories(20, 0);
      expect(records, hasLength(2));
      expect(records[0].id, day2Id);
      expect(records[0].subject, '第二天晚上');
      expect(
        records[0].time,
        DateTime(2026, 5, 2, 21, 0).millisecondsSinceEpoch,
      );
      expect(records[1].id, day1Id);
      expect(records[1].subject, '第一天');
      expect(
        records[1].time,
        DateTime(2026, 5, 1, 20, 0).millisecondsSinceEpoch,
      );
    });

    test('并发执行两次跨天后的同日写入在事务保护下只新增一条当天记录', () async {
      await repo.insertTopicHistory(
        history(tid: 1005, subject: '昨天记录', time: DateTime(2026, 5, 1, 22, 0)),
      );

      await Future.wait([
        repo.insertTopicHistory(
          history(
            tid: 1005,
            subject: '今天写入1',
            time: DateTime(2026, 5, 2, 9, 0),
          ),
        ),
        repo.insertTopicHistory(
          history(
            tid: 1005,
            subject: '今天写入2',
            time: DateTime(2026, 5, 2, 9, 1),
          ),
        ),
      ]);

      final records = await repo.getTopicHistories(20, 0);
      expect(records, hasLength(2));
      expect(
        records[0].time,
        DateTime(2026, 5, 2, 9, 1).millisecondsSinceEpoch,
      );
      expect(
        records[1].time,
        DateTime(2026, 5, 1, 22, 0).millisecondsSinceEpoch,
      );
    });

    test('设备时钟回拨后再次写入较早自然日仍按目标自然日去重，不产生重复记录', () async {
      final day1FirstId = await repo.insertTopicHistory(
        history(tid: 1006, subject: '1日初访', time: DateTime(2026, 5, 1, 23, 45)),
      );
      final day2Id = await repo.insertTopicHistory(
        history(tid: 1006, subject: '2日访问', time: DateTime(2026, 5, 2, 0, 1)),
      );
      await repo.insertTopicHistory(
        history(
          tid: 1006,
          subject: '1日回拨再访',
          time: DateTime(2026, 5, 1, 23, 59),
        ),
      );

      final records = await repo.getTopicHistories(20, 0);
      expect(records, hasLength(2));
      expect(records[0].id, day2Id);
      expect(records[0].subject, '2日访问');
      expect(records[1].id, day1FirstId);
      expect(records[1].subject, '1日回拨再访');
      expect(
        records[1].time,
        DateTime(2026, 5, 1, 23, 59).millisecondsSinceEpoch,
      );
    });

    test('默认上限为 5000 且超限时淘汰最旧记录', () async {
      expect(TopicDataRepository.defaultMaxHistoryCount, 5000);
      final cappedRepo = TopicDataRepository(
        database,
        Dio(),
        maxHistoryCount: 3,
      );

      await cappedRepo.insertTopicHistory(
        history(tid: 1, time: DateTime(2026, 12, 1, 10, 0)),
      );
      await cappedRepo.insertTopicHistory(
        history(tid: 2, time: DateTime(2026, 12, 2, 10, 0)),
      );
      await cappedRepo.insertTopicHistory(
        history(tid: 3, time: DateTime(2026, 12, 3, 10, 0)),
      );
      await cappedRepo.insertTopicHistory(
        history(tid: 4, time: DateTime(2026, 12, 4, 10, 0)),
      );

      final histories = await cappedRepo.getTopicHistories(10, 0);
      expect(histories.map((h) => h.tid), [4, 3, 2]);
      expect(await cappedRepo.getHistoryTopicIds(), {2, 3, 4});
    });

    test('同日重复访问原地更新不会误删其他记录，且既有超量数据在下次新增时裁剪至上限', () async {
      final cappedRepo = TopicDataRepository(
        database,
        Dio(),
        maxHistoryCount: 3,
      );

      await cappedRepo.insertTopicHistory(
        history(tid: 1, time: DateTime(2026, 12, 1, 9, 0)),
      );
      await cappedRepo.insertTopicHistory(
        history(tid: 2, time: DateTime(2026, 12, 2, 9, 0)),
      );
      await cappedRepo.insertTopicHistory(
        history(tid: 3, time: DateTime(2026, 12, 3, 9, 0)),
      );

      // 同日再次访问 tid=1，仅更新时间戳而不增加条数，不淘汰任何记录。
      await cappedRepo.insertTopicHistory(
        history(tid: 1, time: DateTime(2026, 12, 1, 18, 0)),
      );
      expect(await cappedRepo.getHistoryTopicIds(), {1, 2, 3});

      // 模拟历史存量远超上限后，再次写入新纪录时一次性收敛到 maxHistoryCount。
      final store = intMapStoreFactory.store('topic_histories');
      await store.add(
        database,
        history(tid: 10, time: DateTime(2026, 11, 1, 9, 0)).toJson(),
      );
      await store.add(
        database,
        history(tid: 11, time: DateTime(2026, 11, 2, 9, 0)).toJson(),
      );
      await cappedRepo.insertTopicHistory(
        history(tid: 4, time: DateTime(2026, 12, 4, 9, 0)),
      );

      final histories = await cappedRepo.getTopicHistories(10, 0);
      expect(histories.map((h) => h.tid), [4, 3, 2]);
      expect(await cappedRepo.getHistoryTopicIds(), {2, 3, 4});
    });
  });

  group('TopicDataRepository.locateReplyPage & getUserReplies', () {
    test('parseLocatedReplyUri 解析 page、缺省首页及忽略跨域名中间跳', () {
      expect(
        TopicDataRepository.parseLocatedReplyUri(
          Uri.parse(
            'https://bbs.nga.cn/read.php?tid=47288722&page=17#pid877008079Anchor',
          ),
        ),
        (tid: 47288722, page: 17),
      );
      expect(
        TopicDataRepository.parseLocatedReplyUri(
          Uri.parse(
            'https://bbs.nga.cn/read.php?tid=47288722#pid877008079Anchor',
          ),
        ),
        (tid: 47288722, page: 1),
      );
      // 跨域名跳转但仍含 to=1 时不是最终落地地址
      expect(
        TopicDataRepository.parseLocatedReplyUri(
          Uri.parse('https://bbs.nga.cn/read.php?pid=877008079&to=1'),
        ),
        isNull,
      );
      expect(
        TopicDataRepository.parseLocatedReplyUri(
          Uri.parse(
            'https://bbs.nga.cn/read.php?tid=47288722&pid=877008079&to=1',
          ),
        ),
        isNull,
      );
    });

    test('locateReplyPage 跟随跨域名 302 并在命中 tid 后立刻停止不拉取目标页', () async {
      final database = await databaseFactoryMemory.openDatabase(
        'topic-locate-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      addTearDown(database.close);

      var step = 0;
      final adapter = RecordingHttpClientAdapter((options) {
        expect(options.followRedirects, isFalse);
        expect(options.extra[NgaDioConfigurator.rawResponseKey], isTrue);
        step++;
        if (step == 1) {
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['https://bbs.nga.cn/read.php?pid=877008079&to=1'],
            },
          );
        }
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['/read.php?tid=47288722&page=17#pid877008079Anchor'],
          },
        );
      });
      final dio = Dio(BaseOptions(baseUrl: 'https://nga.178.com/'))
        ..httpClientAdapter = adapter;
      final repo = TopicDataRepository(database, dio);

      final target = await repo.locateReplyPage(877008079);
      expect(target, (tid: 47288722, page: 17));
      expect(adapter.requests, hasLength(2));
      expect(
        adapter.requests[0].uri.toString(),
        'https://nga.178.com/read.php?pid=877008079&to=1',
      );
      expect(
        adapter.requests[1].uri.toString(),
        'https://bbs.nga.cn/read.php?pid=877008079&to=1',
      );
    });

    test('locateReplyPage 遇到 200 错误页或非 NGA 外站重定向时返回 null', () async {
      final database = await databaseFactoryMemory.openDatabase(
        'topic-locate-miss-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      addTearDown(database.close);

      final missAdapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromString('not found', 200),
      );
      final dioMiss = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
        ..httpClientAdapter = missAdapter;
      final repoMiss = TopicDataRepository(database, dioMiss);
      expect(await repoMiss.locateReplyPage(999999), isNull);

      final evilAdapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://example.com/read.php?pid=999999&to=1'],
          },
        ),
      );
      final dioEvil = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
        ..httpClientAdapter = evilAdapter;
      final repoEvil = TopicDataRepository(database, dioEvil);
      expect(await repoEvil.locateReplyPage(999999), isNull);
      expect(evilAdapter.requests, hasLength(1));
    });

    test('getUserReplies 返回带 __P 回复信息的强类型 TopicListData', () async {
      final database = await databaseFactoryMemory.openDatabase(
        'topic-user-replies-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
      addTearDown(database.close);

      final adapter = RecordingHttpClientAdapter(
        (_) => ResponseBody.fromString(
          '{"__ROWS":1,"__T__ROWS":1,"__R__ROWS_PAGE":20,"__T":{"0":{"tid":100,"fid":-7,"subject":"帖子标题","replies":12,"__P":{"tid":100,"pid":5001,"authorid":42,"type":0,"postdate":1700000100,"subject":"","content":"我的回复内容"}}}}',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        ),
      );
      final dio = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
        ..httpClientAdapter = adapter;
      final repo = TopicDataRepository(database, dio);

      final data = await repo.getUserReplies(42, 1);
      final topic = data.topicList.values.single;
      expect(topic.tid, 100);
      expect(topic.reply?.pid, 5001);
      expect(topic.reply?.content, '我的回复内容');
    });
  });

  group('TopicDataRepository.uploadAttachment', () {
    late Database database;

    setUp(() async {
      database = await databaseFactoryMemory.openDatabase(
        'topic-upload-test-${DateTime.now().microsecondsSinceEpoch}.db',
      );
    });

    tearDown(() async {
      await database.close();
    });

    test('上传图片携带 attachment_file1_img=1 与 URL 编码文件名', () async {
      FormData? capturedForm;
      final dio = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              capturedForm = options.data as FormData;
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  data: {
                    'url': 'mon_202612/18/photo.jpg',
                    'attachments': 'att_img',
                    'attachments_check': 'chk_img',
                    'isImg': 1,
                    'thumb': 64,
                  },
                ),
              );
            },
          ),
        );
      final repo = TopicDataRepository(database, dio);

      final result = await repo.uploadAttachment(
        275,
        'auth-token',
        '',
        fileName: '截图 1.jpg',
        bytes: Uint8List.fromList([0xFF, 0xD8, 0xFF]),
      );

      expect(result['url'], 'mon_202612/18/photo.jpg');
      final fields = Map.fromEntries(capturedForm!.fields);
      expect(fields['attachment_file1_img'], '1');
      expect(fields.containsKey('attachment_file1_auto_size'), isTrue);
      expect(fields.containsKey('attachment_file1_watermark'), isTrue);
      expect(
        fields['attachment_file1_url_utf8_name'],
        '%E6%88%AA%E5%9B%BE%201%2ejpg',
      );
      expect(fields['origin_domain'], 'bbs.nga.cn');
      expect(capturedForm!.files.single.value.filename, '截图 1.jpg');
    });

    test('上传音频与普通附件不携带 attachment_file1_img', () async {
      FormData? capturedForm;
      final dio = Dio(BaseOptions(baseUrl: 'https://ngabbs.com/'))
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              capturedForm = options.data as FormData;
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  data: {
                    'url': 'mon_202612/18/clip.mp3',
                    'attachments': 'att_audio',
                    'attachments_check': 'chk_audio',
                    'isImg': 0,
                  },
                ),
              );
            },
          ),
        );
      final repo = TopicDataRepository(database, dio);

      final result = await repo.uploadAttachment(
        275,
        'auth-token',
        '',
        fileName: '测试音频.mp3',
        bytes: Uint8List.fromList([0x49, 0x44, 0x33]),
      );

      expect(result['url'], 'mon_202612/18/clip.mp3');
      final fields = Map.fromEntries(capturedForm!.fields);
      expect(fields.containsKey('attachment_file1_img'), isFalse);
      expect(fields.containsKey('attachment_file1_auto_size'), isFalse);
      expect(fields.containsKey('attachment_file1_watermark'), isFalse);
      expect(
        fields['attachment_file1_url_utf8_name'],
        '%E6%B5%8B%E8%AF%95%E9%9F%B3%E9%A2%91%2emp3',
      );
      expect(fields['origin_domain'], 'ngabbs.com');
    });

    test('服务端返回 error_code 时抛出中文提示的 NgaDioException', () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://bbs.nga.cn/'))
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              handler.resolve(
                Response<Map<String, dynamic>>(
                  requestOptions: options,
                  data: {'error_code': 6},
                ),
              );
            },
          ),
        );
      final repo = TopicDataRepository(database, dio);

      await expectLater(
        repo.uploadAttachment(
          275,
          'auth-token',
          '',
          fileName: 'bad.exe',
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
        throwsA(
          isA<NgaDioException>()
              .having((e) => e.kind, 'kind', NgaDioErrorKind.serverError)
              .having((e) => e.error, 'error', '不支持的文件类型'),
        ),
      );
    });
  });
}
