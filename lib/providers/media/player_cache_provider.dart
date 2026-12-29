import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_nga/utils/native_player_service.dart';

/// 播放器缓存管理器 Provider，测试时可通过 override 注入替身。
final playerCacheManagerProvider = Provider<PlayerCacheManager>(
  (ref) => NativePlayerCacheManager.instance,
);

@immutable
class PlayerCacheStatsState {
  const PlayerCacheStatsState({
    this.sizeBytes = 0,
    this.isLoading = false,
    this.isClearing = false,
  });

  final int sizeBytes;
  final bool isLoading;
  final bool isClearing;

  PlayerCacheStatsState copyWith({
    int? sizeBytes,
    bool? isLoading,
    bool? isClearing,
  }) {
    return PlayerCacheStatsState(
      sizeBytes: sizeBytes ?? this.sizeBytes,
      isLoading: isLoading ?? this.isLoading,
      isClearing: isClearing ?? this.isClearing,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is PlayerCacheStatsState &&
            other.sizeBytes == sizeBytes &&
            other.isLoading == isLoading &&
            other.isClearing == isClearing);
  }

  @override
  int get hashCode => Object.hash(sizeBytes, isLoading, isClearing);
}

/// 格式化磁盘缓存占用体积（字节 -> B / KB / MB / GB）。
String formatPlayerCacheBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const kb = 1024;
  const mb = 1024 * 1024;
  const gb = 1024 * 1024 * 1024;
  if (bytes < kb) return '$bytes B';
  if (bytes < mb) return '${(bytes / kb).toStringAsFixed(1)} KB';
  if (bytes < gb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  return '${(bytes / gb).toStringAsFixed(2)} GB';
}

final playerCacheStatsProvider =
    NotifierProvider<PlayerCacheStatsNotifier, PlayerCacheStatsState>(
      PlayerCacheStatsNotifier.new,
    );

class PlayerCacheStatsNotifier extends Notifier<PlayerCacheStatsState> {
  @override
  PlayerCacheStatsState build() => const PlayerCacheStatsState();

  Future<void> refresh() async {
    if (state.isLoading) return;
    state = state.copyWith(isLoading: true);
    try {
      final size = await ref
          .read(playerCacheManagerProvider)
          .getCacheSizeBytes();
      if (!ref.mounted) return;
      state = state.copyWith(sizeBytes: size < 0 ? 0 : size, isLoading: false);
    } catch (_) {
      if (!ref.mounted) return;
      state = state.copyWith(isLoading: false);
    }
  }

  Future<bool> clear() async {
    if (state.isClearing) return false;
    state = state.copyWith(isClearing: true);
    try {
      final manager = ref.read(playerCacheManagerProvider);
      await manager.clearCache();
      final remaining = await manager.getCacheSizeBytes();
      if (!ref.mounted) return true;
      state = state.copyWith(
        sizeBytes: remaining < 0 ? 0 : remaining,
        isClearing: false,
      );
      return true;
    } catch (_) {
      if (!ref.mounted) return false;
      state = state.copyWith(isClearing: false);
      return false;
    }
  }
}
