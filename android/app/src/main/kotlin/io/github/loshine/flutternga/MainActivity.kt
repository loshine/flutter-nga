package io.github.loshine.flutternga

import android.Manifest
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.content.pm.verify.domain.DomainVerificationManager
import android.content.pm.verify.domain.DomainVerificationUserState
import android.content.res.Configuration
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.Settings
import android.view.KeyEvent
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private var deepLinkChannel: MethodChannel? = null
    private var textUndoChannel: MethodChannel? = null
    private var downloadChannel: MethodChannel? = null
    private var unreadNotificationChannel: MethodChannel? = null
    private var playerPlugin: PlayerPlugin? = null
    private var videoPlayerPlugin: NgaVideoPlayerPlugin? = null
    private var videoPipController: NgaVideoPipController? = null
    private var pendingInitialLink: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val downloadExecutor = Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) {
            pendingInitialLink = extractLink(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = extractLink(intent) ?: return
        val channel = deepLinkChannel
        if (channel != null) {
            channel.invokeMethod("onLink", link)
        } else {
            pendingInitialLink = link
        }
    }

    override fun onStart() {
        super.onStart()
        UnreadNotifications.isAppVisible = true
    }

    override fun onResume() {
        super.onResume()
        videoPipController?.onActivityResume()
    }

    override fun onStop() {
        UnreadNotifications.isAppVisible = false
        videoPipController?.onActivityStop()
        super.onStop()
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        videoPipController?.onUserLeaveHint()
    }

    @RequiresApi(Build.VERSION_CODES.O)
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        videoPipController?.onPictureInPictureModeChanged(isInPictureInPictureMode)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DYNAMIC_COLOR_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAccentColor" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        result.success(Api31.getAccentColor(this))
                    } else {
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NATIVE_THEME_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setNightMode" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        val mode = when (call.arguments as? String) {
                            "light" -> UiModeManager.MODE_NIGHT_NO
                            "dark" -> UiModeManager.MODE_NIGHT_YES
                            else -> UiModeManager.MODE_NIGHT_AUTO
                        }
                        Api31.setApplicationNightMode(this, mode)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        deepLinkChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DEEP_LINK_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialLink" -> {
                        val link = pendingInitialLink
                        pendingInitialLink = null
                        result.success(link)
                    }
                    "openAppLinksSettings" -> {
                        result.success(openAppLinksSettings())
                    }
                    "getAppLinksStatus" -> {
                        result.success(getAppLinksStatus())
                    }
                    "openInExternalBrowser" -> {
                        val url = call.arguments as? String
                        result.success(
                            if (url != null) openInExternalBrowser(url) else false,
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        }
        unreadNotificationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UNREAD_NOTIFICATION_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler(::handleUnreadNotificationCall)
        }
        playerPlugin?.dispose()
        playerPlugin = PlayerPlugin(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger,
        )
        videoPlayerPlugin?.dispose()
        videoPlayerPlugin = NgaVideoPlayerPlugin(
            applicationContext,
            flutterEngine.dartExecutor.binaryMessenger,
            flutterEngine.renderer,
        )
        videoPipController?.dispose()
        videoPipController = NgaVideoPipController(
            activity = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger,
            onProtectedPlayerChanged = { protectedId ->
                videoPlayerPlugin?.protectedPipPlayerId = protectedId
            },
        )
        textUndoChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            TEXT_UNDO_CHANNEL,
        )
        downloadChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DOWNLOAD_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveToDownloads" -> {
                        val fileName = call.argument<String>("fileName")
                        val mimeType = call.argument<String>("mimeType")
                        val sourcePath = call.argument<String>("sourcePath")
                        if (fileName.isNullOrBlank() || sourcePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "缺少下载文件名或源文件", null)
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val appContext = applicationContext
                        downloadExecutor.execute {
                            try {
                                val savedName = Api29.saveToDownloads(
                                    appContext,
                                    fileName,
                                    mimeType,
                                    File(sourcePath),
                                )
                                mainHandler.post { result.success(savedName) }
                            } catch (e: Exception) {
                                mainHandler.post {
                                    result.error(
                                        "SAVE_FAILED",
                                        e.message ?: "保存到下载目录失败",
                                        null,
                                    )
                                }
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        videoPipController?.dispose()
        videoPipController = null
        videoPlayerPlugin?.dispose()
        videoPlayerPlugin = null
        playerPlugin?.dispose()
        playerPlugin = null
        unreadNotificationChannel?.setMethodCallHandler(null)
        unreadNotificationChannel = null
        downloadChannel?.setMethodCallHandler(null)
        downloadChannel = null
        textUndoChannel = null
        deepLinkChannel?.setMethodCallHandler(null)
        deepLinkChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= TRIM_MEMORY_RUNNING_LOW) {
            if (level != TRIM_MEMORY_UI_HIDDEN) {
                videoPlayerPlugin?.trimMemory()
            }
            PlayerCacheStore.trimMemory()
        }
    }

    override fun onDestroy() {
        videoPipController?.dispose()
        videoPipController = null
        videoPlayerPlugin?.dispose()
        videoPlayerPlugin = null
        playerPlugin?.dispose()
        playerPlugin = null
        downloadExecutor.shutdown()
        super.onDestroy()
    }

    private fun handleUnreadNotificationCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "enable" -> {
                val config = UnreadCheckConfig(
                    uid = call.argument<String>("uid")!!,
                    cookie = call.argument<String>("cookie")!!,
                    baseUrl = call.argument<String>("baseUrl")!!,
                    userAgent = call.argument<String>("userAgent")!!,
                )
                val interval = call.argument<Int>("intervalMinutes")!!.toLong()
                UnreadNotifications.enable(applicationContext, config, interval)
                result.success(null)
            }
            "disable" -> {
                UnreadNotifications.disable(applicationContext)
                result.success(null)
            }
            "updateBaseline" -> {
                UnreadNotifications.updateBaseline(
                    applicationContext,
                    call.argument<String>("uid")!!,
                    UnreadCounts(
                        notifications = call.argument<Int>("notifications")!!,
                        messages = call.argument<Int>("messages")!!,
                    ),
                )
                result.success(null)
            }
            "requestPermission" -> requestNotificationPermission(result)
            "openSettings" -> result.success(openNotificationSettings())
            else -> result.notImplemented()
        }
    }

    /** 返回最终能否发送通知；Android 12 及以下没有运行时权限，直接返回系统开关状态。 */
    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (UnreadNotifications.areEnabled(this) ||
            Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            pendingPermissionResult != null
        ) {
            result.success(UnreadNotifications.areEnabled(this))
            return
        }
        pendingPermissionResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST_CODE,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIFICATION_PERMISSION_REQUEST_CODE) return
        pendingPermissionResult?.success(UnreadNotifications.areEnabled(this))
        pendingPermissionResult = null
    }

    private fun openNotificationSettings(): Boolean {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
        } else {
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", packageName, null),
            )
        }
        return tryStartActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /**
     * 兜底处理未被 Flutter `KeyboardManager` 消费而回派到 Activity 的撤销/重做快捷键。
     *
     * 例如 `fcitx5-android` 通过 `sendCombinationKeyEvents` 发送 `Ctrl+Z` / `Ctrl+Shift+Z`
     * 时，在 Flutter 3.50（含 `#185292`）中 `VIRTUAL_KEYBOARD` 事件会丢失 Ctrl 修饰状态并
     * 被回派至此；实体键盘若已被 Flutter 正常处理则不会进入这里，避免重复触发。
     */
    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean {
        val direction = resolveUndoDirection(keyCode, event)
        if (direction != null) {
            textUndoChannel?.invokeMethod(direction, null)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    private fun resolveUndoDirection(keyCode: Int, event: KeyEvent): String? {
        if (!event.isCtrlPressed || event.isAltPressed || event.isMetaPressed) {
            return null
        }
        return when (keyCode) {
            KeyEvent.KEYCODE_Z -> if (event.isShiftPressed) "redo" else "undo"
            KeyEvent.KEYCODE_Y -> if (!event.isShiftPressed) "redo" else null
            else -> null
        }
    }

    private fun extractLink(intent: Intent?): String? =
        extractViewLink(intent) ?: UnreadNotifications.extractLink(intent)

    private fun extractViewLink(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        val scheme = data.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") return null
        return data.toString()
    }

    private fun openAppLinksSettings(): Boolean {
        val packageUri = Uri.fromParts("package", packageName, null)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val openByDefault = Api31.createOpenByDefaultSettingsIntent(packageUri)
            if (tryStartActivity(openByDefault)) {
                return true
            }
        }
        val appDetails = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            packageUri,
        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return tryStartActivity(appDetails)
    }

    private fun getAppLinksStatus(): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            return mapOf("supported" to false)
        }
        return Api31.getAppLinksStatus(this)
    }

    /**
     * 使用外部浏览器打开链接，显式排除本应用自身包名，避免用户启用默认打开后
     * 点击「在浏览器中打开」再次被 FNGA 拦截形成死循环。
     */
    private fun openInExternalBrowser(url: String): Boolean {
        val targetUri = Uri.parse(url)
        val scheme = targetUri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") return false

        val probeIntent = Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com"))
            .addCategory(Intent.CATEGORY_BROWSABLE)

        val defaultPackage = resolveActivityCompat(
            probeIntent,
            PackageManager.MATCH_DEFAULT_ONLY,
        )?.activityInfo?.packageName
        if (!defaultPackage.isNullOrEmpty() &&
            defaultPackage != packageName &&
            defaultPackage != "android"
        ) {
            val directIntent = Intent(Intent.ACTION_VIEW, targetUri)
                .addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage(defaultPackage)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (tryStartActivity(directIntent)) {
                return true
            }
        }

        val browserPackages = queryIntentActivitiesCompat(
            probeIntent,
            PackageManager.MATCH_ALL,
        )
            .mapNotNull { it.activityInfo?.packageName }
            .filter { it.isNotEmpty() && it != packageName && it != "android" }
            .distinct()

        if (browserPackages.isEmpty()) return false
        if (browserPackages.size == 1) {
            val singleIntent = Intent(Intent.ACTION_VIEW, targetUri)
                .addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage(browserPackages.first())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return tryStartActivity(singleIntent)
        }

        val browserIntents = browserPackages.map { pkg ->
            Intent(Intent.ACTION_VIEW, targetUri)
                .addCategory(Intent.CATEGORY_BROWSABLE)
                .setPackage(pkg)
        }
        val chooser = Intent.createChooser(browserIntents.first(), null).apply {
            putExtra(
                Intent.EXTRA_INITIAL_INTENTS,
                browserIntents.drop(1).toTypedArray(),
            )
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return tryStartActivity(chooser)
    }

    private fun resolveActivityCompat(intent: Intent, flags: Int): ResolveInfo? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Api33.resolveActivity(packageManager, intent, flags)
        } else {
            @Suppress("DEPRECATION")
            packageManager.resolveActivity(intent, flags)
        }
    }

    private fun queryIntentActivitiesCompat(
        intent: Intent,
        flags: Int,
    ): List<ResolveInfo> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Api33.queryIntentActivities(packageManager, intent, flags)
        } else {
            @Suppress("DEPRECATION")
            packageManager.queryIntentActivities(intent, flags)
        }
    }

    private fun tryStartActivity(intent: Intent): Boolean {
        return try {
            startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    /** 隔离 Android 10+（API 29+）MediaStore.Downloads，无需存储权限直存系统下载目录。 */
    @RequiresApi(Build.VERSION_CODES.Q)
    private object Api29 {
        fun saveToDownloads(
            context: Context,
            fileName: String,
            mimeType: String?,
            sourceFile: File,
        ): String {
            if (!sourceFile.isFile || sourceFile.length() <= 0L) {
                throw IOException("下载文件为空")
            }
            val resolver = context.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                if (!mimeType.isNullOrBlank()) {
                    put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                }
                put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IOException("无法创建下载文件")
            try {
                resolver.openOutputStream(uri)?.use { output ->
                    FileInputStream(sourceFile).use { input ->
                        input.copyTo(output)
                    }
                    output.flush()
                } ?: throw IOException("无法写入下载文件")
                val doneValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(uri, doneValues, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
            val actualName = resolver.query(
                uri,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
            return actualName?.takeIf { it.isNotBlank() } ?: fileName
        }
    }

    /** 隔离 Android 12+（API 31+）专用 API，避免低版本 ART 预验证新类。 */
    @RequiresApi(Build.VERSION_CODES.S)
    private object Api31 {
        fun getAccentColor(context: Context): Int =
            context.getColor(android.R.color.system_accent1_500)

        fun setApplicationNightMode(context: Context, mode: Int) {
            context.getSystemService(UiModeManager::class.java)
                ?.setApplicationNightMode(mode)
        }

        fun createOpenByDefaultSettingsIntent(packageUri: Uri): Intent =
            Intent(Settings.ACTION_APP_OPEN_BY_DEFAULT_SETTINGS, packageUri)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

        fun getAppLinksStatus(context: Context): Map<String, Any> {
            val manager = context.getSystemService(DomainVerificationManager::class.java)
                ?: return mapOf("supported" to false)
            val userState = try {
                manager.getDomainVerificationUserState(context.packageName)
            } catch (_: PackageManager.NameNotFoundException) {
                null
            } ?: return mapOf("supported" to false)

            val hostMap = userState.hostToStateMap
            val approvedCount = hostMap.values.count { state ->
                state == DomainVerificationUserState.DOMAIN_STATE_SELECTED ||
                    state == DomainVerificationUserState.DOMAIN_STATE_VERIFIED
            }
            return mapOf(
                "supported" to true,
                "linkHandlingAllowed" to userState.isLinkHandlingAllowed,
                "approvedCount" to approvedCount,
                "totalCount" to hostMap.size,
            )
        }
    }

    /** 隔离 Android 13+（API 33+）PackageManager 新重载，避免低版本 ART 预验证。 */
    @RequiresApi(Build.VERSION_CODES.TIRAMISU)
    private object Api33 {
        fun resolveActivity(
            packageManager: PackageManager,
            intent: Intent,
            flags: Int,
        ): ResolveInfo? = packageManager.resolveActivity(
            intent,
            PackageManager.ResolveInfoFlags.of(flags.toLong()),
        )

        fun queryIntentActivities(
            packageManager: PackageManager,
            intent: Intent,
            flags: Int,
        ): List<ResolveInfo> = packageManager.queryIntentActivities(
            intent,
            PackageManager.ResolveInfoFlags.of(flags.toLong()),
        )
    }

    companion object {
        private const val DYNAMIC_COLOR_CHANNEL =
            "io.github.loshine.flutternga/dynamic_color"
        private const val NATIVE_THEME_CHANNEL =
            "io.github.loshine.flutternga/native_theme"
        private const val DEEP_LINK_CHANNEL =
            "io.github.loshine.flutternga/deep_link"
        private const val TEXT_UNDO_CHANNEL =
            "io.github.loshine.flutternga/text_undo"
        private const val DOWNLOAD_CHANNEL =
            "io.github.loshine.flutternga/download"
        private const val UNREAD_NOTIFICATION_CHANNEL =
            "io.github.loshine.flutternga/unread_notification"
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1001
    }
}
