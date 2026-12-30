package io.github.loshine.flutternga

import android.content.Context
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.annotation.VisibleForTesting
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import io.flutter.view.TextureRegistry.SurfaceProducer
import java.util.Locale

/**
 * Android 原生视频播放器插件（基于 `SurfaceProducer` 与 Media3 [ExoPlayer]）。
 *
 * 与音频通道（`PlayerPlugin`）与播控服务（`PlayerPlaybackService`）完全隔离：
 * - 方法通道：`io.github.loshine.flutternga/video_player`
 * - 事件通道：`io.github.loshine.flutternga/video_player/events`
 */
@OptIn(UnstableApi::class)
internal class NgaVideoPlayerPlugin @VisibleForTesting internal constructor(
    context: Context,
    messenger: BinaryMessenger,
    private val textureRegistry: TextureRegistry,
    private val maxActiveInstances: Int = DEFAULT_MAX_ACTIVE_INSTANCES,
    private val exoPlayerFactory: (Context) -> NgaExoPlayerAdapter = { ctx ->
        RealNgaExoPlayerAdapter(ExoPlayer.Builder(ctx).build())
    },
    private val mainHandler: Handler = Handler(Looper.getMainLooper()),
    private val assetLookup: (String, String?) -> String = ::defaultLookupAssetKey,
    private val instanceFactory: ((
        appContext: Context,
        playerId: Int,
        generation: Long,
        accountEpoch: Long,
        request: VideoCreateRequest,
        surfaceProducer: SurfaceProducer,
        exoPlayer: NgaExoPlayerAdapter,
        emitEvent: (Map<String, Any>) -> Unit,
        onDecoderInitFailure: (Int) -> Boolean,
        onUsageUpdated: (Int) -> Unit,
    ) -> NgaVideoPlayerInstance)? = null,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    constructor(
        context: Context,
        messenger: BinaryMessenger,
        textureRegistry: TextureRegistry,
    ) : this(
        context = context,
        messenger = messenger,
        textureRegistry = textureRegistry,
        maxActiveInstances = DEFAULT_MAX_ACTIVE_INSTANCES,
    )

    private data class TrackedInstance(
        val instance: NgaVideoPlayerInstance,
        var lastUsedSeq: Long,
    )

    private val appContext = context.applicationContext
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)

    private val instances = LinkedHashMap<Int, TrackedInstance>()

    private var eventSink: EventChannel.EventSink? = null
    private var nextPlayerId = 1
    private var nextGeneration = 1L
    private var usageSeq = 0L
    private var minValidAccountEpoch = 0L
    @Volatile
    internal var protectedPipPlayerId: Int? = null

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

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "init" -> {
                disposeAllInstances()
                nextGeneration++
                result.success(null)
            }
            "create" -> handleCreate(call, result)
            "prepare" -> {
                val instance = resolveInstance(call)
                if (instance == null) {
                    result.error("playback_failed", "播放器实例已释放", null)
                    return
                }
                touchInstance(instance.playerId)
                instance.prepare()
                result.success(null)
            }
            "dispose" -> {
                val playerId = call.argument<Number>("playerId")?.toInt()
                val generation = call.argument<Number>("generation")?.toLong()
                if (playerId != null) {
                    val tracked = instances[playerId]
                    if (tracked != null && (generation == null || tracked.instance.generation == generation)) {
                        instances.remove(playerId)
                        tracked.instance.dispose()
                    }
                }
                result.success(null)
            }
            "play" -> {
                resolveInstance(call)?.let {
                    touchInstance(it.playerId)
                    it.play()
                }
                result.success(null)
            }
            "pause" -> {
                resolveInstance(call)?.let {
                    touchInstance(it.playerId)
                    it.pause()
                }
                result.success(null)
            }
            "seekTo" -> {
                val positionMs = call.argument<Number>("positionMs")?.toLong() ?: 0L
                resolveInstance(call)?.let {
                    touchInstance(it.playerId)
                    it.seekTo(positionMs)
                }
                result.success(null)
            }
            "getPosition" -> {
                val positionMs = resolveInstance(call)?.getPositionMs() ?: 0L
                result.success(positionMs)
            }
            "setLooping" -> {
                val looping = call.argument<Boolean>("looping") ?: false
                resolveInstance(call)?.setLooping(looping)
                result.success(null)
            }
            "setVolume" -> {
                val volume = call.argument<Number>("volume")?.toDouble() ?: 1.0
                resolveInstance(call)?.setVolume(volume)
                result.success(null)
            }
            "setPlaybackSpeed" -> {
                val speed = call.argument<Number>("speed")?.toDouble() ?: 1.0
                resolveInstance(call)?.setPlaybackSpeed(speed)
                result.success(null)
            }
            "setMixWithOthers" -> {
                // 兼容性空实现：实际静音策略由 create 时透传的单实例 mixWithOthers 控制。
                result.success(null)
            }
            "setPreventsDisplaySleepDuringVideoPlayback" -> {
                val prevents = call.argument<Boolean>("prevents") ?: false
                resolveInstance(call)?.setPreventsDisplaySleep(prevents)
                result.success(null)
            }
            "invalidateAccount" -> {
                val requestedEpoch = call.argument<Number>("accountEpoch")?.toLong()
                invalidateAccount(requestedEpoch)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun trimMemory() {
        var evicted = 0
        while (evictOldestPausedInstance(excludePlayerId = null, emitErrorCode = "playback_failed")) {
            evicted++
        }
        if (evicted > 0) {
            PlayerLogger.d { "video trimMemory evictedPaused=$evicted remaining=${instances.size}" }
        }
    }

    fun invalidateAccount(accountEpoch: Long? = null) {
        val nextEpoch = if (accountEpoch != null && accountEpoch > minValidAccountEpoch) {
            accountEpoch
        } else {
            minValidAccountEpoch + 1L
        }
        minValidAccountEpoch = nextEpoch

        val staleIds = instances.values
            .filter { it.instance.accountEpoch < nextEpoch }
            .map { it.instance.playerId }
        for (id in staleIds) {
            val removed = instances.remove(id) ?: continue
            removed.instance.dispose(emitErrorCode = "account_changed")
        }
        if (staleIds.isNotEmpty()) {
            PlayerLogger.d { "video invalidateAccount epoch=$nextEpoch disposed=${staleIds.size}" }
        }
    }

    fun dispose() {
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        disposeAllInstances()
    }

    @VisibleForTesting
    internal fun activeInstanceCount(): Int = instances.size

    @VisibleForTesting
    internal fun hasActiveInstance(playerId: Int): Boolean = instances.containsKey(playerId)

    @VisibleForTesting
    internal fun getInstanceForTesting(playerId: Int): NgaVideoPlayerInstance? =
        instances[playerId]?.instance

    private fun handleCreate(call: MethodCall, result: MethodChannel.Result) {
        val request = parseCreateRequest(call)
        if (request == null) {
            result.error("invalid_content", "视频播放参数无效", null)
            return
        }
        if (request.accountEpoch < minValidAccountEpoch) {
            result.error("account_changed", "账号已切换，请重新加载", null)
            return
        }
        when (request.sourceType) {
            VideoSourceType.NETWORK -> {
                if (!VideoPlayerSupport.isValidNetworkUri(request.uri) ||
                    request.cacheKey.isNullOrBlank()
                ) {
                    result.error("invalid_content", "视频地址无效，可尝试外部打开", null)
                    return
                }
            }
            VideoSourceType.FILE,
            VideoSourceType.CONTENT_URI -> {
                if (request.uri.isNullOrBlank()) {
                    result.error("invalid_content", "视频路径无效，可尝试外部打开", null)
                    return
                }
            }
            VideoSourceType.ASSET -> {
                if (request.asset.isNullOrBlank()) {
                    result.error("invalid_content", "视频资源路径无效", null)
                    return
                }
            }
        }

        while (instances.size >= maxActiveInstances) {
            if (!evictOldestPausedInstance(excludePlayerId = null, emitErrorCode = "playback_failed")) {
                result.error("playback_failed", "同时播放的视频过多，请暂停其他视频后重试", null)
                return
            }
        }

        var surfaceProducer: SurfaceProducer? = null
        var exoPlayer: NgaExoPlayerAdapter? = null
        try {
            surfaceProducer = textureRegistry.createSurfaceProducer()
            val playerId = nextPlayerId++
            val generation = nextGeneration++

            exoPlayer = createExoPlayerWithEvictionRetry()
            val createdInstance = createInstance(
                playerId = playerId,
                generation = generation,
                request = request,
                surfaceProducer = surfaceProducer,
                exoPlayer = exoPlayer,
            )
            instances[playerId] = TrackedInstance(
                instance = createdInstance,
                lastUsedSeq = ++usageSeq,
            )
            result.success(
                mapOf(
                    "playerId" to playerId,
                    "textureId" to surfaceProducer.id(),
                    "generation" to generation,
                ),
            )
        } catch (t: Throwable) {
            PlayerLogger.d { "video create failed: ${t.javaClass.simpleName}" }
            try {
                exoPlayer?.release()
            } catch (_: Throwable) {
                // ignore
            }
            try {
                surfaceProducer?.setCallback(null)
                surfaceProducer?.release()
            } catch (_: Throwable) {
                // ignore
            }
            result.error("playback_failed", "视频播放器初始化失败", null)
        }
    }

    private fun createExoPlayerWithEvictionRetry(): NgaExoPlayerAdapter {
        return try {
            exoPlayerFactory(appContext)
        } catch (firstError: Throwable) {
            if (evictOldestPausedInstance(excludePlayerId = null, emitErrorCode = "playback_failed")) {
                exoPlayerFactory(appContext)
            } else {
                throw firstError
            }
        }
    }

    private fun createInstance(
        playerId: Int,
        generation: Long,
        request: VideoCreateRequest,
        surfaceProducer: SurfaceProducer,
        exoPlayer: NgaExoPlayerAdapter,
    ): NgaVideoPlayerInstance {
        val customFactory = instanceFactory
        if (customFactory != null) {
            return customFactory(
                appContext,
                playerId,
                generation,
                request.accountEpoch,
                request,
                surfaceProducer,
                exoPlayer,
                ::emitEvent,
                ::handleDecoderInitFailure,
                ::touchInstance,
            )
        }
        return NgaVideoPlayerInstance(
            appContext = appContext,
            playerId = playerId,
            generation = generation,
            accountEpoch = request.accountEpoch,
            request = request,
            surfaceProducer = surfaceProducer,
            exoPlayer = exoPlayer,
            emitEvent = ::emitEvent,
            onDecoderInitFailure = ::handleDecoderInitFailure,
            onUsageUpdated = ::touchInstance,
            mainHandler = mainHandler,
            assetLookup = assetLookup,
        )
    }

    private fun handleDecoderInitFailure(failingPlayerId: Int): Boolean =
        evictOldestPausedInstance(excludePlayerId = failingPlayerId, emitErrorCode = "playback_failed")

    private fun evictOldestPausedInstance(
        excludePlayerId: Int?,
        emitErrorCode: String?,
    ): Boolean {
        var oldest: TrackedInstance? = null
        val protectedId = protectedPipPlayerId
        for (tracked in instances.values) {
            if (excludePlayerId != null && tracked.instance.playerId == excludePlayerId) continue
            if (protectedId != null && tracked.instance.playerId == protectedId) continue
            if (!tracked.instance.isPausedOrIdle) continue
            if (oldest == null || tracked.lastUsedSeq < oldest.lastUsedSeq) {
                oldest = tracked
            }
        }
        if (oldest == null) return false
        instances.remove(oldest.instance.playerId)
        oldest.instance.dispose(emitErrorCode = emitErrorCode)
        return true
    }

    private fun touchInstance(playerId: Int) {
        val tracked = instances[playerId] ?: return
        tracked.lastUsedSeq = ++usageSeq
    }

    private fun resolveInstance(call: MethodCall): NgaVideoPlayerInstance? {
        val playerId = call.argument<Number>("playerId")?.toInt() ?: return null
        val generation = call.argument<Number>("generation")?.toLong() ?: return null
        val tracked = instances[playerId] ?: return null
        if (tracked.instance.generation != generation) return null
        return tracked.instance
    }

    private fun disposeAllInstances() {
        if (instances.isEmpty()) return
        val snapshot = instances.values.toList()
        instances.clear()
        for (tracked in snapshot) {
            tracked.instance.dispose()
        }
    }

    private fun emitEvent(payload: Map<String, Any>) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            eventSink?.success(payload)
        } else {
            mainHandler.post { eventSink?.success(payload) }
        }
    }

    private fun parseCreateRequest(call: MethodCall): VideoCreateRequest? {
        val sourceType = VideoSourceType.fromRaw(call.argument<String>("sourceType")) ?: return null
        val uri = call.argument<String>("uri")?.trim()?.takeIf { it.isNotEmpty() }
        val asset = call.argument<String>("asset")?.trim()?.takeIf { it.isNotEmpty() }
        val packageName = call.argument<String>("package")?.trim()?.takeIf { it.isNotEmpty() }
        val cacheKey = call.argument<String>("cacheKey")?.trim()?.takeIf { it.isNotEmpty() }
        val mimeType = call.argument<String>("mimeType")?.trim()?.takeIf { it.isNotEmpty() }
        val formatHint = call.argument<String>("formatHint")?.trim()?.takeIf { it.isNotEmpty() }
        val mixWithOthers = call.argument<Boolean>("mixWithOthers") ?: false
        val accountEpoch = call.argument<Number>("accountEpoch")?.toLong() ?: 0L

        val headers = LinkedHashMap<String, String>()
        val rawHeaders = call.argument<Map<*, *>>("headers")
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

        return VideoCreateRequest(
            sourceType = sourceType,
            uri = uri,
            asset = asset,
            packageName = packageName,
            cacheKey = cacheKey,
            headers = headers,
            allowedCredentialDomains = allowedCredentialDomains,
            allowedCredentialExactHosts = allowedCredentialExactHosts,
            mimeType = mimeType,
            formatHint = formatHint,
            mixWithOthers = mixWithOthers,
            accountEpoch = accountEpoch,
        )
    }

    companion object {
        internal const val METHOD_CHANNEL = "io.github.loshine.flutternga/video_player"
        internal const val EVENT_CHANNEL = "io.github.loshine.flutternga/video_player/events"
        internal const val DEFAULT_MAX_ACTIVE_INSTANCES = 6

        private fun defaultLookupAssetKey(asset: String, packageName: String?): String {
            val loader = FlutterInjector.instance().flutterLoader()
            return if (packageName.isNullOrBlank()) {
                loader.getLookupKeyForAsset(asset)
            } else {
                loader.getLookupKeyForAsset(asset, packageName)
            }
        }
    }
}
