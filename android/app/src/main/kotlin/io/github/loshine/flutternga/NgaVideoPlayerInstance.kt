package io.github.loshine.flutternga

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Surface
import androidx.annotation.OptIn
import androidx.annotation.VisibleForTesting
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import io.flutter.FlutterInjector
import io.flutter.view.TextureRegistry.SurfaceProducer
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

internal enum class VideoSourceType {
    NETWORK,
    FILE,
    CONTENT_URI,
    ASSET,
    ;

    companion object {
        fun fromRaw(raw: String?): VideoSourceType? = when (raw?.trim()) {
            "network" -> NETWORK
            "file" -> FILE
            "contentUri" -> CONTENT_URI
            "asset" -> ASSET
            else -> null
        }
    }
}

internal data class VideoCreateRequest(
    val sourceType: VideoSourceType,
    val uri: String?,
    val asset: String?,
    val packageName: String?,
    val cacheKey: String?,
    val headers: Map<String, String>,
    val allowedCredentialDomains: List<String>,
    val allowedCredentialExactHosts: List<String>,
    val mimeType: String?,
    val formatHint: String?,
    val mixWithOthers: Boolean,
    val accountEpoch: Long,
)

internal data class VideoDimensionsAndRotation(
    val width: Int,
    val height: Int,
    val rotationCorrection: Int,
)

internal data class VideoMappedError(
    val code: String,
    val httpStatus: Int? = null,
)

/**
 * [ExoPlayer] 抽象适配器，保证视频核心状态机与音频焦点治理可在纯 JVM 单测下完整验证，
 * 避免触发 `ExoPlayer.<clinit>` 对 Android `Build` 静态字段的依赖。
 */
@OptIn(UnstableApi::class)
internal interface NgaExoPlayerAdapter {
    var playWhenReady: Boolean
    var repeatMode: Int
    var volume: Float
    var playbackParameters: PlaybackParameters
    val playbackState: Int
    val isPlaying: Boolean
    val currentPosition: Long
    val bufferedPosition: Long
    val duration: Long
    val isCurrentMediaItemLive: Boolean
    val isCurrentMediaItemDynamic: Boolean
    val videoSize: VideoSize
    val videoFormatRotationDegrees: Int?

    fun addListener(listener: Player.Listener)
    fun removeListener(listener: Player.Listener)
    fun setVideoSurface(surface: Surface?)
    fun setAudioAttributes(audioAttributes: AudioAttributes, handleAudioFocus: Boolean)
    fun setHandleAudioBecomingNoisy(handleAudioBecomingNoisy: Boolean)
    fun setMediaSource(mediaSource: MediaSource)
    fun prepare()
    fun play()
    fun pause()
    fun seekTo(positionMs: Long)
    fun seekToDefaultPosition()
    fun stop()
    fun clearMediaItems()
    fun release()
}

@OptIn(UnstableApi::class)
internal class RealNgaExoPlayerAdapter(
    private val exoPlayer: ExoPlayer,
) : NgaExoPlayerAdapter {

    override var playWhenReady: Boolean
        get() = exoPlayer.playWhenReady
        set(value) {
            exoPlayer.playWhenReady = value
        }

    override var repeatMode: Int
        get() = exoPlayer.repeatMode
        set(value) {
            exoPlayer.repeatMode = value
        }

    override var volume: Float
        get() = exoPlayer.volume
        set(value) {
            exoPlayer.volume = value
        }

    override var playbackParameters: PlaybackParameters
        get() = exoPlayer.playbackParameters
        set(value) {
            exoPlayer.playbackParameters = value
        }

    override val playbackState: Int
        get() = exoPlayer.playbackState

    override val isPlaying: Boolean
        get() = exoPlayer.isPlaying

    override val currentPosition: Long
        get() = exoPlayer.currentPosition

    override val bufferedPosition: Long
        get() = exoPlayer.bufferedPosition

    override val duration: Long
        get() = exoPlayer.duration

    override val isCurrentMediaItemLive: Boolean
        get() = exoPlayer.isCurrentMediaItemLive

    override val isCurrentMediaItemDynamic: Boolean
        get() = exoPlayer.isCurrentMediaItemDynamic

    override val videoSize: VideoSize
        get() = exoPlayer.videoSize

    override val videoFormatRotationDegrees: Int?
        get() = exoPlayer.videoFormat?.rotationDegrees

    override fun addListener(listener: Player.Listener) {
        exoPlayer.addListener(listener)
    }

    override fun removeListener(listener: Player.Listener) {
        exoPlayer.removeListener(listener)
    }

    override fun setVideoSurface(surface: Surface?) {
        exoPlayer.setVideoSurface(surface)
    }

    override fun setAudioAttributes(audioAttributes: AudioAttributes, handleAudioFocus: Boolean) {
        exoPlayer.setAudioAttributes(audioAttributes, handleAudioFocus)
    }

    override fun setHandleAudioBecomingNoisy(handleAudioBecomingNoisy: Boolean) {
        exoPlayer.setHandleAudioBecomingNoisy(handleAudioBecomingNoisy)
    }

    override fun setMediaSource(mediaSource: MediaSource) {
        exoPlayer.setMediaSource(mediaSource)
    }

    override fun prepare() {
        exoPlayer.prepare()
    }

    override fun play() {
        exoPlayer.play()
    }

    override fun pause() {
        exoPlayer.pause()
    }

    override fun seekTo(positionMs: Long) {
        exoPlayer.seekTo(positionMs)
    }

    override fun seekToDefaultPosition() {
        exoPlayer.seekToDefaultPosition()
    }

    override fun stop() {
        exoPlayer.stop()
    }

    override fun clearMediaItems() {
        exoPlayer.clearMediaItems()
    }

    override fun release() {
        exoPlayer.release()
    }
}

/**
 * 纯 JVM 可测的视频尺寸、旋转角、音频焦点、时长与错误映射计算逻辑。
 */
internal object VideoPlayerSupport {

    fun computeDisplayDimensionsAndRotation(
        rawWidth: Int,
        rawHeight: Int,
        pixelWidthHeightRatio: Float,
        surfaceProducerHandlesCropAndRotation: Boolean,
        videoFormatRotationDegrees: Int?,
    ): VideoDimensionsAndRotation {
        var width = max(0, rawWidth)
        val height = max(0, rawHeight)
        var rotationCorrection = 0

        if (width > 0 && height > 0) {
            if (pixelWidthHeightRatio.isFinite() &&
                pixelWidthHeightRatio > 0f &&
                pixelWidthHeightRatio != 1f
            ) {
                width = max(1, (width * pixelWidthHeightRatio).roundToInt())
            }
            if (!surfaceProducerHandlesCropAndRotation) {
                rotationCorrection = normalizeRotationDegrees(videoFormatRotationDegrees ?: 0)
            }
        }
        return VideoDimensionsAndRotation(
            width = width,
            height = height,
            rotationCorrection = rotationCorrection,
        )
    }

    fun normalizeRotationDegrees(degrees: Int): Int = when (degrees) {
        0, 90, 180, 270 -> degrees
        else -> 0
    }

    fun sanitizeDurationMs(rawDurationMs: Long): Long =
        if (rawDurationMs == C.TIME_UNSET || rawDurationMs < 0L) 0L else rawDurationMs

    fun sanitizePositionMs(rawPositionMs: Long): Long =
        if (rawPositionMs == C.TIME_UNSET || rawPositionMs < 0L) 0L else rawPositionMs

    fun sanitizeBufferedMs(rawBufferedMs: Long, durationMs: Long): Long {
        val safeBuffered = if (rawBufferedMs == C.TIME_UNSET || rawBufferedMs < 0L) {
            0L
        } else {
            rawBufferedMs
        }
        return if (durationMs > 0L) min(safeBuffered, durationMs) else safeBuffered
    }

    fun computeWantsAudioFocus(mixWithOthers: Boolean, volume: Float): Boolean =
        !mixWithOthers && volume.isFinite() && volume > 0f

    fun clampVolume(volume: Double): Float {
        if (!volume.isFinite()) return 0f
        return volume.coerceIn(0.0, 1.0).toFloat()
    }

    fun resolveMimeType(mimeType: String?, formatHint: String?): String? {
        val explicit = mimeType?.trim()?.takeIf { it.isNotEmpty() }
        if (explicit != null) return explicit
        return when (formatHint?.trim()?.lowercase(Locale.ROOT)) {
            "ss" -> MimeTypes.APPLICATION_SS
            "dash" -> MimeTypes.APPLICATION_MPD
            "hls" -> MimeTypes.APPLICATION_M3U8
            else -> null
        }
    }

    fun isValidNetworkUri(rawUri: String?): Boolean {
        val trimmed = rawUri?.trim().orEmpty()
        if (trimmed.isEmpty()) return false
        val parsed = try {
            java.net.URI(trimmed)
        } catch (_: Exception) {
            return false
        }
        val scheme = parsed.scheme?.lowercase(Locale.ROOT)
        return (scheme == "http" || scheme == "https") && !parsed.host.isNullOrBlank()
    }

    fun buildInitializedEvent(
        playerId: Int,
        generation: Long,
        durationMs: Long,
        dimensions: VideoDimensionsAndRotation,
    ): Map<String, Any> = mapOf(
        "playerId" to playerId,
        "generation" to generation,
        "type" to "initialized",
        "durationMs" to max(0L, durationMs),
        "width" to max(0, dimensions.width),
        "height" to max(0, dimensions.height),
        "rotationCorrection" to normalizeRotationDegrees(dimensions.rotationCorrection),
    )

    fun buildBufferingUpdateEvent(
        playerId: Int,
        generation: Long,
        bufferedMs: Long,
    ): Map<String, Any> {
        val endMs = max(0L, bufferedMs)
        return mapOf(
            "playerId" to playerId,
            "generation" to generation,
            "type" to "bufferingUpdate",
            "ranges" to listOf(listOf(0L, endMs)),
        )
    }

    fun buildSimpleEvent(
        playerId: Int,
        generation: Long,
        type: String,
    ): Map<String, Any> = mapOf(
        "playerId" to playerId,
        "generation" to generation,
        "type" to type,
    )

    fun buildIsPlayingEvent(
        playerId: Int,
        generation: Long,
        isPlaying: Boolean,
    ): Map<String, Any> = mapOf(
        "playerId" to playerId,
        "generation" to generation,
        "type" to "isPlayingStateUpdate",
        "isPlaying" to isPlaying,
    )

    fun buildErrorEvent(
        playerId: Int,
        generation: Long,
        code: String,
        httpStatus: Int? = null,
    ): Map<String, Any> {
        val payload = LinkedHashMap<String, Any>(5)
        payload["playerId"] = playerId
        payload["generation"] = generation
        payload["type"] = "error"
        payload["code"] = code
        if (httpStatus != null) {
            payload["httpStatus"] = httpStatus
        }
        return payload
    }

    fun mapPlaybackException(error: PlaybackException): VideoMappedError {
        var current: Throwable? = error
        while (current != null) {
            when (current) {
                is InvalidPlayerContentException -> return VideoMappedError("invalid_content")
                is HttpDataSource.InvalidResponseCodeException -> {
                    val status = current.responseCode
                    return when (status) {
                        401, 403 -> VideoMappedError("forbidden", status)
                        404, 410 -> VideoMappedError("not_found", status)
                        else -> VideoMappedError("network", status)
                    }
                }
                is HttpDataSource.HttpDataSourceException -> return VideoMappedError("network")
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
            PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED,
            PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED -> "unsupported_format"
            else -> "playback_failed"
        }
        return VideoMappedError(code)
    }
}

/**
 * 单个 Android 原生视频实例：
 * - 两阶段创建：`create` 阶段仅绑定 `SurfaceProducer` 与初始音频焦点属性，不加载媒体也不发事件；
 *   `prepare` 阶段才申请 `CacheLease`（仅网络源）、装配 `MediaSource` 并启动播放器监听；
 * - 对齐 `video_player_android 2.13.0` 的 `pixelWidthHeightRatio` 与 `handlesCropAndRotation()` 逻辑，
 *   严禁读取 `VideoSize.unappliedRotationDegrees`；
 * - `SurfaceProducer.Callback` 恢复仅重绑 Surface，不修改 `playerId`、不重发 `initialized`、不篡改播放状态；
 * - 普通视频 `STATE_ENDED` 仅发一次 `completed` 且绝不在原生主动 `seekTo`，保留 Dart 侧 Exynos EOS 重建逻辑；
 * - 绝不连接 `PlayerPlaybackService`。
 */
@OptIn(UnstableApi::class)
internal class NgaVideoPlayerInstance(
    private val appContext: Context,
    val playerId: Int,
    val generation: Long,
    val accountEpoch: Long,
    private val request: VideoCreateRequest,
    private val surfaceProducer: SurfaceProducer,
    private val exoPlayer: NgaExoPlayerAdapter,
    private val emitEvent: (Map<String, Any>) -> Unit,
    private val onDecoderInitFailure: (Int) -> Boolean,
    private val onUsageUpdated: (Int) -> Unit,
    private val mainHandler: Handler = Handler(Looper.getMainLooper()),
    private val assetLookup: (String, String?) -> String = ::defaultLookupAssetKey,
    private val mediaSourceBuilder: (Context, VideoCreateRequest, () -> Unit) -> MediaSource =
        ::defaultBuildMediaSource,
) : SurfaceProducer.Callback {

    private var cacheLease: CacheLease? = null
    private var listenerAttached = false
    private var isPrepared = false
    private var isDisposed = false
    private var needsSurface = true

    private var hasEmittedInitialized = false
    private var isWaitingForValidDuration = false
    private var isLooping = false
    private var isBuffering = false
    private var wantsPlay = false
    private var volume = 1.0f
    private var preventsDisplaySleep = false
    private var hasRetriedDecoderInit = false
    private var lastEmittedBufferedMs: Long = -1L
    private var bufferingTickerScheduled = false

    val textureId: Long
        get() = surfaceProducer.id()

    val isPausedOrIdle: Boolean
        get() = !isDisposed && !wantsPlay && !exoPlayer.isPlaying

    private val initializationFallback = Runnable {
        if (isDisposed || hasEmittedInitialized || !isWaitingForValidDuration) return@Runnable
        isWaitingForValidDuration = false
        emitInitializedOnce()
    }

    private val bufferingTicker = object : Runnable {
        override fun run() {
            bufferingTickerScheduled = false
            if (isDisposed || !isPrepared) return
            emitBufferingUpdateIfChanged()
            val state = exoPlayer.playbackState
            val durationMs = VideoPlayerSupport.sanitizeDurationMs(exoPlayer.duration)
            val bufferedMs = VideoPlayerSupport.sanitizeBufferedMs(exoPlayer.bufferedPosition, durationMs)
            val fullyBuffered = durationMs > 0L && bufferedMs >= durationMs
            if ((state == Player.STATE_READY || state == Player.STATE_BUFFERING) &&
                (exoPlayer.isPlaying || isBuffering || !fullyBuffered)
            ) {
                scheduleBufferingTicker()
            }
        }
    }

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(playbackState: Int) {
            if (isDisposed || !isPrepared) return
            when (playbackState) {
                Player.STATE_BUFFERING -> {
                    if (!isBuffering) {
                        isBuffering = true
                        emitEvent(
                            VideoPlayerSupport.buildSimpleEvent(
                                playerId,
                                generation,
                                "bufferingStart",
                            ),
                        )
                    }
                    emitBufferingUpdateIfChanged()
                    scheduleBufferingTicker()
                }
                Player.STATE_READY -> {
                    if (isBuffering) {
                        isBuffering = false
                        emitEvent(
                            VideoPlayerSupport.buildSimpleEvent(
                                playerId,
                                generation,
                                "bufferingEnd",
                            ),
                        )
                    }
                    maybeSendInitialized()
                    emitBufferingUpdateIfChanged()
                    scheduleBufferingTicker()
                }
                Player.STATE_ENDED -> {
                    cancelBufferingTicker()
                    if (isBuffering) {
                        isBuffering = false
                        emitEvent(
                            VideoPlayerSupport.buildSimpleEvent(
                                playerId,
                                generation,
                                "bufferingEnd",
                            ),
                        )
                    }
                    emitBufferingUpdateIfChanged()
                    if (!isLooping && exoPlayer.repeatMode == Player.REPEAT_MODE_OFF) {
                        wantsPlay = false
                        emitEvent(
                            VideoPlayerSupport.buildSimpleEvent(
                                playerId,
                                generation,
                                "completed",
                            ),
                        )
                    }
                }
                Player.STATE_IDLE -> {
                    cancelBufferingTicker()
                    if (isBuffering) {
                        isBuffering = false
                        emitEvent(
                            VideoPlayerSupport.buildSimpleEvent(
                                playerId,
                                generation,
                                "bufferingEnd",
                            ),
                        )
                    }
                }
            }
        }

        override fun onTimelineChanged(timeline: Timeline, reason: Int) {
            if (isDisposed || !isPrepared) return
            if (isWaitingForValidDuration && exoPlayer.playbackState == Player.STATE_READY) {
                maybeSendInitialized()
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (isDisposed || !isPrepared) return
            if (isPlaying) {
                onUsageUpdated(playerId)
            }
            emitEvent(
                VideoPlayerSupport.buildIsPlayingEvent(
                    playerId = playerId,
                    generation = generation,
                    isPlaying = isPlaying,
                ),
            )
            if (isPlaying) {
                scheduleBufferingTicker()
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            if (isDisposed || !isPrepared) return
            if (error.errorCode == PlaybackException.ERROR_CODE_BEHIND_LIVE_WINDOW) {
                exoPlayer.seekToDefaultPosition()
                exoPlayer.prepare()
                return
            }
            if (error.errorCode == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED &&
                !hasRetriedDecoderInit
            ) {
                hasRetriedDecoderInit = true
                if (onDecoderInitFailure(playerId)) {
                    PlayerLogger.d {
                        "video decoder init failed, evicted paused instance and retrying playerId=$playerId"
                    }
                    exoPlayer.prepare()
                    return
                }
            }
            cancelBufferingTicker()
            cancelInitializationFallback()
            wantsPlay = false
            if (isBuffering) {
                isBuffering = false
                emitEvent(
                    VideoPlayerSupport.buildSimpleEvent(
                        playerId,
                        generation,
                        "bufferingEnd",
                    ),
                )
            }
            val mapped = VideoPlayerSupport.mapPlaybackException(error)
            PlayerLogger.d {
                "video error playerId=$playerId gen=$generation code=${mapped.code} " +
                    "http=${mapped.httpStatus} exoCode=${error.errorCode}"
            }
            emitEvent(
                VideoPlayerSupport.buildErrorEvent(
                    playerId = playerId,
                    generation = generation,
                    code = mapped.code,
                    httpStatus = mapped.httpStatus,
                ),
            )
        }
    }

    init {
        surfaceProducer.setCallback(this)
        val surface = surfaceProducer.surface
        exoPlayer.setVideoSurface(surface)
        needsSurface = surface == null
        applyAudioAttributes()
    }

    fun prepare() {
        if (isDisposed || isPrepared) return
        isPrepared = true
        onUsageUpdated(playerId)

        if (request.sourceType == VideoSourceType.NETWORK) {
            val key = request.cacheKey?.trim().orEmpty()
            if (key.isEmpty()) {
                emitEvent(
                    VideoPlayerSupport.buildErrorEvent(
                        playerId = playerId,
                        generation = generation,
                        code = "invalid_content",
                    ),
                )
                return
            }
            cacheLease = PlayerCacheStore.acquireLease(key, PlayerCachePolicy.VIDEO)
        }

        val mediaSource = try {
            val resolvedRequest = if (request.sourceType == VideoSourceType.ASSET) {
                val asset = request.asset?.trim().orEmpty()
                val lookupKey = assetLookup(asset, request.packageName).trimStart('/')
                request.copy(uri = "asset:///$lookupKey")
            } else {
                request
            }
            mediaSourceBuilder(appContext, resolvedRequest) {
                if (Looper.myLooper() == Looper.getMainLooper()) {
                    if (!isDisposed && isPrepared) {
                        emitBufferingUpdateIfChanged()
                    }
                } else {
                    mainHandler.post {
                        if (!isDisposed && isPrepared) {
                            emitBufferingUpdateIfChanged()
                        }
                    }
                }
            }
        } catch (e: Throwable) {
            PlayerLogger.d {
                "video prepare failed playerId=$playerId gen=$generation err=${e.javaClass.simpleName}"
            }
            cacheLease?.releaseOnce()
            cacheLease = null
            emitEvent(
                VideoPlayerSupport.buildErrorEvent(
                    playerId = playerId,
                    generation = generation,
                    code = "unsupported_format",
                ),
            )
            return
        }

        if (!listenerAttached) {
            exoPlayer.addListener(playerListener)
            listenerAttached = true
        }
        exoPlayer.setMediaSource(mediaSource)
        exoPlayer.prepare()
    }

    fun play() {
        if (isDisposed) return
        wantsPlay = true
        onUsageUpdated(playerId)
        applyAudioAttributes()
        exoPlayer.play()
    }

    fun pause() {
        if (isDisposed) return
        wantsPlay = false
        onUsageUpdated(playerId)
        exoPlayer.pause()
    }

    fun seekTo(positionMs: Long) {
        if (isDisposed) return
        onUsageUpdated(playerId)
        exoPlayer.seekTo(max(0L, positionMs))
    }

    fun getPositionMs(): Long {
        if (isDisposed) return 0L
        return VideoPlayerSupport.sanitizePositionMs(exoPlayer.currentPosition)
    }

    fun setLooping(looping: Boolean) {
        if (isDisposed) return
        isLooping = looping
        exoPlayer.repeatMode = if (looping) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
    }

    fun setVolume(rawVolume: Double) {
        if (isDisposed) return
        volume = VideoPlayerSupport.clampVolume(rawVolume)
        exoPlayer.volume = volume
        applyAudioAttributes()
    }

    fun setPlaybackSpeed(speed: Double) {
        if (isDisposed || !speed.isFinite() || speed <= 0.0) return
        exoPlayer.playbackParameters = PlaybackParameters(speed.toFloat())
    }

    fun setPreventsDisplaySleep(prevents: Boolean) {
        if (isDisposed) return
        preventsDisplaySleep = prevents
    }

    @VisibleForTesting
    internal fun wantsAudioFocusForTesting(): Boolean =
        VideoPlayerSupport.computeWantsAudioFocus(request.mixWithOthers, volume)

    @VisibleForTesting
    internal fun preventsDisplaySleepForTesting(): Boolean = preventsDisplaySleep

    override fun onSurfaceAvailable() {
        if (isDisposed || !needsSurface) return
        exoPlayer.setVideoSurface(surfaceProducer.surface)
        needsSurface = false
    }

    override fun onSurfaceCleanup() {
        if (isDisposed) return
        exoPlayer.setVideoSurface(null)
        needsSurface = true
    }

    fun dispose(emitErrorCode: String? = null) {
        if (isDisposed) return
        if (emitErrorCode != null) {
            emitEvent(
                VideoPlayerSupport.buildErrorEvent(
                    playerId = playerId,
                    generation = generation,
                    code = emitErrorCode,
                ),
            )
        }
        isDisposed = true
        wantsPlay = false
        isBuffering = false
        cancelInitializationFallback()
        cancelBufferingTicker()

        surfaceProducer.setCallback(null)
        if (listenerAttached) {
            exoPlayer.removeListener(playerListener)
            listenerAttached = false
        }
        exoPlayer.setAudioAttributes(VIDEO_AUDIO_ATTRIBUTES, false)
        exoPlayer.setHandleAudioBecomingNoisy(false)
        exoPlayer.setVideoSurface(null)
        exoPlayer.playWhenReady = false
        exoPlayer.stop()
        exoPlayer.clearMediaItems()
        exoPlayer.release()

        cacheLease?.releaseOnce()
        cacheLease = null
        surfaceProducer.release()
    }

    private fun applyAudioAttributes() {
        val wantsAudioFocus = VideoPlayerSupport.computeWantsAudioFocus(
            mixWithOthers = request.mixWithOthers,
            volume = volume,
        )
        exoPlayer.setAudioAttributes(VIDEO_AUDIO_ATTRIBUTES, wantsAudioFocus)
        exoPlayer.setHandleAudioBecomingNoisy(wantsAudioFocus)
    }

    private fun maybeSendInitialized() {
        if (hasEmittedInitialized || isDisposed) return
        val hasValidDuration = exoPlayer.duration != C.TIME_UNSET
        val shouldWaitForValidDuration =
            !exoPlayer.isCurrentMediaItemLive && !exoPlayer.isCurrentMediaItemDynamic
        if (!hasValidDuration && shouldWaitForValidDuration) {
            if (!isWaitingForValidDuration) {
                isWaitingForValidDuration = true
                mainHandler.postDelayed(
                    initializationFallback,
                    DURATION_UNSET_INITIALIZATION_TIMEOUT_MS,
                )
            }
            return
        }
        isWaitingForValidDuration = false
        cancelInitializationFallback()
        emitInitializedOnce()
    }

    private fun emitInitializedOnce() {
        if (hasEmittedInitialized || isDisposed) return
        hasEmittedInitialized = true

        val videoSize = exoPlayer.videoSize
        val dimensions = VideoPlayerSupport.computeDisplayDimensionsAndRotation(
            rawWidth = videoSize.width,
            rawHeight = videoSize.height,
            pixelWidthHeightRatio = videoSize.pixelWidthHeightRatio,
            surfaceProducerHandlesCropAndRotation = surfaceProducer.handlesCropAndRotation(),
            videoFormatRotationDegrees = exoPlayer.videoFormatRotationDegrees,
        )
        val durationMs = VideoPlayerSupport.sanitizeDurationMs(exoPlayer.duration)
        emitEvent(
            VideoPlayerSupport.buildInitializedEvent(
                playerId = playerId,
                generation = generation,
                durationMs = durationMs,
                dimensions = dimensions,
            ),
        )
    }

    private fun emitBufferingUpdateIfChanged() {
        if (isDisposed || !isPrepared) return
        val durationMs = VideoPlayerSupport.sanitizeDurationMs(exoPlayer.duration)
        var bufferedMs = VideoPlayerSupport.sanitizeBufferedMs(
            exoPlayer.bufferedPosition,
            durationMs,
        )
        if (request.sourceType == VideoSourceType.NETWORK &&
            durationMs > 0L &&
            !request.cacheKey.isNullOrBlank() &&
            PlayerCacheStore.isFullyCached(request.cacheKey, PlayerCachePolicy.VIDEO)
        ) {
            bufferedMs = durationMs
        }
        if (bufferedMs == lastEmittedBufferedMs) return
        lastEmittedBufferedMs = bufferedMs
        emitEvent(
            VideoPlayerSupport.buildBufferingUpdateEvent(
                playerId = playerId,
                generation = generation,
                bufferedMs = bufferedMs,
            ),
        )
    }

    private fun scheduleBufferingTicker() {
        if (bufferingTickerScheduled || isDisposed) return
        bufferingTickerScheduled = true
        mainHandler.postDelayed(bufferingTicker, BUFFERING_POLL_INTERVAL_MS)
    }

    private fun cancelBufferingTicker() {
        if (!bufferingTickerScheduled) return
        bufferingTickerScheduled = false
        mainHandler.removeCallbacks(bufferingTicker)
    }

    private fun cancelInitializationFallback() {
        isWaitingForValidDuration = false
        mainHandler.removeCallbacks(initializationFallback)
    }

    companion object {
        internal const val DURATION_UNSET_INITIALIZATION_TIMEOUT_MS = 2000L
        private const val BUFFERING_POLL_INTERVAL_MS = 500L

        private val VIDEO_AUDIO_ATTRIBUTES = AudioAttributes.Builder()
            .setUsage(C.USAGE_MEDIA)
            .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
            .build()

        private fun defaultLookupAssetKey(asset: String, packageName: String?): String {
            val loader = FlutterInjector.instance().flutterLoader()
            return if (packageName.isNullOrBlank()) {
                loader.getLookupKeyForAsset(asset)
            } else {
                loader.getLookupKeyForAsset(asset, packageName)
            }
        }

        @OptIn(UnstableApi::class)
        private fun defaultBuildMediaSource(
            appContext: Context,
            request: VideoCreateRequest,
            onSourceClosed: () -> Unit,
        ): MediaSource {
            val uri = Uri.parse(request.uri.orEmpty())
            val itemBuilder = MediaItem.Builder().setUri(uri)
            val resolvedMime = VideoPlayerSupport.resolveMimeType(
                request.mimeType,
                request.formatHint,
            )
            if (resolvedMime != null) {
                itemBuilder.setMimeType(resolvedMime)
            }
            return when (request.sourceType) {
                VideoSourceType.NETWORK -> {
                    val cacheKey = request.cacheKey.orEmpty()
                    itemBuilder.setCustomCacheKey(cacheKey)
                    val dataSourceFactory = PlayerCacheStore.createDataSourceFactory(
                        context = appContext,
                        policy = PlayerCachePolicy.VIDEO,
                        headers = request.headers,
                        allowedCredentialDomains = request.allowedCredentialDomains,
                        allowedCredentialExactHosts = request.allowedCredentialExactHosts,
                        onSourceClosed = { closedKey ->
                            if (closedKey == cacheKey) {
                                onSourceClosed()
                            }
                        },
                    )
                    DefaultMediaSourceFactory(appContext)
                        .setDataSourceFactory(dataSourceFactory)
                        .createMediaSource(itemBuilder.build())
                }
                VideoSourceType.FILE,
                VideoSourceType.CONTENT_URI,
                VideoSourceType.ASSET -> {
                    val localFactory = DefaultDataSource.Factory(appContext)
                    DefaultMediaSourceFactory(appContext)
                        .setDataSourceFactory(localFactory)
                        .createMediaSource(itemBuilder.build())
                }
            }
        }
    }
}
