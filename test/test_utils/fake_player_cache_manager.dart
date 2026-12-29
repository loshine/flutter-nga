import 'package:flutter_nga/utils/native_player_service.dart';

/// 供单测复用的播放器缓存管理器替身。
class FakePlayerCacheManager implements PlayerCacheManager {
  FakePlayerCacheManager({this.sizeBytes = 0});

  int sizeBytes;
  int clearCalls = 0;

  @override
  Future<void> clearCache() async {
    clearCalls++;
    sizeBytes = 0;
  }

  @override
  Future<bool> exportCachedFile({
    required String url,
    required String destPath,
  }) async => false;

  @override
  Future<int> getCacheSizeBytes() async => sizeBytes;
}
