import 'package:flutter_nga/data/entity/user_buff.dart';
import 'package:flutter_nga/utils/json_cast.dart';

class User {
  int? uid;
  final String? username;
  final int? credit;
  final String? medal;
  final String? reputation;
  final int? groupId;
  final int? memberId;
  final String? avatar; // 可能是 String，也可能是 map
  final List<String?>? avatarList; // 当 avatar 是 map 的时候用来替代
  final int? yz;
  final String? site;
  final String? honor;
  final int? regDate;
  final String? muteTime;
  final int? postNum;
  final int? rvrc;
  final int? money;
  final int? thisVisit;
  final String? signature;
  final int? bitData;
  final List<UserBuff> buffs;

  User({
    this.uid,
    this.username,
    this.credit,
    this.medal,
    this.reputation,
    this.groupId,
    this.memberId,
    this.avatar,
    this.avatarList,
    this.yz,
    this.site,
    this.honor,
    this.regDate,
    this.muteTime,
    this.postNum,
    this.rvrc,
    this.money,
    this.thisVisit,
    this.signature,
    this.bitData,
    this.buffs = const [],
  });

  factory User.fromJson(Map<String, dynamic> map) {
    final parsedAvatar = _parseAvatarField(map["avatar"]);
    return User(
      uid: asJsonInt(map["uid"]),
      username: map["username"]?.toString(),
      // 可能是int
      credit: asJsonInt(map["credit"]),
      medal: map["medal"]?.toString(),
      reputation: map["reputation"]?.toString(),
      groupId: asJsonInt(map["groupid"]),
      memberId: asJsonInt(map["memberid"]),
      avatar: parsedAvatar.avatar,
      avatarList: parsedAvatar.avatarList,
      yz: asJsonInt(map["yz"]),
      site: map["site"]?.toString(),
      honor: map["honor"]?.toString(),
      regDate: asJsonInt(map["regdate"]),
      muteTime: map["mute_time"]?.toString(),
      postNum: asJsonInt(map["postnum"]),
      rvrc: asJsonInt(map["rvrc"]),
      money: asJsonInt(map["money"]),
      thisVisit: asJsonInt(map["thisvisit"]),
      signature: map["signature"]?.toString(),
      bitData: asJsonInt(map["bit_data"]),
      buffs: UserBuff.listFromJson(map["buffs"]),
    );
  }

  String getShowReputation() {
    return "${rvrc != null ? rvrc! / 10.0 : 0.0}";
  }
}

class CacheUser {
  CacheUser(this.uid, this.cid, this.nickname, this.enabled);

  final String uid;
  final String cid;
  final String nickname;
  final bool enabled;

  Map<String, dynamic> toJson() {
    return {'uid': uid, 'cid': cid, 'nickname': nickname, 'enabled': enabled};
  }

  factory CacheUser.fromJson(Map map) {
    return CacheUser(map['uid'], map['cid'], map['nickname'], map['enabled']);
  }
}

class UserInfo {
  final int? uid;
  final String? username;
  final int? gid;
  final int? groupId;
  final int? memberId;
  final String? group;
  final int? registerDate;
  final String? avatar;
  final String? sign;
  final int? posts;
  final int? fame;
  final int? money;
  final Map<String, dynamic>? adminForums;
  final Map<String, dynamic>? userForum;
  final List<ForumReputation>? reputation;
  final List<UserBuff> buffs;

  const UserInfo({
    this.uid,
    this.username,
    this.gid,
    this.groupId,
    this.memberId,
    this.group,
    this.registerDate,
    this.avatar,
    this.sign,
    this.posts,
    this.fame,
    this.money,
    this.adminForums,
    this.userForum,
    this.reputation,
    this.buffs = const [],
  });

  factory UserInfo.fromJson(Map map) {
    List<ForumReputation> reputationList = [];
    final reputationMap = asJsonIndexedMapOrNull(
      map['reputation'],
      'UserInfo.reputation',
    );
    if (reputationMap != null) {
      reputationMap.forEach((k, v) {
        if (v is! Map && v is! List) return;
        final item = Map<String, dynamic>.from(
          asJsonIndexedMap(v, 'UserInfo.reputation.$k'),
        );
        final parsedId = int.tryParse(k);
        if (parsedId != null) {
          item['id'] = parsedId;
        }
        reputationList.add(ForumReputation.fromJson(item));
      });
    }
    final userForum = map['userForum'];
    final adminForums = map['adminForums'];
    final parsedAvatar = _parseAvatarField(map['avatar']);
    return UserInfo(
      uid: asJsonInt(map['uid']),
      username: map['username']?.toString(),
      gid: asJsonInt(map['gid']),
      groupId: asJsonInt(map['groupid']),
      memberId: asJsonInt(map['memberid']),
      group: map['group']?.toString(),
      registerDate: asJsonInt(map['regdate']),
      avatar: parsedAvatar.avatar,
      sign: map['sign']?.toString(),
      posts: asJsonInt(map['posts']),
      fame: asJsonInt(map['fame']),
      money: asJsonInt(map['money']),
      adminForums: adminForums is Map
          ? asJsonMap(adminForums, 'UserInfo.adminForums')
          : null,
      userForum: userForum is Map
          ? asJsonMap(userForum, 'UserInfo.userForum')
          : null,
      reputation: reputationList,
      buffs: UserBuff.listFromJson(map['buffs']),
    );
  }
}

({String? avatar, List<String?> avatarList}) _parseAvatarField(
  dynamic rawAvatar,
) {
  final avatarList = <String?>[];
  if (rawAvatar is String) {
    avatarList.add(rawAvatar);
  } else if (rawAvatar is List) {
    for (final item in rawAvatar) {
      final url = _extractAvatarItem(item);
      if (url != null) avatarList.add(url);
    }
  } else if (rawAvatar is Map) {
    final size = asJsonInt(rawAvatar['l']);
    if (size != null) {
      for (var i = 0; i < size; i++) {
        avatarList.add(_extractAvatarItem(rawAvatar['$i']));
      }
    } else {
      for (final entry in rawAvatar.entries) {
        if (int.tryParse('${entry.key}') == null) continue;
        final url = _extractAvatarItem(entry.value);
        if (url != null) avatarList.add(url);
      }
    }
  }
  return (
    avatar: avatarList.isNotEmpty ? avatarList[0] : null,
    avatarList: avatarList,
  );
}

String? _extractAvatarItem(dynamic item) {
  if (item is String) return item;
  if (item is Map) return item[0]?.toString() ?? item['0']?.toString();
  return null;
}

class ForumReputation {
  const ForumReputation({this.id, this.name, this.value, this.description});

  final int? id;
  final String? name;
  final int? value;
  final String? description;

  factory ForumReputation.fromJson(Map map) {
    return ForumReputation(
      id: asJsonInt(map['id']),
      name: map['0']?.toString(),
      value: asJsonInt(map['1']),
      description: map['2']?.toString(),
    );
  }
}
