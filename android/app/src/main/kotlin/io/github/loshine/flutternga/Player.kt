package io.github.loshine.flutternga

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.LruCache
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.HttpUtil
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.MalformedURLException
import java.net.URL
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.max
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
        debugEnabled = (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        initialized = true
    }

    inline fun d(message: () -> String) {
        if (debugEnabled) {
            Log.d(TAG, message())
        }
    }

    fun shortKey(cacheKey: String?): String =
        if (cacheKey.isNullOrBlank()) "-" else cacheKey.take(8)

    fun sanitizeUrl(raw: String): String {
        val uri = Uri.parse(raw)
        val scheme = uri.scheme ?: return "<invalid>"
        val host = uri.host ?: return "<invalid>"
        val path = uri.encodedPath.orEmpty()
        return "$scheme://$host$path"
    }
}

/**
 * 上游返回非媒体页面（如 NGA 登录/风控 HTML 页）时抛出的明确异常，防止投毒磁盘与内存缓存。
 */
internal class InvalidPlayerContentException(
    message: String,
    dataSpec: DataSpec,
) : HttpDataSource.HttpDataSourceException(
    message,
    dataSpec,
    PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE,
    TYPE_OPEN,
)

/**
 * 进程级共享的播放器两级缓存（L1 内存 LRU + L2 Media3 SimpleCache 磁盘分片缓存），
 * 同时服务当前音频与后续视频缓存扩展。
 *
 * Media3 禁止对同一目录同时打开多个 [SimpleCache] 实例，因此使用进程级单例持有。
 */
@OptIn(UnstableApi::class)
internal object PlayerCacheStore {
    private const val CACHE_DIR_RELATIVE = "player_cache/v1"
    private const val MAX_DISK_CACHE_BYTES = 200L * 1024L * 1024L
    private const val MAX_MEMORY_CACHE_BYTES = 16 * 1024 * 1024
    private const val MAX_MEMORY_ENTRY_BYTES = 4 * 1024 * 1024

    private val lock = Any()

    @Volatile
    private var simpleCache: SimpleCache? = null

    private val memoryCache = object : LruCache<String, ByteArray>(MAX_MEMORY_CACHE_BYTES) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

    private val warmingKeys = HashSet<String>()
    private val ioExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "fnga-player-cache-io").apply { isDaemon = true }
    }

    private fun cacheDir(context: Context): File =
        File(context.applicationContext.cacheDir, CACHE_DIR_RELATIVE)

    fun getOrCreateCache(context: Context): SimpleCache {
        PlayerLogger.init(context)
        simpleCache?.let { return it }
        synchronized(lock) {
            simpleCache?.let { return it }
            val appContext = context.applicationContext
            val dir = cacheDir(appContext)
            if (!dir.exists()) {
                dir.mkdirs()
            }
            val evictor = LeastRecentlyUsedCacheEvictor(MAX_DISK_CACHE_BYTES)
            val databaseProvider = StandaloneDatabaseProvider(appContext)
            return SimpleCache(dir, evictor, databaseProvider).also {
                simpleCache = it
                PlayerLogger.d { "SimpleCache ready dir=${dir.absolutePath} used=${it.cacheSpace}B" }
            }
        }
    }

    fun getMemoryBytes(cacheKey: String): ByteArray? = memoryCache.get(cacheKey)

    fun putMemoryBytes(cacheKey: String, bytes: ByteArray) {
        if (bytes.isEmpty() || bytes.size > MAX_MEMORY_ENTRY_BYTES) return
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

    fun describeCacheTier(cacheKey: String): String {
        if (memoryCache.get(cacheKey) != null) return "L1_MEMORY"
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

    /**
     * 查询当前媒体缓存完整程度（`0.0..1.0`）；未知总长时返回 null。
     */
    fun getCachedRatio(cacheKey: String): Double? {
        if (memoryCache.get(cacheKey) != null) return 1.0
        val cache = simpleCache ?: return null
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        if (contentLength <= 0L) return null
        val cachedBytes = cache.getCachedBytes(cacheKey, 0L, contentLength)
        if (cachedBytes <= 0L) return 0.0
        return (cachedBytes.toDouble() / contentLength.toDouble()).coerceIn(0.0, 1.0)
    }

    fun isFullyCached(cacheKey: String): Boolean {
        if (memoryCache.get(cacheKey) != null) return true
        val cache = simpleCache ?: return false
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        return contentLength > 0L && cache.isCached(cacheKey, 0L, contentLength)
    }

    /**
     * 若磁盘已完成整文件缓存且体积不超过内存单条阈值，则异步预热进 L1 内存缓存。
     */
    fun warmMemoryIfComplete(cacheKey: String) {
        if (cacheKey.isBlank() || memoryCache.get(cacheKey) != null) return
        val cache = simpleCache ?: return

        synchronized(warmingKeys) {
            if (!warmingKeys.add(cacheKey)) return
        }
        ioExecutor.execute {
            try {
                if (memoryCache.get(cacheKey) != null) return@execute
                val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
                if (contentLength <= 0L || contentLength > MAX_MEMORY_ENTRY_BYTES) return@execute
                if (!cache.isCached(cacheKey, 0L, contentLength)) return@execute
                val bytes = readCompleteBytesFromCache(cache, cacheKey, contentLength.toInt())
                if (bytes != null) {
                    putMemoryBytes(cacheKey, bytes)
                }
            } catch (_: Exception) {
                // 预热失败不影响正常播放
            } finally {
                synchronized(warmingKeys) {
                    warmingKeys.remove(cacheKey)
                }
            }
        }
    }

    fun getCacheSizeBytes(context: Context): Long {
        PlayerLogger.init(context)
        val activeCache = simpleCache
        val size = if (activeCache != null) {
            activeCache.cacheSpace
        } else {
            val dir = cacheDir(context)
            if (!dir.exists()) 0L else computeDirectoryBytes(dir)
        }
        PlayerLogger.d { "getCacheSize bytes=$size" }
        return size
    }

    fun clearCache(context: Context, excludeCacheKey: String?) {
        PlayerLogger.init(context)
        memoryCache.evictAll()
        val activeCache = simpleCache
        if (activeCache != null) {
            val keys = activeCache.keys.toList()
            var removed = 0
            for (key in keys) {
                if (excludeCacheKey != null && key == excludeCacheKey) continue
                try {
                    activeCache.removeResource(key)
                    removed++
                } catch (_: Exception) {
                    // 忽略并发释放时的单条删除失败
                }
            }
            PlayerLogger.d {
                "clearCache removed=$removed excluded=${PlayerLogger.shortKey(excludeCacheKey)} " +
                    "remaining=${activeCache.cacheSpace}B"
            }
            return
        }
        val dir = cacheDir(context)
        if (dir.exists()) {
            deleteChildren(dir)
        }
        PlayerLogger.d { "clearCache deleted dir contents" }
    }

    /**
     * 若 [cacheKey] 已有完整缓存（优先 L1 内存，其次 L2 磁盘），直接导出到 [destPath] 返回 true。
     */
    fun exportCachedFile(context: Context, cacheKey: String, destPath: String): Boolean {
        PlayerLogger.init(context)
        if (cacheKey.isBlank() || destPath.isBlank()) return false
        val destFile = File(destPath)
        destFile.parentFile?.mkdirs()

        val memBytes = memoryCache.get(cacheKey)
        if (memBytes != null && memBytes.isNotEmpty()) {
            val ok = writeFileAtomically(destFile) { out ->
                out.write(memBytes)
                true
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
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        if (contentLength <= 0L || !cache.isCached(cacheKey, 0L, contentLength)) {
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
                writeFileAtomically(destFile) { out ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = readSource.read(buffer, 0, buffer.size)
                        if (read == C.RESULT_END_OF_INPUT) break
                        if (read > 0) {
                            out.write(buffer, 0, read)
                            written += read
                        }
                    }
                    written == contentLength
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

    private inline fun writeFileAtomically(
        destFile: File,
        write: (FileOutputStream) -> Boolean,
    ): Boolean {
        val tmpFile = File(destFile.parentFile, ".${destFile.name}.export.tmp")
        return try {
            val ok = FileOutputStream(tmpFile).use { out ->
                val result = write(out)
                if (result) out.flush()
                result
            }
            if (!ok) {
                tmpFile.delete()
                return false
            }
            if (destFile.exists()) destFile.delete()
            if (!tmpFile.renameTo(destFile)) {
                tmpFile.copyTo(destFile, overwrite = true)
                tmpFile.delete()
            }
            true
        } catch (_: Exception) {
            tmpFile.delete()
            false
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

/**
 * 内存优先 -> Media3 SimpleCache 磁盘分片 -> 安全网络流的三级 [DataSource]。
 */
@OptIn(UnstableApi::class)
internal class MemoryFirstPlayerDataSource(
    private val cacheDataSource: CacheDataSource,
    private val onSourceClosed: (String) -> Unit,
) : DataSource {
    private var activeMemoryBytes: ByteArray? = null
    private var memoryPosition = 0
    private var memoryBytesRemaining = 0
    private var currentUri: Uri? = null
    private var currentCacheKey: String? = null
    private var usingCacheDelegate = false

    override fun addTransferListener(transferListener: androidx.media3.datasource.TransferListener) {
        cacheDataSource.addTransferListener(transferListener)
    }

    override fun open(dataSpec: DataSpec): Long {
        currentUri = dataSpec.uri
        val key = dataSpec.key
        currentCacheKey = key

        if (!key.isNullOrBlank()) {
            val cached = PlayerCacheStore.getMemoryBytes(key)
            if (cached != null) {
                if (dataSpec.position > cached.size.toLong()) {
                    throw DataSourceException(
                        PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE,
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
                usingCacheDelegate = false
                PlayerLogger.d {
                    "DataSource.open HIT L1_MEMORY key=${PlayerLogger.shortKey(key)} " +
                        "pos=${dataSpec.position} len=$toRead"
                }
                return toRead.toLong()
            }
        }

        activeMemoryBytes = null
        usingCacheDelegate = true
        PlayerLogger.d {
            "DataSource.open -> L2_CACHE/UPSTREAM key=${PlayerLogger.shortKey(key)} " +
                "pos=${dataSpec.position} len=${dataSpec.length}"
        }
        return cacheDataSource.open(dataSpec)
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        val bytes = activeMemoryBytes
        if (bytes != null) {
            if (length == 0) return 0
            if (memoryBytesRemaining == 0) return C.RESULT_END_OF_INPUT
            val readLen = min(length, memoryBytesRemaining)
            System.arraycopy(bytes, memoryPosition, buffer, offset, readLen)
            memoryPosition += readLen
            memoryBytesRemaining -= readLen
            return readLen
        }
        return cacheDataSource.read(buffer, offset, length)
    }

    override fun getUri(): Uri? =
        if (usingCacheDelegate) cacheDataSource.uri else currentUri

    override fun getResponseHeaders(): Map<String, List<String>> =
        if (usingCacheDelegate) cacheDataSource.responseHeaders else emptyMap()

    override fun close() {
        val key = currentCacheKey
        val wasCache = usingCacheDelegate
        activeMemoryBytes = null
        memoryPosition = 0
        memoryBytesRemaining = 0
        currentUri = null
        currentCacheKey = null
        usingCacheDelegate = false
        if (wasCache) {
            try {
                cacheDataSource.close()
            } finally {
                if (!key.isNullOrBlank()) {
                    PlayerCacheStore.warmMemoryIfComplete(key)
                    onSourceClosed(key)
                }
            }
        }
    }
}

/**
 * 播放器专用 HTTP [DataSource]：
 * - 强制 `Accept-Encoding: identity` 避免压缩流破坏字节 Range 坐标；
 * - 手动跟随最多 5 跳重定向，跨域跳转自动剥离 `Cookie`/`Authorization`/`Referer`/`X-User-Agent`；
 * - 拒绝 `text/html` 登录/风控页面防止缓存投毒；
 * - 向上游错误抛出标准 [HttpDataSource.InvalidResponseCodeException] 以便精准透传 403/404。
 */
@OptIn(UnstableApi::class)
internal class RedirectSafePlayerHttpDataSource(
    private val initialHeaders: Map<String, String>,
    private val allowedCredentialDomains: List<String> = emptyList(),
    private val allowedCredentialExactHosts: List<String> = emptyList(),
    private val connectTimeoutMs: Int = 12_000,
    private val readTimeoutMs: Int = 20_000,
) : BaseDataSource(/* isNetwork = */ true) {

    private var connection: HttpURLConnection? = null
    private var inputStream: InputStream? = null
    private var opened = false
    private var finalUri: Uri? = null
    private var bytesToRead = C.LENGTH_UNSET.toLong()
    private var bytesRead = 0L

    override fun getUri(): Uri? = finalUri

    override fun getResponseHeaders(): Map<String, List<String>> {
        val conn = connection ?: return emptyMap()
        val filtered = LinkedHashMap<String, List<String>>()
        for ((key, value) in conn.headerFields) {
            if (key != null && value != null) {
                filtered[key] = value
            }
        }
        return filtered
    }

    override fun open(dataSpec: DataSpec): Long {
        transferInitializing(dataSpec)
        val initialHost = dataSpec.uri.host?.lowercase(Locale.ROOT).orEmpty()
        var currentUrl = try {
            URL(dataSpec.uri.toString())
        } catch (e: MalformedURLException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                dataSpec,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }

        var redirectCount = 0
        var conn: HttpURLConnection
        var responseCode: Int

        while (true) {
            conn = openConnection(currentUrl, dataSpec, initialHost)
            responseCode = try {
                conn.responseCode
            } catch (e: IOException) {
                conn.disconnect()
                throw HttpDataSource.HttpDataSourceException.createForIOException(
                    e,
                    dataSpec,
                    HttpDataSource.HttpDataSourceException.TYPE_OPEN,
                )
            }

            if (isRedirectCode(responseCode)) {
                val location = conn.getHeaderField("Location")
                conn.disconnect()
                if (location.isNullOrBlank() || redirectCount >= MAX_REDIRECTS) {
                    throw HttpDataSource.InvalidResponseCodeException(
                        responseCode,
                        conn.responseMessage,
                        null,
                        emptyMap(),
                        dataSpec,
                        ByteArray(0),
                    )
                }
                val resolved = resolveRedirectUrl(currentUrl, location, dataSpec)
                PlayerLogger.d {
                    "HTTP redirect #$redirectCount $responseCode -> ${PlayerLogger.sanitizeUrl(resolved.toString())}"
                }
                currentUrl = resolved
                redirectCount++
                continue
            }
            break
        }

        connection = conn
        finalUri = Uri.parse(conn.url.toString())
        val contentLength = HttpUtil.getContentLength(
            conn.getHeaderField("Content-Length"),
            conn.getHeaderField("Content-Range"),
        )
        PlayerLogger.d {
            "HTTP upstream status=$responseCode pos=${dataSpec.position} len=$contentLength " +
                "type=${conn.contentType} url=${PlayerLogger.sanitizeUrl(conn.url.toString())}"
        }

        if (responseCode == 416 && dataSpec.position > 0L) {
            closeConnectionQuietly()
            throw DataSourceException(PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE)
        }

        if (responseCode < 200 || responseCode > 299) {
            val headers = responseHeaders
            val message = conn.responseMessage
            closeConnectionQuietly()
            throw HttpDataSource.InvalidResponseCodeException(
                responseCode,
                message,
                null,
                headers,
                dataSpec,
                ByteArray(0),
            )
        }

        val contentType = conn.contentType?.lowercase(Locale.ROOT).orEmpty()
        if (contentType.startsWith("text/html") || contentType.startsWith("application/xhtml")) {
            closeConnectionQuietly()
            throw InvalidPlayerContentException("源站返回了网页而非媒体流", dataSpec)
        }

        val bytesToSkip = if (responseCode == 200 && dataSpec.position > 0L) {
            dataSpec.position
        } else {
            0L
        }

        bytesToRead = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
            dataSpec.length
        } else if (contentLength != C.LENGTH_UNSET.toLong()) {
            max(0L, contentLength - bytesToSkip)
        } else {
            C.LENGTH_UNSET.toLong()
        }
        bytesRead = 0L

        inputStream = try {
            conn.inputStream
        } catch (e: IOException) {
            closeConnectionQuietly()
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                dataSpec,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }

        opened = true
        transferStarted(dataSpec)

        if (bytesToSkip > 0L) {
            try {
                skipFully(inputStream!!, bytesToSkip)
            } catch (e: IOException) {
                close()
                if (e is DataSourceException) throw e
                throw HttpDataSource.HttpDataSourceException.createForIOException(
                    e,
                    dataSpec,
                    HttpDataSource.HttpDataSourceException.TYPE_OPEN,
                )
            }
        }
        return bytesToRead
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        val remaining = if (bytesToRead != C.LENGTH_UNSET.toLong()) {
            val left = bytesToRead - bytesRead
            if (left <= 0L) return C.RESULT_END_OF_INPUT
            min(length.toLong(), left).toInt()
        } else {
            length
        }
        val stream = inputStream ?: return C.RESULT_END_OF_INPUT
        val read = try {
            stream.read(buffer, offset, remaining)
        } catch (e: IOException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                DataSpec(finalUri ?: Uri.EMPTY),
                HttpDataSource.HttpDataSourceException.TYPE_READ,
            )
        }
        if (read == -1) {
            return C.RESULT_END_OF_INPUT
        }
        bytesRead += read
        bytesTransferred(read)
        return read
    }

    override fun close() {
        try {
            inputStream?.close()
        } catch (_: IOException) {
            // ignore
        } finally {
            inputStream = null
            closeConnectionQuietly()
            if (opened) {
                opened = false
                transferEnded()
            }
        }
    }

    private fun openConnection(
        url: URL,
        dataSpec: DataSpec,
        initialHost: String,
    ): HttpURLConnection {
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = connectTimeoutMs
            readTimeout = readTimeoutMs
            instanceFollowRedirects = false
            useCaches = false
            requestMethod = "GET"
        }
        val currentHost = url.host.orEmpty().lowercase(Locale.ROOT)
        val allowSensitiveHeaders = shouldKeepSensitiveHeaders(
            initialHost,
            currentHost,
            allowedCredentialDomains,
            allowedCredentialExactHosts,
        )

        for ((key, value) in initialHeaders) {
            if (!allowSensitiveHeaders && isSensitiveHeader(key)) continue
            conn.setRequestProperty(key, value)
        }
        conn.setRequestProperty("Accept-Encoding", "identity")
        HttpUtil.buildRangeRequestHeader(dataSpec.position, dataSpec.length)?.let { range ->
            conn.setRequestProperty("Range", range)
        }
        return conn
    }

    private fun resolveRedirectUrl(
        baseUrl: URL,
        location: String,
        dataSpec: DataSpec,
    ): URL {
        val target = try {
            URL(baseUrl, location)
        } catch (e: MalformedURLException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                dataSpec,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }
        val protocol = target.protocol.lowercase(Locale.ROOT)
        if (protocol != "http" && protocol != "https") {
            throw HttpDataSource.HttpDataSourceException(
                "不支持的重定向协议: $protocol",
                dataSpec,
                PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }
        return target
    }

    private fun skipFully(stream: InputStream, bytesToSkip: Long) {
        var remaining = bytesToSkip
        val skipBuffer = ByteArray(8192)
        while (remaining > 0L) {
            val toRead = min(remaining, skipBuffer.size.toLong()).toInt()
            val read = stream.read(skipBuffer, 0, toRead)
            if (read == -1) {
                throw DataSourceException(PlaybackException.ERROR_CODE_IO_READ_POSITION_OUT_OF_RANGE)
            }
            remaining -= read
            bytesTransferred(read)
        }
    }

    private fun closeConnectionQuietly() {
        connection?.disconnect()
        connection = null
    }

    companion object {
        private const val MAX_REDIRECTS = 5
        private val SENSITIVE_HEADERS = setOf(
            "cookie",
            "authorization",
            "referer",
            "x-user-agent",
        )

        private fun isRedirectCode(code: Int): Boolean =
            code == 300 || code == 301 || code == 302 || code == 303 || code == 307 || code == 308

        internal fun isSensitiveHeader(name: String): Boolean =
            SENSITIVE_HEADERS.contains(name.trim().lowercase(Locale.ROOT))

        internal fun shouldKeepSensitiveHeaders(
            initialHost: String,
            targetHost: String,
            allowedCredentialDomains: List<String>,
            allowedCredentialExactHosts: List<String> = emptyList(),
        ): Boolean {
            if (initialHost.isEmpty() || targetHost.isEmpty()) return false
            if (initialHost == targetHost) return true
            if (allowedCredentialDomains.isEmpty() && allowedCredentialExactHosts.isEmpty()) {
                return false
            }
            return matchesAllowedHost(initialHost, allowedCredentialDomains, allowedCredentialExactHosts) &&
                matchesAllowedHost(targetHost, allowedCredentialDomains, allowedCredentialExactHosts)
        }

        private fun matchesAllowedHost(
            host: String,
            domainSuffixes: List<String>,
            exactHosts: List<String>,
        ): Boolean =
            exactHosts.any { exact -> host == exact } ||
                domainSuffixes.any { suffix -> host == suffix || host.endsWith(".$suffix") }
    }
}

/**
 * 进程级共享的 [ExoPlayer] 持有者，使 [PlayerPlugin]（Flutter 侧）与
 * [PlayerPlaybackService]（Android 系统通知栏/锁屏/蓝牙线控）操作同一个播放器实例。
 */
@OptIn(UnstableApi::class)
internal object PlayerEngine {
    private var player: ExoPlayer? = null

    fun getOrCreatePlayer(context: Context): ExoPlayer {
        player?.let { return it }
        val appContext = context.applicationContext
        PlayerLogger.init(appContext)
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()
        return ExoPlayer.Builder(appContext)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .build()
            .also {
                player = it
                PlayerLogger.d { "PlayerEngine created ExoPlayer" }
            }
    }

    fun existingPlayer(): ExoPlayer? = player

    fun stopPlayback() {
        player?.apply {
            playWhenReady = false
            stop()
            clearMediaItems()
        }
    }

    fun releaseIfUnused() {
        if (PlayerPlaybackService.isRunning) return
        player?.release()
        player = null
        PlayerLogger.d { "PlayerEngine released ExoPlayer" }
    }
}

/**
 * Android 系统媒体播控与播放通知服务（Media3 [MediaSessionService]）：
 * - 自动托管 Android 13+ 系统媒体控制卡片、锁屏播控、拖动进度条与蓝牙耳机按键；
 * - 点击通知拉回 [MainActivity]；
 * - 停止播放或划掉任务时及时收起通知并释放会话。
 */
@OptIn(UnstableApi::class)
class PlayerPlaybackService : MediaSessionService() {
    private var mediaSession: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        PlayerLogger.init(applicationContext)
        instance = this
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider.Builder(this)
                .setChannelId(NOTIFICATION_CHANNEL_ID)
                .setChannelName(R.string.player_notification_channel_name)
                .build(),
        )

        val player = PlayerEngine.getOrCreatePlayer(applicationContext)
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val session = MediaSession.Builder(this, player)
            .setId(SESSION_ID)
            .setSessionActivity(contentIntent)
            .build()
        mediaSession = session
        addSession(session)
        PlayerLogger.d { "PlayerPlaybackService created & MediaSession attached" }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? =
        mediaSession

    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = mediaSession?.player
        if (player != null && player.playWhenReady && player.mediaItemCount > 0) {
            PlayerLogger.d { "PlayerPlaybackService onTaskRemoved stopping active playback" }
            PlayerEngine.stopPlayback()
        }
        stopSelf()
    }

    override fun onDestroy() {
        PlayerLogger.d { "PlayerPlaybackService destroying" }
        instance = null
        mediaSession?.let { session ->
            removeSession(session)
            session.release()
        }
        mediaSession = null
        super.onDestroy()
    }

    companion object {
        private const val NOTIFICATION_CHANNEL_ID = "fnga_player_playback"
        private const val SESSION_ID = "fnga_player_session"

        @Volatile
        private var instance: PlayerPlaybackService? = null

        val isRunning: Boolean
            get() = instance != null

        fun ensureStarted(context: Context) {
            if (instance != null) return
            try {
                context.applicationContext.startService(
                    Intent(context.applicationContext, PlayerPlaybackService::class.java),
                )
            } catch (e: Exception) {
                PlayerLogger.d { "PlayerPlaybackService start skipped: ${e.message}" }
            }
        }

        fun stopIfRunning(context: Context) {
            val active = instance ?: return
            try {
                active.stopSelf()
            } catch (_: Exception) {
                try {
                    context.applicationContext.stopService(
                        Intent(context.applicationContext, PlayerPlaybackService::class.java),
                    )
                } catch (_: Exception) {
                    // ignore
                }
            }
        }
    }
}

/**
 * Android 原生媒体播放器控制器（基于 Media3 [ExoPlayer] + 三级缓存 + [PlayerPlaybackService] 系统播控）。
 */
@OptIn(UnstableApi::class)
internal class PlayerPlugin(
    context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val cacheExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "fnga-player-plugin-io").apply { isDaemon = true }
    }

    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    private var eventSink: EventChannel.EventSink? = null
    private var listenerAttachedPlayer: ExoPlayer? = null
    private var activeSessionId = 0
    private var activeCacheKey: String? = null
    private var hasReportedReady = false
    private var isCompleted = false
    private var wantPlaying = false
    private var isFullyCachedSession = false
    private var isInternalStateTransition = false
    private var hasErrorInSession = false
    private var progressTickScheduled = false
    private var lastEmittedProgress: ProgressSnapshot? = null
    private var lastEmittedState: Pair<Int, String>? = null

    private data class ProgressSnapshot(
        val sessionId: Int,
        val positionMs: Long,
        val bufferedMs: Long,
        val durationMs: Long,
        val bufferedRatio: Double?,
        val canSeek: Boolean,
    )

    private val progressTicker = object : Runnable {
        override fun run() {
            progressTickScheduled = false
            val player = PlayerEngine.existingPlayer() ?: return
            if (activeSessionId == 0) return
            val snapshot = emitProgress(player)
            val state = player.playbackState
            val pausedAndBuffered = state == Player.STATE_READY &&
                !player.playWhenReady &&
                (isFullyCachedSession || (snapshot != null && snapshot.durationMs > 0L && snapshot.bufferedMs >= snapshot.durationMs))
            if ((state == Player.STATE_READY || state == Player.STATE_BUFFERING) && !pausedAndBuffered) {
                scheduleProgressTicker()
            }
        }
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            val player = PlayerEngine.existingPlayer() ?: return
            if (activeSessionId == 0) return
            PlayerLogger.d {
                "stateChanged session=$activeSessionId state=$playbackState " +
                    "playWhenReady=${player.playWhenReady} dur=${player.duration}ms"
            }
            when (playbackState) {
                Player.STATE_BUFFERING -> {
                    emitProgress(player)
                    if (!hasReportedReady) {
                        emitState("loading")
                    }
                    scheduleProgressTicker()
                }
                Player.STATE_READY -> {
                    hasReportedReady = true
                    isCompleted = false
                    emitProgress(player)
                    emitState(if (player.playWhenReady) "playing" else "paused")
                    if (player.playWhenReady || !isFullyCachedSession) {
                        scheduleProgressTicker()
                    }
                    activeCacheKey?.let(PlayerCacheStore::warmMemoryIfComplete)
                }
                Player.STATE_ENDED -> {
                    isCompleted = true
                    wantPlaying = false
                    cancelProgressTicker()
                    emitCompletedProgress(player)
                    emitState("completed")
                    activeCacheKey?.let(PlayerCacheStore::warmMemoryIfComplete)
                }
                Player.STATE_IDLE -> {
                    cancelProgressTicker()
                    if (!isInternalStateTransition &&
                        !hasErrorInSession &&
                        player.playerError == null &&
                        activeSessionId > 0
                    ) {
                        PlayerLogger.d { "externalStop detected session=$activeSessionId" }
                        stopInternal()
                    }
                }
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            val player = PlayerEngine.existingPlayer() ?: return
            if (activeSessionId == 0 || !hasReportedReady) return
            if (isPlaying && isCompleted) {
                isCompleted = false
            }
            if (!isCompleted && player.playbackState == Player.STATE_READY) {
                wantPlaying = isPlaying
                PlayerLogger.d { "isPlayingChanged session=$activeSessionId isPlaying=$isPlaying" }
                emitState(if (isPlaying) "playing" else "paused")
                emitProgress(player)
                if (isPlaying) {
                    scheduleProgressTicker()
                }
            }
        }

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) {
            val player = PlayerEngine.existingPlayer() ?: return
            if (activeSessionId == 0) return
            if (reason == Player.DISCONTINUITY_REASON_SEEK ||
                reason == Player.DISCONTINUITY_REASON_SEEK_ADJUSTMENT
            ) {
                PlayerLogger.d {
                    "seekDiscontinuity session=$activeSessionId pos=${newPosition.positionMs}ms"
                }
                emitProgress(player)
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            if (activeSessionId == 0) return
            cancelProgressTicker()
            wantPlaying = false
            hasErrorInSession = true
            val mapped = mapPlaybackException(error)
            PlayerLogger.d {
                "playerError session=$activeSessionId code=${mapped.code} " +
                    "http=${mapped.httpStatus} exoCode=${error.errorCode}"
            }
            PlayerPlaybackService.stopIfRunning(appContext)
            val payload = LinkedHashMap<String, Any?>(4).apply {
                put("type", "error")
                put("sessionId", activeSessionId)
                put("code", mapped.code)
                if (mapped.httpStatus != null) {
                    put("httpStatus", mapped.httpStatus)
                }
            }
            emitEvent(payload)
        }
    }

    init {
        PlayerLogger.init(appContext)
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    private fun matchesActiveSession(call: MethodCall): Boolean {
        val sessionId = call.argument<Int>("sessionId")
        return sessionId == null || sessionId == activeSessionId
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "play" -> handlePlay(call, result)
            "pause" -> {
                if (matchesActiveSession(call)) {
                    PlayerLogger.d { "pause session=$activeSessionId" }
                    wantPlaying = false
                    PlayerEngine.existingPlayer()?.apply {
                        playWhenReady = false
                        pause()
                    }
                    if (hasReportedReady && !isCompleted) {
                        emitState("paused")
                    }
                }
                result.success(null)
            }
            "resume" -> {
                val player = if (matchesActiveSession(call)) PlayerEngine.existingPlayer() else null
                if (player != null) {
                    PlayerLogger.d { "resume session=$activeSessionId" }
                    wantPlaying = true
                    if (isCompleted) {
                        isCompleted = false
                        player.seekTo(0L)
                    }
                    PlayerPlaybackService.ensureStarted(appContext)
                    player.playWhenReady = true
                    player.play()
                    emitState("playing")
                    scheduleProgressTicker()
                }
                result.success(null)
            }
            "seek" -> {
                val player = if (matchesActiveSession(call)) PlayerEngine.existingPlayer() else null
                if (player != null) {
                    val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                    val clamped = max(0L, positionMs)
                    PlayerLogger.d { "seek session=$activeSessionId to=${clamped}ms" }
                    if (isCompleted) {
                        isCompleted = false
                        wantPlaying = false
                        player.playWhenReady = false
                    }
                    player.seekTo(clamped)
                    emitProgress(player)
                }
                result.success(null)
            }
            "stop" -> {
                if (matchesActiveSession(call)) {
                    stopInternal()
                }
                result.success(null)
            }
            "getCacheSize" -> {
                cacheExecutor.execute {
                    val size = PlayerCacheStore.getCacheSizeBytes(appContext)
                    mainHandler.post { result.success(size) }
                }
            }
            "clearCache" -> {
                val excluded = activeCacheKey
                cacheExecutor.execute {
                    PlayerCacheStore.clearCache(appContext, excludeCacheKey = excluded)
                    mainHandler.post { result.success(null) }
                }
            }
            "exportCachedFile" -> {
                val cacheKey = call.argument<String>("cacheKey").orEmpty()
                val destPath = call.argument<String>("destPath").orEmpty()
                if (cacheKey.isBlank() || destPath.isBlank()) {
                    result.success(false)
                    return
                }
                cacheExecutor.execute {
                    val ok = PlayerCacheStore.exportCachedFile(appContext, cacheKey, destPath)
                    mainHandler.post { result.success(ok) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun handlePlay(call: MethodCall, result: MethodChannel.Result) {
        val sessionId = call.argument<Int>("sessionId") ?: 0
        val url = call.argument<String>("url")?.trim().orEmpty()
        val cacheKey = call.argument<String>("cacheKey")?.trim().orEmpty()
        val mimeType = call.argument<String>("mimeType")?.trim()?.takeIf { it.isNotEmpty() }
        val title = call.argument<String>("title")?.trim()?.takeIf { it.isNotEmpty() } ?: "音频"
        val subtitle = call.argument<String>("subtitle")?.trim()?.takeIf { it.isNotEmpty() } ?: "FNGA"
        val rawHeaders = call.argument<Map<*, *>>("headers")
        val headers = LinkedHashMap<String, String>()
        if (rawHeaders != null) {
            for ((k, v) in rawHeaders) {
                if (k is String && v is String) {
                    headers[k] = v
                }
            }
        }
        val allowedCredentialDomains = call.argument<List<*>>("allowedCredentialDomains")
            ?.mapNotNull { (it as? String)?.trim()?.lowercase(Locale.ROOT)?.takeIf(String::isNotEmpty) }
            .orEmpty()
        val allowedCredentialExactHosts = call.argument<List<*>>("allowedCredentialExactHosts")
            ?.mapNotNull { (it as? String)?.trim()?.lowercase(Locale.ROOT)?.takeIf(String::isNotEmpty) }
            .orEmpty()

        if (sessionId <= 0 || url.isEmpty() || cacheKey.isEmpty()) {
            result.error("INVALID_ARGS", "缺少播放会话、链接或缓存键", null)
            return
        }

        cancelProgressTicker()
        activeSessionId = sessionId
        activeCacheKey = cacheKey
        hasReportedReady = false
        isCompleted = false
        wantPlaying = true
        isFullyCachedSession = false
        hasErrorInSession = false
        lastEmittedProgress = null
        lastEmittedState = null

        val player = ensurePlayerAttached()
        runInternalTransition {
            player.stop()
            player.clearMediaItems()
        }
        emitState("loading")
        result.success(null)

        cacheExecutor.execute {
            val cache = PlayerCacheStore.getOrCreateCache(appContext)
            val alreadyFullyCached = PlayerCacheStore.isFullyCached(cacheKey)
            PlayerLogger.d {
                "play session=$sessionId tier=${PlayerCacheStore.describeCacheTier(cacheKey)} " +
                    "key=${PlayerLogger.shortKey(cacheKey)} title=$title url=${PlayerLogger.sanitizeUrl(url)}"
            }
            mainHandler.post {
                if (activeSessionId != sessionId) return@post
                isFullyCachedSession = alreadyFullyCached

                val upstreamFactory = DataSource.Factory {
                    RedirectSafePlayerHttpDataSource(
                        headers,
                        allowedCredentialDomains,
                        allowedCredentialExactHosts,
                    )
                }
                val cacheDataSourceFactory = CacheDataSource.Factory()
                    .setCache(cache)
                    .setUpstreamDataSourceFactory(upstreamFactory)
                    .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
                val dataSourceFactory = DataSource.Factory {
                    MemoryFirstPlayerDataSource(
                        cacheDataSource = cacheDataSourceFactory.createDataSource(),
                        onSourceClosed = { key ->
                            mainHandler.post {
                                if (activeCacheKey == key && activeSessionId == sessionId) {
                                    PlayerEngine.existingPlayer()?.let(::emitProgress)
                                }
                            }
                        },
                    )
                }

                val metadata = MediaMetadata.Builder()
                    .setTitle(title)
                    .setArtist(subtitle)
                    .setDisplayTitle(title)
                    .build()
                val mediaItemBuilder = MediaItem.Builder()
                    .setUri(Uri.parse(url))
                    .setCustomCacheKey(cacheKey)
                    .setMediaMetadata(metadata)
                if (mimeType != null) {
                    mediaItemBuilder.setMimeType(mimeType)
                }
                val mediaSource = ProgressiveMediaSource.Factory(dataSourceFactory)
                    .createMediaSource(mediaItemBuilder.build())

                if (alreadyFullyCached) {
                    emitProgressSnapshot(
                        ProgressSnapshot(
                            sessionId = sessionId,
                            positionMs = 0L,
                            bufferedMs = 0L,
                            durationMs = 0L,
                            bufferedRatio = 1.0,
                            canSeek = true,
                        ),
                    )
                }

                val attachedPlayer = ensurePlayerAttached()
                PlayerPlaybackService.ensureStarted(appContext)
                attachedPlayer.setMediaSource(mediaSource)
                attachedPlayer.playWhenReady = wantPlaying
                attachedPlayer.prepare()
                scheduleProgressTicker()
            }
        }
    }

    private fun ensurePlayerAttached(): ExoPlayer {
        val player = PlayerEngine.getOrCreatePlayer(appContext)
        if (listenerAttachedPlayer !== player) {
            listenerAttachedPlayer?.removeListener(playerListener)
            player.addListener(playerListener)
            listenerAttachedPlayer = player
        }
        return player
    }

    private inline fun runInternalTransition(block: () -> Unit) {
        val previous = isInternalStateTransition
        isInternalStateTransition = true
        try {
            block()
        } finally {
            isInternalStateTransition = previous
        }
    }

    private fun stopInternal() {
        cancelProgressTicker()
        val stoppedSession = activeSessionId
        PlayerLogger.d { "stop session=$stoppedSession" }
        activeSessionId = 0
        activeCacheKey = null
        hasReportedReady = false
        isCompleted = false
        wantPlaying = false
        isFullyCachedSession = false
        hasErrorInSession = false
        lastEmittedProgress = null
        lastEmittedState = null
        runInternalTransition {
            PlayerEngine.stopPlayback()
        }
        PlayerPlaybackService.stopIfRunning(appContext)
        if (stoppedSession > 0) {
            emitEvent(
                mapOf(
                    "type" to "state",
                    "sessionId" to stoppedSession,
                    "state" to "stopped",
                ),
            )
        }
    }

    private fun emitProgress(player: ExoPlayer): ProgressSnapshot? {
        val sessionId = activeSessionId
        if (sessionId == 0) return null
        val rawDuration = player.duration
        val durationMs = if (rawDuration != C.TIME_UNSET && rawDuration > 0L) rawDuration else 0L
        val positionMs = max(0L, player.currentPosition)
        val rawBuffered = max(0L, player.bufferedPosition)
        val key = activeCacheKey
        if (!isFullyCachedSession && key != null && PlayerCacheStore.isFullyCached(key)) {
            isFullyCachedSession = true
        }
        val fullyCached = isFullyCachedSession
        val bufferedMs = when {
            fullyCached && durationMs > 0L -> durationMs
            durationMs > 0L -> min(durationMs, max(rawBuffered, positionMs))
            else -> rawBuffered
        }
        val bufferedRatio = when {
            fullyCached -> 1.0
            durationMs > 0L -> (bufferedMs.toDouble() / durationMs.toDouble()).coerceIn(0.0, 1.0)
            else -> key?.let(PlayerCacheStore::getCachedRatio)
        }
        val canSeek = durationMs > 0L && (fullyCached || player.isCurrentMediaItemSeekable)
        val snapshot = ProgressSnapshot(
            sessionId = sessionId,
            positionMs = if (durationMs > 0L) min(positionMs, durationMs) else positionMs,
            bufferedMs = bufferedMs,
            durationMs = durationMs,
            bufferedRatio = bufferedRatio,
            canSeek = canSeek,
        )
        emitProgressSnapshot(snapshot)
        return snapshot
    }

    private fun emitProgressSnapshot(snapshot: ProgressSnapshot) {
        if (snapshot == lastEmittedProgress) return
        lastEmittedProgress = snapshot
        emitEvent(
            mapOf(
                "type" to "progress",
                "sessionId" to snapshot.sessionId,
                "positionMs" to snapshot.positionMs,
                "bufferedMs" to snapshot.bufferedMs,
                "durationMs" to snapshot.durationMs,
                "bufferedRatio" to snapshot.bufferedRatio,
                "canSeek" to snapshot.canSeek,
            ),
        )
    }

    private fun emitCompletedProgress(player: ExoPlayer) {
        val sessionId = activeSessionId
        if (sessionId == 0) return
        val rawDuration = player.duration
        val durationMs = if (rawDuration != C.TIME_UNSET && rawDuration > 0L) rawDuration else max(0L, player.currentPosition)
        emitProgressSnapshot(
            ProgressSnapshot(
                sessionId = sessionId,
                positionMs = durationMs,
                bufferedMs = durationMs,
                durationMs = durationMs,
                bufferedRatio = 1.0,
                canSeek = durationMs > 0L,
            ),
        )
    }

    private fun emitState(state: String) {
        val sessionId = activeSessionId
        if (sessionId == 0) return
        val key = sessionId to state
        if (lastEmittedState == key) return
        lastEmittedState = key
        emitEvent(
            mapOf(
                "type" to "state",
                "sessionId" to sessionId,
                "state" to state,
            ),
        )
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            eventSink?.success(payload)
        } else {
            mainHandler.post { eventSink?.success(payload) }
        }
    }

    private fun scheduleProgressTicker() {
        if (progressTickScheduled) return
        progressTickScheduled = true
        mainHandler.postDelayed(progressTicker, PROGRESS_INTERVAL_MS)
    }

    private fun cancelProgressTicker() {
        if (!progressTickScheduled) return
        progressTickScheduled = false
        mainHandler.removeCallbacks(progressTicker)
    }

    fun dispose() {
        cancelProgressTicker()
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        activeSessionId = 0
        activeCacheKey = null
        wantPlaying = false
        isFullyCachedSession = false
        lastEmittedProgress = null
        lastEmittedState = null
        listenerAttachedPlayer?.removeListener(playerListener)
        listenerAttachedPlayer = null
        PlayerEngine.stopPlayback()
        PlayerPlaybackService.stopIfRunning(appContext)
        PlayerEngine.releaseIfUnused()
        cacheExecutor.shutdown()
    }

    private data class MappedError(
        val code: String,
        val httpStatus: Int? = null,
    )

    private fun mapPlaybackException(error: PlaybackException): MappedError {
        var current: Throwable? = error
        while (current != null) {
            when (current) {
                is InvalidPlayerContentException -> return MappedError("invalid_content")
                is HttpDataSource.InvalidResponseCodeException -> {
                    val status = current.responseCode
                    return when (status) {
                        401, 403 -> MappedError("forbidden", status)
                        404, 410 -> MappedError("not_found", status)
                        else -> MappedError("network", status)
                    }
                }
                is HttpDataSource.HttpDataSourceException -> return MappedError("network")
            }
            current = current.cause
        }

        val code = when (error.errorCode) {
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
            PlaybackException.ERROR_CODE_TIMEOUT -> "network"
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED,
            PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
            PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FAILED,
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED -> "unsupported_format"
            else -> "playback_failed"
        }
        return MappedError(code)
    }

    companion object {
        private const val METHOD_CHANNEL = "io.github.loshine.flutternga/player"
        private const val EVENT_CHANNEL = "io.github.loshine.flutternga/player/events"
        private const val PROGRESS_INTERVAL_MS = 200L
    }
}
