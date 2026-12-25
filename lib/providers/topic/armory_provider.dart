import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';

import 'package:flutter_nga/data/repository/resource_repository.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

typedef WowCharacterKey = ({String region, String realm, String name});
typedef D3ArmoryKey = ({String region, String battleTag, String hero});
typedef OwArmoryKey = ({String region, String battleTag});
typedef WotArmoryKey = ({String realm, String name});
typedef JnArmoryKey = ({String realm, String uid});
typedef SkzyArmoryKey = ({int userId, String key});

/// 正文角色卡片的魔兽世界角色，没有数据时为 null；其他游戏相同。
final wowCharacterProvider = _armoryProvider(
  (repository, WowCharacterKey key) => repository.getWowCharacter(
    region: key.region,
    realm: key.realm,
    name: key.name,
  ),
);

final d3ArmoryProvider = _armoryProvider(
  (repository, D3ArmoryKey key) => repository.getD3Armory(
    region: key.region,
    battleTag: key.battleTag,
    hero: key.hero,
  ),
);

final owArmoryProvider = _armoryProvider(
  (repository, OwArmoryKey key) =>
      repository.getOwArmory(region: key.region, battleTag: key.battleTag),
);

final wotArmoryProvider = _armoryProvider(
  (repository, WotArmoryKey key) =>
      repository.getWotArmory(realm: key.realm, name: key.name),
);

final jnArmoryProvider = _armoryProvider(
  (repository, JnArmoryKey key) =>
      repository.getJnArmory(realm: key.realm, uid: key.uid),
);

final skzyArmoryProvider = _armoryProvider(
  (repository, SkzyArmoryKey key) =>
      repository.getSkzyArmory(userId: key.userId, key: key.key),
);

/// 读取过的角色在本次运行中保留，列表滚动回来时直接显示；失败的不保留，下次显示
/// 时重试，所以关闭 Riverpod 的自动重试。
FutureProviderFamily<T?, K> _armoryProvider<T, K>(
  Future<T?> Function(ResourceRepository repository, K key) load,
) => FutureProvider.autoDispose.family<T?, K>((ref, key) async {
  final link = ref.keepAlive();
  try {
    return await load(ref.read(resourceRepositoryProvider), key);
  } catch (error) {
    debugPrint('读取角色信息失败: $error');
    link.close();
    rethrow;
  }
}, retry: (_, _) => null);
