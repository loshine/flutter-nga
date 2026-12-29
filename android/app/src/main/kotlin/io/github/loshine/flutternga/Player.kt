package io.github.loshine.flutternga

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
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
            }
        }
    }

    fun getMemoryBytes(cacheKey: String): ByteArray? = memoryCache.get(cacheKey)

    fun putMemoryBytes(cacheKey: String, bytes: ByteArray) {
        if (bytes.isEmpty() || bytes.size > MAX_MEMORY_ENTRY_BYTES) return
        memoryCache.put(cacheKey, bytes)
    }

    fun trimMemory() {
        memoryCache.evictAll()
    }

    /**
     * 查询当前媒体缓存完整程度（`0.0..1.0`）；未知总长时返回 null。
     */
    fun getCachedRatio(context: Context, cacheKey: String): Double? {
        if (memoryCache.get(cacheKey) != null) return 1.0
        val cache = simpleCache ?: return null
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        if (contentLength <= 0L) return null
        val cachedBytes = cache.getCachedBytes(cacheKey, 0L, contentLength)
        if (cachedBytes <= 0L) return 0.0
        return (cachedBytes.toDouble() / contentLength.toDouble()).coerceIn(0.0, 1.0)
    }

    fun isFullyCached(context: Context, cacheKey: String): Boolean {
        if (memoryCache.get(cacheKey) != null) return true
        val cache = simpleCache ?: return false
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        return contentLength > 0L && cache.isCached(cacheKey, 0L, contentLength)
    }

    /**
     * 若磁盘已完成整文件缓存且体积不超过内存单条阈值，则异步预热进 L1 内存缓存。
     */
    fun warmMemoryIfComplete(context: Context, cacheKey: String) {
        if (cacheKey.isBlank() || memoryCache.get(cacheKey) != null) return
        val cache = simpleCache ?: return
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        if (contentLength <= 0L || contentLength > MAX_MEMORY_ENTRY_BYTES) return
        if (!cache.isCached(cacheKey, 0L, contentLength)) return

        synchronized(warmingKeys) {
            if (!warmingKeys.add(cacheKey)) return
        }
        ioExecutor.execute {
            try {
                if (memoryCache.get(cacheKey) != null) return@execute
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
        val activeCache = simpleCache
        if (activeCache != null) {
            return activeCache.cacheSpace
        }
        val dir = cacheDir(context)
        if (!dir.exists()) return 0L
        return computeDirectoryBytes(dir)
    }

    fun clearCache(context: Context, excludeCacheKey: String?) {
        memoryCache.evictAll()
        val activeCache = simpleCache
        if (activeCache != null) {
            val keys = activeCache.keys.toList()
            for (key in keys) {
                if (excludeCacheKey != null && key == excludeCacheKey) continue
                try {
                    activeCache.removeResource(key)
                } catch (_: Exception) {
                    // 忽略并发释放时的单条删除失败
                }
            }
            return
        }
        val dir = cacheDir(context)
        if (dir.exists()) {
            deleteChildren(dir)
        }
    }

    /**
     * 若 [cacheKey] 已有完整缓存（优先 L1 内存，其次 L2 磁盘），直接导出到 [destPath] 返回 true。
     */
    fun exportCachedFile(context: Context, cacheKey: String, destPath: String): Boolean {
        if (cacheKey.isBlank() || destPath.isBlank()) return false
        val destFile = File(destPath)
        destFile.parentFile?.mkdirs()

        val memBytes = memoryCache.get(cacheKey)
        if (memBytes != null && memBytes.isNotEmpty()) {
            return writeBytesAtomically(memBytes, destFile)
        }

        val dir = cacheDir(context)
        if (simpleCache == null && !dir.exists()) return false
        val cache = getOrCreateCache(context)
        val contentLength = ContentMetadata.getContentLength(cache.getContentMetadata(cacheKey))
        if (contentLength <= 0L || !cache.isCached(cacheKey, 0L, contentLength)) {
            return false
        }

        val tmpFile = File(destFile.parentFile, ".${destFile.name}.export.tmp")
        val readSource = CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(null)
            .setCacheWriteDataSinkFactory(null)
            .setFlags(CacheDataSource.FLAG_BLOCK_ON_CACHE)
            .createDataSource()
        var written = 0L
        try {
            val spec = DataSpec.Builder()
                .setUri(Uri.parse("cache:///$cacheKey"))
                .setKey(cacheKey)
                .setPosition(0L)
                .setLength(contentLength)
                .build()
            readSource.open(spec)
            FileOutputStream(tmpFile).use { out ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val read = readSource.read(buffer, 0, buffer.size)
                    if (read == C.RESULT_END_OF_INPUT) break
                    if (read > 0) {
                        out.write(buffer, 0, read)
                        written += read
                    }
                }
                out.flush()
            }
            if (written != contentLength) {
                tmpFile.delete()
                return false
            }
            if (destFile.exists()) destFile.delete()
            if (!tmpFile.renameTo(destFile)) {
                tmpFile.copyTo(destFile, overwrite = true)
                tmpFile.delete()
            }
            return true
        } catch (_: Exception) {
            tmpFile.delete()
            return false
        } finally {
            try {
                readSource.close()
            } catch (_: Exception) {
                // ignore
            }
        }
    }

    private fun readCompleteBytesFromCache(
        cache: SimpleCache,
        cacheKey: String,
        expectedLength: Int,
    ): ByteArray? {
        val readSource = CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(null)
            .setCacheWriteDataSinkFactory(null)
            .createDataSource()
        return try {
            val spec = DataSpec.Builder()
                .setUri(Uri.parse("cache:///$cacheKey"))
                .setKey(cacheKey)
                .setPosition(0L)
                .setLength(expectedLength.toLong())
                .build()
            readSource.open(spec)
            val result = ByteArray(expectedLength)
            var offset = 0
            while (offset < expectedLength) {
                val read = readSource.read(result, offset, expectedLength - offset)
                if (read == C.RESULT_END_OF_INPUT) break
                if (read > 0) offset += read
            }
            if (offset == expectedLength) result else null
        } finally {
            try {
                readSource.close()
            } catch (_: Exception) {
                // ignore
            }
        }
    }

    private fun writeBytesAtomically(bytes: ByteArray, destFile: File): Boolean {
        val tmpFile = File(destFile.parentFile, ".${destFile.name}.export.tmp")
        return try {
            FileOutputStream(tmpFile).use { out ->
                out.write(bytes)
                out.flush()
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
    private val appContext: Context,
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
                return toRead.toLong()
            }
        }

        activeMemoryBytes = null
        usingCacheDelegate = true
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
                    PlayerCacheStore.warmMemoryIfComplete(appContext, key)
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
                currentUrl = resolved
                redirectCount++
                continue
            }
            break
        }

        connection = conn
        finalUri = Uri.parse(conn.url.toString())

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

        val contentLength = resolveContentLength(conn)
        bytesToRead = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
            dataSpec.length
        } else if (contentLength != C.LENGTH_UNSET.toLong()) {
            max(0L, contentLength - bytesToSkip)
        } else {
            C.LENGTH_UNSET.toLong()
        }
        bytesRead = 0L

        try {
            val stream = conn.inputStream
            if (bytesToSkip > 0L) {
                skipFully(stream, bytesToSkip)
            }
            inputStream = stream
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
        val allowSensitiveHeaders = shouldKeepSensitiveHeaders(initialHost, currentHost)

        for ((key, value) in initialHeaders) {
            if (!allowSensitiveHeaders && isSensitiveHeader(key)) continue
            conn.setRequestProperty(key, value)
        }
        conn.setRequestProperty("Accept-Encoding", "identity")
        buildRangeHeader(dataSpec.position, dataSpec.length)?.let { range ->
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
        private val NGA_DOMAIN_SUFFIXES = listOf(
            "nga.cn",
            "nga.178.com",
            "ngabbs.com",
            "ngabbs.cn",
            "ngacn.cc",
        )

        private fun isRedirectCode(code: Int): Boolean =
            code == 300 || code == 301 || code == 302 || code == 303 || code == 307 || code == 308

        internal fun isSensitiveHeader(name: String): Boolean =
            SENSITIVE_HEADERS.contains(name.trim().lowercase(Locale.ROOT))

        internal fun shouldKeepSensitiveHeaders(initialHost: String, targetHost: String): Boolean {
            if (initialHost.isEmpty() || targetHost.isEmpty()) return false
            if (initialHost == targetHost) return true
            return isNgaHost(initialHost) && isNgaHost(targetHost)
        }

        private fun isNgaHost(host: String): Boolean =
            NGA_DOMAIN_SUFFIXES.any { suffix -> host == suffix || host.endsWith(".$suffix") }

        internal fun buildRangeHeader(position: Long, length: Long): String? {
            if (position == 0L && length == C.LENGTH_UNSET.toLong()) return null
            val end = if (length != C.LENGTH_UNSET.toLong()) {
                (position + length - 1L).toString()
            } else {
                ""
            }
            return "bytes=$position-$end"
        }

        private fun resolveContentLength(conn: HttpURLConnection): Long {
            val contentLengthHeader = conn.getHeaderField("Content-Length")?.trim()
            val parsedLength = contentLengthHeader?.toLongOrNull()
            if (parsedLength != null && parsedLength >= 0L) {
                return parsedLength
            }
            val contentRange = conn.getHeaderField("Content-Range")?.trim() ?: return C.LENGTH_UNSET.toLong()
            val match = CONTENT_RANGE_REGEX.matchEntire(contentRange) ?: return C.LENGTH_UNSET.toLong()
            val start = match.groupValues[1].toLongOrNull() ?: return C.LENGTH_UNSET.toLong()
            val end = match.groupValues[2].toLongOrNull() ?: return C.LENGTH_UNSET.toLong()
            return if (end >= start) end - start + 1L else C.LENGTH_UNSET.toLong()
        }

        private val CONTENT_RANGE_REGEX = Regex("""bytes\s+(\d+)-(\d+)/(\d+|\*)""")
    }
}

/**
 * Android 原生媒体播放器控制器（基于 Media3 [ExoPlayer] + 三级缓存，当前驱动音频并预留视频扩展能力）。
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
    private var exoPlayer: ExoPlayer? = null
    private var activeSessionId = 0
    private var activeCacheKey: String? = null
    private var hasReportedReady = false
    private var isCompleted = false
    private var progressTickScheduled = false

    private val progressTicker = object : Runnable {
        override fun run() {
            progressTickScheduled = false
            val player = exoPlayer ?: return
            if (activeSessionId == 0) return
            emitProgress(player)
            val state = player.playbackState
            if (state == Player.STATE_READY || state == Player.STATE_BUFFERING) {
                scheduleProgressTicker()
            }
        }
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            val player = exoPlayer ?: return
            if (activeSessionId == 0) return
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
                    scheduleProgressTicker()
                    activeCacheKey?.let { key ->
                        PlayerCacheStore.warmMemoryIfComplete(appContext, key)
                    }
                }
                Player.STATE_ENDED -> {
                    isCompleted = true
                    cancelProgressTicker()
                    emitCompletedProgress(player)
                    emitState("completed")
                    activeCacheKey?.let { key ->
                        PlayerCacheStore.warmMemoryIfComplete(appContext, key)
                    }
                }
                Player.STATE_IDLE -> {
                    cancelProgressTicker()
                }
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            val player = exoPlayer ?: return
            if (activeSessionId == 0 || !hasReportedReady || isCompleted) return
            if (player.playbackState == Player.STATE_READY) {
                emitState(if (isPlaying) "playing" else "paused")
                emitProgress(player)
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            if (activeSessionId == 0) return
            cancelProgressTicker()
            val mapped = mapPlaybackException(error)
            emitEvent(
                mapOf(
                    "type" to "error",
                    "sessionId" to activeSessionId,
                    "code" to mapped.code,
                    "httpStatus" to mapped.httpStatus,
                    "message" to mapped.message,
                ),
            )
        }
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "play" -> handlePlay(call, result)
            "pause" -> {
                val sessionId = call.argument<Int>("sessionId")
                if (sessionId == null || sessionId == activeSessionId) {
                    exoPlayer?.playWhenReady = false
                    exoPlayer?.pause()
                    if (hasReportedReady && !isCompleted) {
                        emitState("paused")
                    }
                }
                result.success(null)
            }
            "resume" -> {
                val sessionId = call.argument<Int>("sessionId")
                if (sessionId == null || sessionId == activeSessionId) {
                    val player = exoPlayer
                    if (player != null) {
                        if (isCompleted) {
                            isCompleted = false
                            player.seekTo(0L)
                        }
                        player.playWhenReady = true
                        player.play()
                        emitState("playing")
                        scheduleProgressTicker()
                    }
                }
                result.success(null)
            }
            "seek" -> {
                val sessionId = call.argument<Int>("sessionId")
                val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                if (sessionId == null || sessionId == activeSessionId) {
                    val player = exoPlayer
                    if (player != null) {
                        val clamped = max(0L, positionMs)
                        if (isCompleted) {
                            isCompleted = false
                            player.playWhenReady = false
                        }
                        player.seekTo(clamped)
                        emitProgress(player)
                    }
                }
                result.success(null)
            }
            "stop" -> {
                val sessionId = call.argument<Int>("sessionId")
                if (sessionId == null || sessionId == activeSessionId) {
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
            "trimMemory" -> {
                PlayerCacheStore.trimMemory()
                result.success(null)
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
        val rawHeaders = call.argument<Map<*, *>>("headers")
        val headers = LinkedHashMap<String, String>()
        if (rawHeaders != null) {
            for ((k, v) in rawHeaders) {
                if (k is String && v is String) {
                    headers[k] = v
                }
            }
        }

        if (sessionId <= 0 || url.isEmpty() || cacheKey.isEmpty()) {
            result.error("INVALID_ARGS", "缺少播放会话、链接或缓存键", null)
            return
        }

        cancelProgressTicker()
        activeSessionId = sessionId
        activeCacheKey = cacheKey
        hasReportedReady = false
        isCompleted = false

        val player = ensurePlayer()
        player.stop()
        player.clearMediaItems()

        val cache = PlayerCacheStore.getOrCreateCache(appContext)
        val upstreamFactory = DataSource.Factory {
            RedirectSafePlayerHttpDataSource(headers)
        }
        val cacheDataSourceFactory = CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(upstreamFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
        val dataSourceFactory = DataSource.Factory {
            MemoryFirstPlayerDataSource(
                appContext = appContext,
                cacheDataSource = cacheDataSourceFactory.createDataSource(),
                onSourceClosed = { key ->
                    mainHandler.post {
                        if (activeCacheKey == key && activeSessionId == sessionId) {
                            exoPlayer?.let(::emitProgress)
                        }
                    }
                },
            )
        }

        val mediaItemBuilder = MediaItem.Builder()
            .setUri(Uri.parse(url))
            .setCustomCacheKey(cacheKey)
        if (mimeType != null) {
            mediaItemBuilder.setMimeType(mimeType)
        }
        val mediaSource = ProgressiveMediaSource.Factory(dataSourceFactory)
            .createMediaSource(mediaItemBuilder.build())

        emitState("loading")
        if (PlayerCacheStore.isFullyCached(appContext, cacheKey)) {
            emitEvent(
                mapOf(
                    "type" to "progress",
                    "sessionId" to activeSessionId,
                    "positionMs" to 0L,
                    "bufferedMs" to 0L,
                    "durationMs" to 0L,
                    "bufferedRatio" to 1.0,
                    "canSeek" to true,
                ),
            )
        }

        player.setMediaSource(mediaSource)
        player.playWhenReady = true
        player.prepare()
        scheduleProgressTicker()
        result.success(null)
    }

    private fun ensurePlayer(): ExoPlayer {
        exoPlayer?.let { return it }
        val audioAttributes = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
            .build()
        return ExoPlayer.Builder(appContext)
            .setAudioAttributes(audioAttributes, /* handleAudioFocus = */ true)
            .setHandleAudioBecomingNoisy(true)
            .build()
            .also {
                it.addListener(playerListener)
                exoPlayer = it
            }
    }

    private fun stopInternal() {
        cancelProgressTicker()
        val stoppedSession = activeSessionId
        activeSessionId = 0
        activeCacheKey = null
        hasReportedReady = false
        isCompleted = false
        exoPlayer?.apply {
            playWhenReady = false
            stop()
            clearMediaItems()
        }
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

    private fun emitProgress(player: ExoPlayer) {
        if (activeSessionId == 0) return
        val rawDuration = player.duration
        val durationMs = if (rawDuration != C.TIME_UNSET && rawDuration > 0L) rawDuration else 0L
        val positionMs = max(0L, player.currentPosition)
        val rawBuffered = max(0L, player.bufferedPosition)
        val key = activeCacheKey
        val diskRatio = if (key != null) {
            PlayerCacheStore.getCachedRatio(appContext, key)
        } else {
            null
        }
        val fullyCached = key != null && PlayerCacheStore.isFullyCached(appContext, key)
        val bufferedMs = when {
            fullyCached && durationMs > 0L -> durationMs
            durationMs > 0L -> min(durationMs, max(rawBuffered, positionMs))
            else -> rawBuffered
        }
        val bufferedRatio = when {
            fullyCached -> 1.0
            durationMs > 0L -> (bufferedMs.toDouble() / durationMs.toDouble()).coerceIn(0.0, 1.0)
            diskRatio != null -> diskRatio
            else -> null
        }
        val canSeek = durationMs > 0L && (fullyCached || player.isCurrentMediaItemSeekable)

        emitEvent(
            mapOf(
                "type" to "progress",
                "sessionId" to activeSessionId,
                "positionMs" to if (durationMs > 0L) min(positionMs, durationMs) else positionMs,
                "bufferedMs" to bufferedMs,
                "durationMs" to durationMs,
                "bufferedRatio" to bufferedRatio,
                "canSeek" to canSeek,
            ),
        )
    }

    private fun emitCompletedProgress(player: ExoPlayer) {
        if (activeSessionId == 0) return
        val rawDuration = player.duration
        val durationMs = if (rawDuration != C.TIME_UNSET && rawDuration > 0L) rawDuration else max(0L, player.currentPosition)
        emitEvent(
            mapOf(
                "type" to "progress",
                "sessionId" to activeSessionId,
                "positionMs" to durationMs,
                "bufferedMs" to durationMs,
                "durationMs" to durationMs,
                "bufferedRatio" to 1.0,
                "canSeek" to (durationMs > 0L),
            ),
        )
    }

    private fun emitState(state: String) {
        if (activeSessionId == 0) return
        emitEvent(
            mapOf(
                "type" to "state",
                "sessionId" to activeSessionId,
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
        exoPlayer?.apply {
            removeListener(playerListener)
            release()
        }
        exoPlayer = null
        cacheExecutor.shutdown()
    }

    private data class MappedError(
        val code: String,
        val httpStatus: Int?,
        val message: String,
    )

    private fun mapPlaybackException(error: PlaybackException): MappedError {
        var current: Throwable? = error
        while (current != null) {
            when (current) {
                is InvalidPlayerContentException -> {
                    return MappedError("invalid_content", null, "媒体内容无效，可尝试外部打开")
                }
                is HttpDataSource.InvalidResponseCodeException -> {
                    val status = current.responseCode
                    return when (status) {
                        401, 403 -> MappedError("forbidden", status, "播放被拦截，可尝试外部打开")
                        404, 410 -> MappedError("not_found", status, "媒体文件不存在")
                        else -> MappedError("network", status, "网络异常（HTTP $status），加载失败")
                    }
                }
                is HttpDataSource.HttpDataSourceException -> {
                    return MappedError("network", null, "网络异常，加载失败")
                }
            }
            current = current.cause
        }

        val codeName = when (error.errorCode) {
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
        val message = when (codeName) {
            "network" -> "网络异常，加载失败"
            "unsupported_format" -> "不支持此媒体格式，可尝试外部打开"
            else -> "无法播放，可尝试外部打开"
        }
        return MappedError(codeName, null, message)
    }

    companion object {
        private const val METHOD_CHANNEL = "io.github.loshine.flutternga/player"
        private const val EVENT_CHANNEL = "io.github.loshine.flutternga/player/events"
        private const val PROGRESS_INTERVAL_MS = 200L
    }
}
