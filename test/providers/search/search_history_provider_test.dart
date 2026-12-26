import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/providers/search/search_history_provider.dart';
import 'package:flutter_nga/providers/search/search_options_provider.dart';

import '../../test_utils/preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer createContainer() {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    return container;
  }

  test('搜索选项对应到各自的分类', () {
    SearchHistoryType typeOf(int first, [int user = USER_RADIO_NAME]) =>
        SearchHistoryType.of(
          SearchOptionsState(firstRadio: first, userRadio: user),
        );

    expect(typeOf(FIRST_RADIO_TOPIC), SearchHistoryType.topic);
    expect(typeOf(FIRST_RADIO_FORUM), SearchHistoryType.forum);
    expect(typeOf(FIRST_RADIO_USER), SearchHistoryType.userName);
    expect(typeOf(FIRST_RADIO_USER, USER_RADIO_UID), SearchHistoryType.userId);
  });

  test('最近搜索的在最前，重复关键词移到最前，忽略空白', () async {
    setUpTestPreferences();
    final container = createContainer();
    final provider = searchHistoryProvider(SearchHistoryType.topic);
    final notifier = container.read(provider.notifier);

    await notifier.add('魔兽');
    await notifier.add('炉石');
    await notifier.add(' 魔兽 ');
    await notifier.add('  ');

    expect(container.read(provider), ['魔兽', '炉石']);
  });

  test('超出上限时丢弃最旧的记录', () async {
    setUpTestPreferences();
    final container = createContainer();
    final provider = searchHistoryProvider(SearchHistoryType.topic);
    final notifier = container.read(provider.notifier);

    for (var i = 0; i <= SearchHistoryNotifier.maxCount; i++) {
      await notifier.add('$i');
    }

    final history = container.read(provider);
    expect(history, hasLength(SearchHistoryNotifier.maxCount));
    expect(history.first, '${SearchHistoryNotifier.maxCount}');
    expect(history.last, '1');
  });

  test('各分类互不影响，重启后保留', () async {
    setUpTestPreferences();
    final first = createContainer();
    for (final type in SearchHistoryType.values) {
      await first
          .read(searchHistoryProvider(type).notifier)
          .add('关键词${type.name}');
    }
    await first
        .read(searchHistoryProvider(SearchHistoryType.userId).notifier)
        .clear();

    AppPreferences.resetForTesting();
    final second = createContainer();
    for (final type in SearchHistoryType.values) {
      second.read(searchHistoryProvider(type));
    }
    await pumpEventQueue();

    for (final type in SearchHistoryType.values) {
      expect(
        second.read(searchHistoryProvider(type)),
        type == SearchHistoryType.userId ? isEmpty : ['关键词${type.name}'],
      );
    }
  });

  test('读取完成前的新搜索不会覆盖已有记录', () async {
    setUpTestPreferences(
      current: {
        PrefsKeys.searchHistoryTopic: ['旧一', '旧二'],
      },
    );
    final container = createContainer();
    final provider = searchHistoryProvider(SearchHistoryType.topic);

    final adding = container.read(provider.notifier).add('新');
    expect(container.read(provider), isEmpty);
    await adding;

    expect(container.read(provider), ['新', '旧一', '旧二']);
  });

  test('删除单条', () async {
    setUpTestPreferences(
      current: {
        PrefsKeys.searchHistoryForum: ['甲', '乙'],
      },
    );
    final container = createContainer();
    final provider = searchHistoryProvider(SearchHistoryType.forum);

    await container.read(provider.notifier).remove('甲');

    expect(container.read(provider), ['乙']);
    final prefs = await AppPreferences.instance();
    expect(prefs.getStringList(PrefsKeys.searchHistoryForum), ['乙']);
  });
}
