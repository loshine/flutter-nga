import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/core/nga_domains.dart';
import 'package:flutter_nga/data/entity/user.dart' as user;
import 'package:flutter_nga/data/entity/user_buff.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';
import 'package:flutter_nga/utils/code_utils.dart' as code_utils;
import 'package:flutter_nga/utils/json_cast.dart';
import 'package:flutter_nga/utils/parser/content_parser.dart';

class UserInfoState {
  final int? uid;
  final String? username;
  final String? avatar;
  final List<UserBuff> buffs;
  final String? group;
  final int? fame;
  final int? money;
  final int? registerDate;
  final Map<String, String>? basicInfoMap;
  final String? signature;
  final Map<int, String>? moderatorForums;
  final Map<String?, String>? reputationMap;
  final Map<int?, String>? personalForum;
  final bool isLoading;
  final bool hasLoaded;
  final Object? error;

  const UserInfoState({
    this.uid,
    this.username,
    this.avatar,
    this.buffs = const [],
    this.group,
    this.fame,
    this.money,
    this.registerDate,
    this.basicInfoMap,
    this.signature,
    this.moderatorForums,
    this.reputationMap,
    this.personalForum,
    this.isLoading = false,
    this.hasLoaded = false,
    this.error,
  });

  String get realAvatarUrl {
    if (avatar == null) {
      return "";
    }
    final url = normalizeNgaImageUrl(avatar!);
    return url.startsWith("http://")
        ? url.replaceFirst("http://", "https://")
        : url;
  }

  factory UserInfoState.initial() => UserInfoState(
    uid: 0,
    username: "",
    avatar: "",
    basicInfoMap: {
      '用户ID': 'N/A',
      '用户名': 'N/A',
      '用户组': 'N/A',
      '财富': 'N/A',
      '注册日期': 'N/A',
    },
    signature: "N/A",
    moderatorForums: {},
    reputationMap: {'威望': '0.0'},
    personalForum: {},
  );
}

/// 用户主页查询身份：按 uid 或用户名分桶，避免不同用户共用一份缓存
typedef UserInfoKey = ({String? uid, String? username});

class UserInfoNotifier extends Notifier<UserInfoState> {
  UserInfoNotifier(this.query);

  final UserInfoKey query;
  int _loadGeneration = 0;

  @override
  UserInfoState build() => UserInfoState.initial();

  Future<UserInfoState> load() async {
    final generation = ++_loadGeneration;
    state = UserInfoState.initial().copyWith(isLoading: true);
    try {
      final repository = ref.read(userRepositoryProvider);
      final userInfo = query.uid != null && query.uid!.isNotEmpty
          ? await repository.getUserInfoByUid(query.uid)
          : await repository.getUserInfoByName(query.username);
      if (!ref.mounted) return UserInfoState.initial();
      if (generation != _loadGeneration) return state;
      final next = _buildStateByInfo(userInfo);
      state = next;
      return next;
    } catch (err) {
      if (ref.mounted && generation == _loadGeneration) {
        state = state.copyWith(isLoading: false, hasLoaded: true, error: err);
      }
      rethrow;
    }
  }

  UserInfoState _buildStateByInfo(user.UserInfo userInfo) {
    final moderatorForumsMap = <int, String>{};
    if (userInfo.adminForums != null && userInfo.adminForums!.isNotEmpty) {
      for (var entry in userInfo.adminForums!.entries) {
        final forumId = asJsonInt(entry.key);
        if (forumId == null) continue;
        moderatorForumsMap[forumId] = code_utils.unescapeHtml(
          entry.value?.toString(),
        );
      }
    }
    final reputationMap = <String?, String>{};
    reputationMap['威望'] = userInfo.fame != null
        ? "${userInfo.fame! / 10}"
        : '0.0';
    if (userInfo.reputation != null && userInfo.reputation!.isNotEmpty) {
      for (var reputation in userInfo.reputation!) {
        reputationMap[reputation.name] = "${reputation.value}";
      }
    }
    final personalForumMap = <int?, String>{};
    if (userInfo.userForum != null) {
      final personalFid = asJsonInt(userInfo.userForum!['0']);
      final personalName = userInfo.userForum!['1']?.toString();
      if (personalFid != null && personalName != null) {
        personalForumMap[personalFid] = code_utils.unescapeHtml(personalName);
      }
    }
    final money = userInfo.money;
    final moneyText = money == null
        ? 'N/A'
        : '${money ~/ 10000}金 ${(money % 10000) ~/ 100}银 ${money % 100}铜';
    final registerDate = userInfo.registerDate;
    final registerDateText = registerDate == null
        ? 'N/A'
        : code_utils.formatDate(
            DateTime.fromMillisecondsSinceEpoch(registerDate * 1000),
          );
    final groupText = userInfo.group == null
        ? 'N/A'
        : userInfo.groupId == null
        ? userInfo.group!
        : '${userInfo.group}(${userInfo.groupId})';
    return UserInfoState(
      uid: userInfo.uid,
      username: userInfo.username,
      avatar: userInfo.avatar,
      buffs: userInfo.buffs,
      group: userInfo.group,
      fame: userInfo.fame,
      money: userInfo.money,
      registerDate: userInfo.registerDate,
      basicInfoMap: {
        '用户ID': '${userInfo.uid ?? 'N/A'}',
        '用户名': userInfo.username ?? 'N/A',
        '用户组': groupText,
        '财富': moneyText,
        '注册日期': registerDateText,
      },
      signature: code_utils.isStringEmpty(userInfo.sign)
          ? "暂无签名"
          : NgaContentParser.parse(userInfo.sign, authorId: userInfo.uid),
      moderatorForums: moderatorForumsMap,
      reputationMap: reputationMap,
      personalForum: personalForumMap,
      isLoading: false,
      hasLoaded: true,
    );
  }
}

extension UserInfoStateCopyWith on UserInfoState {
  UserInfoState copyWith({
    bool? isLoading,
    bool? hasLoaded,
    Object? error,
    bool clearError = false,
  }) {
    return UserInfoState(
      uid: uid,
      username: username,
      avatar: avatar,
      buffs: buffs,
      group: group,
      fame: fame,
      money: money,
      registerDate: registerDate,
      basicInfoMap: basicInfoMap,
      signature: signature,
      moderatorForums: moderatorForums,
      reputationMap: reputationMap,
      personalForum: personalForum,
      isLoading: isLoading ?? this.isLoading,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final userInfoProvider = NotifierProvider.autoDispose
    .family<UserInfoNotifier, UserInfoState, UserInfoKey>(UserInfoNotifier.new);
