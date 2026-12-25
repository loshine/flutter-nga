import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_nga/data/core/app_preferences.dart';
import 'package:flutter_nga/data/entity/check_in.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/settings/auto_check_in_provider.dart';
import 'package:flutter_nga/providers/user/check_in_provider.dart';

import '../../test_utils/fake_check_in.dart';
import '../../test_utils/preferences.dart';

void main() {
  late FakeLoginUserRepository users;
  late FakeCheckInRepository checkIns;
  late DateTime now;

  setUp(() {
    users = FakeLoginUserRepository(fakeLoginUser('1'));
    checkIns = FakeCheckInRepository();
    now = DateTime.utc(2026, 12, 26, 4);
  });

  ProviderContainer createContainer({bool autoEnabled = false}) {
    setUpTestPreferences(
      current: {if (autoEnabled) PrefsKeys.autoCheckInEnabled: true},
    );
    final container = ProviderContainer(
      overrides: checkInOverrides(
        users: users,
        checkIns: checkIns,
        now: () => now,
      ),
    );
    addTearDown(container.dispose);
    container.listen(checkInProvider, (_, _) {});
    return container;
  }

  void switchAccount(ProviderContainer container, String uid) {
    users.user = fakeLoginUser(uid);
    container.read(accountSessionVersionProvider.notifier).bump();
  }

  test('自动签到默认关闭，不发请求', () async {
    final container = createContainer();
    expect(
      await container.read(checkInProvider.notifier).autoCheckIn(),
      isNull,
    );
    expect(checkIns.requestedUids, isEmpty);
  });

  test('开启后每天只签一次，第二天再签', () async {
    final container = createContainer(autoEnabled: true);
    final notifier = container.read(checkInProvider.notifier);

    expect((await notifier.autoCheckIn())?.record.continuedDays, 3);
    expect(container.read(checkInProvider).isCheckedIn, isTrue);
    expect(await notifier.autoCheckIn(), isNull);
    expect(checkIns.requestedUids, ['1']);

    now = now.add(const Duration(days: 1));
    expect(await notifier.autoCheckIn(), isNotNull);
    expect(checkIns.requestedUids, ['1', '1']);
  });

  test('自动签到失败不抛出，下次触发时重试', () async {
    final container = createContainer(autoEnabled: true);
    final notifier = container.read(checkInProvider.notifier);

    checkIns.error = StateError('offline');
    expect(await notifier.autoCheckIn(), isNull);
    expect(container.read(checkInProvider).isCheckingIn, isFalse);

    checkIns.error = null;
    expect(await notifier.autoCheckIn(), isNotNull);
  });

  test('手动签到失败时抛出错误，并恢复为可签到', () async {
    final container = createContainer();
    checkIns.error = StateError('offline');
    await expectLater(
      container.read(checkInProvider.notifier).checkIn(),
      throwsStateError,
    );
    final state = container.read(checkInProvider);
    expect(state.isCheckingIn, isFalse);
    expect(state.isCheckedIn, isFalse);
  });

  test('正在签到时再次触发不重复请求', () async {
    final container = createContainer();
    final notifier = container.read(checkInProvider.notifier);
    checkIns.gate = Completer<void>();

    final first = notifier.checkIn();
    await pumpEventQueue();
    expect(container.read(checkInProvider).isCheckingIn, isTrue);
    expect(await notifier.checkIn(), isNull);

    checkIns.gate!.complete();
    expect(await first, isNotNull);
    expect(checkIns.requestedUids, ['1']);
  });

  test('未登录时不签到', () async {
    users.user = null;
    final container = createContainer(autoEnabled: true);
    expect(
      await container.read(checkInProvider.notifier).autoCheckIn(),
      isNull,
    );
    expect(container.read(checkInProvider).user, isNull);
    expect(checkIns.requestedUids, isEmpty);
  });

  test('每个账号分别记录', () async {
    final container = createContainer(autoEnabled: true);
    await container.read(checkInProvider.notifier).autoCheckIn();

    switchAccount(container, '2');
    await pumpEventQueue();
    expect(container.read(checkInProvider).user?.uid, '2');
    expect(container.read(checkInProvider).isCheckedIn, isFalse);
    await container.read(checkInProvider.notifier).autoCheckIn();

    switchAccount(container, '1');
    await pumpEventQueue();
    expect(container.read(checkInProvider).isCheckedIn, isTrue);
    expect(checkIns.requestedUids, ['1', '2']);
  });

  test('签到途中切换账号，结果不影响新账号', () async {
    final container = createContainer();
    checkIns.gate = Completer<void>();
    final pending = container.read(checkInProvider.notifier).checkIn();
    await pumpEventQueue();

    switchAccount(container, '2');
    await pumpEventQueue();
    checkIns.gate!.complete();

    expect(await pending, isNull);
    expect(checkIns.records.keys, ['1']);
    final state = container.read(checkInProvider);
    expect(state.user?.uid, '2');
    expect(state.isCheckedIn, isFalse);
    expect(state.isCheckingIn, isFalse);
  });

  testWidgets('过了东八区零点恢复为未签到', (tester) async {
    now = DateTime.utc(2026, 12, 26, 15, 59);
    checkIns.records['1'] = const CheckInRecord(day: '2026-12-26');
    final container = createContainer();
    await tester.pump();
    expect(container.read(checkInProvider).isCheckedIn, isTrue);

    now = DateTime.utc(2026, 12, 26, 16);
    await tester.pump(const Duration(minutes: 1));
    expect(container.read(checkInProvider).isCheckedIn, isFalse);
    expect(checkIns.requestedUids, isEmpty);
  });

  test('自动签到开关会保存', () async {
    final container = createContainer();
    await container.read(autoCheckInProvider.notifier).setEnabled(true);
    final prefs = await AppPreferences.instance();
    expect(prefs.getBool(PrefsKeys.autoCheckInEnabled), isTrue);
  });
}
