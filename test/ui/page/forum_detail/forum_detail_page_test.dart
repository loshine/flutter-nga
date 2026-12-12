import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/child_forum.dart';
import 'package:flutter_nga/data/entity/topic.dart';
import 'package:flutter_nga/providers/forum/favourite_forum_list_provider.dart';
import 'package:flutter_nga/providers/forum/forum_detail_provider.dart';
import 'package:flutter_nga/providers/settings/blocklist_settings_provider.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/providers/settings/interface_settings_provider.dart';
import 'package:flutter_nga/providers/topic/topic_history_provider.dart';
import 'package:flutter_nga/ui/page/forum_detail/forum_detail_page.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

import '../../../test_utils/widget_test_helpers.dart';

class _ControllableForumDetailNotifier extends ForumDetailNotifier {
  _ControllableForumDetailNotifier(super.key, this._onRefresh);

  final ForumDetailState Function(ForumDetailKey key) _onRefresh;

  @override
  ForumDetailState build() => ForumDetailState.initial();

  @override
  Future<ForumDetailState> refresh() async {
    state = _onRefresh(key);
    return state;
  }

  void setForumInfo(ForumInfo info) {
    state = state.copyWith(info: info);
  }
}

class _FakeFavouriteForumListNotifier extends FavouriteForumListNotifier {
  @override
  FavouriteForumListState build() => const FavouriteForumListState();
}

class _FakeReadTopicIdsNotifier extends ReadTopicIdsNotifier {
  @override
  Set<int> build() => const {};
}

class _FakeBlocklistNotifier extends BlocklistSettingsNotifier {
  @override
  BlocklistSettingsState build() => const BlocklistSettingsState();
}

class _FakeInterfaceSettingsNotifier extends InterfaceSettingsNotifier {
  @override
  InterfaceSettingsState build() => const InterfaceSettingsState();
}

void main() {
  Future<ProviderContainer> pumpForumPage(
    WidgetTester tester, {
    required List<ChildForum> subForums,
    AppDesignStyle style = AppDesignStyle.material,
  }) async {
    final container = ProviderContainer(
      overrides: [
        forumDetailProvider.overrideWith2(
          (key) => _ControllableForumDetailNotifier(
            key,
            (k) => ForumDetailState(
              page: 1,
              maxPage: 1,
              list: const [
                Topic(
                  tid: 1,
                  fid: -7955747,
                  type: 0,
                  subject: '测试主题',
                  author: '测试作者',
                  replies: 5,
                  lastPost: 1700000000,
                ),
              ],
              info: ForumInfo(fid: k.fid, subForums: subForums),
            ),
          ),
        ),
        favouriteForumListProvider.overrideWith(
          _FakeFavouriteForumListNotifier.new,
        ),
        readTopicIdsProvider.overrideWith(_FakeReadTopicIdsNotifier.new),
        blocklistSettingsProvider.overrideWith(_FakeBlocklistNotifier.new),
        interfaceSettingsProvider.overrideWith(
          _FakeInterfaceSettingsNotifier.new,
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: AppDesignStyleScope(
          style: style,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.buildLightTheme(Colors.brown),
            home: const ForumDetailPage(fid: -7955747, name: '晴风村', type: 0),
          ),
        ),
      ),
    );
    await settleFrames(tester);
    return container;
  }

  testWidgets('无子版块时隐藏「子版」Tab（Material 与 Apple 风格）', (tester) async {
    await pumpForumPage(tester, subForums: const []);
    expect(find.text('最新'), findsOneWidget);
    expect(find.text('精华'), findsOneWidget);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);

    await pumpForumPage(
      tester,
      subForums: const [],
      style: AppDesignStyle.apple,
    );
    expect(find.text('最新'), findsOneWidget);
    expect(find.text('精华'), findsOneWidget);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('有子版块时显示「子版」Tab，子版消失时平滑回退到「最新」', (tester) async {
    final child = ChildForum(101, '测试子版块', 202, parentId: -7955747);
    final container = await pumpForumPage(tester, subForums: [child]);

    expect(find.text('最新'), findsOneWidget);
    expect(find.text('精华'), findsOneWidget);
    expect(find.text('子版'), findsOneWidget);

    // 切换到「子版」Tab 可正常展示子版块条目
    await tester.tap(find.text('子版'));
    await settleFrames(tester);
    expect(find.text('测试子版块'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 子版块被清空后，隐藏「子版」Tab 且无 TabController 越界异常
    final notifier = container.read(
      forumDetailProvider((fid: -7955747, type: 0, recommend: false)).notifier,
    ) as _ControllableForumDetailNotifier;
    notifier.setForumInfo(const ForumInfo(fid: -7955747, subForums: []));
    await settleFrames(tester);

    expect(find.text('子版'), findsNothing);
    expect(find.text('测试主题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Apple 风格下有子版切换到无子版平滑回退，且「精华」Tab 在 2->3->2 切换中保持选中', (
    tester,
  ) async {
    final child = ChildForum(101, 'Apple子版', 202, parentId: -7955747);
    final container = await pumpForumPage(
      tester,
      subForums: [child],
      style: AppDesignStyle.apple,
    );

    expect(find.text('子版'), findsOneWidget);
    await tester.tap(find.text('子版'));
    await settleFrames(tester);
    expect(find.text('Apple子版'), findsOneWidget);

    final notifier = container.read(
      forumDetailProvider((fid: -7955747, type: 0, recommend: false)).notifier,
    ) as _ControllableForumDetailNotifier;

    // 3 -> 2：当前在「子版」时安全回退到「最新」
    notifier.setForumInfo(const ForumInfo(fid: -7955747, subForums: []));
    await settleFrames(tester);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);

    // 切到「精华」后动态经历 2 -> 3 -> 2，仍保持在「精华」无异常
    await tester.tap(find.text('精华'));
    await settleFrames(tester);
    notifier.setForumInfo(ForumInfo(fid: -7955747, subForums: [child]));
    await settleFrames(tester);
    expect(find.text('子版'), findsOneWidget);
    notifier.setForumInfo(const ForumInfo(fid: -7955747, subForums: []));
    await settleFrames(tester);
    expect(find.text('子版'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
