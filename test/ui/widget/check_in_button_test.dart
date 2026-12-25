import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';

import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/notification/unread_count_provider.dart';
import 'package:flutter_nga/ui/page/mine/mine_page.dart';
import 'package:flutter_nga/ui/page/settings/settings_page.dart';
import 'package:flutter_nga/ui/widget/check_in_button.dart';

import '../../test_utils/fake_check_in.dart';
import '../../test_utils/preferences.dart';
import '../../test_utils/widget_test_helpers.dart';

class _FixedHeaderNotifier extends HomeDrawerHeaderNotifier {
  _FixedHeaderNotifier(this._user);

  final UserInfo? _user;

  @override
  UserInfo? build() => _user;

  @override
  Future<void> refresh() async {}
}

class _NoUnreadNotifier extends UnreadCountNotifier {
  @override
  Future<void> refresh() async {}
}

void main() {
  late FakeCheckInRepository checkIns;

  setUp(() => checkIns = FakeCheckInRepository());

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    bool loggedIn = true,
    double textScale = 1,
  }) async {
    setUpTestPreferences();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...checkInOverrides(
            users: FakeLoginUserRepository(
              loggedIn ? fakeLoginUser('1') : null,
            ),
            checkIns: checkIns,
          ),
          homeDrawerHeaderProvider.overrideWith(
            () => _FixedHeaderNotifier(
              loggedIn ? const UserInfo(uid: 1, username: '测试用户') : null,
            ),
          ),
          unreadCountProvider.overrideWith(_NoUnreadNotifier.new),
        ],
        child: ToastificationWrapper(
          child: MaterialApp(
            builder: (context, child) => MediaQuery.withClampedTextScaling(
              minScaleFactor: textScale,
              maxScaleFactor: textScale,
              child: child!,
            ),
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('点击签到后显示进度、天数和提示', (tester) async {
    checkIns.gate = Completer<void>();
    await pump(tester, const MinePage());
    expect(find.textContaining('连续'), findsNothing);

    await tester.tap(find.text('签到'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    checkIns.gate!.complete();
    await settleFrames(tester, frames: 5);
    expect(find.text('已签到'), findsOneWidget);
    expect(find.text('连续 3 天 · 累计 120 天'), findsOneWidget);
    expect(find.text('签到成功，已连续 3 天'), findsOneWidget);
    await cleanUpToasts(tester);
  });

  testWidgets('今天在别处签过时只显示已签到', (tester) async {
    checkIns.alreadyCheckedIn = true;
    await pump(tester, const MinePage());
    await tester.tap(find.text('签到'));
    await settleFrames(tester, frames: 5);

    expect(find.text('今天已经签到过了'), findsOneWidget);
    expect(find.text('已签到'), findsOneWidget);
    expect(find.textContaining('连续'), findsNothing);
    await cleanUpToasts(tester);
  });

  testWidgets('失败时提示原因，按钮恢复可点', (tester) async {
    checkIns.error = '你必须先登录论坛';
    await pump(tester, const MinePage());
    await tester.tap(find.text('签到'));
    await settleFrames(tester, frames: 5);

    expect(find.text('你必须先登录论坛'), findsOneWidget);
    expect(find.text('签到'), findsOneWidget);
    await cleanUpToasts(tester);
  });

  testWidgets('未登录时不显示签到按钮', (tester) async {
    await pump(tester, const MinePage(), loggedIn: false);
    expect(find.text('签到'), findsNothing);
  });

  testWidgets('窄屏大字号下用户卡片不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, const MinePage(), textScale: 1.6);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('签到'));
    await settleFrames(tester, frames: 5);
    expect(find.text('已签到'), findsOneWidget);
    await cleanUpToasts(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('侧边栏图标按钮签到后不能再点', (tester) async {
    await pump(tester, const Center(child: CheckInIconButton()));
    await tester.tap(find.byTooltip('签到'));
    await settleFrames(tester, frames: 5);

    expect(find.byTooltip('已签到'), findsOneWidget);
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNull,
    );
    await cleanUpToasts(tester);
  });

  testWidgets('在设置中打开自动签到后立即签到', (tester) async {
    await pump(tester, const SettingsPage());
    expect(checkIns.requestedUids, isEmpty);

    await tester.tap(find.text('自动签到'));
    await settleFrames(tester, frames: 5);
    expect(checkIns.requestedUids, ['1']);
    expect(find.text('签到成功，已连续 3 天'), findsOneWidget);
    await cleanUpToasts(tester);
  });
}
