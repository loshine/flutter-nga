import 'dart:async';

import 'package:dio/dio.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/data/entity/post_draft.dart';
import 'package:flutter_nga/data/entity/post_options.dart';
import 'package:flutter_nga/data/entity/topic_tag.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/ui/page/publish/publish_options_dialog.dart';
import 'package:flutter_nga/ui/page/publish/publish_page.dart';
import 'package:flutter_nga/ui/page/publish/publish_preview_page.dart';
import 'package:flutter_nga/ui/widget/font_style_widget.dart';
import 'package:flutter_nga/utils/dimen.dart';
import 'package:flutter_nga/utils/route.dart';
import 'package:flutter_nga/utils/text_undo_service.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/preferences.dart';
import '../../../test_utils/widget_test_helpers.dart';

class _FakePublishRepository implements TopicRepository {
  _FakePublishRepository({
    this.onPrepare,
    this.onReply,
    this.onModify,
    this.onCreateTopic,
    this.onUpload,
    this.tags = const [],
  });

  final Future<Map<String, dynamic>> Function()? onUpload;

  final List<TopicTag> tags;

  /// 最近一次提交携带的发帖选项。
  PostOptions? submittedOptions;
  Future<String> Function({
    required String subject,
    required String attachments,
    required String attachmentsCheck,
  })?
  onCreateTopic;

  Future<PostDraft> Function(PostAction action, int? fid, int? tid, int? pid)?
  onPrepare;
  Future<String> Function({
    int? tid,
    int? fid,
    int? pid,
    PostAction action,
    required String subject,
    required String content,
    required bool isAnonymous,
  })?
  onReply;
  Future<String> Function({
    required int tid,
    int? fid,
    int? pid,
    required String subject,
    required String content,
    required bool modifyAppend,
    required bool contentNotModify,
    required bool subjectNotModify,
  })?
  onModify;

  @override
  Future<PostDraft> preparePost({
    required PostAction action,
    int? fid,
    int? tid,
    int? pid,
  }) {
    return onPrepare!(action, fid, tid, pid);
  }

  @override
  Future<String?> getAuthCode(
    int? fid,
    int? tid,
    String action, {
    int? pid,
  }) async => 'auth';

  @override
  Future<Map<String, dynamic>> uploadAttachment(
    int? fid,
    String? authCode,
    String filePath, {
    String? fileName,
    Uint8List? bytes,
    bool? isImage,
  }) => onUpload!();

  @override
  Future<List<TopicTag>> getTopicTagList(int fid) async => tags;

  @override
  Future<String> createTopic(
    int? fid,
    String subject,
    String content,
    bool isAnonymous,
    String attachments,
    String attachmentsCheck, {
    PostOptions options = const PostOptions(),
  }) {
    submittedOptions = options;
    return onCreateTopic!(
      subject: subject,
      attachments: attachments,
      attachmentsCheck: attachmentsCheck,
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
  }) {
    submittedOptions = options;
    return onReply!(
      tid: tid,
      fid: fid,
      pid: pid,
      action: action,
      subject: subject,
      content: content,
      isAnonymous: isAnonymous,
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
  }) {
    submittedOptions = options;
    return onModify!(
      tid: tid,
      fid: fid,
      pid: pid,
      subject: subject,
      content: content,
      modifyAppend: modifyAppend,
      contentNotModify: contentNotModify,
      subjectNotModify: subjectNotModify,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUserRepository extends Fake implements UserRepository {
  @override
  Future<CacheUser?> getDefaultUser() async =>
      CacheUser('1001', 'cid', '测试账号', true);

  @override
  Future<UserInfo> getUserInfoByUid(String? uid) async =>
      const UserInfo(uid: 1001, money: 212453);
}

final class _FakeFileSelector extends FileSelectorPlatform {
  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async => XFile('/nonexistent/logs.zip');
}

void _useFakeFileSelector() {
  final original = FileSelectorPlatform.instance;
  FileSelectorPlatform.instance = _FakeFileSelector();
  addTearDown(() => FileSelectorPlatform.instance = original);
}

const _uploadedZip = {
  'url': 'mon_202612/18/logs.zip',
  'attachments': 'att_zip',
  'attachments_check': 'chk_zip',
  'isImg': 0,
};

Future<ProviderContainer> _openPublishPage(
  WidgetTester tester, {
  int? tid = 1,
  int? fid = 2,
  int? pid,
  PostAction? action,
  String? content,
  TopicRepository? repository,
}) async {
  final container = ProviderContainer(
    overrides: [
      if (repository != null)
        topicRepositoryProvider.overrideWithValue(repository),
      userRepositoryProvider.overrideWithValue(_FakeUserRepository()),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    ToastificationWrapper(
      child: UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeBuilder.buildLightTheme(Colors.brown),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<Object?>(
                    builder: (_) => PublishPage(
                      tid: tid,
                      fid: fid,
                      pid: pid,
                      action: action,
                      content: content,
                    ),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开'));
  await tester.pumpAndSettle();
  expect(find.byType(PublishPage), findsOneWidget);
  return container;
}

Future<void> _tapBack(WidgetTester tester) async {
  await tester.tap(find.byType(BackButton));
  await tester.pumpAndSettle();
}

Finder get _contentField => find.widgetWithText(TextField, '回复内容');

void _setPhoneViewport(
  WidgetTester tester, {
  FakeViewPadding? viewPadding,
  FakeViewPadding? padding,
  FakeViewPadding? viewInsets,
}) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(390, 844);
  if (viewPadding != null) tester.view.viewPadding = viewPadding;
  if (padding != null) tester.view.padding = padding;
  if (viewInsets != null) tester.view.viewInsets = viewInsets;
  addTearDown(tester.view.reset);
}

Iterable<String> _textInputMethods(WidgetTester tester) =>
    tester.testTextInput.log.map((c) => c.method);

void main() {
  testWidgets('未编辑时直接返回', (tester) async {
    await _openPublishPage(tester);

    await _tapBack(tester);

    expect(find.text('放弃编辑？'), findsNothing);
    expect(find.byType(PublishPage), findsNothing);
  });

  testWidgets('带入的引用内容未改动时直接返回', (tester) async {
    await _openPublishPage(tester, content: '[quote]引用[/quote]\n');

    await _tapBack(tester);

    expect(find.text('放弃编辑？'), findsNothing);
    expect(find.byType(PublishPage), findsNothing);
  });

  testWidgets('有输入时返回需确认，可继续编辑或放弃', (tester) async {
    await _openPublishPage(tester, content: '[quote]引用[/quote]\n');
    await tester.enterText(_contentField, '[quote]引用[/quote]\n新的回复');
    await tester.pump();

    await _tapBack(tester);
    expect(find.text('放弃编辑？'), findsOneWidget);

    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('放弃编辑？'), findsNothing);
    expect(find.byType(PublishPage), findsOneWidget);

    await _tapBack(tester);
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.byType(PublishPage), findsNothing);
  });

  testWidgets('只填写标题也需要确认', (tester) async {
    await _openPublishPage(tester);
    await tester.enterText(find.widgetWithText(TextField, '标题(可选)'), '标题');
    await tester.pump();

    await _tapBack(tester);

    expect(find.text('放弃编辑？'), findsOneWidget);
  });

  testWidgets('桌面端宽屏以居中弹窗打开，关闭按钮仍走放弃编辑确认', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.reset();
    });

    final publishRoute = buildRoutes().firstWhere(
      (r) => r.path == Routes.TOPIC_PUBLISH,
    );
    final router = GoRouter(
      initialLocation: '/host',
      routes: [
        GoRoute(
          path: '/host',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () =>
                  context.push('${Routes.TOPIC_PUBLISH}?tid=1&fid=2'),
              child: const Text('发帖入口'),
            ),
          ),
        ),
        publishRoute,
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        child: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 52,
          child: MaterialApp.router(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('发帖入口'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.byType(PublishPage), findsOneWidget);
    expect(find.byTooltip('关闭'), findsOneWidget);

    await tester.enterText(_contentField, '桌面弹窗回复内容');
    await tester.pump();

    // 拖动窗口宽度跨过 600pt 断点，编辑器不重建、草稿不丢失
    tester.view.physicalSize = const Size(500, 800);
    await tester.pumpAndSettle();
    expect(find.byType(PublishPage), findsOneWidget);
    expect(find.text('桌面弹窗回复内容'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('放弃编辑？'), findsOneWidget);

    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.byType(PublishPage), findsNothing);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('Material 匿名按钮确认后开启并切换眼睛图标，关闭时无需确认', (tester) async {
    await _openPublishPage(tester);
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);

    await tester.tap(find.byTooltip('开启匿名'));
    await tester.pumpAndSettle();
    expect(find.textContaining('匿名回复需要 100\u2060\uFFFC'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
    expect(find.text('开启匿名'), findsNothing);

    await tester.tap(find.byTooltip('开启匿名'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.visibility_off), findsOneWidget);
    expect(find.text('开启匿名'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭匿名'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
    expect(find.text('关闭匿名'), findsOneWidget);
    await cleanUpToasts(tester);
  });

  testWidgets('发新主题时匿名确认显示主题费用', (tester) async {
    await _openPublishPage(tester, tid: null);
    await tester.tap(find.byTooltip('开启匿名'));
    await tester.pumpAndSettle();
    expect(find.textContaining('匿名发布主题需要 5000\u2060\uFFFC'), findsOneWidget);
  });

  group('发帖选项', () {
    Future<void> openOptions(WidgetTester tester) async {
      await tester.tap(find.byTooltip('发帖选项'));
      await tester.pumpAndSettle();
    }

    Future<void> tapText(WidgetTester tester, String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    testWidgets('发新主题：版主可见全部选项，确定后随主题提交，取消不生效', (tester) async {
      _setPhoneViewport(tester);
      final repo = _FakePublishRepository(
        onPrepare: (action, fid, tid, pid) async {
          expect(action, PostAction.newTopic);
          return const PostDraft(isModerator: true);
        },
        onCreateTopic: ({
          required subject,
          required attachments,
          required attachmentsCheck,
        }) async => '发贴完毕 ...',
      );
      await _openPublishPage(tester, tid: null, fid: 7, repository: repo);
      await tester.enterText(_contentField, '新主题的正文');

      await openOptions(tester);
      await tapText(tester, '隐藏内容');
      await tapText(tester, '取消');

      await openOptions(tester);
      await tapText(tester, '只有作者和版主可回复');
      await tapText(tester, '每个用户只能回复一次');
      await tapText(tester, '回复自动匿名');
      await tapText(tester, '确定');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();

      final options = repo.submittedOptions!;
      expect(options.hidden, isNull);
      expect(options.selfReply, isTrue);
      expect(options.replyOnce, isTrue);
      expect(options.replyAnonymous, isTrue);
      await cleanUpToasts(tester);
    });

    testWidgets('非版主不显示版主选项，权限查询失败时可重试且不影响其他选项', (tester) async {
      _setPhoneViewport(tester);
      var attempts = 0;
      final repo = _FakePublishRepository(
        onPrepare: (action, fid, tid, pid) async {
          if (attempts++ == 0) throw const FormatException('失败');
          return const PostDraft();
        },
      );
      await _openPublishPage(tester, tid: null, fid: 7, repository: repo);
      await openOptions(tester);
      expect(find.text('版主选项加载失败'), findsOneWidget);
      expect(find.text('只有作者和版主可回复'), findsOneWidget);
      await tapText(tester, '重试');
      expect(find.text('版主选项加载失败'), findsNothing);
      expect(find.text('回复自动匿名'), findsNothing);
      expect(attempts, 2);
    });

    testWidgets('回帖：回答主题指定的问题，附在正文末尾提交', (tester) async {
      _setPhoneViewport(tester);
      String? submitted;
      final repo = _FakePublishRepository(
        onPrepare: (action, fid, tid, pid) async =>
            const PostDraft(content: '不应写进正文', questions: ['最喜欢的职业', '最喜欢的种族']),
        onReply:
            ({
              tid,
              fid,
              pid,
              action = PostAction.reply,
              required subject,
              required content,
              required isAnonymous,
            }) async {
              submitted = content;
              return '发贴完毕 ...';
            },
      );
      await _openPublishPage(tester, tid: 100, fid: 7, repository: repo);
      await tester.enterText(_contentField, '来回答了');

      await openOptions(tester);
      expect(find.text('只有作者和版主可回复'), findsNothing);
      await tester.enterText(
        find
            .descendant(
              of: find.byType(PublishOptionsDialog),
              matching: find.byType(TextField),
            )
            .first,
        '法师',
      );
      await tapText(tester, '确定');
      // 再次打开时保留已填内容。
      await openOptions(tester);
      expect(find.text('法师'), findsOneWidget);
      await tapText(tester, '取消');

      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(
        submitted,
        '来回答了\n[template=chartqa]\n'
        '[question]最喜欢的职业[/question]\n[answer]法师[/answer]\n\n'
        '[question]最喜欢的种族[/question]\n[answer][/answer]\n\n'
        '[/template]',
      );
      await cleanUpToasts(tester);
    });

    testWidgets('窄屏下较长的问题换行显示完整', (tester) async {
      _setPhoneViewport(tester);
      final question = '请说明你选择这个职业的原因' * 5;
      await _openPublishPage(
        tester,
        tid: 100,
        fid: 7,
        repository: _FakePublishRepository(
          onPrepare: (action, fid, tid, pid) async =>
              PostDraft(questions: ['短', question]),
        ),
      );
      await openOptions(tester);
      expect(
        tester.getSize(find.text(question)).height,
        greaterThan(tester.getSize(find.text('短')).height * 2),
      );
    });

    testWidgets('编辑已隐藏的帖子：显示当前状态，只改隐藏状态也能提交', (tester) async {
      _setPhoneViewport(tester);
      final repo = _FakePublishRepository(
        onPrepare: (action, fid, tid, pid) async =>
            const PostDraft(fid: 7, content: '短', hidden: true),
        onModify: ({
          required tid,
          fid,
          pid,
          required subject,
          required content,
          required modifyAppend,
          required contentNotModify,
          required subjectNotModify,
        }) async => '修改完毕 ...',
      );
      await _openPublishPage(
        tester,
        tid: 100,
        fid: 7,
        pid: 888,
        action: PostAction.modify,
        repository: repo,
      );
      await openOptions(tester);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
      await tapText(tester, '隐藏内容');
      await tapText(tester, '确定');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(repo.submittedOptions?.hidden, isFalse);
      await cleanUpToasts(tester);
    });

    testWidgets('只改了选项时返回也需要确认', (tester) async {
      _setPhoneViewport(tester);
      await _openPublishPage(
        tester,
        repository: _FakePublishRepository(
          onPrepare: (action, fid, tid, pid) async => const PostDraft(),
        ),
      );
      await openOptions(tester);
      await tapText(tester, '隐藏内容');
      await tapText(tester, '确定');
      await _tapBack(tester);
      expect(find.text('放弃编辑？'), findsOneWidget);
    });
  });

  testWidgets('确认开启匿名后提交携带匿名参数', (tester) async {
    bool? submittedAnonymous;
    final repo = _FakePublishRepository(
      onReply:
          ({
            tid,
            fid,
            pid,
            action = PostAction.reply,
            required subject,
            required content,
            required isAnonymous,
          }) async {
            submittedAnonymous = isAnonymous;
            return '发贴完毕 ...';
          },
    );
    await _openPublishPage(tester, tid: 100, fid: 7, repository: repo);
    await tester.enterText(_contentField, '匿名回复正文测试');
    await tester.tap(find.byTooltip('开启匿名'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(submittedAnonymous, isTrue);
    await cleanUpToasts(tester);
  });

  testWidgets('Material 发帖底栏与面板只保留一份底部安全区', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 24);
    tester.view.padding = tester.view.viewPadding;
    addTearDown(tester.view.reset);
    await _openPublishPage(tester);

    final bar = find.byKey(const ValueKey('publish_material_toolbar'));
    expect(find.byType(BottomAppBar), findsNothing);
    expect(tester.getSize(bar).height, kToolbarHeight + 24);

    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).height, kToolbarHeight);
    expect(tester.getBottomLeft(bar).dy, 844 - Dimen.bottomPanelHeight - 24);

    tester.view.padding = const FakeViewPadding(top: 32);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).height, kToolbarHeight);
    expect(tester.getBottomLeft(bar).dy, 844 - 300);
  });

  testWidgets('移动端 Material 发送按钮位于底部操作栏右侧，不遮挡工具按钮且窄屏无溢出', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await _openPublishPage(tester);

    for (final size in const [Size(390, 844), Size(320, 640)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsNothing);
      final sendRect = tester.getRect(find.byTooltip('发送'));
      final attachRect = tester.getRect(find.byTooltip('附件'));
      expect(sendRect.left, greaterThanOrEqualTo(attachRect.right));
      expect((sendRect.center.dy - attachRect.center.dy).abs(), lessThan(4));

      for (final tooltip in const ['开启匿名', '表情', '格式', '附件', '开启 Markdown']) {
        final toolRect = tester.getRect(find.byTooltip(tooltip));
        expect(
          sendRect.overlaps(toolRect),
          isFalse,
          reason: '发送按钮不应遮挡底部「$tooltip」按钮',
        );
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('引用模式从服务端预取真实换行内容，提交不带 <br/> 且传递 pid 与 action=quote', (
    tester,
  ) async {
    String? submittedContent;
    int? submittedPid;
    PostAction? submittedAction;

    final repo = _FakePublishRepository(
      onPrepare: (action, fid, tid, pid) async {
        expect(action, PostAction.quote);
        expect(tid, 100);
        expect(pid, 888);
        return const PostDraft(
          fid: -7,
          auth: 'quote_auth',
          content: '[quote]第一行\n第二行[/quote]\n',
        );
      },
      onReply:
          ({
            tid,
            fid,
            pid,
            action = PostAction.reply,
            required subject,
            required content,
            required isAnonymous,
          }) async {
            submittedContent = content;
            submittedPid = pid;
            submittedAction = action;
            return '发贴完毕 ...';
          },
    );

    await _openPublishPage(
      tester,
      tid: 100,
      fid: -7,
      pid: 888,
      action: PostAction.quote,
      repository: repo,
    );

    expect(find.text('引用回复'), findsOneWidget);
    final field = tester.widget<TextField>(_contentField);
    expect(field.controller?.text, '[quote]第一行\n第二行[/quote]\n');
    expect(field.controller?.text, isNot(contains('<br/>')));

    await tester.enterText(_contentField, '[quote]第一行\n第二行[/quote]\n同意楼主观点');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(submittedAction, PostAction.quote);
    expect(submittedPid, 888);
    expect(submittedContent, '[quote]第一行\n第二行[/quote]\n同意楼主观点');
    expect(find.byType(PublishPage), findsNothing);
    await cleanUpToasts(tester);
  });

  testWidgets('编辑模式回填标题与正文、隐藏匿名、未改动直接返回，修改后走 modifyPost', (tester) async {
    bool? capturedSubjectNotModify;
    bool? capturedContentNotModify;
    String? capturedContent;

    final repo = _FakePublishRepository(
      onPrepare: (action, fid, tid, pid) async {
        expect(action, PostAction.modify);
        return const PostDraft(
          fid: 7,
          subject: '原有标题',
          content: '原正文内容',
          auth: 'modify_auth',
        );
      },
      onModify:
          ({
            required tid,
            fid,
            pid,
            required subject,
            required content,
            required modifyAppend,
            required contentNotModify,
            required subjectNotModify,
          }) async {
            capturedSubjectNotModify = subjectNotModify;
            capturedContentNotModify = contentNotModify;
            capturedContent = content;
            return '修改完毕 ...';
          },
    );

    final container = await _openPublishPage(
      tester,
      tid: 100,
      fid: 7,
      pid: 888,
      action: PostAction.modify,
      repository: repo,
    );
    final editSub = container.listen(
      topicReplyEditedTickProvider(100),
      (_, _) {},
    );
    final pubSub = container.listen(
      topicReplyPublishedTickProvider(100),
      (_, _) {},
    );
    addTearDown(() {
      editSub.close();
      pubSub.close();
    });

    expect(find.text('编辑'), findsOneWidget);
    expect(find.byTooltip('开启匿名'), findsNothing);
    expect(find.byTooltip('选择标签'), findsNothing);
    expect(find.text('原有标题'), findsOneWidget);
    expect(find.text('原正文内容'), findsOneWidget);

    // 自带标题且未做任何修改时返回不弹放弃编辑确认框
    await _tapBack(tester);
    expect(find.text('放弃编辑？'), findsNothing);
    expect(find.byType(PublishPage), findsNothing);

    // 重新进入并修改为 3 个中文字符（6 GBK bytes）提交
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(_contentField, '谢谢楼');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(capturedContent, '谢谢楼');
    expect(capturedSubjectNotModify, isTrue);
    expect(capturedContentNotModify, isFalse);
    expect(container.read(topicReplyEditedTickProvider(100)), 1);
    expect(container.read(topicReplyPublishedTickProvider(100)), 0);
    expect(find.byType(PublishPage), findsNothing);
    await cleanUpToasts(tester);
  });

  testWidgets('超时追加编辑展示提示、不预填原正文、小屏键盘弹出无溢出且提交携带 modifyAppend=true', (
    tester,
  ) async {
    bool? capturedModifyAppend;
    String? capturedContent;
    final repo = _FakePublishRepository(
      onPrepare: (action, fid, tid, pid) async => const PostDraft(
        fid: 7,
        subject: '原有标题',
        content: '服务端顺带返回的原帖正文',
        modifyAppend: true,
      ),
      onModify:
          ({
            required tid,
            fid,
            pid,
            required subject,
            required content,
            required modifyAppend,
            required contentNotModify,
            required subjectNotModify,
          }) async {
            capturedModifyAppend = modifyAppend;
            capturedContent = content;
            return '修改完毕 ...';
          },
    );

    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    tester.view.viewPadding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);

    await _openPublishPage(
      tester,
      tid: 100,
      fid: 7,
      pid: 888,
      action: PostAction.modify,
      repository: repo,
    );

    final appendField = find.widgetWithText(TextField, '输入要追加至原帖末尾的内容');
    expect(find.textContaining('超过修改时限'), findsOneWidget);
    final field = tester.widget<TextField>(appendField);
    expect(field.controller?.text, isEmpty);

    // 模拟小屏弹出 300px 键盘：提示条自动收起，正文输入框保留可见高度且无溢出
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.textContaining('超过修改时限'), findsNothing);
    expect(tester.getSize(appendField).height, greaterThan(0));
    expect(tester.takeException(), isNull);

    // 收起键盘后展开底部格式面板：提示条同样收起，保留正文可见高度且无溢出
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 48);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(find.textContaining('超过修改时限'), findsNothing);
    expect(tester.getSize(appendField).height, greaterThan(0));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();

    await tester.enterText(appendField, '补充说明内容');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(capturedModifyAppend, isTrue);
    expect(capturedContent, '补充说明内容');
    expect(find.byType(PublishPage), findsNothing);
    await cleanUpToasts(tester);
  });

  testWidgets('预取失败显示错误与重试按钮，重试成功后正常编辑', (tester) async {
    var attempts = 0;
    final repo = _FakePublishRepository(
      onPrepare: (action, fid, tid, pid) async {
        attempts++;
        if (attempts == 1) {
          throw DioException(
            requestOptions: RequestOptions(path: 'post.php'),
            error: '帖子已锁定',
          );
        }
        return const PostDraft(fid: 7, content: '恢复后的正文');
      },
    );

    await _openPublishPage(
      tester,
      tid: 100,
      fid: 7,
      pid: 888,
      action: PostAction.modify,
      repository: repo,
    );

    expect(find.text('帖子已锁定'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('恢复后的正文'), findsOneWidget);
    await cleanUpToasts(tester);
  });

  testWidgets('仅含 Emoji 的正文按转实体后的 GBK 长度校验并正常提交', (tester) async {
    String? capturedContent;
    final repo = _FakePublishRepository(
      onReply:
          ({
            tid,
            fid,
            pid,
            action = PostAction.reply,
            required subject,
            required content,
            required isAnonymous,
          }) async {
            capturedContent = content;
            return '发贴完毕 ...';
          },
    );

    await _openPublishPage(tester, tid: 100, fid: 7, repository: repo);
    await tester.enterText(_contentField, '😀');
    await tester.pump();
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(capturedContent, '😀');
    expect(find.byType(PublishPage), findsNothing);
    await cleanUpToasts(tester);
  });

  testWidgets('选择的主题分类随标题一起提交，移除的分类不提交', (tester) async {
    _setPhoneViewport(tester);
    String? submitted;
    await _openPublishPage(
      tester,
      tid: null,
      repository: _FakePublishRepository(
        tags: const [(id: 0, content: '[求助]'), (id: 1, content: '[讨论]')],
        onCreateTopic:
            ({
              required subject,
              required attachments,
              required attachmentsCheck,
            }) async {
              submitted = subject;
              return '发贴完毕 ...';
            },
      ),
    );

    for (final tag in ['[求助]', '[讨论]']) {
      await tester.tap(find.byTooltip('选择标签'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ActionChip, tag));
      await tester.pumpAndSettle();
    }
    tester.widget<InputChip>(find.byType(InputChip).last).onDeleted!();
    await tester.enterText(find.widgetWithText(TextField, '标题(可选)'), '我的标题');
    await tester.enterText(_contentField, '正文内容测试');
    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();

    expect(submitted, '[求助] 我的标题');
    await cleanUpToasts(tester);
  });

  testWidgets('附件上传中收起面板不丢结果，上传完成前不能发送', (tester) async {
    _setPhoneViewport(tester);
    _useFakeFileSelector();
    final upload = Completer<Map<String, dynamic>>();
    final submissions = <(String, String)>[];
    await _openPublishPage(
      tester,
      tid: null,
      repository: _FakePublishRepository(
        onUpload: () => upload.future,
        onCreateTopic:
            ({
              required subject,
              required attachments,
              required attachmentsCheck,
            }) async {
              submissions.add((attachments, attachmentsCheck));
              return '发贴完毕 ...';
            },
      ),
    );
    await tester.enterText(_contentField, '正文内容测试');
    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文件'));
    await tester.pump();
    expect(find.text('logs.zip'), findsOneWidget);

    // 切到其他面板，附件面板被移除。
    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(find.text('logs.zip'), findsNothing);

    await tester.tap(find.byTooltip('发送'));
    await settleFrames(tester, frames: 3);
    expect(find.text('附件上传中，请稍候再发送'), findsOneWidget);
    expect(submissions, isEmpty);

    upload.complete(_uploadedZip);
    await tester.pumpAndSettle();

    // 重新打开面板后仍可插入正文。
    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('logs.zip'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('[attach]./mon_202612/18/logs.zip[/attach]'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('发送'));
    await tester.pumpAndSettle();
    expect(submissions, [('%09att_zip', '%09chk_zip')]);
    await cleanUpToasts(tester);
  });

  testWidgets('宽屏关闭附件对话框后上传失败仍有提示，并可重新上传', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1000, 800);
    addTearDown(tester.view.reset);
    _useFakeFileSelector();
    final uploads = <Completer<Map<String, dynamic>>>[];
    await _openPublishPage(
      tester,
      tid: null,
      repository: _FakePublishRepository(
        onUpload: () {
          uploads.add(Completer());
          return uploads.last.future;
        },
      ),
    );

    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('文件'));
    await tester.pump();
    await tester.tap(find.byTooltip('关闭'));
    // 上传转圈动画不会停，不能用 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    uploads.single.completeError('附件上传失败');
    await settleFrames(tester, frames: 3);
    expect(find.text('附件上传失败'), findsOneWidget);

    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    expect(find.text('logs.zip'), findsNothing);
    await tester.tap(find.text('文件'));
    await tester.pump();
    uploads.last.complete(_uploadedZip);
    await tester.pumpAndSettle();
    expect(find.text('logs.zip'), findsOneWidget);
    await cleanUpToasts(tester);
  });

  testWidgets('同一帧连续点击两次发送不会重复提交', (tester) async {
    var submitCalls = 0;
    final completer = Completer<String>();
    final repo = _FakePublishRepository(
      onReply:
          ({
            tid,
            fid,
            pid,
            action = PostAction.reply,
            required subject,
            required content,
            required isAnonymous,
          }) {
            submitCalls++;
            return completer.future;
          },
    );

    await _openPublishPage(tester, tid: 100, fid: 7, repository: repo);
    await tester.enterText(_contentField, '防重复提交正文测试');
    await tester.pump();

    final sendButton = find.byTooltip('发送');
    await tester.tap(sendButton);
    await tester.tap(sendButton);
    await tester.pump();

    expect(submitCalls, 1);

    completer.complete('发贴完毕 ...');
    await tester.pumpAndSettle();
    expect(find.byType(PublishPage), findsNothing);
    await cleanUpToasts(tester);
  });

  testWidgets('主楼显式回复（action=reply, pid=null）预取服务端定向回复头', (tester) async {
    var prepared = false;
    final repo = _FakePublishRepository(
      onPrepare: (action, fid, tid, pid) async {
        prepared = true;
        expect(action, PostAction.reply);
        expect(tid, 100);
        expect(pid, isNull);
        return const PostDraft(
          fid: 7,
          content:
              '[b]Reply to [tid=100]Topic[/tid] Post by [uid=1]楼主[/uid][/b]\n',
        );
      },
    );

    await _openPublishPage(
      tester,
      tid: 100,
      fid: 7,
      action: PostAction.reply,
      repository: repo,
    );

    expect(prepared, isTrue);
    final field = tester.widget<TextField>(_contentField);
    expect(field.controller?.text, contains('[tid=100]Topic[/tid]'));
    await cleanUpToasts(tester);
  });

  testWidgets('发帖页插入格式标签后可通过撤销/重做桥接恢复', (tester) async {
    _setPhoneViewport(tester);

    await _openPublishPage(tester);
    await tester.tap(_contentField);
    await tester.pump(const Duration(milliseconds: 600));

    await tester.enterText(_contentField, '测试正文');
    await tester.pump(const Duration(milliseconds: 600));

    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('加粗'));
    await tester.pump(const Duration(milliseconds: 600));

    final field = tester.widget<TextField>(_contentField);
    expect(field.controller?.text, '测试正文[b][/b]');

    // 重新聚焦正文框后触发撤销与重做
    await tester.tap(_contentField);
    await tester.pump();
    TextUndoService.dispatchToPrimaryFocus(UndoDirection.undo);
    await tester.pump();
    expect(field.controller?.text, '测试正文');

    TextUndoService.dispatchToPrimaryFocus(UndoDirection.redo);
    await tester.pump();
    expect(field.controller?.text, '测试正文[b][/b]');
  });

  group('Markdown 与预览', () {
    Future<bool?> savedPreference() async => (await AppPreferences.instance())
        .getBool(PrefsKeys.publishMarkdownEnabled);

    testWidgets('默认关闭，按原文提交；开启后转换为 BBCode 并记住选择', (tester) async {
      setUpTestPreferences();
      final submitted = <String>[];
      final repository = _FakePublishRepository(
        onReply:
            ({
              tid,
              fid,
              pid,
              action = PostAction.reply,
              required subject,
              required content,
              required isAnonymous,
            }) async {
              submitted.add(content);
              return '发送成功';
            },
      );
      await _openPublishPage(tester, repository: repository);
      await tester.enterText(_contentField, '**甲乙丙**');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle(const Duration(seconds: 5));

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('开启 Markdown'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.byTooltip('关闭 Markdown'), findsOneWidget);
      expect(await savedPreference(), isTrue);
      // 原文不足 6 字节，按转换后的内容计算长度。
      await tester.enterText(_contentField, '- a');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle(const Duration(seconds: 5));

      expect(submitted, ['**甲乙丙**', '[list]\n[*]a\n[/list]']);
    });

    testWidgets('打开页面时读取上次的选择', (tester) async {
      setUpTestPreferences(current: {PrefsKeys.publishMarkdownEnabled: true});
      await _openPublishPage(tester);
      expect(find.byTooltip('关闭 Markdown'), findsOneWidget);
    });

    testWidgets('编辑旧帖时默认关闭，切换不影响记住的选择', (tester) async {
      setUpTestPreferences(current: {PrefsKeys.publishMarkdownEnabled: true});
      final submitted = <String>[];
      final repository = _FakePublishRepository(
        onPrepare: (_, _, _, _) async =>
            const PostDraft(subject: '标题', content: '2 * 3 * 4 原文'),
        onModify:
            ({
              required tid,
              fid,
              pid,
              required subject,
              required content,
              required modifyAppend,
              required contentNotModify,
              required subjectNotModify,
            }) async {
              submitted.add(content);
              return '修改成功';
            },
      );
      await _openPublishPage(
        tester,
        pid: 3,
        action: PostAction.modify,
        repository: repository,
      );
      expect(find.byTooltip('开启 Markdown'), findsOneWidget);

      await tester.tap(find.byTooltip('开启 Markdown'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tester.tap(find.byTooltip('关闭 Markdown'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(await savedPreference(), isTrue);

      await tester.tap(find.byTooltip('开启 Markdown'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      await tester.enterText(_contentField, '**改过的内容**');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(submitted, ['[b]改过的内容[/b]']);
    });

    testWidgets('预览显示转换后的效果，返回后内容仍在', (tester) async {
      setUpTestPreferences(current: {PrefsKeys.publishMarkdownEnabled: true});
      _setPhoneViewport(tester);
      await _openPublishPage(tester);

      await tester.tap(find.byTooltip('预览'));
      await tester.pumpAndSettle(const Duration(seconds: 5));
      expect(find.byType(PublishPreviewPage), findsNothing);

      const source = '**粗体** a<b>c\n[u]下划线[/u]';
      await tester.enterText(_contentField, source);
      await tester.tap(find.byTooltip('预览'));
      await tester.pumpAndSettle();
      expect(find.byType(PublishPreviewPage), findsOneWidget);
      expect(
        find.textContaining('粗体 a<b>c', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('**', findRichText: true), findsNothing);
      expect(find.textContaining('[u]', findRichText: true), findsNothing);

      await _tapBack(tester);
      expect(find.byType(PublishPreviewPage), findsNothing);
      expect(find.text(source), findsOneWidget);
    });

    testWidgets('宽屏在对话框内预览，关闭 Markdown 时按 BBCode 显示', (tester) async {
      setUpTestPreferences();
      await _openPublishPage(tester);
      await tester.enterText(_contentField, '**原样** [b]粗[/b]');
      await tester.tap(find.byTooltip('预览'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(PublishPreview),
          matching: find.textContaining('**原样** 粗', findRichText: true),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(PublishPreview), findsNothing);
      expect(find.byType(PublishPage), findsOneWidget);
    });
  });

  group('格式面板插入 BBCode', () {
    Future<TextEditingController> openFormatPanel(
      WidgetTester tester, {
      required String text,
      TextSelection? selection,
    }) async {
      _setPhoneViewport(tester);
      await _openPublishPage(tester);
      final controller = tester.widget<TextField>(_contentField).controller!;
      controller.value = TextEditingValue(
        text: text,
        selection: selection ?? TextSelection.collapsed(offset: text.length),
      );
      await tester.tap(find.byTooltip('格式'));
      await tester.pumpAndSettle();
      return controller;
    }

    Future<void> tapAction(WidgetTester tester, String label) async {
      final finder = find.text(label);
      await tester.scrollUntilVisible(
        finder,
        80,
        scrollable: find.descendant(
          of: find.byType(FontStyleWidget),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('链接表单带入选中文字，并用结果替换选区', (tester) async {
      final controller = await openFormatPanel(
        tester,
        text: '请看官网哦',
        selection: const TextSelection(baseOffset: 2, extentOffset: 4),
      );
      await tapAction(tester, '链接');

      await tester.tap(find.text('插入'));
      await tester.pumpAndSettle();
      expect(find.text('请输入链接地址'), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, '链接地址'),
        'https://nga.cn',
      );
      await tester.tap(find.text('插入'));
      await tester.pumpAndSettle();
      expect(controller.text, '请看[url=https://nga.cn]官网[/url]哦');
    });

    testWidgets('表单没有用到选中文字时，插在选区之后而不覆盖', (tester) async {
      final controller = await openFormatPanel(
        tester,
        text: '投一次吧',
        selection: const TextSelection(baseOffset: 0, extentOffset: 3),
      );
      await tapAction(tester, '骰子');
      await tester.enterText(find.widgetWithText(TextField, '骰子'), 'd100');
      await tester.tap(find.text('插入'));
      await tester.pumpAndSettle();
      expect(controller.text, '投一次[dice]d100[/dice]吧');
    });

    testWidgets('用结果替换选区时保留首尾的空格和换行', (tester) async {
      final controller = await openFormatPanel(
        tester,
        text: 'see item\nnext',
        selection: const TextSelection(baseOffset: 3, extentOffset: 9),
      );
      await tapAction(tester, '列表');
      await tester.tap(find.text('插入'));
      await tester.pumpAndSettle();
      expect(controller.text, 'see [list]\n[*]item\n[/list]\nnext');
    });

    testWidgets('选中整体缩进的多行文字生成有序列表时保持同级', (tester) async {
      const text = '  甲\n  乙';
      final controller = await openFormatPanel(
        tester,
        text: text,
        selection: const TextSelection(baseOffset: 0, extentOffset: 7),
      );
      await tapAction(tester, '列表');
      await tester.tap(find.text('有序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('插入'));
      await tester.pumpAndSettle();
      expect(controller.text, '  [list=1]\n[*]甲\n[*]乙\n[/list]');
    });

    testWidgets('上标、下标包裹选中文字', (tester) async {
      for (final (label, tag) in [('上标', 'sup'), ('下标', 'sub')]) {
        final controller = await openFormatPanel(
          tester,
          text: 'x2',
          selection: const TextSelection(baseOffset: 1, extentOffset: 2),
        );
        await tapAction(tester, label);
        expect(controller.text, 'x[$tag]2[/$tag]');
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('选中文字与单选项默认值相同时也不覆盖', (tester) async {
      final controller = await openFormatPanel(
        tester,
        text: 'cn',
        selection: const TextSelection(baseOffset: 0, extentOffset: 2),
      );
      await tapAction(tester, '魔兽人物');
      await tester.enterText(find.widgetWithText(TextField, '服务器名'), '死亡之翼');
      await tester.enterText(find.widgetWithText(TextField, '玩家名'), '张三');
      await tester.tap(find.text('插入'));
      await tester.pumpAndSettle();
      expect(controller.text, 'cn[cnarmory 死亡之翼 张三]');
      expect(controller.selection.baseOffset, controller.text.length);
    });

    testWidgets('分隔线独占一行且不覆盖选中文字', (tester) async {
      final controller = await openFormatPanel(
        tester,
        text: '上文下文',
        selection: const TextSelection(baseOffset: 0, extentOffset: 2),
      );
      await tapAction(tester, '分隔线');
      expect(controller.text, '上文\n======\n下文');
      expect(controller.selection.baseOffset, '上文\n======\n'.length);
    });

    testWidgets('折叠填写提要后包裹选中文字，取消时正文不变', (tester) async {
      final controller = await openFormatPanel(
        tester,
        text: '结局',
        selection: const TextSelection(baseOffset: 0, extentOffset: 2),
      );
      await tapAction(tester, '折叠');
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(controller.text, '结局');

      await tapAction(tester, '折叠');
      await tester.enterText(find.widgetWithText(TextField, '提要（可不填）'), '剧透');
      await tester.tap(find.text('插入'));
      await tester.pumpAndSettle();
      expect(controller.text, '[collapse=剧透]结局[/collapse]');
    });

    testWidgets('代码标签紧贴选中内容，不额外换行', (tester) async {
      final controller = await openFormatPanel(
        tester,
        text: 'var a = 1;',
        selection: const TextSelection(baseOffset: 0, extentOffset: 10),
      );
      await tapAction(tester, '代码');
      await tester.tap(find.text('JavaScript'));
      await tester.pumpAndSettle();
      expect(controller.text, '[code=js]var a = 1;[/code]');
    });

    testWidgets('从选项列表选择对齐方式', (tester) async {
      final controller = await openFormatPanel(tester, text: '');
      await tapAction(tester, '对齐');
      await tester.tap(find.text('居中'));
      await tester.pumpAndSettle();
      expect(controller.text, '[align=center][/align]');
      expect(controller.selection.baseOffset, '[align=center]'.length);
    });
  });

  testWidgets('聚焦输入框时再次点击已展开的底部面板按钮会收起面板并重新打开键盘', (tester) async {
    _setPhoneViewport(tester);

    await _openPublishPage(tester);
    await tester.tap(_contentField);
    await tester.pump();

    // 模拟键盘已弹起
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();
    tester.testTextInput.log.clear();

    // 第一次点击格式按钮：关闭键盘并打开面板
    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(find.text('加粗'), findsOneWidget);
    expect(_textInputMethods(tester), contains('TextInput.hide'));

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    tester.testTextInput.log.clear();

    // 再次点击格式按钮：收起面板并自动重新拉起键盘
    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(find.text('加粗'), findsNothing);
    expect(_textInputMethods(tester), contains('TextInput.show'));
    expect(tester.widget<TextField>(_contentField).focusNode?.hasFocus, isTrue);
  });

  testWidgets('未聚焦输入框时再次点击已展开的底部面板按钮会聚焦正文并打开键盘', (tester) async {
    _setPhoneViewport(tester);

    await _openPublishPage(tester);
    tester.testTextInput.log.clear();

    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(find.text('加粗'), findsOneWidget);

    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(find.text('加粗'), findsNothing);
    expect(tester.widget<TextField>(_contentField).focusNode?.hasFocus, isTrue);
    expect(_textInputMethods(tester), contains('TextInput.show'));
  });

  testWidgets('聚焦标题框时再次点击底部面板按钮保持焦点在标题框并打开键盘', (tester) async {
    _setPhoneViewport(tester);

    await _openPublishPage(tester);
    final subjectField = find.widgetWithText(TextField, '标题(可选)');
    await tester.tap(subjectField);
    await tester.pump();

    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    tester.testTextInput.log.clear();

    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(subjectField).focusNode?.hasFocus, isTrue);
    expect(_textInputMethods(tester), contains('TextInput.show'));
  });

  testWidgets('在不同底部面板间切换时不触发打开键盘', (tester) async {
    _setPhoneViewport(tester);

    await _openPublishPage(tester);
    await tester.tap(_contentField);
    await tester.pump();

    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();
    tester.testTextInput.log.clear();

    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    expect(_textInputMethods(tester), isNot(contains('TextInput.show')));
  });

  testWidgets('输入法逐帧弹出和收起经过手势条时，工具栏位置严格同步无二次动画抖动', (tester) async {
    const viewPadding = FakeViewPadding(top: 32, bottom: 24);
    _setPhoneViewport(tester, viewPadding: viewPadding, padding: viewPadding);

    await _openPublishPage(tester);
    final bar = find.byKey(const ValueKey('publish_material_toolbar'));
    expect(find.byType(BottomAppBar), findsNothing);

    for (final inset in const <double>[0, 12, 24, 150, 300, 150, 24, 12, 0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: inset);
      tester.view.padding = FakeViewPadding(
        top: 32,
        bottom: inset >= 24 ? 0 : 24 - inset,
      );
      await tester.pump();

      final expectedBottomSpace = inset > 24 ? inset : 24.0;
      expect(
        tester.getTopLeft(bar).dy,
        844 - kToolbarHeight - expectedBottomSpace,
        reason: 'viewInsets=$inset 时工具栏顶边应严格紧贴安全区/键盘上沿',
      );
    }
  });

  testWidgets('键盘与底部面板互切时不叠加高度，切回键盘前保高不下坠', (tester) async {
    _setPhoneViewport(
      tester,
      viewPadding: const FakeViewPadding(top: 32, bottom: 24),
      padding: const FakeViewPadding(top: 32),
      viewInsets: const FakeViewPadding(bottom: 300),
    );

    await _openPublishPage(tester);
    await tester.tap(_contentField);
    await tester.pump();
    final bar = find.byKey(const ValueKey('publish_material_toolbar'));
    expect(find.byType(BottomAppBar), findsNothing);
    expect(tester.getBottomLeft(bar).dy, 844 - 300);

    // 键盘打开状态点击格式按钮：不叠加键盘与面板高度（仍保持 300）
    await tester.tap(find.byTooltip('格式'));
    await tester.pump();
    expect(tester.getBottomLeft(bar).dy, 844 - 300);

    // 键盘完全收起后稳稳停在面板高度（240 + 24）
    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 24);
    await tester.pumpAndSettle();
    const panelTotalHeight = Dimen.bottomPanelHeight + 24;
    expect(tester.getBottomLeft(bar).dy, 844 - panelTotalHeight);

    // 再次点击格式按钮切回键盘：键盘未弹出前保住面板高度，不下坠到 0
    await tester.tap(find.byTooltip('格式'));
    await tester.pump();
    expect(tester.getBottomLeft(bar).dy, 844 - panelTotalHeight);

    // 键盘升至 300 接管后无缝跟随键盘高度
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    tester.view.padding = const FakeViewPadding(top: 32);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(bar).dy, 844 - 300);
  });

  testWidgets('Material 发帖工具栏选中按钮带 secondaryContainer 底色，底部面板支持 Edge-to-Edge', (
    tester,
  ) async {
    const viewPadding = FakeViewPadding(top: 32, bottom: 24);
    _setPhoneViewport(tester, viewPadding: viewPadding, padding: viewPadding);

    await _openPublishPage(tester);
    await tester.tap(find.byTooltip('格式'));
    await tester.pumpAndSettle();

    final formatButtonFinder = find.ancestor(
      of: find.byIcon(Icons.text_fields),
      matching: find.byType(IconButton),
    );
    final formatButton = tester.widget<IconButton>(formatButtonFinder);
    final colorScheme = Theme.of(tester.element(formatButtonFinder))
        .colorScheme;
    expect(formatButton.isSelected, isTrue);
    expect(
      formatButton.style?.backgroundColor?.resolve({WidgetState.selected}),
      colorScheme.secondaryContainer,
    );
    expect(
      formatButton.style?.foregroundColor?.resolve({WidgetState.selected}),
      colorScheme.onSecondaryContainer,
    );

    // 格式面板 GridView 延伸到屏幕物理底边，通过自身 padding.bottom 留出底部安全区
    final formatGridFinder = find.byType(GridView);
    expect(tester.getBottomLeft(formatGridFinder).dy, 844);
    final formatGrid = tester.widget<GridView>(formatGridFinder);
    expect(formatGrid.padding, const EdgeInsets.only(bottom: 24));

    // 切换到附件面板同样保持 Edge-to-Edge，并在基础 8dp 内边距上累加底部安全区
    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    final attachGridFinder = find.byType(GridView);
    expect(tester.getBottomLeft(attachGridFinder).dy, 844);
    final attachGrid = tester.widget<GridView>(attachGridFinder);
    expect(attachGrid.padding, const EdgeInsets.fromLTRB(8, 8, 8, 32));
  });

  testWidgets('Material 桌面低高度弹窗中预取失败错误态可滚动且无溢出，支持点击重试', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(800, 320);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.reset();
    });

    var prepareCalls = 0;
    final repo = _FakePublishRepository(
      onPrepare: (action, fid, tid, pid) async {
        prepareCalls++;
        if (prepareCalls == 1) {
          throw Exception('帖子已锁定：当前讨论主题因历史归档限制暂不支持新增回复，请返回查看其他主题');
        }
        return const PostDraft(subject: '', content: '');
      },
    );

    final publishRoute = buildRoutes().firstWhere(
      (r) => r.path == Routes.TOPIC_PUBLISH,
    );
    final router = GoRouter(
      initialLocation: '/host',
      routes: [
        GoRoute(
          path: '/host',
          builder: (context, _) => Scaffold(
            body: TextButton(
              onPressed: () => context.push(
                '${Routes.TOPIC_PUBLISH}?tid=1&fid=2&pid=9&action=quote',
              ),
              child: const Text('发帖入口'),
            ),
          ),
        ),
        publishRoute,
      ],
    );
    addTearDown(router.dispose);

    final materialTheme = ThemeBuilder.applyDesignStyle(
      ThemeBuilder.buildLightTheme(Colors.brown),
      isAppleStyle: false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
        child: AppDesignStyleScope(
          style: AppDesignStyle.material,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp.router(theme: materialTheme, routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('发帖入口'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.textContaining('帖子已锁定'), findsOneWidget);
    expect(prepareCalls, 1);

    final retryFinder = find.text('重试');
    await tester.ensureVisible(retryFinder);
    await tester.pumpAndSettle();
    await tester.tap(retryFinder);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(prepareCalls, 2);
    expect(_contentField, findsOneWidget);
  });
}
