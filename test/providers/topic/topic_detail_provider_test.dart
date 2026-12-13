import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/data/repository/topic_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/topic/favourite_topic_list_provider.dart';
import 'package:flutter_nga/providers/topic/topic_detail_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeFavouriteRepository implements TopicRepository {
  final calls = <String>[];

  @override
  Future<String?> addFavouriteTopic(int? tid) async {
    calls.add('add $tid');
    return '收藏成功';
  }

  @override
  Future<String?> deleteFavouriteTopic(int? tid, int? page) async {
    calls.add('del $tid $page');
    return '删除成功';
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
    expect(repository.calls, ['add 9', 'del 9 1']);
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
    expect(repository.calls, ['add 9']);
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

  test('notifyReplyPublished only ticks when on the latest page', () {
    final container = ProviderContainer();
    const key = (tid: 42, authorid: null);
    final provider = topicDetailProvider(key);
    final subscription = container.listen(provider, (_, _) {});
    addTearDown(() {
      subscription.close();
      container.dispose();
    });

    final notifier = container.read(provider.notifier);
    notifier.updateMetadata(maxPage: 3, maxFloor: 50, topic: null);

    // 不在最后一页时不触发刷新
    notifier.setCurrentPage(1);
    notifier.notifyReplyPublished();
    expect(container.read(provider).latestPageRefreshTick, 0);

    notifier.setCurrentPage(2);
    notifier.notifyReplyPublished();
    expect(container.read(provider).latestPageRefreshTick, 0);

    // 处于最后一页时递增刷新信号
    notifier.setCurrentPage(3);
    notifier.notifyReplyPublished();
    expect(container.read(provider).latestPageRefreshTick, 1);
  });

  test('notifyReplyPublished in author view also notifies full view when on latest page', () {
    final container = ProviderContainer();
    const fullKey = (tid: 42, authorid: null);
    const authorKey = (tid: 42, authorid: 99);
    final fullProvider = topicDetailProvider(fullKey);
    final authorProvider = topicDetailProvider(authorKey);
    final authorSub = container.listen(authorProvider, (_, _) {});
    addTearDown(() {
      authorSub.close();
      container.dispose();
    });

    // 全帖未挂载时，只看他发帖不会影响未挂载的全帖状态；挂载且处于末页时同步刷新
    container.read(authorProvider.notifier).notifyReplyPublished();
    expect(container.read(authorProvider).latestPageRefreshTick, 1);

    final fullSub = container.listen(fullProvider, (_, _) {});
    addTearDown(fullSub.close);
    expect(container.read(fullProvider).latestPageRefreshTick, 0);
    container
        .read(fullProvider.notifier)
        .updateMetadata(maxPage: 3, maxFloor: 50, topic: null);
    container.read(fullProvider.notifier).setCurrentPage(3);

    container.read(authorProvider.notifier).notifyReplyPublished();
    expect(container.read(fullProvider).latestPageRefreshTick, 1);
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
    notifier.markKnownFavourited();
    expect(container.read(provider).favourite, FavouriteStatus.favourited);

    // 首次点击即执行取消收藏而非重复添加
    expect(await notifier.toggleFavourite(), '删除成功');
    expect(container.read(provider).favourite, FavouriteStatus.notFavourited);
    expect(repository.calls, ['del 88 1']);

    // 手动取消后再调用 markKnownFavourited 不会覆盖已知未收藏状态
    notifier.markKnownFavourited();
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
      final listSub = container.listen(favouriteTopicListProvider, (_, _) {});
      addTearDown(() {
        detailSub.close();
        listSub.close();
        container.dispose();
      });

      container
          .read(favouriteTopicListProvider.notifier)
          .state = const FavouriteTopicListState(
        list: [
          Topic(tid: 88, subject: '已收藏帖'),
          Topic(tid: 99, subject: '另一帖'),
        ],
      );

      final notifier = container.read(favouriteProvider.notifier);
      notifier.markKnownFavourited();
      await notifier.toggleFavourite();

      expect(
        container.read(favouriteTopicListProvider).list.map((t) => t.tid),
        [99],
      );
    },
  );
}
