import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoActionSheet;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';
import 'package:flutter_nga/ui/page/favourite_topic_list/favourite_topic_list_page.dart';
import 'package:flutter_nga/ui/widget/m3_dialog.dart';
import 'package:flutter_nga/ui/widget/topic_list_item_widget.dart';
import 'package:flutter_nga/utils/app_snack_bar.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/widget_test_helpers.dart';

Topic _topic(int tid, {int page = 1, int? pid}) => Topic(
  tid: tid,
  fid: 10,
  author: '作者',
  subject: '收藏$tid',
  lastPost: 0,
  replies: 0,
  type: 0,
  page: page,
  reply: pid == null ? null : TopicReply(tid, pid, 1, 0, 0, '', '回复$pid'),
);

TopicListData _data(List<Topic> topics, {int rows = 3}) => TopicListData(
  forum: const ForumInfo(),
  rows: rows,
  topicList: {for (final (i, t) in topics.indexed) '$i': t},
  currentRows: topics.length,
  topicRows: 35,
  rRows: 35,
);

const _folderId = 11;
const _otherFolderId = 22;
const _defaultFolder = FavouriteFolder(
  id: _folderId,
  name: '默认夹',
  isDefault: true,
);
const _otherFolder = FavouriteFolder(id: _otherFolderId, name: '攻略');

final _listProvider = favouriteTopicListProvider(_folderId);

class _FakeRepository implements TopicRepository {
  List<FavouriteFolder> folders = const [_defaultFolder];
  Object? folderError;
  int folderRequests = 0;
  final otherFolderTopics = <Topic>[_topic(7)];

  final adds = <String>[];
  final deletes = <String>[];
  final pages = <int, List<Topic>>{
    1: [_topic(1), _topic(2), _topic(3)],
  };
  bool failDelete = false;
  Completer<void>? deleteGate;
  final events = <String>[];

  int rows = 3;

  @override
  Future<List<FavouriteFolder>> getFavouriteFolders() async {
    folderRequests++;
    final error = folderError;
    if (error != null) throw error;
    return folders;
  }

  @override
  Future<TopicListData> getFavouriteTopicList(int folderId, int page) async {
    if (folderId == _otherFolderId) {
      events.add('other list $page');
      return _data(otherFolderTopics, rows: otherFolderTopics.length);
    }
    events.add('list $page');
    return _data(pages[page] ?? const [], rows: rows);
  }

  @override
  Future<String?> addFavouriteTopic(int tid, int folderId, {int? pid}) async {
    adds.add('${pid == null ? tid : '${tid}_$pid'}@$folderId');
    if (folderId == FavouriteFolder.createNewId) {
      folders = [const FavouriteFolder(id: 33, name: '自动命名'), ...folders];
    }
    return '操作成功';
  }

  @override
  Future<String?> deleteFavouriteTopic(
    int tid,
    int folderId, {
    int? pid,
  }) async {
    events.add('delete start $tid');
    await deleteGate?.future;
    if (failDelete) throw Exception('删除失败');
    deletes.add('${pid == null ? tid : '${tid}_$pid'}@$folderId');
    events.add('delete done $tid');
    return '操作成功';
  }

  @override
  Future<void> renameFavouriteFolder(
    FavouriteFolder folder,
    String name,
  ) async {
    events.add('rename ${folder.id} $name');
    _replaceFolder(folder.copyWith(name: name));
  }

  void _replaceFolder(FavouriteFolder folder) {
    folders = [for (final f in folders) f.id == folder.id ? folder : f];
  }

  @override
  Future<void> setDefaultFavouriteFolder(FavouriteFolder folder) async {
    events.add('default ${folder.id}');
    folders = [
      for (final f in folders) f.copyWith(isDefault: f.id == folder.id),
    ];
  }

  @override
  Future<void> setFavouriteFolderPublic(
    FavouriteFolder folder, {
    required bool isPublic,
  }) async {
    events.add('public ${folder.id} $isPublic');
    _replaceFolder(
      FavouriteFolder(
        id: folder.id,
        name: folder.name,
        isDefault: folder.isDefault,
        isPublic: isPublic,
      ),
    );
  }

  @override
  Future<void> deleteFavouriteFolder(int folderId) async {
    events.add('delete folder $folderId');
    folders = [...folders.where((f) => f.id != folderId)];
  }

  @override
  Future<Set<int>> getHistoryTopicIds() async => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<int?> _tids(ProviderContainer c) =>
    c.read(_listProvider).list.map((t) => t.tid).toList();

void main() {
  group('FavouriteTopicListNotifier', () {
    late _FakeRepository repository;
    late ProviderContainer container;
    late ProviderSubscription<FavouriteTopicListState> subscription;
    late FavouriteTopicListNotifier notifier;

    setUp(() async {
      repository = _FakeRepository();
      container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repository)],
      );
      subscription = container.listen(_listProvider, (_, _) {});
      notifier = container.read(_listProvider.notifier);
      await notifier.refresh();
    });
    tearDown(() {
      subscription.close();
      container.dispose();
    });

    test('undo puts the topic back at its position without a request', () {
      notifier.removeLocally(_topic(2));
      expect(_tids(container), [1, 3]);
      notifier.undoDeletion(_topic(2));
      expect(_tids(container), [1, 2, 3]);
      expect(repository.deletes, isEmpty);
    });

    test('commit sends the delete with the folder id once', () async {
      notifier.removeLocally(_topic(2, page: 1));
      await notifier.commitDeletion(_topic(2));
      await notifier.commitDeletion(_topic(2));
      expect(repository.deletes, ['2@11']);
      expect(_tids(container), [1, 3]);
    });

    test('failed commit restores the topic and rethrows', () async {
      repository.failDelete = true;
      notifier.removeLocally(_topic(1));
      await expectLater(notifier.commitDeletion(_topic(1)), throwsException);
      expect(_tids(container), [1, 2, 3]);
    });

    test('refresh flushes pending deletions first', () async {
      notifier.removeLocally(_topic(3));
      repository.pages[1] = [_topic(1), _topic(2)];
      await notifier.refresh();
      expect(repository.deletes, ['3@11']);
      expect(_tids(container), [1, 2]);
    });

    test('refresh waits for a deletion already in flight', () async {
      repository.deleteGate = Completer<void>();
      notifier.removeLocally(_topic(2));
      final commit = notifier.commitDeletion(_topic(2));
      repository.pages[1] = [_topic(1), _topic(3)];
      repository.events.clear();

      final refresh = notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(repository.events, isNot(contains('list 1')));

      repository.deleteGate!.complete();
      await commit;
      await refresh;
      expect(repository.events, ['delete done 2', 'list 1']);
      expect(_tids(container), [1, 3]);
    });

    test('a favourited reply is told apart from its topic', () async {
      repository.pages[1] = [_topic(1, pid: 88), _topic(1), _topic(2)];
      await notifier.refresh();
      final [reply, topic, _] = container.read(_listProvider).list;

      notifier.removeLocally(topic);
      expect(container.read(_listProvider).list.first, same(reply));
      notifier.undoDeletion(_topic(1));

      await notifier.moveTopic(reply, const ExistingFolderTarget(_otherFolder));
      expect(repository.adds, ['1_88@22']);
      expect(repository.deletes, ['1_88@11']);
      expect(container.read(_listProvider).list.first, same(topic));
    });

    test('failed move restores the topic', () async {
      repository.failDelete = true;
      final move = notifier.moveTopic(
        _topic(2),
        const ExistingFolderTarget(_otherFolder),
      );
      expect(_tids(container), [1, 3]);
      await expectLater(move, throwsA(contains('未能从原收藏夹移除')));
      expect(_tids(container), [1, 2, 3]);
    });

    test('load more skips topics already in the list', () async {
      repository.pages[2] = [_topic(3), _topic(4)];
      await notifier.loadMore();
      expect(_tids(container), [1, 2, 3, 4]);
    });

    test('commitAllDeletions keeps provider alive until finished then auto-disposes', () async {
      repository.deleteGate = Completer<void>();
      notifier.removeLocally(_topic(1, page: 1));
      notifier.removeLocally(_topic(2, page: 1));
      final commitFuture = notifier.commitAllDeletions();
      subscription.close();
      await container.pump();

      expect(container.read(_listProvider.exists), isTrue);

      repository.deleteGate!.complete();
      expect(await commitFuture, isNull);
      await container.pump();

      expect(repository.deletes, ['1@11', '2@11']);
      expect(container.read(_listProvider.exists), isFalse);
    });
  });

  group('FavouriteTopicListPage', () {
    Future<void> pumpPage(
      WidgetTester tester,
      _FakeRepository repository, {
      Widget app = const MaterialApp(home: FavouriteTopicListPage()),
    }) async {
      await tester.pumpWidget(
        ToastificationWrapper(
          child: ProviderScope(
            overrides: [topicRepositoryProvider.overrideWithValue(repository)],
            child: app,
          ),
        ),
      );
      await settleFrames(tester);
    }

    Future<_FakeRepository> pump(
      WidgetTester tester, {
      _FakeRepository? repo,
    }) async {
      final repository = repo ?? _FakeRepository();
      await pumpPage(tester, repository);
      expect(find.text('收藏2'), findsOneWidget);
      return repository;
    }

    final chipTexts = find.descendant(
      of: find.byType(FilterChip),
      matching: find.byType(Text),
    );
    Iterable<String?> chipNames(WidgetTester tester) =>
        tester.widgetList<Text>(chipTexts).map((text) => text.data);

    /// 长按当前查看的收藏夹打开管理菜单。
    Future<void> openFolderMenu(WidgetTester tester, String action) async {
      await tester.longPress(
        find.byWidgetPredicate((w) => w is FilterChip && w.selected),
      );
      await settleFrames(tester);
      await tester.tap(find.text(action));
      await settleFrames(tester);
    }

    testWidgets('renames the only folder after validating the name', (
      tester,
    ) async {
      final repository = await pump(tester);
      expect(repository.folderRequests, 1);

      // 收藏夹较少时靠左显示
      expect(tester.getTopLeft(find.byType(FilterChip)).dx, lessThan(32));
      await tester.longPress(find.text('默认夹'));
      await settleFrames(tester);
      // 已是默认夹时不提供「设为默认」
      expect(find.text('设为默认'), findsNothing);
      await tester.tap(find.text('重命名'));
      await settleFrames(tester);

      for (final (input, error) in [
        ('  ', '名称不能为空'),
        ('好😀', '名称不能包含 Emoji 等特殊字符'),
        ('测' * 51, '名称过长，最多 50 个汉字'),
      ]) {
        await tester.enterText(find.byType(TextField), input);
        await tester.tap(find.text('确定'));
        await tester.pump();
        expect(find.text(error), findsOneWidget);
      }
      expect(repository.events, ['list 1']);

      await tester.enterText(find.byType(TextField), ' 新名称 ');
      await tester.tap(find.text('确定'));
      await settleFrames(tester);
      expect(repository.events, ['list 1', 'rename 11 新名称']);
      expect(find.widgetWithText(FilterChip, '新名称'), findsOneWidget);
      await cleanUpToasts(tester);
    });

    testWidgets('sets the viewed folder as default and keeps viewing it', (
      tester,
    ) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      await tester.tap(find.text('攻略'));
      await settleFrames(tester);
      await openFolderMenu(tester, '设为默认');

      expect(repository.events, ['list 1', 'other list 1', 'default 22']);
      final chips = tester.widgetList<FilterChip>(find.byType(FilterChip));
      expect(chipNames(tester), ['攻略', '默认夹']);
      expect(chips.map((chip) => chip.selected), [true, false]);
      expect(find.text('收藏7'), findsOneWidget);
      await cleanUpToasts(tester);
    });

    testWidgets('long press manages a folder without switching to it', (
      tester,
    ) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      // 只有默认夹带图标
      final avatars = tester
          .widgetList<FilterChip>(find.byType(FilterChip))
          .map((chip) => chip.avatar != null);
      expect(avatars, [true, false]);

      for (final (action, event, visibility) in [
        ('设为公开', 'public 22 true', '公开'),
        ('设为私密', 'public 22 false', '私密'),
        ('设为默认', 'default 22', '私密'),
      ]) {
        await tester.longPress(find.text('攻略'));
        await settleFrames(tester);
        await tester.tap(find.text(action));
        await settleFrames(tester);
        expect(repository.events.last, event);
        final icon = tester.widget<Icon>(
          find.descendant(
            of: find
                .ancestor(of: find.text('攻略'), matching: find.byType(Row))
                .first,
            matching: find.byType(Icon),
          ),
        );
        expect(icon.semanticLabel, visibility);
        await settleFrames(tester, frames: 60);
      }
      expect(repository.events, isNot(contains('other list 1')));
      final chips = tester.widgetList<FilterChip>(find.byType(FilterChip));
      expect(chips.map((chip) => chip.avatar != null), [true, false]);
      expect(chips.map((chip) => chip.selected), [false, true]);
    });

    testWidgets('iOS shows folder actions in an action sheet', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpPage(
        tester,
        _FakeRepository(),
        app: AppDesignStyleScope(
          style: AppDesignStyle.apple,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeData(platform: TargetPlatform.iOS),
              isAppleStyle: true,
            ),
            home: const FavouriteTopicListPage(),
          ),
        ),
      );
      await tester.longPress(find.text('默认夹'));
      await settleFrames(tester);
      expect(find.byType(CupertinoActionSheet), findsOneWidget);
      expect(find.text('设为公开'), findsOneWidget);
    });

    testWidgets('deletes the viewed folder only after confirmation', (
      tester,
    ) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      await tester.tap(find.text('攻略'));
      await settleFrames(tester);

      await openFolderMenu(tester, '删除');
      expect(find.textContaining('一并删除，且无法恢复'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await settleFrames(tester);
      expect(repository.folders, hasLength(2));

      await openFolderMenu(tester, '删除');
      await tester.tap(find.text('删除'));
      await settleFrames(tester, frames: 30);
      expect(repository.events, contains('delete folder 22'));
      expect(find.widgetWithText(FilterChip, '攻略'), findsNothing);
      expect(find.text('收藏2'), findsOneWidget);
      await cleanUpToasts(tester);
    });

    testWidgets('shows the default folder first and switches folders', (
      tester,
    ) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_otherFolder, _defaultFolder],
      );
      // 服务端把新建的夹排在前面，默认夹仍应最先展示并选中
      expect(repository.events, ['list 1']);
      final chips = tester.widgetList<FilterChip>(find.byType(FilterChip));
      expect(chipNames(tester), ['默认夹', '攻略']);
      expect(chips.map((chip) => chip.selected), [true, false]);

      await tester.tap(find.text('攻略'));
      await settleFrames(tester);
      expect(repository.events, ['list 1', 'other list 1']);
      expect(find.text('收藏7'), findsOneWidget);
      expect(find.text('收藏2'), findsNothing);
      await settleFrames(tester);
    });

    testWidgets('pull to refresh falls back when the folder is gone', (
      tester,
    ) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      await tester.tap(find.text('攻略'));
      await settleFrames(tester, frames: 25);
      expect(find.text('收藏7'), findsOneWidget);

      // 收藏夹在网页端被删除后，下拉刷新应回到默认夹
      repository.folders = const [_defaultFolder];
      await tester.drag(find.text('收藏7'), const Offset(0, 300));
      await settleFrames(tester, frames: 40);
      expect(repository.folderRequests, 2);
      expect(find.widgetWithText(FilterChip, '攻略'), findsNothing);
      expect(find.text('收藏2'), findsOneWidget);
    });

    testWidgets('switching folders commits the pending deletion once', (
      tester,
    ) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      await tester.longPress(find.byType(TopicListItemWidget).first);
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);
      expect(repository.deletes, isEmpty);

      await tester.tap(find.text('攻略'));
      await settleFrames(tester);
      expect(repository.deletes, ['1@11']);
      expect(find.text('已取消收藏'), findsNothing);

      await tester.longPress(find.byType(TopicListItemWidget).first);
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);
      await tester.pump(const Duration(seconds: 5));
      await settleFrames(tester);
      expect(repository.deletes, ['1@11', '7@22']);
    });

    testWidgets('menu moves the topic to the picked folder', (tester) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      await tester.longPress(find.byType(TopicListItemWidget).at(1));
      await settleFrames(tester);
      await tester.tap(find.text('移动到收藏夹'));
      await settleFrames(tester);
      expect(find.text('新建收藏夹'), findsOneWidget);

      // 当前所在的收藏夹不可选
      final sheet = find.byType(M3SelectionSheet);
      await tester.tap(find.descendant(of: sheet, matching: find.text('默认夹')));
      await settleFrames(tester);
      expect(sheet, findsOneWidget);

      await tester.tap(find.descendant(of: sheet, matching: find.text('攻略')));
      await settleFrames(tester);
      expect(sheet, findsNothing);
      expect(repository.adds, ['2@22']);
      expect(repository.deletes, ['2@11']);
      expect(find.text('收藏2'), findsNothing);
      expect(find.text('已移动到「攻略」'), findsOneWidget);
      await settleFrames(tester, frames: 60);
    });

    group('new folder', () {
      final sheet = find.byType(M3SelectionSheet);
      final dialog = find.byType(M3Dialog);

      Future<_FakeRepository> openDialog(WidgetTester tester) async {
        final repository = await pump(tester);
        await tester.longPress(find.byType(TopicListItemWidget).at(1));
        await settleFrames(tester);
        await tester.tap(find.text('移动到收藏夹'));
        await settleFrames(tester);
        await tester.tap(find.text('新建收藏夹'));
        await settleFrames(tester);
        expect(dialog, findsOneWidget);
        return repository;
      }

      Future<void> submit(WidgetTester tester, String name) async {
        await tester.enterText(
          find.descendant(of: dialog, matching: find.byType(TextField)),
          name,
        );
        await tester.tap(find.text('确定'));
        await settleFrames(tester);
      }

      testWidgets('is created with the entered name', (tester) async {
        final repository = await openDialog(tester);
        // 服务端会忽略含 Emoji 的名称，提交前拦下
        await submit(tester, '资料😀');
        expect(find.text('名称不能包含 Emoji 等特殊字符'), findsOneWidget);
        expect(repository.adds, isEmpty);

        await submit(tester, ' 资料 ');
        expect(dialog, findsNothing);
        expect(sheet, findsNothing);
        expect(repository.adds, ['2@-1']);
        expect(repository.events, contains('rename 33 资料'));
        expect(repository.deletes, ['2@11']);
        expect(find.text('已移动到「资料」'), findsOneWidget);
        await settleFrames(tester, frames: 60);
      });

      testWidgets('keeps the automatic name when left empty', (tester) async {
        final repository = await openDialog(tester);
        await submit(tester, '');
        expect(repository.adds, ['2@-1']);
        expect(repository.events.where((e) => e.startsWith('rename')), isEmpty);
        expect(find.text('已移动到「自动命名」'), findsOneWidget);
        await settleFrames(tester, frames: 60);
      });

      testWidgets('cancelling returns to the picker', (tester) async {
        final repository = await openDialog(tester);
        await tester.tap(
          find.descendant(of: dialog, matching: find.text('取消')),
        );
        await settleFrames(tester);
        expect(dialog, findsNothing);
        expect(sheet, findsOneWidget);
        expect(repository.adds, isEmpty);
      });
    });

    testWidgets('undo wins when switching folders right after it', (
      tester,
    ) async {
      final repository = await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      await tester.longPress(find.byType(TopicListItemWidget).first);
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);

      // 提示条退场动画未结束就切换收藏夹
      await tester.tap(find.text('撤销'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('攻略'));
      await settleFrames(tester, frames: 60);
      expect(repository.deletes, isEmpty);
    });

    testWidgets('switching folders keeps snack bars of other pages', (
      tester,
    ) async {
      await pump(
        tester,
        repo: _FakeRepository()..folders = const [_defaultFolder, _otherFolder],
      );
      ScaffoldMessenger.of(tester.element(find.text('攻略')))
          .showSnackBar(const SnackBar(content: Text('其他页面的提示')));
      await settleFrames(tester, frames: 5);

      await tester.tap(find.text('攻略'));
      await settleFrames(tester);
      expect(find.text('其他页面的提示'), findsOneWidget);
      await settleFrames(tester, frames: 60);
    });

    testWidgets('crossing the two-pane breakpoint keeps list and undo state', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(500, 800);
      addTearDown(tester.view.reset);
      final repository = await pump(tester);
      await tester.longPress(find.byType(TopicListItemWidget).first);
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);

      tester.view.physicalSize = const Size(1280, 800);
      await settleFrames(tester, frames: 5);
      expect(find.byType(VerticalDivider), findsOneWidget);
      expect(repository.events, ['list 1']);
      expect(repository.deletes, isEmpty);

      await tester.pump(const Duration(seconds: 5));
      await settleFrames(tester);
      expect(repository.events.where((e) => e.startsWith('list')), ['list 1']);
      expect(repository.deletes, ['1@11']);
    });

    testWidgets('narrowing to a single pane still commits the deletion', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final repository = await pump(tester);
      expect(find.byType(VerticalDivider), findsOneWidget);
      await tester.longPress(find.byType(TopicListItemWidget).first);
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);
      expect(find.text('已取消收藏'), findsOneWidget);

      tester.view.physicalSize = const Size(500, 800);
      await settleFrames(tester, frames: 5);
      expect(find.byType(VerticalDivider), findsNothing);
      expect(repository.deletes, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await settleFrames(tester);
      expect(repository.deletes, ['1@11']);
      expect(repository.events.where((e) => e.startsWith('list')), ['list 1']);
    });

    testWidgets('folder load failure offers retry without listing topics', (
      tester,
    ) async {
      final repository = _FakeRepository()..folderError = Exception('连接超时');
      await pumpPage(tester, repository);
      expect(find.textContaining('连接超时'), findsOneWidget);
      expect(repository.events, isEmpty);

      repository.folderError = null;
      await tester.tap(find.text('重试'));
      await settleFrames(tester, frames: 30);
      expect(find.text('收藏2'), findsOneWidget);
    });

    testWidgets('account without folders shows the empty state', (
      tester,
    ) async {
      final repository = _FakeRepository()..folders = const [];
      await pumpPage(tester, repository);
      expect(find.text('暂无收藏'), findsOneWidget);
      expect(repository.events, isEmpty);
    });

    testWidgets('menu removal can be undone', (tester) async {
      final repository = await pump(tester);

      await tester.longPress(find.byType(TopicListItemWidget).at(1));
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);
      expect(find.text('收藏2'), findsNothing);
      expect(find.text('已取消收藏'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await settleFrames(tester);
      expect(find.text('收藏2'), findsOneWidget);
      expect(repository.deletes, isEmpty);
    });

    testWidgets('menu removal commits after the snack bar times out', (
      tester,
    ) async {
      final repository = await pump(tester);

      await tester.longPress(find.byType(TopicListItemWidget).first);
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);
      expect(find.text('收藏1'), findsNothing);
      expect(repository.deletes, isEmpty);

      await tester.pump(const Duration(seconds: 5));
      await settleFrames(tester);
      expect(repository.deletes, ['1@11']);
    });

    testWidgets('swiping left does not remove favourite topic', (tester) async {
      final repository = await pump(tester);

      expect(find.byType(Dismissible), findsNothing);

      await tester.drag(find.text('收藏1'), const Offset(-600, 0));
      await settleFrames(tester);
      await tester.drag(find.text('收藏1'), const Offset(600, 0));
      await settleFrames(tester);

      expect(find.text('收藏1'), findsOneWidget);
      expect(find.text('已取消收藏'), findsNothing);
      expect(repository.deletes, isEmpty);
    });

    testWidgets('long press opens menu to remove and undo', (tester) async {
      final repository = await pump(tester);
      expect(find.byTooltip('更多操作'), findsNothing);

      await tester.longPress(find.text('收藏2'));
      await settleFrames(tester);
      // 菜单在按下的位置附近弹出
      final row = tester.getRect(find.text('收藏2'));
      final menu = tester.getRect(find.text('移动到收藏夹'));
      expect((menu.top - row.top).abs(), lessThan(120));
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);
      expect(find.text('收藏2'), findsNothing);
      expect(find.text('已取消收藏'), findsOneWidget);

      await tester.tap(find.text('撤销'));
      await settleFrames(tester);
      expect(find.text('收藏2'), findsOneWidget);
      expect(repository.deletes, isEmpty);
    });

    testWidgets('leaving the page commits pending deletions', (tester) async {
      final repository = await pump(tester);

      await tester.longPress(find.byType(TopicListItemWidget).first);
      await settleFrames(tester);
      await tester.tap(find.text('取消收藏'));
      await settleFrames(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(repository.deletes, ['1@11']);
    });

    testWidgets(
      'desktop two-pane layout anchors compact undo pill inside master pane and commits on hidden',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          debugDefaultTargetPlatformOverride = null;
          tester.view.reset();
        });

        final repository = _FakeRepository();
        await pumpPage(
          tester,
          repository,
          app: AppDesignStyleScope(
            style: AppDesignStyle.apple,
            nativeLiquidGlassSupported: false,
            macTitlebarInset: 52,
            child: MaterialApp(
              theme: ThemeBuilder.applyDesignStyle(
                ThemeBuilder.buildLightTheme(Colors.brown),
                isAppleStyle: true,
                isMacDesktop: true,
              ),
              home: const FavouriteTopicListPage(),
            ),
          ),
        );

        // 删除第一条后，紧凑胶囊位于左侧列表栏底部且宽度不超过 360
        // 右键弹出收藏的菜单，而不是普通主题列表的链接菜单
        await tester.tap(
          find.byType(TopicListItemWidget).first,
          buttons: kSecondaryButton,
        );
        await settleFrames(tester);
        expect(find.text('移动到收藏夹'), findsOneWidget);
        expect(find.text('复制帖子链接'), findsOneWidget);
        await tester.tap(find.text('取消收藏'));
        await settleFrames(tester);

        final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
        expect(snackBar.width, isNotNull);
        expect(snackBar.width!, lessThanOrEqualTo(AppSnackBar.maxDesktopWidth));
        final snackRect = tester.getRect(find.byType(SnackBar));
        // 1280 宽窗口在 macOS 下列表栏最大 380px，提示胶囊应完全落在列表栏范围内
        expect(snackRect.right, lessThanOrEqualTo(400));

        // 连续删除第二条：第一条立刻提交，第二条仍可撤销
        await tester.longPress(find.byType(TopicListItemWidget).first);
        await settleFrames(tester);
        await tester.tap(find.text('取消收藏'));
        await settleFrames(tester);
        expect(repository.deletes, ['1@11']);

        // 桌面应用隐藏（AppLifecycleState.hidden）立即结算且不重复提交
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await settleFrames(tester);
        expect(repository.deletes, ['1@11', '2@11']);
      },
    );

    testWidgets(
      'reaches the final page when total rows span 3 pages at 35 topics per page',
      (tester) async {
        final repository = _FakeRepository()
          ..rows = 80
          ..pages[1] = [for (var i = 1; i <= 35; i++) _topic(i, page: 1)]
          ..pages[2] = [for (var i = 36; i <= 70; i++) _topic(i, page: 2)]
          ..pages[3] = [for (var i = 71; i <= 80; i++) _topic(i, page: 3)];

        await tester.pumpWidget(
          ToastificationWrapper(
            child: ProviderScope(
              overrides: [
                topicRepositoryProvider.overrideWithValue(repository),
              ],
              child: const MaterialApp(home: FavouriteTopicListPage()),
            ),
          ),
        );
        await settleFrames(tester);
        expect(repository.events, ['list 1']);

        // 上拉触发第 2 页加载，不应提前返回 noMore
        Future<void> scrollToBottomAndLoad() async {
          final scrollable = find.byType(ListView);
          for (var i = 0; i < 6; i++) {
            await tester.drag(scrollable, const Offset(0, -1500));
            await tester.pump(const Duration(milliseconds: 100));
          }
          await tester.drag(scrollable, const Offset(0, -300));
          await settleFrames(tester, frames: 20);
        }

        await scrollToBottomAndLoad();
        expect(repository.events, contains('list 2'));

        // 继续上拉应能顺利加载第 3 页（末页）
        await scrollToBottomAndLoad();
        expect(repository.events, contains('list 3'));
      },
    );
  });
}
