package io.github.loshine.flutternga

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import java.util.concurrent.Executors
import kotlin.math.max
import kotlin.math.min

/**
 * 进程级共享的音频 [ExoPlayer] 持有者，使 [PlayerPlugin]（Flutter 侧）与
 * [PlayerPlaybackService]（Android 系统通知栏/锁屏/蓝牙线控）操作同一个音频播放器实例。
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
 * Android 系统音频播控与播放通知服务（Media3 [MediaSessionService]）：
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
 * Android 原生音频播放器与共享缓存治理插件
 * （基于 Media3 [ExoPlayer] + [PlayerCacheStore] 分级缓存 + [PlayerPlaybackService] 系统播控）。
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
    private var activeSessionLease: CacheLease? = null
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
                    activeCacheKey?.let {
                        PlayerCacheStore.warmMemoryIfComplete(it, PlayerCachePolicy.AUDIO)
                    }
                }
                Player.STATE_ENDED -> {
                    isCompleted = true
                    wantPlaying = false
                    cancelProgressTicker()
                    emitCompletedProgress(player)
                    emitState("completed")
                    activeCacheKey?.let {
                        PlayerCacheStore.warmMemoryIfComplete(it, PlayerCachePolicy.AUDIO)
                    }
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
            val failedSessionId = activeSessionId
            hasErrorInSession = true
            val mapped = mapPlayerPlaybackException(error)
            PlayerLogger.d {
                "playerError session=$failedSessionId code=${mapped.code} " +
                    "http=${mapped.httpStatus} exoCode=${error.errorCode}"
            }
            val payload = LinkedHashMap<String, Any?>(4).apply {
                put("type", "error")
                put("sessionId", failedSessionId)
                put("code", mapped.code)
                if (mapped.httpStatus != null) {
                    put("httpStatus", mapped.httpStatus)
                }
            }
            emitEvent(payload)
            // 释放音频焦点、底层播放器媒体项、前台服务与缓存租约，但不补发 stopped 覆盖错误态。
            stopInternal(emitStopped = false)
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
        val headers = call.parseStringHeaders()
        val allowedCredentialDomains = call.parseNormalizedHostList("allowedCredentialDomains")
        val allowedCredentialExactHosts = call.parseNormalizedHostList("allowedCredentialExactHosts")

        if (sessionId <= 0 || url.isEmpty() || cacheKey.isEmpty()) {
            result.error("INVALID_ARGS", "缺少播放会话、链接或缓存键", null)
            return
        }

        cancelProgressTicker()
        activeSessionLease?.releaseOnce()
        activeSessionLease = PlayerCacheStore.acquireLease(cacheKey, PlayerCachePolicy.AUDIO)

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
            PlayerCacheStore.getOrCreateCache(appContext)
            val alreadyFullyCached = PlayerCacheStore.isFullyCached(cacheKey, PlayerCachePolicy.AUDIO)
            PlayerLogger.d {
                "play session=$sessionId tier=${PlayerCacheStore.describeCacheTier(cacheKey, PlayerCachePolicy.AUDIO)} " +
                    "key=${PlayerLogger.shortKey(cacheKey)} title=$title url=${PlayerLogger.sanitizeUrl(url)}"
            }
            mainHandler.post {
                if (activeSessionId != sessionId) return@post
                isFullyCachedSession = alreadyFullyCached

                val dataSourceFactory = PlayerCacheStore.createDataSourceFactory(
                    context = appContext,
                    policy = PlayerCachePolicy.AUDIO,
                    headers = headers,
                    allowedCredentialDomains = allowedCredentialDomains,
                    allowedCredentialExactHosts = allowedCredentialExactHosts,
                    onSourceClosed = { key ->
                        mainHandler.post {
                            if (activeCacheKey == key && activeSessionId == sessionId) {
                                PlayerEngine.existingPlayer()?.let(::emitProgress)
                            }
                        }
                    },
                )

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

    private fun stopInternal(emitStopped: Boolean = true) {
        cancelProgressTicker()
        val stoppedSession = activeSessionId
        PlayerLogger.d { "stop session=$stoppedSession" }
        activeSessionId = 0
        activeCacheKey = null
        activeSessionLease?.releaseOnce()
        activeSessionLease = null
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
        if (emitStopped && stoppedSession > 0) {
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
        if (!isFullyCachedSession &&
            key != null &&
            PlayerCacheStore.isFullyCached(key, PlayerCachePolicy.AUDIO)
        ) {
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
            else -> key?.let { PlayerCacheStore.getCachedRatio(it, PlayerCachePolicy.AUDIO) }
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
        activeSessionLease?.releaseOnce()
        activeSessionLease = null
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

    companion object {
        private const val METHOD_CHANNEL = "io.github.loshine.flutternga/player"
        private const val EVENT_CHANNEL = "io.github.loshine.flutternga/player/events"
        private const val PROGRESS_INTERVAL_MS = 200L
    }
}

internal data class PlayerMappedError(
    val code: String,
    val httpStatus: Int? = null,
)

@OptIn(UnstableApi::class)
internal fun mapPlayerPlaybackException(error: PlaybackException): PlayerMappedError {
    var current: Throwable? = error
    while (current != null) {
        when (current) {
            is InvalidPlayerContentException -> return PlayerMappedError("invalid_content")
            is HttpDataSource.InvalidResponseCodeException -> {
                val status = current.responseCode
                return when (status) {
                    401, 403 -> PlayerMappedError("forbidden", status)
                    404, 410 -> PlayerMappedError("not_found", status)
                    else -> PlayerMappedError("network", status)
                }
            }
            is HttpDataSource.HttpDataSourceException -> return PlayerMappedError("network")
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
    return PlayerMappedError(code)
}

internal fun MethodCall.parseStringHeaders(key: String = "headers"): Map<String, String> {
    val rawHeaders = argument<Map<*, *>>(key) ?: return emptyMap()
    val headers = LinkedHashMap<String, String>(rawHeaders.size)
    for ((k, v) in rawHeaders) {
        if (k is String && v is String) {
            headers[k] = v
        }
    }
    return headers
}

internal fun MethodCall.parseNormalizedHostList(key: String): List<String> =
    argument<List<*>>(key)
        ?.mapNotNull { (it as? String)?.trim()?.lowercase(Locale.ROOT)?.takeIf(String::isNotEmpty) }
        .orEmpty()
