package io.github.loshine.flutternga

import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.BaseDataSource
import androidx.media3.datasource.DataSourceException
import androidx.media3.datasource.DataSpec
import androidx.media3.datasource.HttpDataSource
import androidx.media3.datasource.HttpUtil
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.MalformedURLException
import java.net.URI
import java.net.URL
import java.util.Locale
import kotlin.math.max
import kotlin.math.min

/**
 * 上游返回非媒体页面（如 NGA 登录/风控 HTML 页）时抛出的明确异常，防止投毒磁盘与内存缓存。
 */
@OptIn(UnstableApi::class)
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
 * 当服务端强 ETag 或总长变化导致当前缓存世代失效时抛出，由外层准入源清理旧缓存并重试新世代。
 */
internal class CacheVersionChangedException(
    val newGeneration: Long,
) : IOException("Cached resource version changed (generation=$newGeneration)")

/**
 * RFC 9110 `Content-Range` 严格解析器，可在纯 JVM 下独立测试。
 */
internal object Rfc9110ContentRange {
    private val PATTERN_206 =
        Regex("""^\s*bytes\s+(\d+)-(\d+)/(\d+|\*)\s*$""", RegexOption.IGNORE_CASE)
    private val PATTERN_416 =
        Regex("""^\s*bytes\s+\*/(\d+|\*)\s*$""", RegexOption.IGNORE_CASE)

    data class Parsed206(
        val start: Long,
        val end: Long,
        val totalLength: Long?,
        val rangeLength: Long,
    )

    data class Parsed416(
        val totalLength: Long?,
    )

    fun parse206(headerValue: String?, expectedStart: Long): Parsed206? {
        if (headerValue.isNullOrBlank() || expectedStart < 0L) return null
        val match = PATTERN_206.matchEntire(headerValue) ?: return null
        val start = match.groupValues[1].toLongOrNull() ?: return null
        val end = match.groupValues[2].toLongOrNull() ?: return null
        val totalGroup = match.groupValues[3]

        if (start < 0L || end < start || start != expectedStart) return null
        if (end - start > Long.MAX_VALUE - 1L) return null
        val rangeLength = (end - start) + 1L

        val totalLength = if (totalGroup == "*") {
            null
        } else {
            val total = totalGroup.toLongOrNull() ?: return null
            if (total <= 0L || end >= total) return null
            total
        }
        return Parsed206(
            start = start,
            end = end,
            totalLength = totalLength,
            rangeLength = rangeLength,
        )
    }

    fun parse416(headerValue: String?): Parsed416? {
        if (headerValue.isNullOrBlank()) return null
        val match = PATTERN_416.matchEntire(headerValue) ?: return null
        val totalGroup = match.groupValues[1]
        if (totalGroup == "*") return Parsed416(totalLength = null)
        val total = totalGroup.toLongOrNull() ?: return null
        return Parsed416(totalLength = total)
    }
}

internal object Rfc9110Http {
    fun normalizeETag(rawETag: String?): String? =
        rawETag?.trim()?.takeIf { it.isNotEmpty() }

    fun isStrongETag(rawETag: String?): Boolean {
        val tag = normalizeETag(rawETag) ?: return false
        if (tag.startsWith("W/", ignoreCase = true)) return false
        return tag.length >= 2 && tag.startsWith("\"") && tag.endsWith("\"")
    }

    fun parseNonNegativeLong(rawValue: String?): Long? {
        val value = rawValue?.trim()?.toLongOrNull() ?: return null
        return if (value >= 0L) value else null
    }
}

internal data class UpstreamHttpObservation(
    val statusCode: Int,
    val totalLength: Long?,
    val etag: String?,
    val hasStrongETag: Boolean,
    val acceptRanges: Boolean,
    val isNonRange200: Boolean,
)

internal data class ObservationResult(
    val versionChanged: Boolean,
    val newGeneration: Long,
)

/**
 * 重定向与请求头安全策略（纯 JVM 实现，便于完整单测）：
 * - 严格校验 `scheme`、`host` 与规范化后的 `port`（https->443, http->80）；
 * - 拦截携带 NGA 凭据的 HTTPS -> HTTP 降级重定向；
 * - 任何跨非信任域、协议不一致或端口不一致的重定向仅放行安全白名单头，剥离其余所有凭据及自定义头；
 * - 统一去除 query 与 fragment 供日志与 Media3 `exo_redir` 脱敏使用。
 */
internal object RedirectSecurityPolicy {
    private val SAFE_UNTRUSTED_REDIRECT_HEADERS = setOf(
        "accept",
        "accept-language",
        "user-agent",
        "range",
        "if-range",
        "if-match",
        "if-none-match",
        "cache-control",
        "pragma",
    )

    private val CREDENTIAL_HEADERS = setOf(
        "cookie",
        "authorization",
        "x-user-agent",
    )

    data class Endpoint(
        val scheme: String,
        val host: String,
        val port: Int,
    )

    data class ExactHostRule(
        val scheme: String?,
        val host: String,
        val port: Int?,
    )

    fun normalizePort(scheme: String, rawPort: Int): Int {
        if (rawPort > 0) return rawPort
        return when (scheme.lowercase(Locale.ROOT)) {
            "https" -> 443
            "http" -> 80
            else -> -1
        }
    }

    fun parseEndpoint(rawUrl: String): Endpoint? {
        val uri = try {
            URI(rawUrl.trim())
        } catch (_: Exception) {
            return null
        }
        val scheme = uri.scheme?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
        val host = uri.host?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return null
        val port = normalizePort(scheme, uri.port)
        return Endpoint(scheme = scheme, host = host, port = port)
    }

    fun parseExactHostEntry(entry: String): ExactHostRule? {
        val trimmed = entry.trim().lowercase(Locale.ROOT)
        if (trimmed.isEmpty()) return null
        if (trimmed.contains("://")) {
            val endpoint = parseEndpoint(trimmed) ?: return null
            return ExactHostRule(
                scheme = endpoint.scheme,
                host = endpoint.host,
                port = endpoint.port,
            )
        }
        val colonIdx = trimmed.lastIndexOf(':')
        if (colonIdx > 0 && colonIdx < trimmed.length - 1) {
            val hostPart = trimmed.substring(0, colonIdx)
            val portPart = trimmed.substring(colonIdx + 1).toIntOrNull()
            if (hostPart.isNotEmpty() && portPart != null && portPart > 0) {
                return ExactHostRule(scheme = null, host = hostPart, port = portPart)
            }
        }
        return ExactHostRule(scheme = null, host = trimmed, port = null)
    }

    fun isSafeHeaderForUntrustedRedirect(name: String): Boolean =
        SAFE_UNTRUSTED_REDIRECT_HEADERS.contains(name.trim().lowercase(Locale.ROOT))

    fun hasCredentialHeaders(headers: Map<String, String>): Boolean =
        headers.any { (k, v) ->
            CREDENTIAL_HEADERS.contains(k.trim().lowercase(Locale.ROOT)) && v.isNotBlank()
        }

    fun isUnsafeHttpsDowngrade(initial: Endpoint?, target: Endpoint?): Boolean {
        if (initial == null || target == null) return false
        return initial.scheme == "https" && target.scheme == "http"
    }

    fun shouldKeepSensitiveHeaders(
        initial: Endpoint?,
        target: Endpoint?,
        allowedCredentialDomains: List<String>,
        allowedCredentialExactHosts: List<String> = emptyList(),
    ): Boolean {
        if (initial == null || target == null) return false
        if (initial.scheme.isEmpty() || target.scheme.isEmpty()) return false
        if (initial.host.isEmpty() || target.host.isEmpty()) return false
        if (initial.port <= 0 || target.port <= 0) return false

        // 绝不允许 HTTPS 降级到 HTTP 或任意跨协议/跨端口保留凭据
        if (isUnsafeHttpsDowngrade(initial, target)) return false
        if (target.scheme != initial.scheme || target.port != initial.port) return false

        if (initial.host == target.host) return true
        if (allowedCredentialDomains.isEmpty() && allowedCredentialExactHosts.isEmpty()) {
            return false
        }

        val parsedExactRules = allowedCredentialExactHosts.mapNotNull(::parseExactHostEntry)
        return matchesAllowedEndpoint(initial, allowedCredentialDomains, parsedExactRules) &&
            matchesAllowedEndpoint(target, allowedCredentialDomains, parsedExactRules)
    }

    private fun matchesAllowedEndpoint(
        endpoint: Endpoint,
        domainSuffixes: List<String>,
        exactRules: List<ExactHostRule>,
    ): Boolean {
        val exactMatch = exactRules.any { rule ->
            val hostOk = endpoint.host == rule.host
            val schemeOk = rule.scheme == null || endpoint.scheme == rule.scheme
            val portOk = rule.port == null || endpoint.port == rule.port
            hostOk && schemeOk && portOk
        }
        if (exactMatch) return true

        return domainSuffixes.any { rawSuffix ->
            val suffix = rawSuffix.trim().lowercase(Locale.ROOT)
            suffix.isNotEmpty() &&
                (endpoint.host == suffix || endpoint.host.endsWith(".$suffix"))
        }
    }

    /**
     * 去除 query 与 fragment 并规范化默认端口，用于日志输出和 `CacheDataSource` 的 `exo_redir` 元数据。
     */
    fun sanitizeUrl(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return "<invalid>"
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return sanitizeFallback(trimmed)
        }
        val scheme = uri.scheme?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() }
            ?: return sanitizeFallback(trimmed)
        val host = uri.host?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() }
            ?: return sanitizeFallback(trimmed)
        val port = normalizePort(scheme, uri.port)
        val defaultPort = normalizePort(scheme, -1)
        val portSuffix = if (port > 0 && port != defaultPort) ":$port" else ""
        return "$scheme://$host$portSuffix${uri.rawPath.orEmpty()}"
    }

    private fun sanitizeFallback(trimmed: String): String {
        val schemeSep = trimmed.indexOf("://")
        if (schemeSep <= 0) return "<invalid>"
        val cutIdx = trimmed.indexOfAny(charArrayOf('?', '#'))
        return if (cutIdx == -1) trimmed else trimmed.substring(0, cutIdx)
    }
}

/**
 * 播放器专用 HTTP [DataSource]：
 * - 强制 `Accept-Encoding: identity` 避免压缩流破坏字节 Range 坐标；
 * - 手动跟随最多 5 跳重定向，校验证书降级与 `scheme`/`host`/`port` 白名单并剥离敏感头；
 * - 严格按 RFC 9110 校验 206 `Content-Range` 与 416 越界响应，防止畸形区间污染缓存；
 * - `getUri()` 始终返回剥离 query/fragment 的脱敏 URI，避免 Media3 `exo_redir` 落盘签名参数；
 * - 拒绝 `text/html` 登录/风控页面防止缓存投毒。
 */
@OptIn(UnstableApi::class)
internal class RedirectSafePlayerHttpDataSource(
    private val initialHeaders: Map<String, String>,
    private val allowedCredentialDomains: List<String> = emptyList(),
    private val allowedCredentialExactHosts: List<String> = emptyList(),
    private val connectTimeoutMs: Int = 12_000,
    private val readTimeoutMs: Int = 20_000,
    private val onResponseObserved: ((UpstreamHttpObservation) -> ObservationResult)? = null,
    private val connectionFactory: (URL) -> HttpURLConnection = { url ->
        url.openConnection() as HttpURLConnection
    },
) : BaseDataSource(/* isNetwork = */ true) {

    private data class ExecutedHttpResponse(
        val connection: HttpURLConnection,
        val finalUrl: URL,
        val responseCode: Int,
        val credentialsStripped: Boolean,
    )

    private var connection: HttpURLConnection? = null
    private var inputStream: InputStream? = null
    private var opened = false
    private var activeDataSpec: DataSpec? = null
    private var initialEndpoint: RedirectSecurityPolicy.Endpoint? = null
    private var currentContinuationUrl: URL? = null
    private var sessionCredentialsStripped = false
    private var sanitizedFinalUrl: String? = null
    private var originalDataSpecLength = C.LENGTH_UNSET.toLong()
    private var totalBytesRemaining = C.LENGTH_UNSET.toLong()
    private var chunkBytesRemaining = C.LENGTH_UNSET.toLong()
    private var currentReadPosition = 0L
    private var expectedTotalLength: Long? = null
    private var expectedStrongETag: String? = null

    internal val lastSanitizedUrl: String?
        get() = sanitizedFinalUrl

    override fun getUri(): Uri? {
        val sanitized = sanitizedFinalUrl ?: return null
        return Uri.parse(sanitized)
    }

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
        activeDataSpec = dataSpec
        initialEndpoint = null
        currentContinuationUrl = null
        sessionCredentialsStripped = false
        sanitizedFinalUrl = null
        originalDataSpecLength = dataSpec.length
        totalBytesRemaining = C.LENGTH_UNSET.toLong()
        chunkBytesRemaining = C.LENGTH_UNSET.toLong()
        currentReadPosition = dataSpec.position
        expectedTotalLength = null
        expectedStrongETag = null

        val initialUrlStr = dataSpec.uri.toString()
        val startUrl = try {
            URL(initialUrlStr)
        } catch (e: MalformedURLException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                dataSpec,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }
        val initialProtocol = startUrl.protocol.lowercase(Locale.ROOT)
        if (initialProtocol != "http" && initialProtocol != "https") {
            throw HttpDataSource.HttpDataSourceException(
                "不支持的媒体协议: $initialProtocol",
                dataSpec,
                PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                HttpDataSource.HttpDataSourceException.TYPE_OPEN,
            )
        }

        val parsedInitialEndpoint = RedirectSecurityPolicy.parseEndpoint(initialUrlStr)
        initialEndpoint = parsedInitialEndpoint

        val executed = executeRequest(
            startUrl = startUrl,
            dataSpec = dataSpec,
            rangePosition = dataSpec.position,
            rangeLength = dataSpec.length,
            initialEndpoint = parsedInitialEndpoint,
            initialCredentialsStripped = false,
            ioType = HttpDataSource.HttpDataSourceException.TYPE_OPEN,
        )

        val conn = executed.connection
        val responseCode = executed.responseCode
        connection = conn
        currentContinuationUrl = executed.finalUrl
        sessionCredentialsStripped = executed.credentialsStripped
        sanitizedFinalUrl = RedirectSecurityPolicy.sanitizeUrl(executed.finalUrl.toString())

        val contentRangeHeader = conn.getHeaderField("Content-Range")
        val contentLengthHeader = conn.getHeaderField("Content-Length")
        val etag = Rfc9110Http.normalizeETag(conn.getHeaderField("ETag"))
        val hasStrongETag = Rfc9110Http.isStrongETag(etag)
        val acceptRangesHeader = conn.getHeaderField("Accept-Ranges")

        if (responseCode == 416) {
            val parsed416 = Rfc9110ContentRange.parse416(contentRangeHeader)
            val observedTotal = parsed416?.totalLength
            val observationResult = onResponseObserved?.invoke(
                UpstreamHttpObservation(
                    statusCode = 416,
                    totalLength = observedTotal,
                    etag = etag,
                    hasStrongETag = hasStrongETag,
                    acceptRanges = true,
                    isNonRange200 = false,
                ),
            )
            closeConnectionQuietly()
            if (observationResult?.versionChanged == true) {
                throw CacheVersionChangedException(observationResult.newGeneration)
            }
            if (observedTotal != null && observedTotal > 0L && dataSpec.position == observedTotal) {
                totalBytesRemaining = 0L
                chunkBytesRemaining = 0L
                opened = true
                transferStarted(dataSpec)
                return 0L
            }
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

        val totalLength: Long?
        val bytesToSkip: Long
        val isNonRange200: Boolean
        val acceptRanges: Boolean

        if (responseCode == 206) {
            val parsed206 = Rfc9110ContentRange.parse206(contentRangeHeader, dataSpec.position)
            if (parsed206 == null) {
                closeConnectionQuietly()
                throw HttpDataSource.HttpDataSourceException(
                    "无效的 206 Content-Range 响应",
                    dataSpec,
                    PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
                    HttpDataSource.HttpDataSourceException.TYPE_OPEN,
                )
            }
            totalLength = parsed206.totalLength
            bytesToSkip = 0L
            isNonRange200 = false
            acceptRanges = true
            expectedTotalLength = parsed206.totalLength
            expectedStrongETag = if (hasStrongETag) etag else null

            if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
                val maxAvailable = if (parsed206.totalLength != null) {
                    max(0L, parsed206.totalLength - dataSpec.position)
                } else {
                    parsed206.rangeLength
                }
                totalBytesRemaining = min(dataSpec.length, maxAvailable)
                chunkBytesRemaining = min(totalBytesRemaining, parsed206.rangeLength)
            } else if (parsed206.totalLength != null) {
                // 无界请求收到分段限长的 206（rangeEnd + 1 < totalLength）时，
                // 返回完整剩余长度并在 read() 跨段透明续传，避免 CacheDataSource 误写截断总长。
                totalBytesRemaining = max(0L, parsed206.totalLength - dataSpec.position)
                chunkBytesRemaining = min(totalBytesRemaining, parsed206.rangeLength)
            } else {
                // Content-Range: bytes start-end/* 且为无界请求：必须返回 LENGTH_UNSET，
                // 防止 Media3 把单个分片长度误记为整文件总长。
                totalBytesRemaining = C.LENGTH_UNSET.toLong()
                chunkBytesRemaining = parsed206.rangeLength
            }
        } else {
            val parsedContentLength = Rfc9110Http.parseNonNegativeLong(contentLengthHeader)
            totalLength = parsedContentLength
            isNonRange200 = dataSpec.position > 0L
            bytesToSkip = if (isNonRange200) dataSpec.position else 0L
            acceptRanges = !isNonRange200 &&
                (acceptRangesHeader?.lowercase(Locale.ROOT)?.contains("none") != true)
            totalBytesRemaining = if (dataSpec.length != C.LENGTH_UNSET.toLong()) {
                if (parsedContentLength != null) {
                    min(dataSpec.length, max(0L, parsedContentLength - bytesToSkip))
                } else {
                    dataSpec.length
                }
            } else if (parsedContentLength != null) {
                max(0L, parsedContentLength - bytesToSkip)
            } else {
                C.LENGTH_UNSET.toLong()
            }
            chunkBytesRemaining = totalBytesRemaining
        }

        PlayerLogger.d {
            "HTTP upstream status=$responseCode pos=${dataSpec.position} total=$totalLength " +
                "toRead=$totalBytesRemaining chunk=$chunkBytesRemaining type=${conn.contentType} url=$sanitizedFinalUrl"
        }

        val observationResult = onResponseObserved?.invoke(
            UpstreamHttpObservation(
                statusCode = responseCode,
                totalLength = totalLength,
                etag = etag,
                hasStrongETag = hasStrongETag,
                acceptRanges = acceptRanges,
                isNonRange200 = isNonRange200,
            ),
        )
        if (observationResult?.versionChanged == true) {
            closeConnectionQuietly()
            throw CacheVersionChangedException(observationResult.newGeneration)
        }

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
        return totalBytesRemaining
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        if (totalBytesRemaining == 0L) return C.RESULT_END_OF_INPUT

        if (chunkBytesRemaining == 0L) {
            if (totalBytesRemaining == C.LENGTH_UNSET.toLong() || totalBytesRemaining <= 0L) {
                return C.RESULT_END_OF_INPUT
            }
            openNextContinuationChunk()
        }

        val maxToRead = when {
            chunkBytesRemaining != C.LENGTH_UNSET.toLong() ->
                min(length.toLong(), chunkBytesRemaining).toInt()
            totalBytesRemaining != C.LENGTH_UNSET.toLong() ->
                min(length.toLong(), totalBytesRemaining).toInt()
            else -> length
        }
        if (maxToRead <= 0) return C.RESULT_END_OF_INPUT

        val stream = inputStream ?: return C.RESULT_END_OF_INPUT
        val read = try {
            stream.read(buffer, offset, maxToRead)
        } catch (e: IOException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                activeDataSpec ?: DataSpec(getUri() ?: Uri.EMPTY),
                HttpDataSource.HttpDataSourceException.TYPE_READ,
            )
        }
        if (read == -1) {
            if (totalBytesRemaining != C.LENGTH_UNSET.toLong() && totalBytesRemaining > 0L) {
                throw HttpDataSource.HttpDataSourceException.createForIOException(
                    EOFException("上游流提前结束，剩余 $totalBytesRemaining 字节未读取"),
                    activeDataSpec ?: DataSpec(getUri() ?: Uri.EMPTY),
                    HttpDataSource.HttpDataSourceException.TYPE_READ,
                )
            }
            return C.RESULT_END_OF_INPUT
        }
        currentReadPosition += read
        if (chunkBytesRemaining != C.LENGTH_UNSET.toLong()) {
            chunkBytesRemaining -= read
        }
        if (totalBytesRemaining != C.LENGTH_UNSET.toLong()) {
            totalBytesRemaining -= read
        }
        bytesTransferred(read)
        return read
    }

    override fun close() {
        try {
            closeCurrentStreamAndConnectionQuietly()
        } finally {
            activeDataSpec = null
            initialEndpoint = null
            currentContinuationUrl = null
            sessionCredentialsStripped = false
            originalDataSpecLength = C.LENGTH_UNSET.toLong()
            totalBytesRemaining = C.LENGTH_UNSET.toLong()
            chunkBytesRemaining = C.LENGTH_UNSET.toLong()
            currentReadPosition = 0L
            expectedTotalLength = null
            expectedStrongETag = null
            if (opened) {
                opened = false
                transferEnded()
            }
        }
    }

    private fun openNextContinuationChunk() {
        val spec = activeDataSpec ?: throw IOException("缺少活动请求上下文")
        val startUrl = currentContinuationUrl ?: try {
            URL(spec.uri.toString())
        } catch (e: MalformedURLException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                spec,
                HttpDataSource.HttpDataSourceException.TYPE_READ,
            )
        }

        closeCurrentStreamAndConnectionQuietly()

        val nextRangeLength = if (originalDataSpecLength == C.LENGTH_UNSET.toLong()) {
            C.LENGTH_UNSET.toLong()
        } else {
            totalBytesRemaining
        }
        val executed = executeRequest(
            startUrl = startUrl,
            dataSpec = spec,
            rangePosition = currentReadPosition,
            rangeLength = nextRangeLength,
            initialEndpoint = initialEndpoint,
            initialCredentialsStripped = sessionCredentialsStripped,
            ioType = HttpDataSource.HttpDataSourceException.TYPE_READ,
        )
        val conn = executed.connection
        val responseCode = executed.responseCode
        connection = conn
        currentContinuationUrl = executed.finalUrl
        sessionCredentialsStripped = executed.credentialsStripped
        sanitizedFinalUrl = RedirectSecurityPolicy.sanitizeUrl(executed.finalUrl.toString())

        val contentRangeHeader = conn.getHeaderField("Content-Range")
        val etag = Rfc9110Http.normalizeETag(conn.getHeaderField("ETag"))
        val hasStrongETag = Rfc9110Http.isStrongETag(etag)

        if (responseCode != 206) {
            val headers = responseHeaders
            val message = conn.responseMessage
            closeCurrentStreamAndConnectionQuietly()
            if (responseCode == 416) {
                val parsed416 = Rfc9110ContentRange.parse416(contentRangeHeader)
                val observationResult = onResponseObserved?.invoke(
                    UpstreamHttpObservation(
                        statusCode = 416,
                        totalLength = parsed416?.totalLength,
                        etag = etag,
                        hasStrongETag = hasStrongETag,
                        acceptRanges = true,
                        isNonRange200 = false,
                    ),
                )
                if (observationResult?.versionChanged == true) {
                    throw CacheVersionChangedException(observationResult.newGeneration)
                }
            }
            throw HttpDataSource.InvalidResponseCodeException(
                responseCode,
                message,
                null,
                headers,
                spec,
                ByteArray(0),
            )
        }

        val contentType = conn.contentType?.lowercase(Locale.ROOT).orEmpty()
        if (contentType.startsWith("text/html") || contentType.startsWith("application/xhtml")) {
            closeCurrentStreamAndConnectionQuietly()
            throw InvalidPlayerContentException("源站续传返回了网页而非媒体流", spec)
        }

        val parsed206 = Rfc9110ContentRange.parse206(contentRangeHeader, currentReadPosition)
        if (parsed206 == null) {
            closeCurrentStreamAndConnectionQuietly()
            throw HttpDataSource.HttpDataSourceException(
                "无效的续传 206 Content-Range 响应",
                spec,
                PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
                HttpDataSource.HttpDataSourceException.TYPE_READ,
            )
        }

        val totalChanged = expectedTotalLength != null &&
            (parsed206.totalLength == null || parsed206.totalLength != expectedTotalLength)
        val etagChanged = expectedStrongETag != null &&
            (!hasStrongETag || etag != expectedStrongETag)

        val observationResult = onResponseObserved?.invoke(
            UpstreamHttpObservation(
                statusCode = 206,
                totalLength = parsed206.totalLength,
                etag = etag,
                hasStrongETag = hasStrongETag,
                acceptRanges = true,
                isNonRange200 = false,
            ),
        )
        if (observationResult?.versionChanged == true) {
            closeCurrentStreamAndConnectionQuietly()
            throw CacheVersionChangedException(observationResult.newGeneration)
        }
        if (totalChanged || etagChanged) {
            closeCurrentStreamAndConnectionQuietly()
            throw HttpDataSource.HttpDataSourceException(
                "续传分片资源版本变化（ETag 或总长不一致）",
                spec,
                PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
                HttpDataSource.HttpDataSourceException.TYPE_READ,
            )
        }
        if (expectedStrongETag == null && hasStrongETag) {
            expectedStrongETag = etag
        }

        chunkBytesRemaining = min(totalBytesRemaining, parsed206.rangeLength)
        inputStream = try {
            conn.inputStream
        } catch (e: IOException) {
            closeCurrentStreamAndConnectionQuietly()
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                spec,
                HttpDataSource.HttpDataSourceException.TYPE_READ,
            )
        }
    }

    private fun executeRequest(
        startUrl: URL,
        dataSpec: DataSpec,
        rangePosition: Long,
        rangeLength: Long,
        initialEndpoint: RedirectSecurityPolicy.Endpoint?,
        initialCredentialsStripped: Boolean,
        ioType: Int,
    ): ExecutedHttpResponse {
        val carriesCredentials = RedirectSecurityPolicy.hasCredentialHeaders(initialHeaders)
        var currentUrl = startUrl
        var credentialsStripped = initialCredentialsStripped
        var redirectCount = 0

        while (true) {
            val currentEndpoint = RedirectSecurityPolicy.parseEndpoint(currentUrl.toString())
            val allowFullHeaders = !credentialsStripped &&
                RedirectSecurityPolicy.shouldKeepSensitiveHeaders(
                    initial = initialEndpoint,
                    target = currentEndpoint,
                    allowedCredentialDomains = allowedCredentialDomains,
                    allowedCredentialExactHosts = allowedCredentialExactHosts,
                )
            if (!allowFullHeaders) {
                // 单调不可逆：一旦经过任意非信任跳，后续即使再跳回信任域也不再附带敏感或自定义请求头。
                credentialsStripped = true
            }

            val conn = openConnection(
                url = currentUrl,
                dataSpec = dataSpec,
                rangePosition = rangePosition,
                rangeLength = rangeLength,
                allowFullHeaders = allowFullHeaders,
            )
            val responseCode = try {
                conn.responseCode
            } catch (e: IOException) {
                conn.disconnect()
                throw HttpDataSource.HttpDataSourceException.createForIOException(
                    e,
                    dataSpec,
                    ioType,
                )
            }

            if (isRedirectCode(responseCode)) {
                val location = conn.getHeaderField("Location")
                val message = conn.responseMessage
                conn.disconnect()
                if (location.isNullOrBlank() || redirectCount >= MAX_REDIRECTS) {
                    throw HttpDataSource.InvalidResponseCodeException(
                        responseCode,
                        message,
                        null,
                        emptyMap(),
                        dataSpec,
                        ByteArray(0),
                    )
                }
                val resolved = resolveRedirectUrl(currentUrl, location, dataSpec, ioType)
                val targetEndpoint = RedirectSecurityPolicy.parseEndpoint(resolved.toString())
                if (carriesCredentials &&
                    RedirectSecurityPolicy.isUnsafeHttpsDowngrade(initialEndpoint, targetEndpoint)
                ) {
                    throw HttpDataSource.HttpDataSourceException(
                        "拒绝携带凭据从 HTTPS 降级重定向到 HTTP",
                        dataSpec,
                        PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                        ioType,
                    )
                }
                PlayerLogger.d {
                    "HTTP redirect #$redirectCount $responseCode -> ${RedirectSecurityPolicy.sanitizeUrl(resolved.toString())}"
                }
                currentUrl = resolved
                redirectCount++
                continue
            }

            return ExecutedHttpResponse(
                connection = conn,
                finalUrl = conn.url ?: currentUrl,
                responseCode = responseCode,
                credentialsStripped = credentialsStripped,
            )
        }
    }

    private fun openConnection(
        url: URL,
        dataSpec: DataSpec,
        rangePosition: Long,
        rangeLength: Long,
        allowFullHeaders: Boolean,
    ): HttpURLConnection {
        val conn = connectionFactory(url).apply {
            connectTimeout = connectTimeoutMs
            readTimeout = readTimeoutMs
            instanceFollowRedirects = false
            useCaches = false
            requestMethod = "GET"
        }

        for ((key, value) in initialHeaders) {
            val lower = key.trim().lowercase(Locale.ROOT)
            if (lower == "accept-encoding" || lower == "range") continue
            if (!allowFullHeaders && !RedirectSecurityPolicy.isSafeHeaderForUntrustedRedirect(key)) {
                continue
            }
            conn.setRequestProperty(key, value)
        }
        for ((key, value) in dataSpec.httpRequestHeaders) {
            val lower = key.trim().lowercase(Locale.ROOT)
            if (lower == "accept-encoding" || lower == "range") continue
            if (!allowFullHeaders && !RedirectSecurityPolicy.isSafeHeaderForUntrustedRedirect(key)) {
                continue
            }
            conn.setRequestProperty(key, value)
        }
        conn.setRequestProperty("Accept-Encoding", "identity")
        HttpUtil.buildRangeRequestHeader(rangePosition, rangeLength)?.let { range ->
            conn.setRequestProperty("Range", range)
        }
        return conn
    }

    private fun resolveRedirectUrl(
        baseUrl: URL,
        location: String,
        dataSpec: DataSpec,
        ioType: Int,
    ): URL {
        val target = try {
            URL(baseUrl, location)
        } catch (e: MalformedURLException) {
            throw HttpDataSource.HttpDataSourceException.createForIOException(
                e,
                dataSpec,
                ioType,
            )
        }
        val protocol = target.protocol.lowercase(Locale.ROOT)
        if (protocol != "http" && protocol != "https") {
            throw HttpDataSource.HttpDataSourceException(
                "不支持的重定向协议: $protocol",
                dataSpec,
                PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                ioType,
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

    private fun closeCurrentStreamAndConnectionQuietly() {
        try {
            inputStream?.close()
        } catch (_: IOException) {
            // ignore
        } finally {
            inputStream = null
            closeConnectionQuietly()
        }
    }

    private fun closeConnectionQuietly() {
        connection?.disconnect()
        connection = null
    }

    companion object {
        private const val MAX_REDIRECTS = 5

        private fun isRedirectCode(code: Int): Boolean =
            code == 300 || code == 301 || code == 302 || code == 303 || code == 307 || code == 308
    }
}
