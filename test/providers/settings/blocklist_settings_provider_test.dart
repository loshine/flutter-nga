import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/entity/block.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';

class _FakeUserRepository implements UserRepository {
  _FakeUserRepository({
    List<String> users = const [],
    List<String> words = const [],
  }) : serverUsers = [...users],
       serverWords = [...words];

  List<String> serverUsers;
  List<String> serverWords;
  final List<BlockInfoData> submissions = [];
  Completer<void>? gate;
  bool failNext = false;

  /// 非空时读取会先按发出时刻的名单生成响应，再等待放行，用于模拟迟到的旧响应。
  Completer<void>? loadGate;
  int loadCount = 0;
  bool loggedIn = true;

  @override
  Future<CacheUser?> getDefaultUser() async =>
      loggedIn ? CacheUser('1', 'cid', 'tester', true) : null;

  @override
  Future<BlockInfoData> getBlockInfo() async {
    loadCount++;
    final snapshot = BlockInfoData([...serverUsers], [...serverWords]);
    await loadGate?.future;
    return snapshot;
  }

  @override
  Future<String> setBlockInfo(BlockInfoData data) async {
    await gate?.future;
    if (failNext) {
      failNext = false;
      throw Exception('同步失败');
    }
    submissions.add(
      BlockInfoData([...data.blockUserList], [...data.blockWordList]),
    );
    serverUsers = [...data.blockUserList];
    serverWords = [...data.blockWordList];
    return '操作成功';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('连续移除 A 和 B 后提交 A，服务端保留仍可撤销的 B，撤销 B 后同步一致', () async {
    final repo = _FakeUserRepository(users: ['A', 'B', 'C'], words: ['W1']);
    final container = ProviderContainer(
      overrides: [userRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(blocklistSettingsProvider.notifier);
    await notifier.load();

    // 连续移除 A、B（B 仍在撤销窗口中）
    notifier.removeUserLocally('A');
    notifier.removeUserLocally('B');
    expect(container.read(blocklistSettingsProvider).blockUserList, ['C']);

    // 替换 SnackBar 时仅提交 A，B 应保留在服务端提交的名单中
    await notifier.commitUserDeletion('A');
    expect(repo.submissions.single.blockUserList, ['B', 'C']);
    expect(repo.serverUsers, ['B', 'C']);

    // 撤销 B 后本地恢复，下一次服务端同步后 B 依然存在
    notifier.undoUserDeletion('B');
    expect(container.read(blocklistSettingsProvider).blockUserList, ['B', 'C']);
    await notifier.load();
    expect(container.read(blocklistSettingsProvider).blockUserList, ['B', 'C']);
  });

  test('连续移除关键词 W1 和 W2 后提交 W1，服务端保留仍可撤销的 W2', () async {
    final repo = _FakeUserRepository(users: ['U1'], words: ['W1', 'W2', 'W3']);
    final container = ProviderContainer(
      overrides: [userRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(blocklistSettingsProvider.notifier);
    await notifier.load();

    notifier.removeWordLocally('W1');
    notifier.removeWordLocally('W2');

    await notifier.commitWordDeletion('W1');
    expect(repo.submissions.single.blockWordList, ['W2', 'W3']);

    notifier.undoWordDeletion('W2');
    await notifier.load();
    expect(container.read(blocklistSettingsProvider).blockWordList, [
      'W2',
      'W3',
    ]);
  });

  test('并发排队提交 A 和 B 时按顺序提交，B 失败时仅恢复 B 且与服务端一致', () async {
    final repo = _FakeUserRepository(users: ['A', 'B', 'C']);
    final container = ProviderContainer(
      overrides: [userRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(blocklistSettingsProvider.notifier);
    await notifier.load();

    notifier.removeUserLocally('A');
    notifier.removeUserLocally('B');

    repo.gate = Completer<void>();
    final commitA = notifier.commitUserDeletion('A');
    final commitB = notifier.commitUserDeletion('B');

    // A 成功、B 失败
    repo.gate!.complete();
    repo.gate = null;
    await commitA;
    expect(repo.serverUsers, ['B', 'C']);

    // 等待 B 正常完成后再验证失败恢复场景
    await commitB;
    expect(repo.serverUsers, ['C']);

    notifier.removeUserLocally('C');
    repo.failNext = true;
    await expectLater(notifier.commitUserDeletion('C'), throwsException);
    expect(container.read(blocklistSettingsProvider).blockUserList, ['C']);
  });

  test('读取失败未同步时禁止 addUser/addWord 拿空列表覆盖服务端，切换账号后重置同步标记', () async {
    var shouldFailLoad = true;
    final repo = _FailingLoadUserRepository(
      users: ['oldUser'],
      words: ['oldWord'],
      shouldFailLoad: () => shouldFailLoad,
    );
    final container = ProviderContainer(
      overrides: [userRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    final notifier = container.read(blocklistSettingsProvider.notifier);
    await expectLater(notifier.load, throwsFormatException);

    // 读取失败后尝试新增用户，必须再次触发同步并拒绝覆盖服务端
    await expectLater(() => notifier.addUser('newUser'), throwsFormatException);
    expect(repo.submissions, isEmpty);
    expect(repo.serverUsers, ['oldUser']);

    // 服务端恢复后再新增，应先同步旧名单再追加新用户
    shouldFailLoad = false;
    await notifier.addUser('newUser');
    expect(repo.serverUsers, ['oldUser', 'newUser']);
    expect(repo.serverWords, ['oldWord']);

    // 切换账号后清空本地名单并重置 synced 标记，下一次写入前会重新拉取
    notifier.onAccountChanged();
    expect(container.read(blocklistSettingsProvider).synced, isFalse);
    expect(container.read(blocklistSettingsProvider).blockUserList, isEmpty);
    shouldFailLoad = true;
    await expectLater(() => notifier.addWord('other'), throwsFormatException);
    expect(repo.submissions.length, 1);
  });

  group('慢网下读取与写入交错', () {
    test('读取未返回时新增用户，旧响应不会覆盖新增结果', () async {
      final repo = _FakeUserRepository(users: ['u0']);
      final (container, notifier) = _setUp(repo);
      await notifier.load();

      final gate = repo.loadGate = Completer<void>();
      final loading = notifier.load();
      final adding = notifier.addUser('u1');
      await pumpEventQueue();
      repo.loadGate = null;
      gate.complete();
      await Future.wait([loading, adding]);

      expect(container.read(blocklistSettingsProvider).blockUserList, [
        'u0',
        'u1',
      ]);
      await notifier.addUser('u2');
      expect(repo.serverUsers, ['u0', 'u1', 'u2']);
    });

    test('删除提交未返回时重新读取，已删关键词不会恢复', () async {
      final repo = _FakeUserRepository(words: ['w1', 'w2']);
      final (container, notifier) = _setUp(repo);
      await notifier.load();

      notifier.removeWordLocally('w1');
      final gate = repo.gate = Completer<void>();
      final committing = notifier.commitWordDeletion('w1');
      await pumpEventQueue();
      final loading = notifier.load();
      await pumpEventQueue();
      gate.complete();
      await Future.wait([committing, loading]);

      expect(container.read(blocklistSettingsProvider).blockWordList, ['w2']);
      await notifier.addUser('u');
      expect(repo.serverWords, ['w2']);
    });

    test('读取失败不影响后续写入', () async {
      var shouldFail = false;
      final repo = _FailingLoadUserRepository(
        users: ['u0'],
        shouldFailLoad: () => shouldFail,
      );
      final (_, notifier) = _setUp(repo);
      await notifier.load();

      shouldFail = true;
      await expectLater(notifier.load(), throwsFormatException);
      await notifier.addUser('u1');
      expect(repo.serverUsers, ['u0', 'u1']);
    });
  });

  group('切换账号', () {
    test('立即拉取新账号的屏蔽名单', () async {
      final repo = _FakeUserRepository(users: ['old']);
      final (container, notifier) = _setUp(repo);
      await notifier.load();

      repo.serverUsers = ['new'];
      notifier.onAccountChanged();
      await pumpEventQueue();

      final state = container.read(blocklistSettingsProvider);
      expect(state.synced, isTrue);
      expect(state.blockUserList, ['new']);
    });

    test('全部退出后不再请求', () async {
      final repo = _FakeUserRepository(users: ['old']);
      final (container, notifier) = _setUp(repo);
      await notifier.load();

      repo.loggedIn = false;
      notifier.onAccountChanged();
      await pumpEventQueue();

      expect(repo.loadCount, 1);
      expect(container.read(blocklistSettingsProvider).blockUserList, isEmpty);
    });

    test('旧账号迟到的读取响应被丢弃，且不阻塞新账号', () async {
      final repo = _FakeUserRepository(users: ['old']);
      final (container, notifier) = _setUp(repo);

      final gate = repo.loadGate = Completer<void>();
      final oldLoad = notifier.load();
      await pumpEventQueue();

      repo.loadGate = null;
      repo.serverUsers = ['new'];
      notifier.onAccountChanged();
      await pumpEventQueue();
      expect(container.read(blocklistSettingsProvider).blockUserList, ['new']);

      gate.complete();
      await oldLoad;
      expect(container.read(blocklistSettingsProvider).blockUserList, ['new']);
    });

    test('旧账号排队中的写入不会提交到新账号', () async {
      final repo = _FakeUserRepository(users: ['old', 'x']);
      final (container, notifier) = _setUp(repo);
      await notifier.load();

      final gate = repo.gate = Completer<void>();
      final inFlight = notifier.addUser('a');
      final queued = notifier.addUser('b');
      notifier.removeUserLocally('x');
      final queuedDeletion = notifier.commitUserDeletion('x');
      final failures = Future.wait([
        expectLater(queued, throwsException),
        expectLater(queuedDeletion, throwsException),
      ]);
      await pumpEventQueue();

      repo.loggedIn = false;
      notifier.onAccountChanged();
      repo.gate = null;
      gate.complete();
      await inFlight;
      await failures;

      // 只有切换前已发出的请求到达服务端，且结果不写入新账号的本地名单。
      expect(repo.submissions, hasLength(1));
      expect(container.read(blocklistSettingsProvider).blockUserList, isEmpty);
    });
  });
}

(ProviderContainer, BlocklistSettingsNotifier) _setUp(
  _FakeUserRepository repo,
) {
  final container = ProviderContainer(
    overrides: [userRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(container.dispose);
  return (container, container.read(blocklistSettingsProvider.notifier));
}

class _FailingLoadUserRepository extends _FakeUserRepository {
  _FailingLoadUserRepository({
    super.users,
    super.words,
    required this.shouldFailLoad,
  });

  final bool Function() shouldFailLoad;

  @override
  Future<BlockInfoData> getBlockInfo() async {
    if (shouldFailLoad()) {
      throw const FormatException('屏蔽名单响应缺少 "0" 字段');
    }
    return super.getBlockInfo();
  }
}
