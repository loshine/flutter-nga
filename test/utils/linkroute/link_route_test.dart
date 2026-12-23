import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/linkroute/link_route.dart';

void main() {
  group('NgaLinkParser', () {
    test('支持全部 Android 应用链接域名解析帖子链接', () {
      for (final host in ngaAppLinkHosts) {
        for (final scheme in const ['http', 'https']) {
          final target = NgaLinkParser.parse(
            '$scheme://$host/read.php?tid=123456',
            allowRelative: false,
          );
          expect(target, const TopicLinkTarget(tid: 123456));
        }
      }
    });

    test('支持帖子链接任意参数顺序、authorid、page 与锚点', () {
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/read.php?page=3&authorid=42&tid=99999#pid123Anchor',
          allowRelative: false,
        ),
        const TopicLinkTarget(tid: 99999, authorid: 42, page: 3),
      );
      expect(
        const TopicLinkTarget(
          tid: 99999,
          authorid: 42,
          page: 3,
        ).toRouteLocation(),
        '/topic_detail?tid=99999&authorid=42&page=3',
      );
      expect(
        const TopicLinkTarget(tid: 99999, page: 1).toRouteLocation(),
        '/topic_detail?tid=99999&page=1',
      );
      // 带 pid 时去掉 page=1，由详情页查询该回复真实所在的页
      expect(
        const TopicLinkTarget(
          tid: 99999,
          page: 1,
          pid: 556677,
        ).toRouteLocation(),
        '/topic_detail?tid=99999&pid=556677',
      );
    });

    test('支持单楼层链接（read.php?pid= 与 searchpost=1）', () {
      expect(
        NgaLinkParser.parse(
          'https://ngabbs.com/read.php?pid=556677',
          allowRelative: false,
        ),
        const ReplyLinkTarget(pid: 556677),
      );
      expect(
        NgaLinkParser.parse(
          'read.php?searchpost=1&pid=556677&tid=100',
          allowRelative: true,
        ),
        const ReplyLinkTarget(pid: 556677, tid: 100),
      );
      // 同时含 tid 与 pid 且未指定 searchpost=1 时进入帖子并定位到该回复
      final tidAndPid = NgaLinkParser.parse(
        'https://bbs.nga.cn/read.php?tid=100&pid=556677',
        allowRelative: false,
      );
      expect(tidAndPid, const TopicLinkTarget(tid: 100, pid: 556677));
      expect(
        (tidAndPid as TopicLinkTarget).toRouteLocation(),
        '/topic_detail?tid=100&pid=556677',
      );
      // 只看某人视图下不透传 pid 定位
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/read.php?tid=100&pid=556677&authorid=42',
          allowRelative: false,
        ),
        const TopicLinkTarget(tid: 100, authorid: 42),
      );
    });

    test('支持官方 to=1 回复定位链接（read.php?pid=...&to=1）', () {
      final pidOnly = NgaLinkParser.parse(
        'https://bbs.nga.cn/read.php?pid=556677&to=1',
        allowRelative: false,
      );
      expect(pidOnly, const TopicLinkTarget(pid: 556677));
      expect(
        (pidOnly as TopicLinkTarget).toRouteLocation(),
        '/topic_detail?pid=556677',
      );

      final withTid = NgaLinkParser.parse(
        'read.php?tid=100&pid=556677&to=1',
        allowRelative: true,
      );
      expect(withTid, const TopicLinkTarget(tid: 100, pid: 556677));
      expect(
        (withTid as TopicLinkTarget).toRouteLocation(),
        '/topic_detail?tid=100&pid=556677',
      );
    });

    test('单条回复模式下 read.php?tid=...&pid=... 启用 onlyPost，to=1 与指定页码仍定位原帖', () {
      final tidAndPid = NgaLinkParser.parse(
        'https://bbs.nga.cn/read.php?tid=100&pid=556677',
        allowRelative: false,
        replyOpenMode: ReplyOpenMode.singleReply,
      );
      expect(
        tidAndPid,
        const TopicLinkTarget(tid: 100, pid: 556677, onlyPost: true),
      );
      expect(
        (tidAndPid as TopicLinkTarget).toRouteLocation(),
        '/topic_detail?tid=100&pid=556677&onlyPost=1',
      );

      // 显式 to=1 仍直接定位原帖
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/read.php?tid=100&pid=556677&to=1',
          allowRelative: false,
          replyOpenMode: ReplyOpenMode.singleReply,
        ),
        const TopicLinkTarget(tid: 100, pid: 556677, onlyPost: false),
      );

      // 显式指定页码时保持打开对应页
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/read.php?tid=100&pid=556677&page=2',
          allowRelative: false,
          replyOpenMode: ReplyOpenMode.singleReply,
        ),
        const TopicLinkTarget(tid: 100, page: 2, pid: 556677, onlyPost: false),
      );
    });

    test('支持版面、负数 fid、合集 stid 与任意参数顺序', () {
      expect(
        NgaLinkParser.parse(
          'https://nga.178.com/thread.php?order_by=postdatedesc&fid=-7',
          allowRelative: false,
        ),
        const ForumLinkTarget(id: -7, isStid: false),
      );
      expect(
        NgaLinkParser.parse(
          'https://bbs.ngacn.cc/thread.php?stid=25884313&page=2',
          allowRelative: false,
        ),
        const ForumLinkTarget(id: 25884313, isStid: true),
      );
    });

    test('支持 thread.php?key= 搜索链接（兼容 UTF-8 与 GBK 编码）', () {
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/thread.php?fid=-7&key=%E9%AD%94%E5%85%BD&content=1',
          allowRelative: false,
        ),
        const SearchTopicLinkTarget(keyword: '魔兽', fid: -7, content: true),
      );
      final gbkKey = code_utils.urlEncode('艾泽拉斯');
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/thread.php?key=$gbkKey',
          allowRelative: false,
        ),
        const SearchTopicLinkTarget(keyword: '艾泽拉斯'),
      );
    });

    test('支持用户主页链接（uid、UTF-8/GBK username 及任意参数顺序）', () {
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/nuke.php?uid=12345&func=ucp',
          allowRelative: false,
        ),
        const UserLinkTarget(uid: 12345),
      );
      final gbkName = code_utils.urlEncode('测试用户');
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/nuke.php?func=ucp&username=$gbkName',
          allowRelative: false,
        ),
        const UserLinkTarget(username: '测试用户'),
      );
      expect(
        NgaLinkParser.parse(
          'https://bbs.nga.cn/nuke.php?func=ucp&username=%E6%B5%8B%E8%AF%95',
          allowRelative: false,
        ),
        const UserLinkTarget(username: '测试'),
      );
    });

    test('兼容 HTML 未转义的 &amp;、协议相对地址与自定义域名', () {
      expect(
        NgaLinkParser.parse(
          '//bbs.nga.cn/read.php?tid=123&amp;page=2',
          allowRelative: false,
        ),
        const TopicLinkTarget(tid: 123, page: 2),
      );
      expect(
        NgaLinkParser.parse(
          'https://mirror.example.org/read.php?tid=123',
          allowRelative: false,
          extraAllowedHost: 'mirror.example.org',
        ),
        const TopicLinkTarget(tid: 123),
      );
    });

    test('拒绝外站链接、非法参数与禁用相对路径时的相对链接', () {
      expect(
        NgaLinkParser.parse('https://example.com/read.php?tid=123'),
        isNull,
      );
      expect(NgaLinkParser.parse('https://bbs.nga.cn/read.php?tid='), isNull);
      expect(NgaLinkParser.parse('https://bbs.nga.cn/read.php?tid=0'), isNull);
      expect(
        NgaLinkParser.parse('https://bbs.nga.cn/read.php?tid=abc'),
        isNull,
      );
      expect(
        NgaLinkParser.parse('https://bbs.nga.cn/nuke.php?func=message'),
        isNull,
      );
      expect(
        NgaLinkParser.parse('read.php?tid=123', allowRelative: false),
        isNull,
      );
      expect(
        NgaLinkParser.parse('read.php?tid=123', allowRelative: true),
        const TopicLinkTarget(tid: 123),
      );
      expect(NgaLinkParser.parse('javascript:alert(1)'), isNull);
    });
  });
}
