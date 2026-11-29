package moyi

import android.content.Context
import android.content.Intent
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 主进程侧的磁力引擎桥（2026-11-28 第一步），通道
 * moyi/magnet_engine。只做进程管理，不碰引擎本体：
 *  - filesDir：回主进程与 :magnet 进程共用的 filesDir 绝对
 *    路径（端点文件就写在这里的 magnet_engine/ 子目录）；
 *  - startService：拉起 :magnet 进程的 MagnetEngineService
 *    （带引擎 .so 路径与配置 JSON）；
 *  - stopService：停掉该服务（连带停引擎）。
 * 引擎的实际控制（加磁力/查状态/停任务）全走回环 HTTP，
 * 不经这个桥。
 */
object MagnetEngineBridge {
    fun register(messenger: BinaryMessenger, context: Context) {
        MethodChannel(messenger, "moyi/magnet_engine").setMethodCallHandler { call, result ->
            when (call.method) {
                "filesDir" -> result.success(context.filesDir.absolutePath)
                "startService" -> {
                    val enginePath = call.argument<String>("enginePath")
                    val configJson = call.argument<String>("configJson") ?: "{}"
                    if (enginePath.isNullOrEmpty()) {
                        result.error("missing_engine", "缺少引擎文件路径", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(context, MagnetEngineService::class.java).apply {
                        putExtra(MagnetEngineService.EXTRA_ENGINE_PATH, enginePath)
                        putExtra(MagnetEngineService.EXTRA_CONFIG_JSON, configJson)
                    }
                    try {
                        ContextCompat.startForegroundService(context, intent)
                        result.success(true)
                    } catch (error: Throwable) {
                        result.error(
                            "start_failed",
                            error.message ?: error.toString(), null
                        )
                    }
                }
                "stopService" -> {
                    val intent = Intent(context, MagnetEngineService::class.java)
                    context.stopService(intent)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
