import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/parser/topic_web_html_parser.dart';

const _sampleTopicHtml = r'''
<!DOCTYPE html>
<html>
<head>
<title>测试帖子标题 NGA玩家社区</title>
<script>
var __CURRENT_UID = parseInt('100',10),
__CURRENT_FID=784,
__CURRENT_TID=39760855,
__CURRENT_PAGE=1,
__CURRENT_PAGE_POSTS=20;
var __PAGE = {0:'/read.php?tid=39760855',1:2,2:1,3:20};
</script>
</head>
<body>
<div class='nav'>
  <a href='/' class='nav_root'>NGA玩家社区</a>
  <h1><a href='/read.php?tid=39760855' class='nav_link'>测试帖子标题</a></h1>
</div>
<script>
commonui.userInfo.setAll({
  "65240442":{"uid":65240442,"username":"楼主昵称","credit":100,"medal":"1","reputation":"61_462","groupid":39,"memberid":39,"avatar":"https://img.nga.cn/a.png","postnum":12,"rvrc":100},
  "10002":{"uid":10002,"username":"回复者","credit":50,"medal":null,"reputation":"","groupid":39,"memberid":39,"avatar":"https://img.nga.cn/b.png","postnum":5,"rvrc":20},
  "__GROUPS":{"39":{"0":"学徒","1":0,"2":39}},
  "__MEDALS":{"1":{"0":"m.png","1":"徽章A","2":"说明","3":1}},
  "__REPUTATIONS":{"1":{"0":"默认声望"}}
});
commonui.postArg.setDefault(784,0,39760855,65240442,0,"","",",","",null,0,25,1712200000,20);
</script>

<table>
  <tr id='post1strow0'>
    <td id='postcontainer0'>
      <div id='postInfo0'><span id='postdate0' title='reply time'>2024-04-03 23:53</span></div>
      <h3 id='postsubject0'>测试帖子标题</h3>
      <span id='postcontent0' class='postcontent ubbcode'>第一行<br/>第二行 [b]粗体[/b]</span>
      <span id='postattach0'></span>
      <script>ubbcode.attach.load('postattach0','postcontent0',[ {aid:'',url:'mon_202503/11/sample.png',name:'sample.png',type:'img',thumb:'56',dscp:'配图',size:'139',url_utf8_org_name:'sample%2epng'}],'0','39760855','65240442','1712159616','0')</script>
      <script>commonui.loadAlertInfo('[E1795978263 0 0]\t','alertc0')</script>
      <span id='hightlight_for_0'>
        <span id='postcomment__751521303'>热评内容</span>
      </span>
      <span id='comment_for_0'>
        <span id='commentInfo1001'><span title='reply time'>2024-04-04 00:10</span></span>
        <span id='postcommentsubject1001'></span>
        <span id='postcomment1001'>楼中楼贴条<br/>换行</span>
      </span>
    </td>
  </tr>
</table>
<script>
commonui.postArg.proc( '__751521303', $('postcommentcontainer__751521303'),$('postcommentsubject__751521303'),$('postcomment__751521303'),null,$('commentposterinfo__751521303'),$('commentInfo__751521303'),null, null,null,751521303,8320, null,'10002',1712195597,'0,229,0',null, '','',null,'',null,0 );
commonui.postArg.proc( '1001', $('postcommentcontainer1001'),$('postcommentsubject1001'),$('postcomment1001'),null,$('commentposterinfo1001'),$('commentInfo1001'),null, null,null,90001001,0, null,'10002',1712160600,'0,3,0',null, '','',null,'',null,0 );
commonui.postArg.proc( 0, $('postcontainer0'),$('postsubject0'),$('postcontent0'),$('postsign0'),$('posterinfo0'),$('postInfo0'),$('postBtnPos0'), null,null,0,33628288, null,'65240442',1712159616,'5,137,2','665', '','','8 Android','',null,0 );
</script>

<table>
  <tr id='post1strow1'>
    <td id='postcontainer1'>
      <div id='postInfo1'><span id='postdate1' title='reply time'>2024-04-03 23:54</span></div>
      <h3 id='postsubject1'></h3>
      <span id='postcontent1' class='postcontent ubbcode'>二楼回复</span>
    </td>
  </tr>
</table>
<script>
commonui.postArg.proc( 1, $('postcontainer1'),$('postsubject1'),$('postcontent1'),$('postsign1'),$('posterinfo1'),$('postInfo1'),$('postBtnPos1'), null,null,751489012,8320, null,'10002',1712159653,'0,60,0','20', '','','8 Android','',null,0 );
</script>
</body>
</html>
''';

String _buildTopicHtml({
  required String title,
  required int currentPage,
  int? pagePosts,
  required String pageObject,
  String? setDefaultCall,
  required List<({int floor, int pid, String subject, String content})> posts,
}) {
  final rowsBuffer = StringBuffer();
  final procsBuffer = StringBuffer();
  for (final post in posts) {
    final f = post.floor;
    rowsBuffer.writeln(
      "  <tr id='post1strow$f'><td id='postcontainer$f'>"
      "<span id='postdate$f' title='reply time'>2026-12-13 13:14</span>"
      "<h3 id='postsubject$f'>${post.subject}</h3>"
      "<span id='postcontent$f'>${post.content}</span>"
      '</td></tr>',
    );
    procsBuffer.writeln(
      "commonui.postArg.proc( $f, \$('postcontainer$f'),\$('postsubject$f'),"
      "\$('postcontent$f'),null,null,null,null, null,null,${post.pid},0, "
      "null,'10002',1712159653,'0,1,0','10', '','','','',null,0 );",
    );
  }
  final pagePostsDecl = pagePosts == null
      ? ''
      : ',__CURRENT_PAGE_POSTS=$pagePosts';
  final defaultsLine = setDefaultCall == null ? '' : '$setDefaultCall\n';
  return '''
<html>
<head><title>$title NGA玩家社区</title>
<script>
var __CURRENT_FID=784,__CURRENT_TID=39760855,__CURRENT_PAGE=$currentPage$pagePostsDecl;
var __PAGE = $pageObject;
</script></head>
<body>
<script>
commonui.userInfo.setAll({"10002":{"uid":10002,"username":"回复者"}});
$defaultsLine</script>
<table>
$rowsBuffer</table>
<script>
$procsBuffer</script>
</body></html>
''';
}

void main() {
  group('TopicWebHtmlParser', () {
    test('parses topic metadata, replies, users, attachments, comments, and hot replies', () {
      final data = TopicWebHtmlParser.parse(_sampleTopicHtml, requestedPage: 1);

      expect(data.topic.tid, 39760855);
      expect(data.topic.fid, 784);
      expect(data.topic.authorId, 65240442);
      expect(data.topic.author, '楼主昵称');
      expect(data.topic.subject, '测试帖子标题');
      expect(data.rows, 26);
      expect(data.replyPageRows, 20);
      expect(data.maxPage, 2);
      expect(data.hotReplies, [751521303]);

      expect(data.userList.length, 2);
      expect(data.userList['65240442']?.username, '楼主昵称');
      expect(data.groupList['39']?.name, '学徒');
      expect(data.medalList['1']?.name, '徽章A');

      expect(data.replyList.length, 2);
      final r0 = data.replyList['0']!;
      expect(r0.pid, 0);
      expect(r0.lou, 0);
      expect(r0.authorId, 65240442);
      expect(r0.recommend, 5);
      expect(r0.score, 137);
      expect(r0.score2, 2);
      expect(r0.postDate, '2024-04-03 23:53');
      expect(r0.postDateTimestamp, 1712159616);
      expect(r0.alterInfo, '[E1795978263 0 0]');
      expect(r0.content, '第一行<br/>第二行 [b]粗体[/b]');

      expect(r0.attachmentList.length, 1);
      final att = r0.attachmentList.first;
      expect(att.attachUrl, 'mon_202503/11/sample.png');
      expect(att.path, 'mon_202503/11');
      expect(att.ext, 'png');
      expect(att.size, 139);
      expect(att.dscp, '配图');

      expect(r0.commentList.length, 1);
      final comment = r0.commentList.first;
      expect(comment.pid, 90001001);
      expect(comment.authorId, 10002);
      expect(comment.score, 3);
      expect(comment.postDate, '2024-04-04 00:10');
      expect(comment.content, '楼中楼贴条<br/>换行');

      final r1 = data.replyList['1']!;
      expect(r1.pid, 751489012);
      expect(r1.lou, 1);
      expect(r1.score, 60);
      expect(r1.content, '二楼回复');
    });

    test('returns empty replyList when requested page exceeds actual page', () {
      final data = TopicWebHtmlParser.parse(_sampleTopicHtml, requestedPage: 5);
      expect(data.replyList, isEmpty);
      expect(data.currentRows, 0);
      expect(data.topic.tid, 39760855);
    });

    test('throws TopicWebErrorException on NGA HTML error page', () {
      const errorHtml = '''
<html><body>
<!--msgcodestart-->2048<!--msgcodeend-->) <span class='sub'>&gt;</span> <!--msginfostart-->找不到主题<!--msginfoend-->
</body></html>
''';
      expect(
        () => TopicWebHtmlParser.parse(errorHtml),
        throwsA(
          isA<TopicWebErrorException>()
              .having((e) => e.code, 'code', '2048')
              .having((e) => e.message, 'message', '找不到主题'),
        ),
      );
    });

    test('throws FormatException on non-topic challenge or empty HTML', () {
      const challengeHtml =
          '<html><body><script>document.cookie="guestJs=1";location.reload();</script></body></html>';
      expect(
        () => TopicWebHtmlParser.parse(challengeHtml),
        throwsA(isA<FormatException>()),
      );
    });

    test('uses __PAGE[3] as rowsPerPage instead of thisPagePosts on partial last page', () {
      final html = _buildTopicHtml(
        title: '长帖标题',
        currentPage: 1720,
        pagePosts: 13,
        pageObject: "{0:'/read.php?tid=39760855',1:1720,2:1720,3:20}",
        setDefaultCall: 'commonui.postArg.setDefault(784,0,39760855,65240442,0,"","",",","",null,0,34392,1712200000,13);',
        posts: const [
          (floor: 34380, pid: 751489999, subject: '单楼小标题', content: '末页内容'),
        ],
      );
      final data = TopicWebHtmlParser.parse(html, requestedPage: 1720);
      expect(data.replyPageRows, 20);
      expect(data.rows, 34393);
      expect(data.maxPage, 1720);
      // 非 0 楼的回复小标题不覆盖主题标题
      expect(data.topic.subject, '长帖标题');
    });

    test('does not misclassify a single-post last page as a pid-only view', () {
      final html = _buildTopicHtml(
        title: '单条末页帖',
        currentPage: 873,
        pagePosts: 1,
        pageObject: "{0:'/read.php?tid=39760855',1:873,2:873,3:20}",
        setDefaultCall: 'commonui.postArg.setDefault(784,0,39760855,65240442,0,"","",",","",null,0,17440,1712200000,1);',
        posts: const [
          (floor: 17440, pid: 751489998, subject: '', content: '末页唯一楼层'),
        ],
      );
      final normalLastPage = TopicWebHtmlParser.parse(html, requestedPage: 873);
      expect(normalLastPage.replyPageRows, 20);
      expect(normalLastPage.rows, 17441);
      expect(normalLastPage.maxPage, 873);

      // read.php?pid=... 单楼请求（requestedPage 为 null）仍只返回 1 页
      final pidView = TopicWebHtmlParser.parse(html, requestedPage: null);
      expect(pidView.rows, 1);
      expect(pidView.maxPage, 1);
    });

    test('uses __PAGE totalPages for authorid filter instead of topic total replies', () {
      final html = _buildTopicHtml(
        title: '搜索指定用户的发帖',
        currentPage: 1,
        pagePosts: 3,
        pageObject: "{0:'/read.php?tid=39760855&authorid=10002',1:1,2:1,3:20}",
        setDefaultCall: 'commonui.postArg.setDefault(784,0,39760855,65240442,0,"","",",","",null,0,34370,1712200000,3);',
        posts: const [
          (floor: 5, pid: 701, subject: '', content: '发言1'),
          (floor: 12, pid: 702, subject: '', content: '发言2'),
          (floor: 99, pid: 703, subject: '', content: '发言3'),
        ],
      );
      final page1 = TopicWebHtmlParser.parse(
        html,
        requestedPage: 1,
        authorid: 10002,
      );
      expect(page1.replyPageRows, 20);
      expect(page1.rows, 3);
      expect(page1.maxPage, 1);
      expect(page1.replyList.length, 3);
      expect(page1.topic.replies, 34370);

      final overflow = TopicWebHtmlParser.parse(
        html,
        requestedPage: 2,
        authorid: 10002,
      );
      expect(overflow.replyList, isEmpty);
      expect(overflow.maxPage, 1);
    });

    test('falls back to 20 rowsPerPage when __PAGE[3] is missing and tolerates trailing comma in setDefault', () {
      final html = _buildTopicHtml(
        title: '边界测试',
        currentPage: 2,
        pagePosts: 3,
        pageObject: "{0:'/read.php?tid=39760855',1:2,2:2}",
        setDefaultCall: 'commonui.postArg.setDefault(784,0,39760855,65240442,0,"","",",","",null,0,22,1712200000,3,);',
        posts: const [
          (floor: 20, pid: 751489997, subject: '', content: '第20楼'),
        ],
      );
      final data = TopicWebHtmlParser.parse(html, requestedPage: 2);
      expect(data.replyPageRows, 20);
      expect(data.rows, 23);
      expect(data.maxPage, 2);
    });

    test('converges author overflow to actualPage and probes next page when totalPages is missing on full page', () {
      final zeroTotalHtml = _buildTopicHtml(
        title: '搜索指定用户的发帖',
        currentPage: 1,
        pagePosts: 2,
        pageObject: "{0:'/read.php?tid=39760855&authorid=10002',1:0,2:1,3:2}",
        setDefaultCall: 'commonui.postArg.setDefault(784,0,39760855,65240442,0,"","",",","",null,0,5000,1712200000,2);',
        posts: const [
          (floor: 0, pid: 701, subject: '回复自带小标题', content: '发言1'),
          (floor: 1, pid: 702, subject: '', content: '发言2'),
        ],
      );
      // 满页且 __PAGE[1] == 0：允许探测下一页；非主楼（pid != 0）即使 lou == 0 也不覆盖标题
      final fullPage = TopicWebHtmlParser.parse(
        zeroTotalHtml,
        requestedPage: 1,
        authorid: 10002,
      );
      expect(fullPage.maxPage, 2);
      expect(fullPage.topic.subject, '搜索指定用户的发帖');

      // 越界请求第 2 页被服务端回退到第 1 页：收敛回第 1 页，不保留空白第 2 页
      final overflow = TopicWebHtmlParser.parse(
        zeroTotalHtml,
        requestedPage: 2,
        authorid: 10002,
      );
      expect(overflow.replyList, isEmpty);
      expect(overflow.maxPage, 1);

      // 缺少 __PAGE[1] 但本页已满：同样保留下一页入口
      final missingTotalFull = TopicWebHtmlParser.parse(
        zeroTotalHtml.replaceFirst('1:0,2:1,3:2', '2:1,3:2'),
        requestedPage: 1,
        authorid: 10002,
      );
      expect(missingTotalFull.maxPage, 2);

      // __PAGE[1] < 0（对齐 commonui.pageBtn：至少还有 -max 页）
      final negativeTotal = TopicWebHtmlParser.parse(
        zeroTotalHtml
            .replaceFirst('__CURRENT_PAGE=1', '__CURRENT_PAGE=3')
            .replaceFirst('1:0,2:1,3:2', '1:-2,2:3,3:2'),
        requestedPage: 3,
        authorid: 10002,
      );
      expect(negativeTotal.maxPage, 5);

      // 普通全帖同时缺少 setDefault 回复总数与有效 __PAGE[1] 时，第 2 页不会倒退成 1 页
      final noDefaultsPage2Html = _buildTopicHtml(
        title: '缺少元数据的第2页',
        currentPage: 2,
        pageObject: "{0:'/read.php?tid=39760855',1:0,2:2,3:2}",
        posts: const [
          (floor: 2, pid: 701, subject: '', content: '第3条'),
          (floor: 3, pid: 702, subject: '', content: '第4条'),
        ],
      );
      final fullUnknownTotal = TopicWebHtmlParser.parse(
        noDefaultsPage2Html,
        requestedPage: 2,
      );
      expect(fullUnknownTotal.maxPage, 3);
    });
  });
}
