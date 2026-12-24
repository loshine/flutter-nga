import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoAlertDialog, CupertinoDialogAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/settings/design_style_provider.dart';
import 'package:flutter_nga/ui/page/publish/anonymous_confirm_dialog.dart';
import 'package:flutter_nga/utils/theme_builder.dart';

class _FakeUserRepository extends Fake implements UserRepository {
  _FakeUserRepository(this.loadMoney, {this.loggedIn = true});

  final Future<int?> Function() loadMoney;
  final bool loggedIn;
  final queriedUids = <String?>[];

  @override
  Future<CacheUser?> getDefaultUser() async =>
      loggedIn ? CacheUser('1001', 'cid', '测试账号', true) : null;

  @override
  Future<UserInfo> getUserInfoByUid(String? uid) async {
    queriedUids.add(uid);
    return UserInfo(uid: 1001, money: await loadMoney());
  }
}

void main() {
  late List<bool> results;

  setUp(() => results = []);

  Future<void> openDialog(
    WidgetTester tester,
    UserRepository repository, {
    bool isNewTopic = false,
    AppDesignStyle style = AppDesignStyle.material,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [userRepositoryProvider.overrideWithValue(repository)],
        child: AppDesignStyleScope(
          style: style,
          nativeLiquidGlassSupported: false,
          macTitlebarInset: 0,
          child: MaterialApp(
            theme: ThemeBuilder.applyDesignStyle(
              ThemeBuilder.buildLightTheme(Colors.brown),
              isAppleStyle: style == AppDesignStyle.apple,
            ),
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () async => results.add(
                  await AnonymousConfirmDialog.show(
                    context,
                    isNewTopic: isNewTopic,
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  bool confirmEnabled(WidgetTester tester) => tester
      .widget<FilledButton>(find.widgetWithText(FilledButton, '开启'))
      .enabled;

  testWidgets('余额返回前显示查询中且不能开启，返回后显示余额', (tester) async {
    final money = Completer<int?>();
    final repository = _FakeUserRepository(() => money.future);
    await openDialog(tester, repository);

    expect(find.textContaining('匿名回复需要 100\u2060\uFFFC'), findsOneWidget);
    expect(
      find.textContaining('匿名发布的内容如果违反版规将会加重处罚\n\n因为很重要所以再说一次，加 重 处 罚'),
      findsOneWidget,
    );
    expect(find.textContaining('当前余额查询中'), findsOneWidget);
    expect(confirmEnabled(tester), isFalse);

    money.complete(212453);
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        '当前余额 21\u2060\uFFFC 24\u2060\uFFFC 53\u2060\uFFFC。\n',
      ),
      findsOneWidget,
    );
    expect(repository.queriedUids, ['1001']);

    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  for (final (isNewTopic, cost) in [(false, 100), (true, 5000)]) {
    final label = isNewTopic ? '发布主题' : '回复';
    testWidgets('$label余额刚好 $cost 铜币可以开启', (tester) async {
      await openDialog(
        tester,
        _FakeUserRepository(() async => cost),
        isNewTopic: isNewTopic,
      );
      expect(
        find.textContaining('匿名$label需要 $cost\u2060\uFFFC'),
        findsOneWidget,
      );
      expect(confirmEnabled(tester), isTrue);
    });

    testWidgets('$label余额差 1 铜币时提示不足且不能开启', (tester) async {
      await openDialog(
        tester,
        _FakeUserRepository(() async => cost - 1),
        isNewTopic: isNewTopic,
      );
      expect(find.textContaining('铜币不足'), findsOneWidget);
      expect(confirmEnabled(tester), isFalse);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(results, [false]);
    });
  }

  for (final (name, repository) in [
    ('请求出错', _FakeUserRepository(() async => throw Exception('网络错误'))),
    ('缺少余额字段', _FakeUserRepository(() async => null)),
    ('未登录', _FakeUserRepository(() async => 1, loggedIn: false)),
  ]) {
    testWidgets('余额获取失败（$name）时说明情况，仍可开启', (tester) async {
      await openDialog(tester, repository);
      expect(find.textContaining('余额获取失败'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('开启'));
      await tester.pumpAndSettle();
      expect(results, [true]);
    });
  }

  testWidgets('点击弹窗外部关闭视为不开启', (tester) async {
    await openDialog(tester, _FakeUserRepository(() async => 212453));
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(results, [false]);
  });

  testWidgets('横屏高度不足时正文可滚动且按钮可见', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(640, 280);
    addTearDown(tester.view.reset);
    await openDialog(tester, _FakeUserRepository(() async => 212453));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('开启'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('Apple 风格同样在余额不足时禁用开启', (tester) async {
    await openDialog(
      tester,
      _FakeUserRepository(() async => 99),
      style: AppDesignStyle.apple,
    );
    expect(find.byType(CupertinoAlertDialog), findsOneWidget);
    expect(find.textContaining('铜币不足，当前余额 99\u2060\uFFFC，'), findsOneWidget);
    final action = tester.widget<CupertinoDialogAction>(
      find.widgetWithText(CupertinoDialogAction, '开启'),
    );
    expect(action.onPressed, isNull);
  });
}
