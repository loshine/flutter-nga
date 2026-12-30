package io.github.loshine.flutternga

import android.app.Activity
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Rational
import androidx.annotation.RequiresApi
import androidx.annotation.VisibleForTesting
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/**
 * 纯 JVM 可测的 Android 画中画宽高比钳制与状态机。
 *
 * Android 系统要求 PiP 宽高比严格位于 `[1/2.39, 2.39]` 之间，超出范围会导致
 * `PictureInPictureParams.Builder.setAspectRatio` 抛出 `IllegalArgumentException`。
 */
internal object NgaVideoPipMath {
    const val MIN_RATIO = 100.0 / 239.0
    const val MAX_RATIO = 239.0 / 100.0

    fun clampAspectRatio(width: Int, height: Int): Pair<Int, Int> {
        if (width <= 0 || height <= 0) return 16 to 9
        val ratio = width.toDouble() / height.toDouble()
        if (!ratio.isFinite() || ratio <= 0.0) return 16 to 9
        return when {
            ratio > MAX_RATIO -> 239 to 100
            ratio < MIN_RATIO -> 100 to 239
            else -> {
                val scaled = (ratio * 1000.0).roundToInt().coerceIn(419, 2390)
                scaled to 1000
            }
        }
    }
}

internal data class PipModeTransition(
    val active: Boolean,
    val reason: String,
    val playerId: Int?,
)

/**
 * 纯 JVM 可测的 Android Activity PiP 生命周期状态机：
 * 追踪活跃玩家、退后台自动进入候选，以及利用 `onStop` 精确区分「用户放大还原」与「点 × 关闭小窗」。
 */
internal class NgaVideoPipStateMachine {
    var inPipMode: Boolean = false
        private set
    var activePlayerId: Int? = null
        private set
    var autoEnterEnabled: Boolean = false
        private set
    var candidatePlayerId: Int? = null
        private set
    var width: Int = 16
        private set
    var height: Int = 9
        private set
    var isPlaying: Boolean = false
        private set
    private var awaitingResumeAfterPipExitPlayerId: Int? = null
    private var suppressNextPipExitCallback: Boolean = false

    fun updateAutoEnterConfig(
        enabled: Boolean,
        playerId: Int?,
        width: Int,
        height: Int,
        isPlaying: Boolean,
    ) {
        autoEnterEnabled = enabled && playerId != null
        candidatePlayerId = if (autoEnterEnabled) playerId else null
        if (!inPipMode) {
            if (width > 0 && height > 0) {
                this.width = width
                this.height = height
            }
            this.isPlaying = isPlaying
        }
    }

    fun prepareManualEnter(playerId: Int, width: Int, height: Int, isPlaying: Boolean) {
        activePlayerId = playerId
        if (width > 0 && height > 0) {
            this.width = width
            this.height = height
        }
        this.isPlaying = isPlaying
        awaitingResumeAfterPipExitPlayerId = null
        suppressNextPipExitCallback = false
    }

    fun onManualEnterFailed() {
        if (!inPipMode) {
            activePlayerId = null
        }
    }

    fun updatePlaybackState(
        playerId: Int,
        isPlaying: Boolean,
        width: Int?,
        height: Int?,
        replaceActivePlayer: Boolean = false,
    ): Boolean {
        if (replaceActivePlayer && inPipMode) {
            activePlayerId = playerId
            if (autoEnterEnabled) {
                candidatePlayerId = playerId
            }
        } else {
            val matchesActive = activePlayerId == playerId
            val matchesCandidate = !inPipMode && autoEnterEnabled && candidatePlayerId == playerId
            if (!matchesActive && !matchesCandidate) return false
        }
        this.isPlaying = isPlaying
        if (width != null && height != null && width > 0 && height > 0) {
            this.width = width
            this.height = height
        }
        return true
    }

    fun shouldEnterOnUserLeaveHint(): Boolean =
        !inPipMode && activePlayerId == null && autoEnterEnabled && candidatePlayerId != null

    fun onActivityResume() {
        awaitingResumeAfterPipExitPlayerId = null
        suppressNextPipExitCallback = false
    }

    /**
     * Android 在用户点 × 关闭小窗或锁屏时触发 `onStop()`（而放大还原不会触发 `onStop()`）。
     * 不同系统版本上 `onStop()` 可能早于或晚于 `onPictureInPictureModeChanged(false)`：
     * - 若仍在 PiP 中收到 `onStop()`：立即上报 `closed` 并抑制紧随其后的重复退窗回调；
     * - 若刚收到退窗回调但未进入 `onResume()` 即收到 `onStop()`：补发 `closed` 确保立即暂停。
     */
    fun onActivityStop(): PipModeTransition? {
        if (inPipMode) {
            val finishedPlayerId = activePlayerId
            inPipMode = false
            activePlayerId = null
            awaitingResumeAfterPipExitPlayerId = null
            suppressNextPipExitCallback = true
            return PipModeTransition(
                active = false,
                reason = "closed",
                playerId = finishedPlayerId,
            )
        }
        val exitedWithoutResumeId = awaitingResumeAfterPipExitPlayerId
        if (exitedWithoutResumeId != null) {
            awaitingResumeAfterPipExitPlayerId = null
            return PipModeTransition(
                active = false,
                reason = "closed",
                playerId = exitedWithoutResumeId,
            )
        }
        return null
    }

    fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean): PipModeTransition? {
        if (isInPictureInPictureMode) {
            inPipMode = true
            awaitingResumeAfterPipExitPlayerId = null
            suppressNextPipExitCallback = false
            if (activePlayerId == null && autoEnterEnabled) {
                activePlayerId = candidatePlayerId
            }
            return PipModeTransition(
                active = true,
                reason = "entered",
                playerId = activePlayerId,
            )
        }

        if (suppressNextPipExitCallback) {
            suppressNextPipExitCallback = false
            return null
        }
        if (!inPipMode) return null

        val finishedPlayerId = activePlayerId
        inPipMode = false
        activePlayerId = null
        awaitingResumeAfterPipExitPlayerId = finishedPlayerId
        return PipModeTransition(
            active = false,
            reason = "restored",
            playerId = finishedPlayerId,
        )
    }

    fun currentProtectedPlayerId(): Int? =
        if (inPipMode) activePlayerId else null

    /**
     * 校验系统画中画 RemoteAction 广播：仅在活跃 PiP 模式下、存在有效 `activePlayerId`、
     * 且动作属于显式白名单时才构造转发给 Flutter 的事件载荷。
     */
    fun buildValidatedRemoteActionPayload(rawAction: String?): Map<String, Any>? {
        if (!inPipMode) return null
        val playerId = activePlayerId ?: return null
        val actionName = rawAction?.takeIf { it in ALLOWED_REMOTE_ACTIONS } ?: return null
        return LinkedHashMap<String, Any>(3).apply {
            put("type", "pipAction")
            put("action", actionName)
            put("playerId", playerId)
        }
    }

    companion object {
        val ALLOWED_REMOTE_ACTIONS: Set<String> = setOf(
            "togglePlayPause",
            "seekBackward",
            "seekForward",
        )
    }
}

/**
 * Android 原生系统级画中画控制器：
 * - 方法通道：`io.github.loshine.flutternga/video_pip`
 * - 事件通道：`io.github.loshine.flutternga/video_pip/events`
 * - 支持手动进入、Android 12+ `setAutoEnterEnabled` 及 Android 8–11 `onUserLeaveHint` 自动进入；
 * - 注入系统小窗 3 枚 `RemoteAction`（快退 10 秒 / 播放暂停 / 快进 10 秒）并同步状态回 Dart。
 */
internal class NgaVideoPipController(
    private val activity: Activity,
    messenger: BinaryMessenger,
    private val onProtectedPlayerChanged: (Int?) -> Unit = {},
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val appContext: Context = activity.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL)
    private val eventChannel = EventChannel(messenger, EVENT_CHANNEL)
    private val stateMachine = NgaVideoPipStateMachine()

    private data class AppliedPipParams(
        val ratioW: Int,
        val ratioH: Int,
        val isPlaying: Boolean,
        val autoEnterEnabled: Boolean,
    )

    private val pipSupported: Boolean by lazy {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            appContext.packageManager.hasSystemFeature(
                PackageManager.FEATURE_PICTURE_IN_PICTURE,
            )
    }

    private var eventSink: EventChannel.EventSink? = null
    private var receiverRegistered = false
    private var disposed = false
    private var lastAppliedParams: AppliedPipParams? = null

    private val actionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (disposed || intent?.action != ACTION_PIP_CONTROL) return
            val payload = stateMachine.buildValidatedRemoteActionPayload(
                intent.getStringExtra(EXTRA_ACTION),
            ) ?: return
            emitEvent(payload)
        }
    }

    @VisibleForTesting
    internal fun onActionBroadcastForTesting(intent: Intent?) {
        actionReceiver.onReceive(activity, intent)
    }

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
        registerActionReceiverIfSupported()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            result.success(null)
            return
        }
        when (call.method) {
            "isSupported" -> result.success(isPipSupported())
            "enterPip" -> {
                val playerId = call.argument<Number>("playerId")?.toInt()
                val width = call.argument<Number>("width")?.toInt() ?: 16
                val height = call.argument<Number>("height")?.toInt() ?: 9
                val isPlaying = call.argument<Boolean>("isPlaying") ?: true
                if (playerId == null || !isPipSupported()) {
                    result.success(false)
                    return
                }
                stateMachine.prepareManualEnter(playerId, width, height, isPlaying)
                val entered = enterPipInternal()
                if (!entered) {
                    stateMachine.onManualEnterFailed()
                } else {
                    onProtectedPlayerChanged(playerId)
                }
                result.success(entered)
            }
            "exitPip" -> {
                if (stateMachine.inPipMode && !activity.isFinishing) {
                    try {
                        val intent = Intent(activity, activity::class.java).apply {
                            addFlags(Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                        }
                        activity.startActivity(intent)
                    } catch (_: Exception) {
                        // 忽略无法拉起前台的异常
                    }
                }
                result.success(null)
            }
            "setAutoEnterConfig" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                val playerId = call.argument<Number>("playerId")?.toInt()
                val width = call.argument<Number>("width")?.toInt() ?: 16
                val height = call.argument<Number>("height")?.toInt() ?: 9
                val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                stateMachine.updateAutoEnterConfig(enabled, playerId, width, height, isPlaying)
                PlayerLogger.d {
                    "PiP setAutoEnterConfig enabled=$enabled pid=$playerId ${width}x$height playing=$isPlaying"
                }
                syncPictureInPictureParamsIfSupported()
                result.success(null)
            }
            "updatePlaybackState" -> {
                val playerId = call.argument<Number>("playerId")?.toInt()
                val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                val width = call.argument<Number>("width")?.toInt()
                val height = call.argument<Number>("height")?.toInt()
                val replaceActivePlayer = call.argument<Boolean>("replaceActivePlayer") ?: false
                if (playerId != null &&
                    stateMachine.updatePlaybackState(
                        playerId,
                        isPlaying,
                        width,
                        height,
                        replaceActivePlayer,
                    )
                ) {
                    if (replaceActivePlayer) {
                        onProtectedPlayerChanged(stateMachine.currentProtectedPlayerId())
                    }
                    syncPictureInPictureParamsIfSupported()
                }
                result.success(null)
            }
            "completeRestore" -> {
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    fun onUserLeaveHint() {
        PlayerLogger.d {
            "PiP onUserLeaveHint sdk=${Build.VERSION.SDK_INT} inPip=${stateMachine.inPipMode} auto=${stateMachine.autoEnterEnabled} cand=${stateMachine.candidatePlayerId}"
        }
        if (disposed || !isPipSupported()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N &&
            activity.isInPictureInPictureMode
        ) {
            return
        }
        // Android 12+ 的 setAutoEnterEnabled(true) 在手势回桌面等路径由系统直接接管（不会触发本回调），
        // 但在底部手势横滑切应用、最近任务切应用等路径下系统仍只会回调 onUserLeaveHint()，
        // 因此所有 API 26+ 版本均需在此兜底进入系统画中画。
        if (!stateMachine.shouldEnterOnUserLeaveHint()) return
        val candidateId = stateMachine.candidatePlayerId ?: return
        stateMachine.prepareManualEnter(
            playerId = candidateId,
            width = stateMachine.width,
            height = stateMachine.height,
            isPlaying = stateMachine.isPlaying,
        )
        if (!enterPipInternal()) {
            stateMachine.onManualEnterFailed()
        } else {
            onProtectedPlayerChanged(candidateId)
        }
    }

    fun onActivityResume() {
        if (disposed) return
        stateMachine.onActivityResume()
    }

    fun onActivityStop() {
        if (disposed) return
        val transition = stateMachine.onActivityStop() ?: return
        onProtectedPlayerChanged(stateMachine.currentProtectedPlayerId())
        syncPictureInPictureParamsIfSupported()
        emitModeTransition(transition)
    }

    fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean) {
        if (disposed) return
        val transition = stateMachine.onPictureInPictureModeChanged(isInPictureInPictureMode)
            ?: return
        PlayerLogger.d {
            "PiP modeChanged active=${transition.active} reason=${transition.reason} pid=${transition.playerId}"
        }
        onProtectedPlayerChanged(stateMachine.currentProtectedPlayerId())
        if (!isInPictureInPictureMode) {
            syncPictureInPictureParamsIfSupported()
        }
        emitModeTransition(transition)
    }

    private fun emitModeTransition(transition: PipModeTransition) {
        val payload = LinkedHashMap<String, Any>(4).apply {
            put("type", "pipModeChanged")
            put("active", transition.active)
            put("reason", transition.reason)
            if (transition.playerId != null) {
                put("playerId", transition.playerId)
            }
        }
        emitEvent(payload)
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        onProtectedPlayerChanged(null)
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
        eventSink = null
        if (receiverRegistered) {
            receiverRegistered = false
            try {
                activity.unregisterReceiver(actionReceiver)
            } catch (_: Exception) {
                // ignore
            }
        }
    }

    private fun isPipSupported(): Boolean = pipSupported

    private fun currentParamsSignature(): AppliedPipParams {
        val (w, h) = NgaVideoPipMath.clampAspectRatio(stateMachine.width, stateMachine.height)
        return AppliedPipParams(
            ratioW = w,
            ratioH = h,
            isPlaying = stateMachine.isPlaying,
            autoEnterEnabled = stateMachine.autoEnterEnabled,
        )
    }

    private fun registerActionReceiverIfSupported() {
        if (receiverRegistered || !isPipSupported()) return
        val filter = IntentFilter(ACTION_PIP_CONTROL)
        ContextCompat.registerReceiver(
            activity,
            actionReceiver,
            filter,
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        receiverRegistered = true
    }

    private fun enterPipInternal(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || activity.isFinishing) return false
        return try {
            val signature = currentParamsSignature()
            val params = buildParams(signature)
            val entered = Api26.enterPictureInPictureMode(activity, params)
            if (entered) {
                lastAppliedParams = signature
            }
            entered
        } catch (e: Exception) {
            PlayerLogger.d { "enterPip failed: ${e.javaClass.simpleName}: ${e.message}" }
            false
        }
    }

    private fun syncPictureInPictureParamsIfSupported() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || activity.isFinishing) return
        if (!isPipSupported()) return
        val signature = currentParamsSignature()
        if (lastAppliedParams == signature) return
        try {
            val params = buildParams(signature)
            Api26.setPictureInPictureParams(activity, params)
            lastAppliedParams = signature
            PlayerLogger.d {
                "PiP setPictureInPictureParams applied ratio=${signature.ratioW}:${signature.ratioH} playing=${signature.isPlaying} auto=${signature.autoEnterEnabled}"
            }
        } catch (e: Exception) {
            PlayerLogger.d {
                "setPipParams skipped: ${e.javaClass.simpleName}: ${e.message}"
            }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun buildParams(signature: AppliedPipParams): PictureInPictureParams {
        val actions = buildRemoteActions(isPlaying = signature.isPlaying)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Api31.buildParams(
                aspectRatio = Rational(signature.ratioW, signature.ratioH),
                actions = actions,
                autoEnterEnabled = signature.autoEnterEnabled,
            )
        } else {
            Api26.buildParams(
                aspectRatio = Rational(signature.ratioW, signature.ratioH),
                actions = actions,
            )
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun buildRemoteActions(isPlaying: Boolean): List<RemoteAction> {
        return listOf(
            createRemoteAction(
                iconRes = R.drawable.ic_pip_replay_10,
                title = "快退 10 秒",
                actionName = "seekBackward",
                requestCode = REQUEST_CODE_SEEK_BACKWARD,
            ),
            createRemoteAction(
                iconRes = if (isPlaying) R.drawable.ic_pip_pause else R.drawable.ic_pip_play,
                title = if (isPlaying) "暂停" else "播放",
                actionName = "togglePlayPause",
                requestCode = REQUEST_CODE_TOGGLE_PLAY_PAUSE,
            ),
            createRemoteAction(
                iconRes = R.drawable.ic_pip_forward_10,
                title = "快进 10 秒",
                actionName = "seekForward",
                requestCode = REQUEST_CODE_SEEK_FORWARD,
            ),
        )
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun createRemoteAction(
        iconRes: Int,
        title: String,
        actionName: String,
        requestCode: Int,
    ): RemoteAction {
        val intent = Intent(ACTION_PIP_CONTROL)
            .setPackage(appContext.packageName)
            .putExtra(EXTRA_ACTION, actionName)
        val pendingIntent = PendingIntent.getBroadcast(
            appContext,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return RemoteAction(
            Icon.createWithResource(appContext, iconRes),
            title,
            title,
            pendingIntent,
        )
    }

    private fun emitEvent(payload: Map<String, Any>) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            eventSink?.success(payload)
        } else {
            mainHandler.post { eventSink?.success(payload) }
        }
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private object Api26 {
        fun buildParams(
            aspectRatio: Rational,
            actions: List<RemoteAction>,
        ): PictureInPictureParams = PictureInPictureParams.Builder()
            .setAspectRatio(aspectRatio)
            .setActions(actions)
            .build()

        fun enterPictureInPictureMode(
            activity: Activity,
            params: PictureInPictureParams,
        ): Boolean = activity.enterPictureInPictureMode(params)

        fun setPictureInPictureParams(
            activity: Activity,
            params: PictureInPictureParams,
        ) {
            activity.setPictureInPictureParams(params)
        }
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private object Api31 {
        fun buildParams(
            aspectRatio: Rational,
            actions: List<RemoteAction>,
            autoEnterEnabled: Boolean,
        ): PictureInPictureParams = PictureInPictureParams.Builder()
            .setAspectRatio(aspectRatio)
            .setActions(actions)
            .setAutoEnterEnabled(autoEnterEnabled)
            .setSeamlessResizeEnabled(true)
            .build()
    }

    companion object {
        const val METHOD_CHANNEL = "io.github.loshine.flutternga/video_pip"
        const val EVENT_CHANNEL = "io.github.loshine.flutternga/video_pip/events"
        internal const val ACTION_PIP_CONTROL = "io.github.loshine.flutternga.VIDEO_PIP_CONTROL"
        internal const val EXTRA_ACTION = "action"
        private const val REQUEST_CODE_SEEK_BACKWARD = 2101
        private const val REQUEST_CODE_TOGGLE_PLAY_PAUSE = 2102
        private const val REQUEST_CODE_SEEK_FORWARD = 2103
    }
}
