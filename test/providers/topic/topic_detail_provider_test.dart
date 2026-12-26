import 'dart:async';

import 'package:flutter_nga/data/entity/favourite_folder.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/entity/topic_detail.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_folder_list_provider.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_nga/providers/topic/topic_single_page_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDetailRaceRepository implements TopicRepository {
  _FakeDetailRaceRepository(this._onGetTopicDetail, {this.onGetTopicReplies});

  final Future<TopicDetailData> Function() _onGetTopicDetail;
  final Future<TopicDetailData> Function(int? pid)? onGetTopicReplies;

  @override
  Future<TopicDetailData> getTopicDetail(int tid, int page, int? authorid) =>
      _onGetTopicDetail();

  @override
  Future<TopicDetailData> getTopicReplies(int? pid) =>
      onGetTopicReplies?.call(pid) ??
      super.noSuchMethod(Invocation.method(#getTopicReplies, [pid]));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

TopicDetailData _buildSingleReplyDetail(
  int tid,
  String content, {
  int pid = 100,
  List<int> hotReplies = const [],
  Map<String, User> userList = const {},
}) {
  return TopicDetailData(
    userList: userList,
    replyList: {
      '0': Reply(
        content: content,
        tid: tid,
        fid: 7,
        pid: pid,
        lou: 1,
        commentList: const [],
        attachmentList: const [],
      ),
    },
    groupList: const {},
    medalList: const {},
    reputationList: const {},
    rows: 1,
    currentRows: 1,
    replyPageRows: 20,
    topic: Topic(tid: tid, fid: 7, subject: '测试帖'),
    hotReplies: hotReplies,
  );
}

class _FakeFavouriteRepository implements TopicRepository {
  final calls = <String>[];
  List<FavouriteFolder> folders = const [
    FavouriteFolder(id: 22, name: '攻略'),
    FavouriteFolder(id: 11, name: '默认夹', isDefault: true),
  ];
  Completer<void>? folderGate;

  /// 新建收藏夹（`add -1`）后服务端返回的列表。
  List<FavouriteFolder>? foldersAfterCreate;
  Object? deleteError;

  /// 新建收藏夹后查询列表时抛出的错误。
  Object? lookupErrorAfterCreate;
  Object? renameError;
  Object? setDefaultError;

  @override
  Future<List<FavouriteFolder>> getFavouriteFolders() async {
    final result = folders;
    await folderGate?.future;
    if (lookupErrorAfterCreate case final error?
        when calls.contains('add 9 -1')) {
      throw error;
    }
    return result;
  }

  @override
  Future<String?> addFavouriteTopic(int tid, int folderId, {int? pid}) async {
    calls.add('add $tid $folderId');
    if (folderId == FavouriteFolder.createNewId) {
      folders = foldersAfterCreate ?? folders;
    }
    return '收藏成功';
  }

  @override
  Future<String?> deleteFavouriteTopic(
    int tid,
    int folderId, {
    int? pid,
  }) async {
    calls.add('del $tid $folderId');
    if (deleteError case final error?) throw error;
    return '删除成功';
  }

  @override
  Future<void> renameFavouriteFolder(
    FavouriteFolder folder,
    String name,
  ) async {
    calls.add(
      'rename ${folder.id} $name '
      'default=${folder.isDefault} public=${folder.isPublic}',
    );
    if (renameError case final error?) throw error;
  }

  @override
  Future<void> setDefaultFavouriteFolder(FavouriteFolder folder) async {
    calls.add('default ${folder.id}');
    if (setDefaultError case final error?) throw error;
    folders = [
      for (final f in folders)
        FavouriteFolder(id: f.id, name: f.name, isDefault: f.id == folder.id),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('favourite toggles between add and delete', () async {
    final repository = _FakeFavouriteRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    final provider = topicFavouriteProvider(9);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(() {
      subscription.close();
      container.dispose();
    });

    expect(container.read(provider).favourite, FavouriteStatus.unknown);
    expect(await container.read(provider.notifier).toggleFavourite(), '收藏成功');
    expect(container.read(provider).favourite, FavouriteStatus.favourited);
    expect(container.read(provider).favouriteBusy, isFalse);

    expect(await container.read(provider.notifier).toggleFavourite(), '删除成功');
    expect(container.read(provider).favourite, FavouriteStatus.notFavourited);
    expect(repository.calls, ['add 9 11', 'del 9 11']);
  });

  test('managing a folder writes with its latest state', () async {
    final repository = _FakeFavouriteRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    final notifier = container.read(favouriteFolderListProvider.notifier);
    await notifier.refresh();

    // 网页端把 22 改成了公开的默认夹，重命名不能用旧状态覆盖
    repository.folders = const [
      FavouriteFolder(id: 22, name: '攻略', isDefault: true, isPublic: true),
      FavouriteFolder(id: 11, name: '旧默认夹'),
    ];
    await notifier.renameFolder(22, '新名');
    expect(repository.calls, ['rename 22 新名 default=true public=true']);

    // 设为默认后，点按收藏按钮收藏到新的默认夹
    repository.calls.clear();
    await notifier.setDefaultFolder(11);
    final favourite = topicFavouriteProvider(9);
    final subscription = container.listen(favourite, (_, _) {});
    addTearDown(subscription.close);
    await container.read(favourite.notifier).toggleFavourite();
    expect(repository.calls, ['default 11', 'add 9 11']);

    // 收藏夹已在别处删除时不再写入
    repository.calls.clear();
    await expectLater(notifier.deleteFolder(33), throwsA('收藏夹已不存在'));
    expect(repository.calls, isEmpty);
  });

  test('favourite falls back to a new folder when none exists', () async {
    final repository = _FakeFavouriteRepository()..folders = const [];
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    final provider = topicFavouriteProvider(9);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(() {
      subscription.close();
      container.dispose();
    });

    await container.read(provider.notifier).toggleFavourite();
    expect(repository.calls, ['add 9 -1']);

    // 新建的收藏夹 id 未知，取消时重新查询
    repository.folders = const [FavouriteFolder(id: 33, name: '新夹')];
    await container.read(provider.notifier).toggleFavourite();
    expect(repository.calls, ['add 9 -1', 'del 9 33']);
  });

  test('switching account resets favourite and folder state', () async {
    final repository = _FakeFavouriteRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    final favourite = topicFavouriteProvider(9);
    final favouriteSub = container.listen(favourite, (_, _) {});
    final folderSub = container.listen(favouriteFolderListProvider, (_, _) {});
    addTearDown(() {
      favouriteSub.close();
      folderSub.close();
      container.dispose();
    });

    await container.read(favourite.notifier).toggleFavourite();
    expect(container.read(favourite).folderId, 11);
    expect(container.read(favouriteFolderListProvider).folders, hasLength(2));

    // 旧账号的请求在切换账号后才返回，不能写入新账号的状态
    repository.folderGate = Completer<void>();
    final stale = expectLater(
      container.read(favouriteFolderListProvider.notifier).refresh(),
      throwsA('账号已切换，请重试'),
    );
    container.read(accountSessionVersionProvider.notifier).bump();
    expect(container.read(favourite).favourite, FavouriteStatus.unknown);
    expect(container.read(favourite).folderId, isNull);
    expect(container.read(favouriteFolderListProvider).folders, isNull);

    repository.folders = const [FavouriteFolder(id: 44, name: '新账号')];
    final fresh = container
        .read(favouriteFolderListProvider.notifier)
        .refresh();
    repository.folderGate!.complete();
    await stale;
    await fresh;
    expect(
      container.read(favouriteFolderListProvider).folders!.map((f) => f.id),
      [44],
    );
  });

  test('switching account while loading folders sends no write', () async {
    final repository = _FakeFavouriteRepository()
      ..folderGate = Completer<void>();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    final provider = topicFavouriteProvider(9);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(() {
      subscription.close();
      container.dispose();
    });

    final toggle = expectLater(
      container.read(provider.notifier).toggleFavourite(),
      throwsA('账号已切换，请重试'),
    );
    container.read(accountSessionVersionProvider.notifier).bump();
    repository.folderGate!.complete();
    await toggle;
    expect(repository.calls, isEmpty);
    expect(container.read(provider).favouriteBusy, isFalse);
  });

  test('leaving the page while loading folders still favourites', () async {
    final repository = _FakeFavouriteRepository()
      ..folderGate = Completer<void>();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    final provider = topicFavouriteProvider(9);
    final subscription = container.listen(provider, (_, _) {});

    final toggle = container.read(provider.notifier).toggleFavourite();
    subscription.close();
    await container.pump();
    expect(container.read(provider.exists), isFalse);
    repository.folderGate!.complete();
    await toggle;
    expect(repository.calls, ['add 9 11']);
  });

  test('favourite ignores taps while a request is in flight', () async {
    final repository = _FakeFavouriteRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    final provider = topicFavouriteProvider(9);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(() {
      subscription.close();
      container.dispose();
    });

    final notifier = container.read(provider.notifier);
    final first = notifier.toggleFavourite();
    expect(await notifier.toggleFavourite(), isNull);
    await first;
    expect(repository.calls, ['add 9 11']);
  });

  group('favouriteTo', () {
    late _FakeFavouriteRepository repository;
    late ProviderContainer container;
    final provider = topicFavouriteProvider(9);

    setUp(() {
      repository = _FakeFavouriteRepository();
      container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repository)],
      );
      container.listen(provider, (_, _) {});
    });
    tearDown(() => container.dispose());

    test('adds to the picked folder and moves on the next pick', () async {
      final notifier = container.read(provider.notifier);
      final [other, defaultFolder] = repository.folders;
      expect(
        await notifier.favouriteTo(ExistingFolderTarget(other)),
        '已收藏到「攻略」',
      );
      expect(container.read(provider).folderId, 22);

      // 选中当前所在的收藏夹不提交
      expect(await notifier.favouriteTo(ExistingFolderTarget(other)), isNull);
      expect(
        await notifier.favouriteTo(ExistingFolderTarget(defaultFolder)),
        '已移动到「默认夹」',
      );
      expect(container.read(provider).folderId, 11);
      expect(repository.calls, ['add 9 22', 'add 9 11', 'del 9 22']);

      await notifier.toggleFavourite();
      expect(repository.calls.last, 'del 9 11');
    });

    test('creates a folder and keeps the original default', () async {
      repository.foldersAfterCreate = const [
        FavouriteFolder(id: 33, name: '新夹', isDefault: true),
        FavouriteFolder(id: 22, name: '攻略'),
        FavouriteFolder(id: 11, name: '默认夹'),
      ];
      expect(
        await container
            .read(provider.notifier)
            .favouriteTo(const NewFolderTarget()),
        '已收藏到「新夹」',
      );
      expect(repository.calls, ['add 9 -1', 'default 11']);
      expect(container.read(provider).folderId, 33);
      expect(
        container.read(favouriteFolderListProvider).folders!.map((f) => f.id),
        [11, 33, 22],
      );
    });

    test('does not touch the default when it is unchanged', () async {
      repository.foldersAfterCreate = [
        const FavouriteFolder(id: 33, name: '新夹'),
        ...repository.folders,
      ];
      await container
          .read(provider.notifier)
          .favouriteTo(const NewFolderTarget());
      expect(repository.calls, ['add 9 -1']);
    });

    test(
      'never deletes from the default when the new folder is unknown',
      () async {
        repository.lookupErrorAfterCreate = '网络异常';
        final notifier = container.read(provider.notifier);
        expect(await notifier.favouriteTo(const NewFolderTarget()), '已收藏到新收藏夹');
        expect(container.read(provider).favourite, FavouriteStatus.unknown);

        repository.lookupErrorAfterCreate = null;
        await notifier.toggleFavourite();
        expect(repository.calls, ['add 9 -1', 'add 9 11']);
      },
    );

    group('new folder with a name', () {
      const target = NewFolderTarget(name: '资料');

      setUp(() {
        repository.foldersAfterCreate = const [
          FavouriteFolder(id: 33, name: '新夹', isDefault: true),
          FavouriteFolder(id: 22, name: '攻略'),
          FavouriteFolder(id: 11, name: '默认夹'),
        ];
      });

      test('renames after restoring the original default', () async {
        expect(
          await container.read(provider.notifier).favouriteTo(target),
          '已收藏到「资料」',
        );
        // 改名会整体覆盖默认状态，不能再把新夹设为默认
        expect(repository.calls, [
          'add 9 -1',
          'default 11',
          'rename 33 资料 default=false public=false',
        ]);
        expect(container.read(provider).folderId, 33);
      });

      test('still renames when restoring the default fails', () async {
        repository.setDefaultError = '网络异常';
        expect(
          await container.read(provider.notifier).favouriteTo(target),
          '已收藏到「资料」',
        );
        expect(repository.calls.last, 'rename 33 资料 default=true public=false');
      });

      test('keeps the first folder of the account as default', () async {
        repository
          ..folders = const []
          ..foldersAfterCreate = const [
            FavouriteFolder(id: 33, name: '新夹', isDefault: true),
          ];
        await container.read(provider.notifier).favouriteTo(target);
        expect(repository.calls, [
          'add 9 -1',
          'rename 33 资料 default=true public=false',
        ]);
      });

      test('a failed rename still counts as favourited', () async {
        repository.renameError = '网络异常';
        expect(
          await container.read(provider.notifier).favouriteTo(target),
          '已收藏到新收藏夹，但命名失败',
        );
        expect(container.read(provider).favourite, FavouriteStatus.favourited);
        expect(container.read(provider).folderId, 33);
      });

      test('a failed rename does not stop the move', () async {
        final notifier = container.read(provider.notifier);
        await notifier.favouriteTo(
          ExistingFolderTarget(repository.folders.first),
        );
        repository.renameError = '网络异常';
        expect(await notifier.favouriteTo(target), '已移动到新收藏夹，但命名失败');
        expect(repository.calls.last, 'del 9 22');
      });

      test('reports the missing name when the folder is unknown', () async {
        repository.lookupErrorAfterCreate = '网络异常';
        expect(
          await container.read(provider.notifier).favouriteTo(target),
          '已收藏到新收藏夹，但命名失败',
        );
        expect(repository.calls, ['add 9 -1']);
        expect(container.read(provider).favourite, FavouriteStatus.unknown);
      });
    });

    test('a half-finished move keeps the topic in its folder', () async {
      final notifier = container.read(provider.notifier);
      final [other, defaultFolder] = repository.folders;
      await notifier.favouriteTo(ExistingFolderTarget(other));
      repository.deleteError = '网络异常';
      await expectLater(
        notifier.favouriteTo(ExistingFolderTarget(defaultFolder)),
        throwsA('已加入目标收藏夹，但未能从原收藏夹移除：网络异常'),
      );
      expect(container.read(provider).folderId, 22);
      expect(container.read(provider).favouriteBusy, isFalse);
    });
  });

  test('different topics keep independent detail state', () {
    final container = ProviderContainer();
    const topicAKey = (tid: 1, authorid: null);
    const topicBKey = (tid: 2, authorid: null);
    final topicA = topicDetailProvider(topicAKey);
    final topicB = topicDetailProvider(topicBKey);
    final topicASubscription = container.listen(topicA, (_, _) {});
    final topicBSubscription = container.listen(topicB, (_, _) {});
    addTearDown(() {
      topicASubscription.close();
      topicBSubscription.close();
      container.dispose();
    });

    container
        .read(topicA.notifier)
        .updateMetadata(
          maxPage: 5,
          maxFloor: 100,
          topic: const Topic(tid: 1, subject: '帖子 A'),
        );
    container.read(topicA.notifier).setCurrentPage(3);

    final topicBState = container.read(topicB);
    expect(topicBState.currentPage, 1);
    expect(topicBState.maxPage, 1);
    expect(topicBState.subject, isNull);
  });

  test('same topic isolates full view and author-filtered view pagination', () {
    final container = ProviderContainer();
    const fullKey = (tid: 1, authorid: null);
    const authorKey = (tid: 1, authorid: 999);
    final fullProvider = topicDetailProvider(fullKey);
    final authorProvider = topicDetailProvider(authorKey);
    final fullSub = container.listen(fullProvider, (_, _) {});
    final authorSub = container.listen(authorProvider, (_, _) {});
    addTearDown(() {
      fullSub.close();
      authorSub.close();
      container.dispose();
    });

    container
        .read(fullProvider.notifier)
        .updateMetadata(
          maxPage: 50,
          maxFloor: 1000,
          topic: const Topic(tid: 1, subject: '全帖标题'),
        );
    container.read(fullProvider.notifier).setCurrentPage(10);

    // 只看他从第 1 页开始，不继承全帖第 10/50 页
    expect(container.read(authorProvider).currentPage, 1);
    expect(container.read(authorProvider).maxPage, 1);

    // 只看他更新分页不覆盖全帖状态
    container
        .read(authorProvider.notifier)
        .updateMetadata(
          maxPage: 2,
          maxFloor: 25,
          topic: const Topic(tid: 1, subject: '全帖标题'),
        );
    expect(container.read(authorProvider).maxPage, 2);
    expect(container.read(fullProvider).currentPage, 10);
    expect(container.read(fullProvider).maxPage, 50);
  });

  test('metadata update clamps the current page atomically', () {
    final container = ProviderContainer();
    const key = (tid: 1, authorid: null);
    final provider = topicDetailProvider(key);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(() {
      subscription.close();
      container.dispose();
    });

    final notifier = container.read(provider.notifier);
    notifier.updateMetadata(
      maxPage: 5,
      maxFloor: 100,
      topic: const Topic(tid: 1, subject: '帖子'),
    );
    notifier.setCurrentPage(5);
    notifier.updateMetadata(
      maxPage: 2,
      maxFloor: 30,
      topic: const Topic(tid: 1, subject: '帖子'),
    );

    final state = container.read(provider);
    expect(state.currentPage, 2);
    expect(state.maxPage, 2);
    expect(state.maxFloor, 30);
    expect(state.subject, '帖子');
  });

  test('detail state resets after its last listener is removed', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    const key = (tid: 1, authorid: null);
    final provider = topicDetailProvider(key);
    final subscription = container.listen(provider, (_, _) {});

    container
        .read(provider.notifier)
        .updateMetadata(
          maxPage: 4,
          maxFloor: 80,
          topic: const Topic(tid: 1, subject: '帖子'),
        );
    subscription.close();
    await container.pump();

    final newSubscription = container.listen(provider, (_, _) {});
    addTearDown(newSubscription.close);
    final state = container.read(provider);
    expect(state.currentPage, 1);
    expect(state.maxPage, 1);
    expect(state.subject, isNull);
  });

  test('topicReplyPublishedTickProvider broadcasts per tid without coupling to authorid', () {
    final container = ProviderContainer();
    final tickA = topicReplyPublishedTickProvider(42);
    final tickB = topicReplyPublishedTickProvider(99);
    final subA = container.listen(tickA, (_, _) {});
    final subB = container.listen(tickB, (_, _) {});
    addTearDown(() {
      subA.close();
      subB.close();
      container.dispose();
    });

    expect(container.read(tickA), 0);
    expect(container.read(tickB), 0);
    container.read(tickA.notifier).notifyPublished();
    expect(container.read(tickA), 1);
    expect(container.read(tickB), 0);
  });

  test('topicReplyEditedTickProvider broadcasts per tid independently from published tick', () {
    final container = ProviderContainer();
    final editA = topicReplyEditedTickProvider(42);
    final editB = topicReplyEditedTickProvider(99);
    final pubA = topicReplyPublishedTickProvider(42);
    final subEditA = container.listen(editA, (_, _) {});
    final subEditB = container.listen(editB, (_, _) {});
    final subPubA = container.listen(pubA, (_, _) {});
    addTearDown(() {
      subEditA.close();
      subEditB.close();
      subPubA.close();
      container.dispose();
    });

    container.read(editA.notifier).notifyPublished();
    expect(container.read(editA), 1);
    expect(container.read(editB), 0);
    expect(container.read(pubA), 0);
  });

  test(
    'stale single-page refresh response does not overwrite newer edited state',
    () async {
      final firstRequest = Completer<TopicDetailData>();
      final secondRequest = Completer<TopicDetailData>();
      var calls = 0;

      final repo = _FakeDetailRaceRepository(() {
        calls++;
        return calls == 1 ? firstRequest.future : secondRequest.future;
      });
      final container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      const key = (tid: 42, page: 1, authorid: null);
      final pageSub = container.listen(topicSinglePageProvider(key), (_, _) {});
      final editSub = container.listen(
        topicReplyEditedTickProvider(42),
        (_, _) {},
      );
      addTearDown(() {
        pageSub.close();
        editSub.close();
      });
      final notifier = container.read(topicSinglePageProvider(key).notifier);

      // 编辑前发出的旧请求尚未返回
      final staleFuture = notifier.refresh();

      // 期间编辑成功并触发了新的刷新且率先返回
      container
          .read(topicReplyEditedTickProvider(42).notifier)
          .notifyPublished();
      final freshFuture = notifier.refresh();
      secondRequest.complete(_buildSingleReplyDetail(42, '编辑后最新正文'));
      await freshFuture;

      expect(container.read(topicSinglePageProvider(key)).syncedEditVersion, 1);
      expect(
        container.read(topicSinglePageProvider(key)).replyList.first.content,
        '编辑后最新正文',
      );

      // 较早的旧请求晚到，必须被丢弃
      firstRequest.complete(_buildSingleReplyDetail(42, '编辑前旧正文'));
      await staleFuture;

      expect(container.read(topicSinglePageProvider(key)).syncedEditVersion, 1);
      expect(
        container.read(topicSinglePageProvider(key)).replyList.first.content,
        '编辑后最新正文',
      );
    },
  );

  test('首次加载被新请求取代时等待新请求的结果，不返回空的初始状态', () async {
    final requests = [
      Completer<TopicDetailData>(),
      Completer<TopicDetailData>(),
    ];
    var calls = 0;
    final repo = _FakeDetailRaceRepository(() => requests[calls++].future);
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    const key = (tid: 43, page: 1, authorid: null);
    final sub = container.listen(topicSinglePageProvider(key), (_, _) {});
    addTearDown(sub.close);
    final notifier = container.read(topicSinglePageProvider(key).notifier);

    final first = notifier.refresh();
    final second = notifier.refresh();
    // 已有请求进行中时不再发起新请求
    final joined = notifier.ensureLoaded();
    expect(calls, 2);

    requests[0].complete(_buildSingleReplyDetail(43, '旧正文'));
    requests[1].complete(_buildSingleReplyDetail(43, '新正文'));

    for (final state in await Future.wait([first, second, joined])) {
      expect(state.replyList.single.content, '新正文');
    }
  });

  test('markKnownFavourited initializes unknown state without overriding manual toggle', () async {
    final repository = _FakeFavouriteRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    final provider = topicFavouriteProvider(88);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(() {
      subscription.close();
      container.dispose();
    });

    final notifier = container.read(provider.notifier);
    notifier.markKnownFavourited(22);
    expect(container.read(provider).favourite, FavouriteStatus.favourited);

    // 首次点击即执行取消收藏而非重复添加
    expect(await notifier.toggleFavourite(), '删除成功');
    expect(container.read(provider).favourite, FavouriteStatus.notFavourited);
    expect(repository.calls, ['del 88 22']);

    // 手动取消后再调用 markKnownFavourited 不会覆盖已知未收藏状态
    notifier.markKnownFavourited(22);
    expect(container.read(provider).favourite, FavouriteStatus.notFavourited);
  });

  test(
    'cancelling favourite in detail removes matching topic from favourite list',
    () async {
      final repository = _FakeFavouriteRepository();
      final container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repository)],
      );
      final favouriteProvider = topicFavouriteProvider(88);
      final detailSub = container.listen(favouriteProvider, (_, _) {});
      final listSub = container.listen(
        favouriteTopicListProvider(22),
        (_, _) {},
      );
      addTearDown(() {
        detailSub.close();
        listSub.close();
        container.dispose();
      });

      container
          .read(favouriteTopicListProvider(22).notifier)
          .state = const FavouriteTopicListState(
        list: [
          Topic(tid: 88, subject: '已收藏帖'),
          Topic(tid: 99, subject: '另一帖'),
        ],
      );

      final notifier = container.read(favouriteProvider.notifier);
      notifier.markKnownFavourited(22);
      await notifier.toggleFavourite();

      expect(
        container.read(favouriteTopicListProvider(22)).list.map((t) => t.tid),
        [99],
      );
    },
  );

  test('topicSinglePageProvider and topicReplyEditedTickProvider auto-dispose after last listener closes and ignore late responses', () async {
    final pending = Completer<TopicDetailData>();
    final repo = _FakeDetailRaceRepository(() => pending.future);
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    const pageKey = (tid: 77, page: 1, authorid: null);
    final pageSub = container.listen(
      topicSinglePageProvider(pageKey),
      (_, _) {},
    );
    final editSub = container.listen(
      topicReplyEditedTickProvider(77),
      (_, _) {},
    );

    container.read(topicReplyEditedTickProvider(77).notifier).notifyPublished();
    expect(container.read(topicReplyEditedTickProvider(77)), 1);

    final future = container
        .read(topicSinglePageProvider(pageKey).notifier)
        .refresh();

    pageSub.close();
    editSub.close();
    await container.pump();

    expect(container.read(topicSinglePageProvider(pageKey).exists), isFalse);
    expect(container.read(topicReplyEditedTickProvider(77).exists), isFalse);

    // 迟到响应安全完成，不抛 UnmountedRefException
    pending.complete(_buildSingleReplyDetail(77, '迟到正文'));
    await future;
    expect(container.read(topicSinglePageProvider(pageKey).exists), isFalse);
  });

  test('cancelling favourite does not instantiate favouriteTopicListProvider when unmounted', () async {
    final repository = _FakeFavouriteRepository();
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);

    final favouriteProvider = topicFavouriteProvider(88);
    final favSub = container.listen(favouriteProvider, (_, _) {});
    addTearDown(favSub.close);

    final notifier = container.read(favouriteProvider.notifier);
    notifier.markKnownFavourited(22);
    await notifier.toggleFavourite();
    expect(container.read(favouriteTopicListProvider(22).exists), isFalse);
  });

  test('page 1 refresh renders main replies immediately without blocking on hot replies, then merges hot replies asynchronously', () async {
    final hot1 = Completer<TopicDetailData>();
    final hot2 = Completer<TopicDetailData>();
    final repo = _FakeDetailRaceRepository(
      () async => _buildSingleReplyDetail(
        55,
        '主楼正文',
        hotReplies: const [201, 202],
        userList: {'1': User(uid: 1, username: '楼主')},
      ),
      onGetTopicReplies: (pid) => pid == 201 ? hot1.future : hot2.future,
    );
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    const pageKey = (tid: 55, page: 1, authorid: null);
    final sub = container.listen(topicSinglePageProvider(pageKey), (_, _) {});
    addTearDown(sub.close);

    // refresh 立即返回，不必等待热评完成
    final firstState = await container
        .read(topicSinglePageProvider(pageKey).notifier)
        .refresh();
    expect(firstState.replyList.map((r) => r.content), ['主楼正文']);
    expect(firstState.hotReplyList, isEmpty);

    // 其中一条热评失败，另一条成功：成功的热评与用户仍应合并展示
    hot1.completeError(Exception('timeout'));
    hot2.complete(
      _buildSingleReplyDetail(
        55,
        '热门回复内容',
        pid: 202,
        userList: {'2': User(uid: 2, username: '热评作者')},
      ),
    );
    await Future<void>.delayed(Duration.zero);

    final merged = container.read(topicSinglePageProvider(pageKey));
    expect(merged.replyList.map((r) => r.content), ['主楼正文']);
    expect(merged.hotReplyList.map((r) => r.content), ['热门回复内容']);
    expect(merged.userList.map((u) => u.uid), containsAll([1, 2]));
  });

  test('stale hot reply responses from an earlier refresh are ignored after a newer refresh', () async {
    final staleHot = Completer<TopicDetailData>();
    var detailCall = 0;
    final repo = _FakeDetailRaceRepository(() async {
      detailCall++;
      if (detailCall == 1) {
        return _buildSingleReplyDetail(56, '旧主楼', hotReplies: const [301]);
      }
      return _buildSingleReplyDetail(56, '新主楼', hotReplies: const []);
    }, onGetTopicReplies: (_) => staleHot.future);
    final container = ProviderContainer(
      overrides: [topicRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    const pageKey = (tid: 56, page: 1, authorid: null);
    final sub = container.listen(topicSinglePageProvider(pageKey), (_, _) {});
    addTearDown(sub.close);
    final notifier = container.read(topicSinglePageProvider(pageKey).notifier);

    await notifier.refresh();
    await notifier.refresh();
    expect(
      container.read(topicSinglePageProvider(pageKey)).replyList.first.content,
      '新主楼',
    );

    // 第一轮热评迟到，必须被丢弃
    staleHot.complete(_buildSingleReplyDetail(56, '过期热评', pid: 301));
    await Future<void>.delayed(Duration.zero);

    final latest = container.read(topicSinglePageProvider(pageKey));
    expect(latest.replyList.first.content, '新主楼');
    expect(latest.hotReplyList, isEmpty);
  });

  test(
    'in-flight hot replies safely complete after page provider auto-disposes',
    () async {
      final hotCompleter = Completer<TopicDetailData>();
      final repo = _FakeDetailRaceRepository(
        () async => _buildSingleReplyDetail(57, '主楼', hotReplies: const [401]),
        onGetTopicReplies: (_) => hotCompleter.future,
      );
      final container = ProviderContainer(
        overrides: [topicRepositoryProvider.overrideWithValue(repo)],
      );
      addTearDown(container.dispose);

      const pageKey = (tid: 57, page: 1, authorid: null);
      final sub = container.listen(topicSinglePageProvider(pageKey), (_, _) {});
      await container.read(topicSinglePageProvider(pageKey).notifier).refresh();

      sub.close();
      await container.pump();
      expect(container.read(topicSinglePageProvider(pageKey).exists), isFalse);

      hotCompleter.complete(_buildSingleReplyDetail(57, '热评', pid: 401));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(topicSinglePageProvider(pageKey).exists), isFalse);
    },
  );

  test('TopicDetailNotifier retains at most maxRetainedPages using LRU and disposes evicted pages', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    const detailKey = (tid: 88, authorid: null);
    final detailProvider = topicDetailProvider(detailKey);
    final sub = container.listen(detailProvider, (_, _) {});
    addTearDown(sub.close);

    final notifier = container.read(detailProvider.notifier);
    notifier.updateMetadata(maxPage: 20, maxFloor: 400, topic: null);

    // 依次翻到第 1..6 页：全部保留
    for (var p = 1; p <= TopicDetailNotifier.maxRetainedPages; p++) {
      notifier.setCurrentPage(p);
    }
    expect(notifier.retainedPages, [1, 2, 3, 4, 5, 6]);

    // 重新访问第 1 页使其成为最近使用，随后翻到第 7 页：应淘汰第 2 页而非第 1 页
    notifier.retainPage(1);
    notifier.setCurrentPage(7);
    await container.pump();

    expect(notifier.retainedPages, [3, 4, 5, 6, 1, 7]);
    expect(
      container.read(
        topicSinglePageProvider((tid: 88, page: 2, authorid: null)).exists,
      ),
      isFalse,
    );
    expect(
      container.read(
        topicSinglePageProvider((tid: 88, page: 1, authorid: null)).exists,
      ),
      isTrue,
    );
    expect(
      container.read(
        topicSinglePageProvider((tid: 88, page: 7, authorid: null)).exists,
      ),
      isTrue,
    );
  });
}
