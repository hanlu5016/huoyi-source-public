package moyi

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.Process
import org.json.JSONObject
import java.io.File
import kotlin.concurrent.thread

/**
 * P2P 磁力引擎的承载服务，跑在 :magnet 独立进程（2026-11-28
 * 第一步）。职责只有三件：
 *  1. System.load 私有目录里的引擎 .so 并调用 EngineStart，
 *     引擎在进程内起只绑 127.0.0.1 的回环 HTTP 服务；
 *  2. 把启动结果（端口/令牌/进程号）写进 filesDir 下的
 *     magnet_engine/endpoint.json，主进程的壳读这个文件找到
 *     回环服务；启动失败写 error.json 并自停；
 *  3. 收到停止意图或服务销毁时调用 EngineStop 并清端点文件。
 *
 * 进程间只走回环 HTTP + 这个端点文件，没有别的耦合。
 * 前台服务形态是为了在鸿蒙容器/后台清理下尽量随播存活；
 * 真被杀了靠缓存目录里的分片与元数据重进续播兜底（设计第五节）。
 */
class MagnetEngineService : Service() {

    companion object {
        const val EXTRA_ENGINE_PATH = "enginePath"
        const val EXTRA_CONFIG_JSON = "configJson"
        const val ACTION_STOP = "moyi.magnet.action.STOP"

        private const val CHANNEL_ID = "magnet_engine"
        private const val NOTIFICATION_ID = 0x4d47

        fun endpointDir(context: Context): File =
            File(context.filesDir, "magnet_engine")

        fun endpointFile(context: Context): File =
            File(endpointDir(context), "endpoint.json")

        fun errorFile(context: Context): File =
            File(endpointDir(context), "error.json")
    }

    @Volatile
    private var enginePath: String = ""

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopEngine()
            stopSelf()
            return START_NOT_STICKY
        }
        val path = intent?.getStringExtra(EXTRA_ENGINE_PATH).orEmpty()
        val config = intent?.getStringExtra(EXTRA_CONFIG_JSON) ?: "{}"
        if (path.isEmpty()) {
            writeError("缺少引擎文件路径")
            stopSelf()
            return START_NOT_STICKY
        }
        enginePath = path
        startForegroundNotification()
        thread(name = "magnet-engine-start") {
            val result = try {
                MagnetEngineNative.nativeStart(path, config)
            } catch (error: Throwable) {
                writeError("引擎启动异常：${error.message ?: error.toString()}")
                stopSelf()
                return@thread
            }
            if (result.isNullOrEmpty()) {
                writeError("引擎没有返回启动结果")
                stopSelf()
                return@thread
            }
            try {
                val json = JSONObject(result)
                if (!json.optBoolean("ok")) {
                    writeError("引擎启动失败：${json.optString("error")}")
                    stopSelf()
                    return@thread
                }
                json.put("pid", Process.myPid())
                writeEndpoint(json.toString())
            } catch (error: Throwable) {
                writeError("引擎启动结果解析失败：${error.message ?: error.toString()}")
                stopSelf()
            }
        }
        return START_STICKY
    }

    override fun onDestroy() {
        stopEngine()
        super.onDestroy()
    }

    private fun stopEngine() {
        val path = enginePath
        if (path.isNotEmpty()) {
            try {
                MagnetEngineNative.nativeStop(path)
            } catch (_: Throwable) {
                // 停引擎失败不拦服务退出，进程结束即全清。
            }
        }
        endpointFile(this).delete()
    }

    private fun writeEndpoint(text: String) {
        val dir = endpointDir(this)
        dir.mkdirs()
        val tmp = File(dir, "endpoint.json.tmp")
        tmp.writeText(text)
        tmp.renameTo(endpointFile(this))
        errorFile(this).delete()
    }

    private fun writeError(message: String) {
        val dir = endpointDir(this)
        dir.mkdirs()
        val text = JSONObject().put("error", message).toString()
        val tmp = File(dir, "error.json.tmp")
        tmp.writeText(text)
        tmp.renameTo(errorFile(this))
        endpointFile(this).delete()
    }

    private fun startForegroundNotification() {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID, "磁力引擎", NotificationManager.IMPORTANCE_LOW
            )
            manager?.createNotificationChannel(channel)
        }
        val notification: Notification = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("磁力直连引擎运行中")
            .setContentText("P2P 引擎正在为磁力播放供流")
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .build()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID, notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: Throwable) {
            // 前台化失败不拦引擎启动（容器环境差异），进程仍在。
        }
    }
}
