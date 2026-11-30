package moyi

import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * 选集卡真帧提取桥：用系统 MediaMetadataRetriever 在后台线程取一帧，
 * 不建播放器、不占界面。地址直接用播放链解析出的 plan.url（含 Go
 * 本地中继解密后的 127.0.0.1 地址，解密已由中继做完，取帧侧只读
 * 明文流）；直链则把 plan.headers 一并带上（防盗链 Referer/UA）。
 *
 * 全黑帧直接判失败返回 null，调用方回落海报，不把黑图存进缓存。
 * 并发池固定 2 路，与 Dart 侧服务上限一致。
 *
 * probeDuration 是同一条数据源的只读元数据探针（剧照截帧沿时长
 * 均匀取点要用）：只回毫秒数或 null，不取帧、不改既有取帧行为。
 */
object FrameExtractorBridge {

    private const val CHANNEL = "moyi/frame_extractor"

    private val executor = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())

    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "extractFrame" && call.method != "probeDuration") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val url = call.argument<String>("url").orEmpty()
            if (url.isEmpty()) {
                result.error("frame_invalid", "缺少播放地址", null)
                return@setMethodCallHandler
            }
            val rawHeaders = call.argument<Map<*, *>>("headers")
            val headers = mutableMapOf<String, String>()
            rawHeaders?.forEach { (key, value) ->
                if (key != null && value != null) {
                    headers[key.toString()] = value.toString()
                }
            }
            if (call.method == "probeDuration") {
                // 只读元数据取时长（毫秒）：取不到回 null 而非报错——
                // 时长未知只是让调用方放弃均匀取点，不是错误。
                executor.execute {
                    val durationMs = try {
                        probeDuration(url, headers)
                    } catch (_: Throwable) {
                        null
                    }
                    mainHandler.post { result.success(durationMs) }
                }
                return@setMethodCallHandler
            }
            val positionUs = call.argument<Number>("positionUs")?.toLong() ?: 5_000_000L
            executor.execute {
                try {
                    val bytes = extractFrame(url, headers, positionUs)
                    mainHandler.post { result.success(bytes) }
                } catch (error: Throwable) {
                    val message = error.message ?: error.javaClass.simpleName
                    mainHandler.post { result.error("frame_error", message, null) }
                }
            }
        }
    }

    private fun probeDuration(
        url: String,
        headers: Map<String, String>,
    ): Long? {
        val retriever = MediaMetadataRetriever()
        try {
            if (headers.isEmpty()) {
                retriever.setDataSource(url)
            } else {
                retriever.setDataSource(url, headers)
            }
            val raw = retriever.extractMetadata(
                MediaMetadataRetriever.METADATA_KEY_DURATION,
            ) ?: return null
            val durationMs = raw.toLongOrNull() ?: return null
            return if (durationMs > 0) durationMs else null
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun extractFrame(
        url: String,
        headers: Map<String, String>,
        positionUs: Long,
    ): ByteArray? {
        val retriever = MediaMetadataRetriever()
        try {
            if (headers.isEmpty()) {
                retriever.setDataSource(url)
            } else {
                retriever.setDataSource(url, headers)
            }
            val bitmap = retriever.getFrameAtTime(
                positionUs,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
            ) ?: return null
            try {
                if (bitmap.width <= 0 || bitmap.height <= 0) return null
                if (isNearBlack(bitmap)) return null
                val out = ByteArrayOutputStream()
                if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)) {
                    return null
                }
                val bytes = out.toByteArray()
                return if (bytes.isEmpty()) null else bytes
            } finally {
                if (!bitmap.isRecycled) bitmap.recycle()
            }
        } finally {
            runCatching { retriever.release() }
        }
    }

    /**
     * 只拦“全采样点都近黑”的真黑帧：夜戏/暗场只要有一处亮点就放行。
     * 像素读不到（非常规位图配置）时不拦，宁可放行一张真帧。
     */
    private fun isNearBlack(bitmap: Bitmap): Boolean {
        try {
            val width = bitmap.width
            val height = bitmap.height
            val cols = 16
            val rows = 16
            for (row in 0 until rows) {
                for (col in 0 until cols) {
                    val x = ((col + 0.5) * width / cols).toInt().coerceIn(0, width - 1)
                    val y = ((row + 0.5) * height / rows).toInt().coerceIn(0, height - 1)
                    val pixel = bitmap.getPixel(x, y)
                    val lum = 0.299 * Color.red(pixel) +
                        0.587 * Color.green(pixel) +
                        0.114 * Color.blue(pixel)
                    if (lum >= 12) return false
                }
            }
            return true
        } catch (_: Exception) {
            return false
        }
    }
}
