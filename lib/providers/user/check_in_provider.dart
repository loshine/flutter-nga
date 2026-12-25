import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/check_in.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/home/home_drawer_header_provider.dart';
import 'package:flutter_nga/providers/settings/auto_check_in_provider.dart';

/// 当前时间，测试中可替换。
final checkInClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 当前账号的签到状态。
class CheckInState {
  const CheckInState({this.user, this.todayRecord, this.isCheckingIn = false});

  /// 当前登录账号；未登录或尚未读取时为空，此时不显示签到入口。
  final CacheUser? user;

  /// 今天的签到记录，今天还没签到时为空。
  final CheckInRecord? todayRecord;

  final bool isCheckingIn;

  bool get isCheckedIn => todayRecord != null;
}

/// 按账号管理签到状态；切换账号时重新读取，零点后恢复为未签到。
class CheckInNotifier extends Notifier<CheckInState> {
  late Future<void> _loaded;
  Timer? _dayTimer;

  @override
  CheckInState build() {
    ref.watch(accountSessionVersionProvider);
    ref.onDispose(() => _dayTimer?.cancel());
    _loaded = Future.microtask(_load);
    return const CheckInState();
  }

  int get _session => ref.read(accountSessionVersionProvider);

  bool _isCurrent(int session) => ref.mounted && _session == session;

  DateTime _now() => ref.read(checkInClockProvider)();

  Future<void> _load() async {
    if (!ref.mounted) return;
    final session = _session;
    try {
      final user = await ref.read(userRepositoryProvider).getDefaultUser();
      if (user == null || !_isCurrent(session)) return;
      final record = await ref
          .read(checkInRepositoryProvider)
          .getRecord(user.uid);
      if (_isCurrent(session)) _setIdle(user, record);
    } catch (err) {
      debugPrint('读取签到记录失败: $err');
    }
  }

  void _setIdle(CacheUser user, CheckInRecord? record) {
    _dayTimer?.cancel();
    final now = _now();
    final isToday = record != null && record.covers(now);
    // 更新状态会同步触发监听并可能再次进入这里，定时器要先设好才能被取消。
    if (isToday) {
      _dayTimer = Timer(untilNextNgaDay(now), refreshDay);
    }
    state = CheckInState(user: user, todayRecord: isToday ? record : null);
  }

  /// 日期可能已变化时（零点、回到前台）重新判断今天是否已签到。
  void refreshDay() {
    final CheckInState(:user, :todayRecord, :isCheckingIn) = state;
    if (user != null && todayRecord != null && !isCheckingIn) {
      _setIdle(user, todayRecord);
    }
  }

  /// 为当前账号签到，失败时抛出错误。
  ///
  /// 未登录、今天已签到、正在签到，或完成前切换了账号时返回 null。
  Future<CheckInResult?> checkIn() async {
    final session = _session;
    await _loaded;
    if (!_isCurrent(session)) return null;
    refreshDay();
    final user = state.user;
    if (user == null || state.isCheckedIn || state.isCheckingIn) return null;

    state = CheckInState(user: user, isCheckingIn: true);
    CheckInRecord? record;
    try {
      final result = await ref
          .read(checkInRepositoryProvider)
          .checkIn(user, now: _now());
      record = result.record;
      return _isCurrent(session) ? result : null;
    } finally {
      if (_isCurrent(session)) _setIdle(user, record);
    }
  }

  /// 已开启自动签到时为当前账号签到；失败只记录日志，等下次触发时再试。
  Future<CheckInResult?> autoCheckIn() async {
    refreshDay();
    if (!await ref.read(autoCheckInProvider.notifier).isEnabled()) return null;
    if (!ref.mounted) return null;
    try {
      return await checkIn();
    } catch (err) {
      debugPrint('自动签到失败: $err');
      return null;
    }
  }
}

final checkInProvider = NotifierProvider<CheckInNotifier, CheckInState>(
  CheckInNotifier.new,
);
