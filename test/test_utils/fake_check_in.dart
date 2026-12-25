import 'dart:async';

import 'package:flutter_riverpod/misc.dart';

import 'package:flutter_nga/data/entity/check_in.dart';
import 'package:flutter_nga/data/entity/user.dart';
import 'package:flutter_nga/data/repository/check_in_repository.dart';
import 'package:flutter_nga/data/repository/user_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/providers/user/check_in_provider.dart';

class FakeLoginUserRepository implements UserRepository {
  FakeLoginUserRepository(this.user);

  CacheUser? user;

  @override
  Future<CacheUser?> getDefaultUser() async => user;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 记录签到账号的仓库替身；[gate] 用于让请求停在途中，[error] 用于模拟失败。
class FakeCheckInRepository implements CheckInRepository {
  final Map<String, CheckInRecord> records = {};
  final List<String> requestedUids = [];
  Completer<void>? gate;
  Object? error;
  bool alreadyCheckedIn = false;

  @override
  Future<CheckInRecord?> getRecord(String uid) async => records[uid];

  @override
  Future<CheckInResult> checkIn(CacheUser user, {required DateTime now}) async {
    requestedUids.add(user.uid);
    await gate?.future;
    if (error case final error?) throw error;
    final record = alreadyCheckedIn
        ? CheckInRecord(day: ngaDayOf(now))
        : CheckInRecord(day: ngaDayOf(now), continuedDays: 3, totalDays: 120);
    records[user.uid] = record;
    return (record: record, alreadyCheckedIn: alreadyCheckedIn);
  }
}

CacheUser fakeLoginUser(String uid) => CacheUser(uid, 'cid-$uid', uid, true);

List<Override> checkInOverrides({
  required FakeLoginUserRepository users,
  required FakeCheckInRepository checkIns,
  DateTime Function()? now,
}) => [
  userRepositoryProvider.overrideWithValue(users),
  checkInRepositoryProvider.overrideWithValue(checkIns),
  if (now != null) checkInClockProvider.overrideWithValue(now),
];
