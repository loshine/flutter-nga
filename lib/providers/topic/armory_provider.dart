import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/d3_armory.dart';
import 'package:flutter_nga/data/entity/jn_armory.dart';
import 'package:flutter_nga/data/entity/ow_armory.dart';
import 'package:flutter_nga/data/entity/skzy_armory.dart';
import 'package:flutter_nga/data/entity/wot_armory.dart';
import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

typedef WowCharacterKey = ({String region, String realm, String name});
typedef D3ArmoryKey = ({String region, String battleTag, String hero});
typedef OwArmoryKey = ({String region, String battleTag});
typedef WotArmoryKey = ({String realm, String name});
typedef JnArmoryKey = ({String realm, String uid});
typedef SkzyArmoryKey = ({int userId, String key});

/// 正文角色卡片的魔兽世界角色，没有数据时为 null。
final wowCharacterProvider = FutureProvider.autoDispose
    .family<WowCharacter?, WowCharacterKey>(
      (ref, key) => _keepWhenLoaded(
        ref,
        () => ref
            .read(resourceRepositoryProvider)
            .getWowCharacter(
              region: key.region,
              realm: key.realm,
              name: key.name,
            ),
      ),
      retry: (_, _) => null,
    );

/// 正文角色卡片的暗黑 3 人物，没有数据时为 null。
final d3ArmoryProvider = FutureProvider.autoDispose
    .family<D3Armory?, D3ArmoryKey>(
      (ref, key) => _keepWhenLoaded(
        ref,
        () => ref
            .read(resourceRepositoryProvider)
            .getD3Armory(
              region: key.region,
              battleTag: key.battleTag,
              hero: key.hero,
            ),
      ),
      retry: (_, _) => null,
    );

/// 正文角色卡片的守望先锋生涯数据，没有数据时为 null。
final owArmoryProvider = FutureProvider.autoDispose
    .family<OwArmory?, OwArmoryKey>(
      (ref, key) => _keepWhenLoaded(
        ref,
        () => ref
            .read(resourceRepositoryProvider)
            .getOwArmory(region: key.region, battleTag: key.battleTag),
      ),
      retry: (_, _) => null,
    );

/// 正文角色卡片的坦克世界玩家，没有数据时为 null。
final wotArmoryProvider = FutureProvider.autoDispose
    .family<WotArmory?, WotArmoryKey>(
      (ref, key) => _keepWhenLoaded(
        ref,
        () => ref
            .read(resourceRepositoryProvider)
            .getWotArmory(realm: key.realm, name: key.name),
      ),
      retry: (_, _) => null,
    );

/// 正文角色卡片的战舰少女提督，没有数据时为 null。
final jnArmoryProvider = FutureProvider.autoDispose
    .family<JnArmory?, JnArmoryKey>(
      (ref, key) => _keepWhenLoaded(
        ref,
        () => ref
            .read(resourceRepositoryProvider)
            .getJnArmory(realm: key.realm, uid: key.uid),
      ),
      retry: (_, _) => null,
    );

/// 正文角色卡片的深空之眼玩家，没有数据时为 null。
final skzyArmoryProvider = FutureProvider.autoDispose
    .family<SkzyArmory?, SkzyArmoryKey>(
      (ref, key) => _keepWhenLoaded(
        ref,
        () => ref
            .read(resourceRepositoryProvider)
            .getSkzyArmory(userId: key.userId, key: key.key),
      ),
      retry: (_, _) => null,
    );

/// 读取过的角色在本次运行中保留，列表滚动回来时直接显示；失败的不保留，下次显示
/// 时重试，所以各 provider 都关闭了 Riverpod 的自动重试。
Future<T> _keepWhenLoaded<T>(Ref ref, Future<T> Function() load) async {
  final link = ref.keepAlive();
  try {
    return await load();
  } catch (error) {
    debugPrint('读取角色信息失败: $error');
    link.close();
    rethrow;
  }
}
