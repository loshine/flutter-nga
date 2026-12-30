package io.github.loshine.flutternga

import android.content.Context
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.util.Log
import android.util.LruCache
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSink
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.TransferListener
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheDataSink
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.CacheEvictor
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.ContentMetadataMutations
import androidx.media3.datasource.cache.SimpleCache
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.TreeSet
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.min

/**
 * 仅在 Debug 构建生效的播放器调试日志，避免 Release 产生额外字符串拼接与日志泄露。
 * 严禁打印 Cookie / Authorization / 完整 query 签名参数。
 */
internal object PlayerLogger {
    private const val TAG = "FngaPlayer"

    @Volatile
    private var initialized = false

    @Volatile
    private var debugEnabled = false

    fun init(context: Context) {
        if (initialized) return
        val flags = context.applicationInfo?.flags ?: 0
        debugEnabled = (flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        initialized = true
    }

    inline fun d(message: () -> String) {
        if (debugEnabled) {
            Log.d(TAG, message())
        }
    }

    fun shortKey(cacheKey: String?): String =
        if (cacheKey.isNullOrBlank()) "-" else cacheKey.take(8)

    fun sanitizeUrl(raw: String): String =
        RedirectSecurityPolicy.sanitizeUrl(raw)
}

/**
 * 幂等缓存租约：同一实例无论经历异步回调、seek 重建或 dispose 多少次，
 * [releaseOnce] 最多执行一次释放，防止重复释放消耗其他实例租约。
 */
internal class CacheLease internal constructor(
    val leaseId: String,
    val cacheKey: String,
    val generation: Long,
    val policy: PlayerCachePolicy,
    private val onRelease: (CacheLease) -> Unit,
) {
    private val released = AtomicBoolean(false)

    val isReleased: Boolean
        get() = released.get()

    fun releaseOnce() {
        if (released.compareAndSet(false, true)) {
            onRelease(this)
        }
    }
}

/**
 * 直接实现 Media3 [CacheEvictor] 的租约保护 LRU 淘汰器。
 *
 * Media3 1.9.2 的 `LeastRecentlyUsedCacheEvictor` 为 `final` 类不可继承；
 * 本类自行维护按 `lastTouchTimestamp` 排序的 [TreeSet] 与 `currentSize`，
 * 在 `evictCache` 中跳过所有被活跃 [CacheLease] 锁定的 `cacheKey`。
 *
 * 锁序约束：`SimpleCache` 持内部锁调用本类回调，因此本类仅通过无回环的原子快照
 * [activeLeaseKeysProvider] 查询受保护 key，严禁反向等待任何外部锁或主线程。
 */
@OptIn(UnstableApi::class)
internal class LeaseAwareCacheEvictor(
    private val maxBytes: Long,
    private val activeLeaseKeysProvider: () -> Set<String>,
) : CacheEvictor {

    private val leastRecentlyUsed = TreeSet<CacheSpan>(SPAN_COMPARATOR)
    private var currentSize = 0L

    val trackedBytes: Long
        @Synchronized get() = currentSize

    override fun requiresCacheSpanTouches(): Boolean = true

    override fun onCacheInitialized() {
        // spans will be reported via onSpanAdded
    }

    @Synchronized
    override fun onStartFile(cache: Cache, key: String, position: Long, length: Long) {
        if (length != C.LENGTH_UNSET.toLong()) {
            evictCache(cache, length)
        }
    }

    @Synchronized
    override fun onSpanAdded(cache: Cache, span: CacheSpan) {
        if (leastRecentlyUsed.add(span)) {
            currentSize += span.length
        }
        evictCache(cache, 0L)
    }

    @Synchronized
    override fun onSpanRemoved(cache: Cache, span: CacheSpan) {
        if (leastRecentlyUsed.remove(span)) {
            currentSize -= span.length
        }
    }

    @Synchronized
    override fun onSpanTouched(cache: Cache, oldSpan: CacheSpan, newSpan: CacheSpan) {
        onSpanRemoved(cache, oldSpan)
        onSpanAdded(cache, newSpan)
    }

    @Synchronized
    fun hasEvictableBudget(cacheKey: String, incomingBytes: Long): Boolean {
        if (incomingBytes <= 0L || incomingBytes > maxBytes) return false
        val pinnedKeys = activeLeaseKeysProvider()
        var pinnedOtherBytes = 0L
        for (span in leastRecentlyUsed) {
            if (span.key != cacheKey && pinnedKeys.contains(span.key)) {
                pinnedOtherBytes += span.length
            }
        }
        return pinnedOtherBytes <= maxBytes - incomingBytes
    }

    private fun evictCache(cache: Cache, requiredSpace: Long) {
        val pinnedKeys = activeLeaseKeysProvider()
        val attempted = HashSet<CacheSpan>()
        while (currentSize + requiredSpace > maxBytes && leastRecentlyUsed.isNotEmpty()) {
            var victim: CacheSpan? = null
            for (candidate in leastRecentlyUsed) {
                if (!pinnedKeys.contains(candidate.key) && !attempted.contains(candidate)) {
                    victim = candidate
                    break
                }
            }
            if (victim == null) {
                // 所有剩余分片均被活跃租约占用或无法继续淘汰，停止淘汰。
                break
            }
            attempted.add(victim)
            cache.removeSpan(victim)
        }
    }

    companion object {
        private val SPAN_COMPARATOR = Comparator<CacheSpan> { a, b ->
            val cmp = a.lastTouchTimestamp.compareTo(b.lastTouchTimestamp)
            if (cmp != 0) cmp else a.compareTo(b)
        }
    }
}

internal data class AdmissionDecision(
    val contentLength: Long?,
    val hasStrongETag: Boolean,
    val etag: String?,
    val admittedToDisk: Boolean,
    val acceptRanges: Boolean,
)

internal data class PersistedCacheMeta(
    val etag: String?,
    val hasStrongETag: Boolean,
    val contentLength: Long?,
)

internal data class ObservationHandleResult(
    val observationResult: ObservationResult,
    val persistStrongETag: Boolean,
    val contentLengthToPersist: Long?,
    val etagToPersist: String?,
)

/**
 * 纯 JVM 可测的租约、世代（generation）与准入状态注册表。
 *
 * 所有状态读写与活跃租约快照更新均在同一个 [storeLock] 同步边界内完成；
 * [activeLeaseKeysSnapshot] 使用 [AtomicReference] 暴露只读不可变快照供
 * [LeaseAwareCacheEvictor] 无锁读取，彻底避免快照时间窗竞态与锁逆序死锁。
 */
internal class CacheLeaseRegistry(
    private val isFullyCachedProvider: (String) -> Boolean = { false },
    private val onCleanupKey: (String) -> Unit = {},
) {
    private class KeyState {
        var generation: Long = 1L
        val activeLeaseIds = HashSet<String>()
        var admission: AdmissionDecision? = null
        var knownETag: String? = null
        var knownHasStrongETag: Boolean = false
        var knownContentLength: Long? = null
        var acceptRanges: Boolean = true
        var partialNeedsCleanupOnRelease: Boolean = false
        var pendingClearStaleResource: Boolean = false
        var currentSessionStartedPartial: Boolean = false
    }

    private val storeLock = Any()
    private val keyStates = HashMap<String, KeyState>()
    private val activeLeaseKeysSnapshot = AtomicReference<Set<String>>(emptySet())

    fun snapshotActiveLeaseKeys(): Set<String> = activeLeaseKeysSnapshot.get()

    fun activeLeaseCount(cacheKey: String): Int = synchronized(storeLock) {
        keyStates[cacheKey]?.activeLeaseIds?.size ?: 0
    }

    fun currentGeneration(cacheKey: String): Long = synchronized(storeLock) {
        keyStates[cacheKey]?.generation ?: 1L
    }

    fun acquireLease(cacheKey: String, policy: PlayerCachePolicy): CacheLease {
        synchronized(storeLock) {
            val state = keyStates.getOrPut(cacheKey) { KeyState() }
            val leaseId = UUID.randomUUID().toString()
            state.activeLeaseIds.add(leaseId)
            refreshSnapshotLocked()
            return CacheLease(
                leaseId = leaseId,
                cacheKey = cacheKey,
                generation = state.generation,
                policy = policy,
                onRelease = ::releaseLease,
            )
        }
    }

    fun releaseLease(lease: CacheLease) {
        var shouldCleanup = false
        synchronized(storeLock) {
            val state = keyStates[lease.cacheKey] ?: return
            state.activeLeaseIds.remove(lease.leaseId)
            refreshSnapshotLocked()
            if (state.activeLeaseIds.isEmpty()) {
                val complete = isFullyCachedProvider(lease.cacheKey)
                shouldCleanup = state.pendingClearStaleResource ||
                    (state.partialNeedsCleanupOnRelease && !complete)
                if (shouldCleanup) {
                    state.admission = null
                    state.knownETag = null
                    state.knownHasStrongETag = false
                    state.knownContentLength = null
                    state.acceptRanges = true
                    state.partialNeedsCleanupOnRelease = false
                    state.pendingClearStaleResource = false
                    state.currentSessionStartedPartial = false
                }
            }
        }
        if (shouldCleanup) {
            synchronized(storeLock) {
                if (activeLeaseCountLocked(lease.cacheKey) == 0) {
                    onCleanupKey(lease.cacheKey)
                }
            }
        }
    }

    fun getAdmission(cacheKey: String, generation: Long): AdmissionDecision? =
        synchronized(storeLock) {
            val state = keyStates[cacheKey] ?: return@synchronized null
            if (state.generation != generation) return@synchronized null
            state.admission
        }

    fun shouldWriteToDisk(cacheKey: String, generation: Long): Boolean =
        synchronized(storeLock) {
            val state = keyStates[cacheKey] ?: return@synchronized false
            if (state.generation != generation) return@synchronized false
            state.admission?.admittedToDisk == true
        }

    fun shouldClearColdUnverifiedPartial(
        cacheKey: String,
        generation: Long,
        hasAnySpans: Boolean,
        isFullyCached: Boolean,
        persistedMeta: PersistedCacheMeta,
    ): Boolean = synchronized(storeLock) {
        val state = keyStates[cacheKey] ?: return@synchronized false
        if (state.generation != generation) return@synchronized false
        if (!hasAnySpans || isFullyCached) return@synchronized false
        if (state.currentSessionStartedPartial) return@synchronized false
        if (!persistedMeta.hasStrongETag) {
            state.admission = null
            state.knownETag = null
            state.knownHasStrongETag = false
            state.knownContentLength = null
            return@synchronized true
        }
        false
    }

    fun recordUpstreamObservation(
        cacheKey: String,
        leaseGeneration: Long,
        policy: PlayerCachePolicy,
        observation: UpstreamHttpObservation,
        persistedMeta: PersistedCacheMeta?,
        hasEvictableBudget: (Long) -> Boolean,
    ): ObservationHandleResult = synchronized(storeLock) {
        val state = keyStates.getOrPut(cacheKey) { KeyState() }
        if (leaseGeneration != state.generation) {
            return@synchronized ObservationHandleResult(
                observationResult = ObservationResult(
                    versionChanged = false,
                    newGeneration = state.generation,
                ),
                persistStrongETag = false,
                contentLengthToPersist = null,
                etagToPersist = null,
            )
        }

        val prevStrongETag = when {
            state.knownHasStrongETag -> state.knownETag
            persistedMeta?.hasStrongETag == true -> persistedMeta.etag
            else -> null
        }
        val prevLength = state.knownContentLength ?: persistedMeta?.contentLength

        val etagChanged = prevStrongETag != null && (
            (observation.etag != null && prevStrongETag != observation.etag) ||
                (observation.statusCode == 206 && !observation.hasStrongETag)
            )
        val lengthChanged = prevLength != null &&
            prevLength > 0L &&
            observation.totalLength != null &&
            observation.totalLength > 0L &&
            prevLength != observation.totalLength

        if (etagChanged || lengthChanged) {
            state.generation += 1L
            state.admission = null
            state.knownETag = null
            state.knownHasStrongETag = false
            state.knownContentLength = null
            state.acceptRanges = true
            state.partialNeedsCleanupOnRelease = false
            state.pendingClearStaleResource = true
            state.currentSessionStartedPartial = false
            return@synchronized ObservationHandleResult(
                observationResult = ObservationResult(
                    versionChanged = true,
                    newGeneration = state.generation,
                ),
                persistStrongETag = false,
                contentLengthToPersist = null,
                etagToPersist = null,
            )
        }

        if (observation.statusCode == 416) {
            return@synchronized ObservationHandleResult(
                observationResult = ObservationResult(
                    versionChanged = false,
                    newGeneration = state.generation,
                ),
                persistStrongETag = false,
                contentLengthToPersist = null,
                etagToPersist = null,
            )
        }

        if (observation.isNonRange200 || !observation.acceptRanges) {
            state.acceptRanges = false
        }
        if (!observation.hasStrongETag) {
            state.knownHasStrongETag = false
        } else if (observation.etag != null) {
            state.knownETag = observation.etag
            state.knownHasStrongETag = true
        }
        if (observation.totalLength != null && observation.totalLength > 0L) {
            state.knownContentLength = observation.totalLength
        }

        val totalLen = observation.totalLength
        val admittedToDisk = state.acceptRanges &&
            !observation.isNonRange200 &&
            totalLen != null &&
            totalLen > 0L &&
            totalLen <= policy.maxSingleFileBytes &&
            hasEvictableBudget(totalLen)

        if (admittedToDisk) {
            state.currentSessionStartedPartial = true
            if (!observation.hasStrongETag) {
                state.partialNeedsCleanupOnRelease = true
            }
        } else if (observation.isNonRange200 && state.currentSessionStartedPartial) {
            state.partialNeedsCleanupOnRelease = true
        }

        state.admission = AdmissionDecision(
            contentLength = totalLen,
            hasStrongETag = observation.hasStrongETag,
            etag = observation.etag,
            admittedToDisk = admittedToDisk,
            acceptRanges = state.acceptRanges,
        )

        ObservationHandleResult(
            observationResult = ObservationResult(
                versionChanged = false,
                newGeneration = state.generation,
            ),
            persistStrongETag = admittedToDisk && observation.hasStrongETag && observation.etag != null,
            contentLengthToPersist = if (admittedToDisk) totalLen else null,
            etagToPersist = if (admittedToDisk && observation.hasStrongETag) observation.etag else null,
        )
    }

    fun consumePendingClearIfSafe(
        cacheKey: String,
        onClear: (String) -> Unit,
    ) {
        synchronized(storeLock) {
            val state = keyStates[cacheKey]
            if (state != null) {
                state.pendingClearStaleResource = false
                state.currentSessionStartedPartial = false
            }
            onClear(cacheKey)
        }
    }

    fun <T> withStoreLock(block: (Set<String>) -> T): T = synchronized(storeLock) {
        block(activeLeaseKeysSnapshot.get())
    }

    private fun activeLeaseCountLocked(cacheKey: String): Int =
        keyStates[cacheKey]?.activeLeaseIds?.size ?: 0

    private fun refreshSnapshotLocked() {
        val active = HashSet<String>()
        for ((key, state) in keyStates) {
            if (state.activeLeaseIds.isNotEmpty()) {
                active.add(key)
            }
        }
        activeLeaseKeysSnapshot.set(active.toSet())
    }
}

/**
 * 原子文件导出工具（纯 JVM 可测）：
 * 仅在临时文件完整写入且长度严格等于 [expectedLength] 后才原子替换目标文件，
 * 失败时保留原有目标文件并清理临时文件。
 */
internal object AtomicFileExporter {
    fun writeAtomically(
        destFile: File,
        expectedLength: Long,
        writer: (OutputStream) -> Long,
    ): Boolean {
        if (expectedLength <= 0L) return false
        val parent = destFile.parentFile
        if (parent != null && !parent.exists()) {
            parent.mkdirs()
        }
        val tmpFile = File(parent, ".${destFile.name}.${UUID.randomUUID()}.export.tmp")
        return try {
            val written = FileOutputStream(tmpFile).use { out ->
                val bytes = writer(out)
                out.flush()
                bytes
            }
            if (written != expectedLength || tmpFile.length() != expectedLength) {
                tmpFile.delete()
                return false
            }
            val sourcePath = tmpFile.toPath()
            val targetPath = destFile.toPath()
            try {
                Files.move(
                    sourcePath,
                    targetPath,
                    StandardCopyOption.ATOMIC_MOVE,
                    StandardCopyOption.REPLACE_EXISTING,
                )
            } catch (_: AtomicMoveNotSupportedException) {
                Files.move(
                    sourcePath,
                    targetPath,
                    StandardCopyOption.REPLACE_EXISTING,
                )
            }
            true
        } catch (_: Exception) {
            false
        } finally {
            if (tmpFile.exists()) {
                tmpFile.delete()
            }
        }
    }
}

/**
 * 供 [AdmissionPlayerDataSource] 与 [AdmissionCacheDataSink] 依赖的缓存协调抽象，
 * 生产环境由 [PlayerCacheStore] 实现，单测中可配合内存伪缓存验证完整准入路径。
 */
internal interface PlayerCacheCoordinator {
    fun acquireLease(cacheKey: String, policy: PlayerCachePolicy): CacheLease
    fun getMemoryBytes(cacheKey: String): ByteArray?
    fun warmMemoryIfComplete(cacheKey: String, policy: PlayerCachePolicy)
    fun isFullyCached(cacheKey: String, policy: PlayerCachePolicy): Boolean
    fun hasAnySpans(cacheKey: String): Boolean
    fun getAdmission(cacheKey: String, generation: Long): AdmissionDecision?
    fun shouldWriteToDisk(cacheKey: String, generation: Long): Boolean
    fun hasEvictableBudget(cacheKey: String, incomingBytes: Long): Boolean
    fun clearColdUnverifiedPartialIfNeeded(cacheKey: String, generation: Long)
    fun clearStaleResource(cacheKey: String)
    fun removeEmptyMetadataIfUnspanned(cacheKey: String)
    fun onUpstreamResponse(
        cacheKey: String,
        generation: Long,
        policy: PlayerCachePolicy,
        observation: UpstreamHttpObservation,
    ): ObservationResult
}

/**
 * 仅在准入策略允许写入磁盘时才委托给真实 [CacheDataSink]，否则安全丢弃写入、零磁盘残留。
 */
@OptIn(UnstableApi::class)
internal class AdmissionCacheDataSink(
    private val cache: Cache,
    private val coordinator: PlayerCacheCoordinator,
    private val activeContextProvider: () -> Pair<String?, Long>,
    private val fragmentSize: Long = CacheDataSink.DEFAULT_FRAGMENT_SIZE,
) : DataSink {

    private var activeDelegate: CacheDataSink? = null

    override fun open(dataSpec: DataSpec) {
        val (key, generation) = activeContextProvider()
        val resolvedKey = key ?: dataSpec.key
        if (!resolvedKey.isNullOrBlank() && coordinator.shouldWriteToDisk(resolvedKey, generation)) {
            val delegate = CacheDataSink(cache, fragmentSize)
            delegate.open(dataSpec)
            activeDelegate = delegate
        } else {
            activeDelegate = null
        }
    }

    override fun write(buffer: ByteArray, offset: Int, length: Int) {
        activeDelegate?.write(buffer, offset, length)
    }

    override fun close() {
        try {
            activeDelegate?.close()
        } finally {
            activeDelegate = null
        }
    }
}

/**
 * 外层缓存准入与 L1 内存前置 [DataSource]（包裹 Media3 [CacheDataSource]）：
 * - [PlayerCachePolicy.AUDIO] 优先命中 L1 整文件内存缓存并支持结束后预热（<= 4 MiB）；
 * - [PlayerCachePolicy.VIDEO] 严格跳过 L1 读写与预热（预算为 0）；
 * - 按 `(cacheKey, generation)` 缓存上游探测/准入结论，避免 ExoPlayer 多次嗅探与 Seek 重复探测；
 * - 已知总长超限、未知总长或磁盘均被活跃租约占满时跳过 [CacheDataSource] 直连 [directDataSource]。
 */
@OptIn(UnstableApi::class)
internal class AdmissionPlayerDataSource(
    private val policy: PlayerCachePolicy,
    private val coordinator: PlayerCacheCoordinator,
    private val cacheDataSource: DataSource,
    private val directDataSource: DataSource,
    private val onSourceClosed: ((String) -> Unit)? = null,
) : DataSource {

    private var activeMemoryBytes: ByteArray? = null
    private var memoryPosition = 0
    private var memoryBytesRemaining = 0
    private var memoryUri: Uri? = null

    private var activeDelegate: DataSource? = null
    private var activeLease: CacheLease? = null
    private var currentKey: String? = null
    private var currentGeneration: Long = 1L

    fun activeContext(): Pair<String?, Long> = currentKey to currentGeneration

    override fun addTransferListener(transferListener: TransferListener) {
        cacheDataSource.addTransferListener(transferListener)
        directDataSource.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long {
        val key = dataSpec.key?.takeIf { it.isNotBlank() }
        currentKey = key

        // 1. 仅音频策略查找整文件 L1 内存缓存
        if (policy.useMemoryCache && key != null) {
            val cached = coordinator.getMemoryBytes(key)
            if (cached != null) {
                if (dataSpec.position > cached.size.toLong()) {
                    throw DataSourceException(
                        androidx.media3.common.PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE,
                    )
                }
                val start = dataSpec.position.toInt()
                val available = cached.size - start
                val toRead = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
                    min(dataSpec.length, available.toLong()).toInt()
                } else {
                    available
                }
                activeMemoryBytes = cached
                memoryPosition = start
                memoryBytesRemaining = toRead
                memoryUri = dataSpec.uri
                activeDelegate = null
                PlayerLogger.d {
                    "DataSource.open HIT L1_MEMORY policy=$policy key=${PlayerLogger.shortKey(key)} " +
                        "pos=${dataSpec.position} len=$toRead"
                }
                return toRead.toLong()
            }
        }

        activeMemoryBytes = null
        memoryPosition = 0
        memoryBytesRemaining = 0
        memoryUri = null

        if (key == null) {
            activeLease = null
            activeDelegate = directDataSource
            return directDataSource.open(dataSpec)
        }

        var attempt = 0
        while (true) {
            val lease = coordinator.acquireLease(key, policy)
            activeLease = lease
            currentGeneration = lease.generation

            try {
                coordinator.clearColdUnverifiedPartialIfNeeded(key, lease.generation)

                if (coordinator.isFullyCached(key, policy)) {
                    activeDelegate = cacheDataSource
                    return cacheDataSource.open(dataSpec)
                }

                val cachedAdmission = coordinator.getAdmission(key, lease.generation)
                if (cachedAdmission != null) {
                    val canCacheToDisk = cachedAdmission.admittedToDisk &&
                        cachedAdmission.contentLength != null &&
                        coordinator.hasEvictableBudget(key, cachedAdmission.contentLength)
                    activeDelegate = if (canCacheToDisk) cacheDataSource else directDataSource
                    return activeDelegate!!.open(dataSpec)
                }

                // 首次未缓存打开：走 CacheDataSource + AdmissionCacheDataSink，由上游回传响应头后决定是否落盘
                activeDelegate = cacheDataSource
                return cacheDataSource.open(dataSpec)
            } catch (e: CacheVersionChangedException) {
                if (attempt++ >= 1) {
                    lease.releaseOnce()
                    activeLease = null
                    activeDelegate = null
                    throw e
                }
                resetAndClearStaleBeforeRetry(key, lease)
                continue
            } catch (t: Throwable) {
                lease.releaseOnce()
                activeLease = null
                activeDelegate = null
                throw t
            }
        }
    }

    private fun resetAndClearStaleBeforeRetry(key: String, oldLease: CacheLease) {
        try {
            cacheDataSource.close()
        } catch (_: Exception) {
            // ignore
        }
        activeDelegate = null
        coordinator.clearStaleResource(key)
        oldLease.releaseOnce()
        activeLease = null
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        val mem = activeMemoryBytes
        if (mem != null) {
            if (length == 0) return 0
            if (memoryBytesRemaining == 0) return C.RESULT_END_OF_INPUT
            val readLen = min(length, memoryBytesRemaining)
            System.arraycopy(mem, memoryPosition, buffer, offset, readLen)
            memoryPosition += readLen
            memoryBytesRemaining -= readLen
            return readLen
        }
        val delegate = activeDelegate ?: return C.RESULT_END_OF_INPUT
        return delegate.read(buffer, offset, length)
    }

    override fun getUri(): Uri? =
        if (activeMemoryBytes != null) memoryUri else activeDelegate?.uri

    override fun getResponseHeaders(): Map<String, List<String>> =
        if (activeMemoryBytes != null) emptyMap() else (activeDelegate?.responseHeaders ?: emptyMap())

    override fun close() {
        val key = currentKey
        val generation = currentGeneration
        val delegate = activeDelegate
        val lease = activeLease

        activeMemoryBytes = null
        memoryPosition = 0
        memoryBytesRemaining = 0
        memoryUri = null
        activeDelegate = null
        activeLease = null
        currentKey = null

        try {
            delegate?.close()
        } finally {
            if (key != null) {
                if (policy.useMemoryCache) {
                    coordinator.warmMemoryIfComplete(key, policy)
                }
                val admission = coordinator.getAdmission(key, generation)
                if (admission != null && !admission.admittedToDisk) {
                    coordinator.removeEmptyMetadataIfUnspanned(key)
                }
            }
            lease?.releaseOnce()
            if (key != null) {
                onSourceClosed?.invoke(key)
            }
        }
    }
}

/**
 * 进程级共享的播放器分级缓存（音频 L1 内存 + 音视频共享 512 MiB L2 Media3 SimpleCache）：
 * - 视频单条上限 100 MiB 且完全跳过 L1 内存缓存；
 * - 音频单条上限 64 MiB，允许 16 MiB / 单条 4 MiB L1 内存缓存；
 * - 统一在 [CacheLeaseRegistry] 同步边界内保护所有音频、视频与导出中的活跃租约。
 */
@OptIn(UnstableApi::class)
internal object PlayerCacheStore : PlayerCacheCoordinator {
    private const val META_ETAG = "fnga_etag"
    private const val META_STRONG_ETAG = "fnga_strong_etag"
    private const val META_CONTENT_LENGTH = "fnga_content_len"

    private val initLock = Any()

    @Volatile
    private var simpleCache: SimpleCache? = null

    private val registry = CacheLeaseRegistry(
        isFullyCachedProvider = { key -> isDiskFullyCached(simpleCache, key) },
        onCleanupKey = { key ->
            try {
                simpleCache?.removeResource(key)
            } catch (_: Exception) {
                // ignore
            }
        },
    )

    @Volatile
    private var cacheEvictor: LeaseAwareCacheEvictor? = null

    private val memoryCache = object : LruCache<String, ByteArray>(PlayerCachePolicy.MAX_MEMORY_CACHE_BYTES) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

    private val warmingKeys = HashSet<String>()
    private val ioExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "fnga-player-cache-io").apply { isDaemon = true }
    }

    private fun cacheDir(context: Context): File =
        File(context.applicationContext.cacheDir, PlayerCachePolicy.CACHE_DIR_RELATIVE)

    fun getOrCreateCache(context: Context): SimpleCache {
        PlayerLogger.init(context)
        simpleCache?.let { return it }
        synchronized(initLock) {
            simpleCache?.let { return it }
            val appContext = context.applicationContext
            val dir = cacheDir(appContext)
            if (!dir.exists()) {
                dir.mkdirs()
            }
            val evictor = LeaseAwareCacheEvictor(
                maxBytes = PlayerCachePolicy.MAX_DISK_CACHE_BYTES,
                activeLeaseKeysProvider = registry::snapshotActiveLeaseKeys,
            )
            val databaseProvider = StandaloneDatabaseProvider(appContext)
            return SimpleCache(dir, evictor, databaseProvider).also {
                cacheEvictor = evictor
                simpleCache = it
                PlayerLogger.d {
                    "SimpleCache ready dir=${dir.absolutePath} used=${it.cacheSpace}B " +
                        "cap=${PlayerCachePolicy.MAX_DISK_CACHE_BYTES}B"
                }
            }
        }
    }

    override fun acquireLease(cacheKey: String, policy: PlayerCachePolicy): CacheLease =
        registry.acquireLease(cacheKey, policy)

    fun releaseLease(lease: CacheLease) {
        lease.releaseOnce()
    }

    override fun getMemoryBytes(cacheKey: String): ByteArray? = memoryCache.get(cacheKey)

    fun putMemoryBytes(cacheKey: String, bytes: ByteArray, policy: PlayerCachePolicy = PlayerCachePolicy.AUDIO) {
        if (!policy.useMemoryCache) return
        if (bytes.isEmpty() || bytes.size > PlayerCachePolicy.MAX_MEMORY_ENTRY_BYTES) return
        memoryCache.put(cacheKey, bytes)
        PlayerLogger.d {
            "L1_MEMORY store key=${PlayerLogger.shortKey(cacheKey)} bytes=${bytes.size} " +
                "total=${memoryCache.size()}B"
        }
    }

    fun trimMemory() {
        val before = memoryCache.size()
        memoryCache.evictAll()
        PlayerLogger.d { "L1_MEMORY trim evicted=${before}B" }
    }

    fun describeCacheTier(cacheKey: String, policy: PlayerCachePolicy = PlayerCachePolicy.AUDIO): String {
        if (policy.useMemoryCache && memoryCache.get(cacheKey) != null) return "L1_MEMORY"
        val cache = simpleCache ?: return "NETWORK"
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        if (contentLength > 0L && cache.isCached(cacheKey, 0L, contentLength)) {
            return "L2_DISK_FULL"
        }
        val cachedBytes = if (contentLength > 0L) {
            cache.getCachedBytes(cacheKey, 0L, contentLength)
        } else {
            0L
        }
        return if (cachedBytes > 0L) "L2_DISK_PARTIAL(${cachedBytes}B/$contentLength)" else "NETWORK"
    }

    fun getCachedRatio(cacheKey: String, policy: PlayerCachePolicy = PlayerCachePolicy.AUDIO): Double? {
        if (policy.useMemoryCache && memoryCache.get(cacheKey) != null) return 1.0
        val cache = simpleCache ?: return null
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        if (contentLength <= 0L) return null
        val cachedBytes = cache.getCachedBytes(cacheKey, 0L, contentLength)
        if (cachedBytes <= 0L) return 0.0
        return (cachedBytes.toDouble() / contentLength.toDouble()).coerceIn(0.0, 1.0)
    }

    override fun isFullyCached(cacheKey: String, policy: PlayerCachePolicy): Boolean {
        if (policy.useMemoryCache && memoryCache.get(cacheKey) != null) return true
        return isDiskFullyCached(simpleCache, cacheKey)
    }

    override fun hasAnySpans(cacheKey: String): Boolean {
        val cache = simpleCache ?: return false
        return try {
            cache.getCachedSpans(cacheKey).isNotEmpty()
        } catch (_: Exception) {
            false
        }
    }

    override fun getAdmission(cacheKey: String, generation: Long): AdmissionDecision? =
        registry.getAdmission(cacheKey, generation)

    override fun shouldWriteToDisk(cacheKey: String, generation: Long): Boolean =
        registry.shouldWriteToDisk(cacheKey, generation)

    override fun hasEvictableBudget(cacheKey: String, incomingBytes: Long): Boolean {
        val evictor = cacheEvictor ?: return incomingBytes <= PlayerCachePolicy.MAX_DISK_CACHE_BYTES
        return evictor.hasEvictableBudget(cacheKey, incomingBytes)
    }

    override fun clearColdUnverifiedPartialIfNeeded(cacheKey: String, generation: Long) {
        val cache = simpleCache ?: return
        val spansEmpty = try {
            cache.getCachedSpans(cacheKey).isEmpty()
        } catch (_: Exception) {
            true
        }
        if (spansEmpty) return
        val complete = isDiskFullyCached(cache, cacheKey)
        if (complete) return
        val meta = readPersistedMeta(cache, cacheKey)
        if (registry.shouldClearColdUnverifiedPartial(
                cacheKey = cacheKey,
                generation = generation,
                hasAnySpans = true,
                isFullyCached = false,
                persistedMeta = meta,
            )
        ) {
            try {
                cache.removeResource(cacheKey)
            } catch (_: Exception) {
                // ignore
            }
        }
    }

    override fun clearStaleResource(cacheKey: String) {
        memoryCache.remove(cacheKey)
        val cache = simpleCache ?: return
        registry.consumePendingClearIfSafe(cacheKey) { key ->
            try {
                cache.removeResource(key)
            } catch (_: Exception) {
                // ignore
            }
        }
    }

    override fun removeEmptyMetadataIfUnspanned(cacheKey: String) {
        val cache = simpleCache ?: return
        try {
            if (cache.getCachedSpans(cacheKey).isEmpty()) {
                cache.removeResource(cacheKey)
            }
        } catch (_: Exception) {
            // ignore
        }
    }

    override fun onUpstreamResponse(
        cacheKey: String,
        generation: Long,
        policy: PlayerCachePolicy,
        observation: UpstreamHttpObservation,
    ): ObservationResult {
        val cache = simpleCache
        val persisted = cache?.let { readPersistedMeta(it, cacheKey) }
        val result = registry.recordUpstreamObservation(
            cacheKey = cacheKey,
            leaseGeneration = generation,
            policy = policy,
            observation = observation,
            persistedMeta = persisted,
            hasEvictableBudget = { incoming -> hasEvictableBudget(cacheKey, incoming) },
        )
        if (result.observationResult.versionChanged) {
            memoryCache.remove(cacheKey)
        } else if (result.persistStrongETag && cache != null && result.etagToPersist != null) {
            try {
                val mutations = ContentMetadataMutations()
                    .set(META_ETAG, result.etagToPersist)
                    .set(META_STRONG_ETAG, 1L)
                if (result.contentLengthToPersist != null && result.contentLengthToPersist > 0L) {
                    mutations.set(META_CONTENT_LENGTH, result.contentLengthToPersist)
                }
                cache.applyContentMetadataMutations(cacheKey, mutations)
            } catch (_: Exception) {
                // 持久化强 ETag 失败时不影响当前流播放
            }
        } else if (!observation.hasStrongETag && cache != null) {
            try {
                val mutations = ContentMetadataMutations().set(META_STRONG_ETAG, 0L)
                cache.applyContentMetadataMutations(cacheKey, mutations)
            } catch (_: Exception) {
                // ignore
            }
        }
        return result.observationResult
    }

    override fun warmMemoryIfComplete(cacheKey: String, policy: PlayerCachePolicy) {
        if (!policy.useMemoryCache) return
        if (cacheKey.isBlank() || memoryCache.get(cacheKey) != null) return
        val cache = simpleCache ?: return

        synchronized(warmingKeys) {
            if (!warmingKeys.add(cacheKey)) return
        }
        ioExecutor.execute {
            val lease = acquireLease(cacheKey, policy)
            try {
                if (memoryCache.get(cacheKey) != null) return@execute
                val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
                if (contentLength <= 0L || contentLength > PlayerCachePolicy.MAX_MEMORY_ENTRY_BYTES) {
                    return@execute
                }
                if (!cache.isCached(cacheKey, 0L, contentLength)) return@execute
                val bytes = readCompleteBytesFromCache(cache, cacheKey, contentLength.toInt())
                if (bytes != null) {
                    putMemoryBytes(cacheKey, bytes, policy)
                }
            } catch (_: Exception) {
                // 预热失败不影响正常播放
            } finally {
                lease.releaseOnce()
                synchronized(warmingKeys) {
                    warmingKeys.remove(cacheKey)
                }
            }
        }
    }

    fun createDataSourceFactory(
        context: Context,
        policy: PlayerCachePolicy,
        headers: Map<String, String>,
        allowedCredentialDomains: List<String>,
        allowedCredentialExactHosts: List<String>,
        onSourceClosed: ((String) -> Unit)? = null,
    ): DataSource.Factory {
        val cache = getOrCreateCache(context)
        return DataSource.Factory {
            lateinit var admissionSource: AdmissionPlayerDataSource
            val cacheUpstreamFactory = DataSource.Factory {
                RedirectSafePlayerHttpDataSource(
                    initialHeaders = headers,
                    allowedCredentialDomains = allowedCredentialDomains,
                    allowedCredentialExactHosts = allowedCredentialExactHosts,
                    onResponseObserved = { observation ->
                        val (key, generation) = admissionSource.activeContext()
                        if (key.isNullOrBlank()) {
                            ObservationResult(versionChanged = false, newGeneration = generation)
                        } else {
                            onUpstreamResponse(key, generation, policy, observation)
                        }
                    },
                )
            }
            val sinkFactory = DataSink.Factory {
                AdmissionCacheDataSink(
                    cache = cache,
                    coordinator = this,
                    activeContextProvider = { admissionSource.activeContext() },
                )
            }
            val cacheDataSource = CacheDataSource.Factory()
                .setCache(cache)
                .setUpstreamDataSourceFactory(cacheUpstreamFactory)
                .setCacheWriteDataSinkFactory(sinkFactory)
                .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
                .createDataSource()
            val directDataSource = RedirectSafePlayerHttpDataSource(
                initialHeaders = headers,
                allowedCredentialDomains = allowedCredentialDomains,
                allowedCredentialExactHosts = allowedCredentialExactHosts,
                onResponseObserved = { observation ->
                    val (key, generation) = admissionSource.activeContext()
                    if (key.isNullOrBlank()) {
                        ObservationResult(versionChanged = false, newGeneration = generation)
                    } else {
                        onUpstreamResponse(key, generation, policy, observation)
                    }
                },
            )
            admissionSource = AdmissionPlayerDataSource(
                policy = policy,
                coordinator = this,
                cacheDataSource = cacheDataSource,
                directDataSource = directDataSource,
                onSourceClosed = onSourceClosed,
            )
            admissionSource
        }
    }

    fun getCacheSizeBytes(context: Context): Long {
        PlayerLogger.init(context)
        val size = simpleCache?.cacheSpace ?: synchronized(initLock) {
            val activeCache = simpleCache
            if (activeCache != null) {
                activeCache.cacheSpace
            } else {
                val dir = cacheDir(context)
                if (!dir.exists()) 0L else computeDirectoryBytes(dir)
            }
        }
        PlayerLogger.d { "getCacheSize bytes=$size" }
        return size
    }

    fun clearCache(context: Context, excludeCacheKey: String? = null) {
        PlayerLogger.init(context)
        memoryCache.evictAll()
        val activeCache = simpleCache
        if (activeCache != null) {
            clearActiveCache(activeCache, excludeCacheKey)
            return
        }
        synchronized(initLock) {
            val initializedCache = simpleCache
            if (initializedCache != null) {
                clearActiveCache(initializedCache, excludeCacheKey)
                return
            }
            val dir = cacheDir(context)
            if (dir.exists()) {
                registry.withStoreLock { activeLeases ->
                    if (activeLeases.isEmpty()) {
                        deleteChildren(dir)
                    }
                }
            }
        }
        PlayerLogger.d { "clearCache deleted dir contents" }
    }

    private fun clearActiveCache(activeCache: SimpleCache, excludeCacheKey: String?) {
        var removed = 0
        val protectedKeys = registry.withStoreLock { activeLeases ->
            val protectedSet = HashSet(activeLeases)
            if (!excludeCacheKey.isNullOrBlank()) {
                protectedSet.add(excludeCacheKey)
            }
            val keys = activeCache.keys.toList()
            for (key in keys) {
                if (protectedSet.contains(key)) continue
                try {
                    activeCache.removeResource(key)
                    removed++
                } catch (_: Exception) {
                    // 忽略并发释放时的单条删除失败
                }
            }
            protectedSet
        }
        PlayerLogger.d {
            "clearCache removed=$removed protectedCount=${protectedKeys.size} " +
                "remaining=${activeCache.cacheSpace}B"
        }
    }

    /**
     * 若 [cacheKey] 已有完整缓存（优先音频 L1 内存，其次 L2 磁盘），校验总长后原子导出到 [destPath]。
     * 导出期间持有临时 [CacheLease]，防止并发 `clearCache` 或 LRU 淘汰。
     */
    fun exportCachedFile(context: Context, cacheKey: String, destPath: String): Boolean {
        PlayerLogger.init(context)
        if (cacheKey.isBlank() || destPath.isBlank()) return false
        val destFile = File(destPath)

        val memBytes = memoryCache.get(cacheKey)
        if (memBytes != null && memBytes.isNotEmpty()) {
            val ok = AtomicFileExporter.writeAtomically(
                destFile = destFile,
                expectedLength = memBytes.size.toLong(),
            ) { out ->
                out.write(memBytes)
                memBytes.size.toLong()
            }
            PlayerLogger.d {
                "exportCachedFile key=${PlayerLogger.shortKey(cacheKey)} tier=L1_MEMORY ok=$ok bytes=${memBytes.size}"
            }
            return ok
        }

        val dir = cacheDir(context)
        if (simpleCache == null && !dir.exists()) {
            PlayerLogger.d { "exportCachedFile key=${PlayerLogger.shortKey(cacheKey)} tier=MISS (no dir)" }
            return false
        }
        val cache = getOrCreateCache(context)
        val lease = acquireLease(cacheKey, PlayerCachePolicy.AUDIO)
        try {
            val contentLength = registry.withStoreLock {
                val len = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
                if (len <= 0L || !cache.isCached(cacheKey, 0L, len)) -1L else len
            }
            if (contentLength <= 0L) {
                PlayerLogger.d { "exportCachedFile key=${PlayerLogger.shortKey(cacheKey)} tier=MISS" }
                return false
            }

            return try {
                var written = 0L
                val ok = withReadOnlyCacheSource(
                    cache = cache,
                    cacheKey = cacheKey,
                    length = contentLength,
                    flags = CacheDataSource.FLAG_BLOCK_ON_CACHE,
                ) { readSource ->
                    AtomicFileExporter.writeAtomically(
                        destFile = destFile,
                        expectedLength = contentLength,
                    ) { out ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = readSource.read(buffer, 0, buffer.size)
                            if (read == C.RESULT_END_OF_INPUT) break
                            if (read > 0) {
                                out.write(buffer, 0, read)
                                written += read
                            }
                        }
                        written
                    }
                }
                PlayerLogger.d {
                    "exportCachedFile key=${PlayerLogger.shortKey(cacheKey)} tier=L2_DISK ok=$ok bytes=$written"
                }
                ok
            } catch (e: Exception) {
                PlayerLogger.d {
                    "exportCachedFile key=${PlayerLogger.shortKey(cacheKey)} error=${e.javaClass.simpleName}"
                }
                false
            }
        } finally {
            releaseLease(lease)
        }
    }

    private fun isDiskFullyCached(cache: SimpleCache?, cacheKey: String): Boolean {
        if (cache == null) return false
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        return contentLength > 0L && cache.isCached(cacheKey, 0L, contentLength)
    }

    private fun readPersistedMeta(cache: SimpleCache, cacheKey: String): PersistedCacheMeta {
        val metadata = cache.getContentMetadata(cacheKey)
        val etag = metadata.get(META_ETAG, null as String?)?.takeIf { it.isNotBlank() }
        val strongFlag = metadata.get(META_STRONG_ETAG, 0L) == 1L
        val exoLen = ContentMetadata.getContentLength(metadata)
        val customLen = metadata.get(META_CONTENT_LENGTH, -1L)
        val length = when {
            exoLen > 0L -> exoLen
            customLen > 0L -> customLen
            else -> null
        }
        return PersistedCacheMeta(
            etag = etag,
            hasStrongETag = strongFlag && Rfc9110Http.isStrongETag(etag),
            contentLength = length,
        )
    }

    private fun readCompleteBytesFromCache(
        cache: SimpleCache,
        cacheKey: String,
        expectedLength: Int,
    ): ByteArray? = withReadOnlyCacheSource(
        cache = cache,
        cacheKey = cacheKey,
        length = expectedLength.toLong(),
    ) { readSource ->
        val result = ByteArray(expectedLength)
        var offset = 0
        while (offset < expectedLength) {
            val read = readSource.read(result, offset, expectedLength - offset)
            if (read == C.RESULT_END_OF_INPUT) break
            if (read > 0) offset += read
        }
        if (offset == expectedLength) result else null
    }

    private inline fun <T> withReadOnlyCacheSource(
        cache: SimpleCache,
        cacheKey: String,
        length: Long,
        flags: Int = 0,
        block: (CacheDataSource) -> T,
    ): T {
        val readSource = CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(null)
            .setCacheWriteDataSinkFactory(null)
            .setFlags(flags)
            .createDataSource()
        return try {
            val spec = DataSpec.Builder()
                .setUri(Uri.parse("cache:///$cacheKey"))
                .setKey(cacheKey)
                .setPosition(0L)
                .setLength(length)
                .build()
            readSource.open(spec)
            block(readSource)
        } finally {
            try {
                readSource.close()
            } catch (_: Exception) {
                // ignore
            }
        }
    }

    private fun computeDirectoryBytes(dir: File): Long {
        var total = 0L
        val files = dir.listFiles() ?: return 0L
        for (file in files) {
            total += if (file.isDirectory) computeDirectoryBytes(file) else file.length()
        }
        return total
    }

    private fun deleteChildren(dir: File) {
        val files = dir.listFiles() ?: return
        for (file in files) {
            if (file.isDirectory) {
                file.deleteRecursively()
            } else {
                file.delete()
            }
        }
    }
}
