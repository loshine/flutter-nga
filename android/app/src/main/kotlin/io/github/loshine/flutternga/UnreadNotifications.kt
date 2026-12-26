package io.github.loshine.flutternga

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.concurrent.TimeUnit

/** 后台请求所需的账号与网络配置，由 Dart 端在登录、切换账号和修改设置时写入。 */
internal data class UnreadCheckConfig(
    val uid: String,
    val cookie: String,
    val baseUrl: String,
    val userAgent: String,
)

internal data class UnreadCounts(val notifications: Int, val messages: Int)

/**
 * 未读消息的后台检查与系统通知。
 *
 * 后台不读 `main.db`：Sembast 只支持单实例写入，因此把当前账号的登录信息另存一份在这里。
 * 「基线」是上次已知的未读数，由 App 内刷新和后台检查共同更新，只有超过基线才通知。
 */
internal object UnreadNotifications {
    private const val PREFS_NAME = "unread_notifications"
    private const val WORK_NAME = "unread_check"
    private const val ACTION_OPEN_INBOX = "io.github.loshine.flutternga.OPEN_INBOX"
    private const val EXTRA_LINK = "link"
    private const val GROUP_KEY = "unread"
    private const val SUMMARY_ID = 3

    /** `link` 与 Dart 端 `UnreadNotificationService.routeForLink` 对应。 */
    private enum class Kind(
        val id: Int,
        val channelId: String,
        val channelName: String,
        val title: String,
        val link: String,
    ) {
        NOTIFICATIONS(1, "unread_notifications", "提醒", "新提醒", "fnga://notifications"),
        MESSAGES(2, "unread_messages", "短消息", "新短消息", "fnga://messages");

        fun count(counts: UnreadCounts) = when (this) {
            NOTIFICATIONS -> counts.notifications
            MESSAGES -> counts.messages
        }
    }

    /** App 界面是否可见；可见时由角标提示，不查询也不弹通知。Worker 与界面在同一进程。 */
    @Volatile
    var isAppVisible = false

    @Synchronized
    fun enable(context: Context, config: UnreadCheckConfig, intervalMinutes: Long) {
        if (loadConfig(context)?.uid != config.uid) cancelAll(context)
        prefs(context).edit()
            .putString("uid", config.uid)
            .putString("cookie", config.cookie)
            .putString("baseUrl", config.baseUrl)
            .putString("userAgent", config.userAgent)
            .apply()
        val request = PeriodicWorkRequestBuilder<UnreadCheckWorker>(
            intervalMinutes,
            TimeUnit.MINUTES,
        ).setConstraints(
            Constraints.Builder()
                .setRequiredNetworkType(NetworkType.CONNECTED)
                .setRequiresBatteryNotLow(true)
                .build(),
        ).build()
        // UPDATE 保留原有的计时，每次启动 App 重复调用不会推迟下一次检查。
        WorkManager.getInstance(context).enqueueUniquePeriodicWork(
            WORK_NAME,
            ExistingPeriodicWorkPolicy.UPDATE,
            request,
        )
    }

    /** 关闭检查并删除保存的登录信息。 */
    @Synchronized
    fun disable(context: Context) {
        if (loadConfig(context) == null) return
        prefs(context).edit()
            .remove("uid")
            .remove("cookie")
            .remove("baseUrl")
            .remove("userAgent")
            .apply()
        WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
        cancelAll(context)
    }

    @Synchronized
    fun loadConfig(context: Context): UnreadCheckConfig? {
        val prefs = prefs(context)
        return UnreadCheckConfig(
            uid = prefs.getString("uid", null) ?: return null,
            cookie = prefs.getString("cookie", null) ?: return null,
            baseUrl = prefs.getString("baseUrl", null) ?: return null,
            userAgent = prefs.getString("userAgent", null).orEmpty(),
        )
    }

    /** App 内刷新未读数后更新基线，已读完的类别同时移除通知。 */
    @Synchronized
    fun updateBaseline(context: Context, uid: String, counts: UnreadCounts) {
        saveBaseline(context, uid, counts)
        cancelRead(context, counts)
    }

    /** 处理后台查到的未读数，比基线多的类别弹出通知。 */
    @Synchronized
    fun onChecked(context: Context, uid: String, counts: UnreadCounts) {
        // 请求期间可能已经切换账号、关闭通知或打开了 App。
        if (isAppVisible || loadConfig(context)?.uid != uid) return
        val baseline = loadBaseline(context, uid)
        saveBaseline(context, uid, counts)
        cancelRead(context, counts)
        // 该账号还没有基线时不知道哪些是新的，只记录不通知。
        if (baseline == null) return
        val increased = Kind.entries.filter { it.count(counts) > it.count(baseline) }
        if (increased.isEmpty()) return
        val activeIds = context.getSystemService(NotificationManager::class.java)
            .activeNotifications.map { it.id }
        for (kind in increased) notify(context, kind, kind.count(counts))
        // 两类通知会被系统折叠成一组，不提供摘要时点击折叠的通知只会打开首页。
        if (Kind.entries.all { it in increased || it.id in activeIds }) {
            notifySummary(context, increased.first())
        }
    }

    fun areEnabled(context: Context) =
        NotificationManagerCompat.from(context).areNotificationsEnabled()

    /** 从通知点击的 Intent 中取出站内链接；从最近任务重新打开时不重复跳转。 */
    fun extractLink(intent: Intent?): String? {
        if (intent?.action != ACTION_OPEN_INBOX) return null
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        val link = intent.getStringExtra(EXTRA_LINK)
        return link.takeIf { Kind.entries.any { kind -> kind.link == it } }
    }

    private fun notify(context: Context, kind: Kind, count: Int) {
        val notification = builder(context, kind, requestCode = kind.id)
            .setContentTitle(kind.title)
            .setContentText("你有 $count 条未读${kind.channelName}")
            .setNumber(count)
            .build()
        post(context, kind.id, notification)
    }

    /** 分组摘要不单独提醒，点击后打开 [latest] 对应的列表。 */
    private fun notifySummary(context: Context, latest: Kind) {
        val notification = builder(context, latest, requestCode = SUMMARY_ID)
            .setContentTitle("新消息")
            .setGroupSummary(true)
            .build()
        post(context, SUMMARY_ID, notification)
    }

    private fun builder(
        context: Context,
        kind: Kind,
        requestCode: Int,
    ): NotificationCompat.Builder {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.getSystemService(NotificationManager::class.java)
                .createNotificationChannel(
                    NotificationChannel(
                        kind.channelId,
                        kind.channelName,
                        NotificationManager.IMPORTANCE_DEFAULT,
                    ),
                )
        }
        val intent = Intent(context, MainActivity::class.java)
            .setAction(ACTION_OPEN_INBOX)
            .putExtra(EXTRA_LINK, kind.link)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return NotificationCompat.Builder(context, kind.channelId)
            .setSmallIcon(R.drawable.ic_notification)
            .setCategory(NotificationCompat.CATEGORY_SOCIAL)
            .setGroup(GROUP_KEY)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setAutoCancel(true)
            .setContentIntent(
                PendingIntent.getActivity(
                    context,
                    requestCode,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                ),
            )
    }

    private fun post(context: Context, id: Int, notification: Notification) {
        try {
            NotificationManagerCompat.from(context).notify(id, notification)
        } catch (_: SecurityException) {
            // 检查之后权限被收回。
        }
    }

    private fun cancelRead(context: Context, counts: UnreadCounts) {
        val manager = NotificationManagerCompat.from(context)
        for (kind in Kind.entries) {
            if (kind.count(counts) == 0) manager.cancel(kind.id)
        }
        // 取消摘要会连带移除同组的其他通知，全部读完后才能取消。
        if (Kind.entries.all { it.count(counts) == 0 }) manager.cancel(SUMMARY_ID)
    }

    private fun cancelAll(context: Context) = cancelRead(context, UnreadCounts(0, 0))

    private fun loadBaseline(context: Context, uid: String): UnreadCounts? {
        val prefs = prefs(context)
        if (prefs.getString("baselineUid", null) != uid) return null
        return UnreadCounts(
            prefs.getInt("baselineNotifications", 0),
            prefs.getInt("baselineMessages", 0),
        )
    }

    private fun saveBaseline(context: Context, uid: String, counts: UnreadCounts) {
        prefs(context).edit()
            .putString("baselineUid", uid)
            .putInt("baselineNotifications", counts.notifications)
            .putInt("baselineMessages", counts.messages)
            .apply()
    }

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
}
