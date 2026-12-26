package io.github.loshine.flutternga

import android.content.Context
import android.util.Log
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * 定时查询未读数。用原生实现而不是启动 Flutter 引擎，减少后台耗电。
 *
 * 只能请求 `__act=if`：`get_all` 会让服务端清零未读数，用户还没看就丢失角标。
 */
class UnreadCheckWorker(context: Context, params: WorkerParameters) :
    Worker(context, params) {

    override fun doWork(): Result {
        val context = applicationContext
        if (UnreadNotifications.isAppVisible || !UnreadNotifications.areEnabled(context)) {
            return Result.success()
        }
        val config = UnreadNotifications.loadConfig(context) ?: return Result.success()
        // 失败时不重试，等下一个周期。
        try {
            val counts = parseUnreadCounts(fetch(config))
            if (counts != null) {
                UnreadNotifications.onChecked(context, config.uid, counts)
            }
        } catch (e: IOException) {
            Log.w(TAG, "查询未读数失败: ${e.javaClass.simpleName}")
        } catch (e: JSONException) {
            Log.w(TAG, "未读数响应解析失败")
        }
        return Result.success()
    }

    private fun fetch(config: UnreadCheckConfig): String {
        val url = URL("${config.baseUrl.trimEnd('/')}/nuke.php?__output=8&__lib=noti&__act=if")
        val connection = url.openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            connection.useCaches = false
            // 不跟随重定向，避免把登录 Cookie 发到其他站点。
            connection.instanceFollowRedirects = false
            connection.setRequestProperty("Cookie", config.cookie)
            connection.setRequestProperty("Referer", "${url.protocol}://${url.authority}/")
            if (config.userAgent.isNotEmpty()) {
                connection.setRequestProperty("User-Agent", config.userAgent)
                connection.setRequestProperty("X-User-Agent", config.userAgent)
            }
            if (connection.responseCode != HttpURLConnection.HTTP_OK) {
                throw IOException("HTTP ${connection.responseCode}")
            }
            return connection.inputStream.use { it.readBytes() }.toString(charset("GBK"))
        } finally {
            connection.disconnect()
        }
    }

    private companion object {
        const val TAG = "UnreadCheckWorker"
        const val TIMEOUT_MS = 10_000
    }
}

/**
 * 解析 `{"data":{"0":{"2":回复,"3":短消息,"4":系统}}}`，字段含义同 Dart 端的 `NotificationInfo`。
 * 服务端可能把连续下标的对象写成数组。登录失效等错误响应返回 null。
 */
@Throws(JSONException::class)
internal fun parseUnreadCounts(body: String): UnreadCounts? {
    val start = body.indexOf('{')
    val end = body.lastIndexOf('}')
    if (start < 0 || end < start) return null
    val info = childAt(JSONObject(body.substring(start, end + 1)).opt("data"), 0)
    if (info !is JSONObject && info !is JSONArray) return null
    fun count(index: Int): Int = when (val value = childAt(info, index)) {
        is Number -> value.toInt()
        is String -> value.trim().toIntOrNull() ?: 0
        else -> 0
    }.coerceAtLeast(0)
    return UnreadCounts(notifications = count(2) + count(4), messages = count(3))
}

private fun childAt(node: Any?, index: Int): Any? = when (node) {
    is JSONObject -> node.opt(index.toString())
    is JSONArray -> node.opt(index)
    else -> null
}
