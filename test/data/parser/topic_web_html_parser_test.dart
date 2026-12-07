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
  });
}
