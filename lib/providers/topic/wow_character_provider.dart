import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/data/entity/wow_character.dart';
import 'package:flutter_nga/providers/core/repository_providers.dart';

typedef WowCharacterKey = ({String region, String realm, String name});

/// 正文角色卡片的魔兽世界角色，没有数据时为 null。
///
/// 读取过的角色在本次运行中保留，列表滚动回来时直接显示；失败的不保留，下次显示
/// 时重试，所以关闭 Riverpod 的自动重试。
final wowCharacterProvider = FutureProvider.autoDispose
    .family<WowCharacter?, WowCharacterKey>((ref, key) async {
      final link = ref.keepAlive();
      try {
        return await ref
            .read(resourceRepositoryProvider)
            .getWowCharacter(
              region: key.region,
              realm: key.realm,
              name: key.name,
            );
      } catch (error) {
        debugPrint('读取角色信息失败: $error');
        link.close();
        rethrow;
      }
    }, retry: (_, _) => null);
