package io.github.loshine.flutternga

/**
 * 音视频共享缓存策略。
 *
 * 音视频共用 `cacheDir/player_cache/v1/` 下的 512 MiB 磁盘空间，
 * 通过本策略隔离单文件磁盘准入上限与整文件 L1 内存缓存权限（视频严格禁用 L1 内存缓存）。
 */
internal enum class PlayerCachePolicy(
    val maxSingleFileBytes: Long,
    val useMemoryCache: Boolean,
) {
    AUDIO(
        maxSingleFileBytes = 64L * 1024L * 1024L,
        useMemoryCache = true,
    ),
    VIDEO(
        maxSingleFileBytes = 100L * 1024L * 1024L,
        useMemoryCache = false,
    ),
    ;

    companion object {
        const val CACHE_DIR_RELATIVE = "player_cache/v1"
        const val MAX_DISK_CACHE_BYTES = 512L * 1024L * 1024L
        const val MAX_MEMORY_CACHE_BYTES = 16 * 1024 * 1024
        const val MAX_MEMORY_ENTRY_BYTES = 4 * 1024 * 1024
    }
}
