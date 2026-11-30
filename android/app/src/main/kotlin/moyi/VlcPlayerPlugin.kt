package moyi

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import org.videolan.libvlc.LibVLC
import org.videolan.libvlc.Media
import org.videolan.libvlc.MediaPlayer
import org.videolan.libvlc.util.VLCVideoLayout

const val VLC_PLAYER_VIEW_TYPE = "moyi/vlcplayer"

// libVLC 媒体从属流类型（libvlc_media_slave_type_*）：0 = 字幕。
private const val VLC_SLAVE_TYPE_SUBTITLE = 0

/**
 * VLC（libVLC）播放面：照 TvboxPlayerPlugin 的 Plugin＋Factory＋
 * View 三件套写。LibVLC 实例全局懒建单例复用（建它要加载
 * 45MB 的 libvlc.so，逐视图建既慢又浪费），MediaPlayer 每
 * 视图一个。画面由 VLCVideoLayout 承载（内含 SurfaceView），
 * 填充两档走 libVLC 自己的缩放模式：BEST_FIT＝整幅完整显示、
 * FIT_SCREEN＝放大盖满裁边，与 Dart 侧共享偏好 fillScreen 对齐。
 */
internal class VlcPlayerView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int
) : PlatformView {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "$VLC_PLAYER_VIEW_TYPE/$viewId")
    private val videoLayout = VLCVideoLayout(context).apply {
        setBackgroundColor(Color.BLACK)
    }
    private val positionHandler = Handler(Looper.getMainLooper())
    private var player: MediaPlayer? = null
    private var released = false
    private var lastDuration = 0L
    private var lastVideoWidth = 0
    private var lastVideoHeight = 0
    private var lastPlaying: Boolean? = null
    private var lastBufferingPercent = 100f
    private var firstFrameSent = false

    private val eventListener = MediaPlayer.EventListener { event ->
        if (released) return@EventListener
        when (event.type) {
            MediaPlayer.Event.Playing -> sendPlaying(true)
            MediaPlayer.Event.Paused, MediaPlayer.Event.Stopped -> sendPlaying(false)
            MediaPlayer.Event.EndReached -> {
                sendPlaying(false)
                channel.invokeMethod("onCompleted", null)
            }
            MediaPlayer.Event.EncounteredError -> {
                // libVLC 的错误不带可读文本：给宿主一个能归类的
                // 中文串，核间回退分类器据此处理（与 EXO 透传原
                // 文不同，这里没有原文可透）。
                channel.invokeMethod("onError", "播放失败（VLC 内核错误）")
            }
            MediaPlayer.Event.Buffering -> {
                lastBufferingPercent = event.buffering
                channel.invokeMethod("onBuffering", event.buffering < 100f)
            }
            MediaPlayer.Event.LengthChanged -> sendDuration(event.lengthChanged)
            MediaPlayer.Event.Vout -> {
                if (event.voutCount > 0 && !firstFrameSent) {
                    firstFrameSent = true
                    channel.invokeMethod("onFirstFrame", null)
                }
            }
        }
    }

    private val positionRunnable = object : Runnable {
        override fun run() {
            if (released) return
            val current = player
            if (current != null) {
                val time = try {
                    current.time
                } catch (_: Throwable) {
                    0L
                }
                if (time >= 0) channel.invokeMethod("onPosition", time)
                val length = try {
                    current.length
                } catch (_: Throwable) {
                    0L
                }
                if (length > 0) {
                    sendDuration(length)
                    // 已缓冲位置：libVLC 只给缓冲百分比，按
                    // 「当前进度＋剩余×百分比」折算（与控件层
                    // buffer 语义一致），100% 时即全长。
                    val buffered = if (lastBufferingPercent >= 100f) {
                        length
                    } else {
                        time + ((length - time) * lastBufferingPercent / 100f).toLong()
                    }
                    channel.invokeMethod("onBuffered", buffered)
                }
                sendPlaying(current.isPlaying)
                // 视频尺寸没有独立事件：随 tick 轮询当前视频轨。
                try {
                    val track = current.currentVideoTrack
                    if (track != null && track.width > 0 && track.height > 0 &&
                        (track.width != lastVideoWidth || track.height != lastVideoHeight)
                    ) {
                        lastVideoWidth = track.width
                        lastVideoHeight = track.height
                        channel.invokeMethod(
                            "onVideoSize",
                            mapOf("width" to track.width, "height" to track.height)
                        )
                    }
                } catch (_: Throwable) {
                    // 轨道还没就绪时取不到，下一 tick 再试。
                }
            }
            positionHandler.postDelayed(this, 500)
        }
    }

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "open" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrEmpty()) {
                            result.error("invalid_argument", "缺少播放地址", null)
                        } else {
                            val headers = readHeaders(call.argument<Map<*, *>>("headers"))
                            val position = call.argument<Number>("positionMs")?.toLong() ?: 0L
                            @Suppress("UNCHECKED_CAST")
                            val subtitles = (call.argument<List<*>>("subtitles")
                                ?.mapNotNull { it as? String }) ?: emptyList()
                            open(url, headers, position, subtitles)
                            result.success(null)
                        }
                    }
                    "play" -> {
                        player?.play()
                        result.success(null)
                    }
                    "pause" -> {
                        player?.pause()
                        result.success(null)
                    }
                    "seekTo" -> {
                        val position = call.argument<Number>("positionMs")?.toLong()
                        if (position == null) {
                            result.error("invalid_argument", "缺少进度", null)
                        } else {
                            player?.time = position
                            result.success(null)
                        }
                    }
                    "setSpeed" -> {
                        val speed = call.argument<Double>("speed")
                        if (speed == null) {
                            result.error("invalid_argument", "缺少倍速", null)
                        } else {
                            player?.setRate(speed.toFloat())
                            result.success(null)
                        }
                    }
                    "setFillScreen" -> {
                        val fill = call.argument<Boolean>("fill") ?: false
                        player?.setVideoScale(
                            if (fill) {
                                MediaPlayer.ScaleType.SURFACE_FIT_SCREEN
                            } else {
                                MediaPlayer.ScaleType.SURFACE_BEST_FIT
                            }
                        )
                        result.success(null)
                    }
                    "stop" -> {
                        player?.stop()
                        result.success(null)
                    }
                    "release" -> {
                        release()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Throwable) {
                result.error("vlc_player_error", error.message ?: error.toString(), null)
            }
        }
        positionHandler.postDelayed(positionRunnable, 500)
    }

    override fun getView(): View = videoLayout

    override fun dispose() {
        release()
    }

    private fun release() {
        if (released) return
        released = true
        positionHandler.removeCallbacks(positionRunnable)
        channel.setMethodCallHandler(null)
        val current = player
        player = null
        if (current != null) {
            try {
                current.setEventListener(null)
                current.stop()
                current.detachViews()
                current.release()
            } catch (_: Throwable) {
            }
        }
    }

    private fun sendPlaying(playing: Boolean) {
        if (lastPlaying == playing) return
        lastPlaying = playing
        channel.invokeMethod("onPlaying", playing)
    }

    private fun sendDuration(duration: Long) {
        if (duration > 0 && duration != lastDuration) {
            lastDuration = duration
            channel.invokeMethod("onDuration", duration)
        }
    }

    private fun readHeaders(raw: Map<*, *>?): Map<String, String> {
        if (raw == null) return emptyMap()
        val headers = LinkedHashMap<String, String>()
        for ((key, value) in raw) {
            if (key != null && value != null) headers[key.toString()] = value.toString()
        }
        return headers
    }

    private fun open(
        url: String,
        headers: Map<String, String>,
        positionMs: Long,
        subtitles: List<String>
    ) {
        val libVlc = VlcLibHolder.get(appContext)
        var current = player
        if (current == null) {
            current = MediaPlayer(libVlc)
            current.setEventListener(eventListener)
            current.attachViews(videoLayout, null, false, false)
            player = current
        }
        val normalized = when {
            url.startsWith("http://") || url.startsWith("https://") ||
                url.startsWith("file://") || url.startsWith("content://") -> url
            else -> "file://$url"
        }
        lastDuration = 0L
        lastVideoWidth = 0
        lastVideoHeight = 0
        lastBufferingPercent = 100f
        firstFrameSent = false
        val media = Media(libVlc, Uri.parse(normalized))
        // 硬解优先（mediacodec），解不了在 libVLC 内部回软解，
        // 不需要宿主再造通道档（与 EXO 双档分工不同，如实如此）。
        media.setHWDecoderEnabled(true, true)
        // 网络缓存压到直播可接受量级（libVLC 默认偏大，直播
        // 延迟明显）；点播同值无感。
        media.addOption(":network-caching=1000")
        // 请求头：libVLC 只认 UA 与 Referer 两个 HTTP 选项，
        // 其余头无递交口（如实降级，与 MDK 当年同类边界）。
        // 115 直链契约：计划头里带了空 UA 时也要显式发空值，
        // 把意图钉死（同 TvboxPlayerPlugin 的处理）。
        val userAgent = headers.entries
            .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value
        if (userAgent != null) {
            media.addOption(":http-user-agent=$userAgent")
        }
        val referer = headers.entries
            .firstOrNull {
                it.key.equals("Referer", ignoreCase = true) ||
                    it.key.equals("Referrer", ignoreCase = true)
            }?.value
        if (!referer.isNullOrEmpty()) {
            media.addOption(":http-referrer=$referer")
        }
        current.setMedia(media)
        media.release()
        if (positionMs > 0) {
            current.time = positionMs
        }
        current.play()
        // 外挂字幕（含 .sub/VobSub）由 libVLC 原生渲染：逐条
        // 挂载并选中第一条，其余轨用户可在原生轨选里切（宿主
        // 控件层暂不枚举 VLC 轨，见 Dart 侧说明）。
        subtitles.forEachIndexed { index, subtitleUrl ->
            try {
                current.addSlave(VLC_SLAVE_TYPE_SUBTITLE, subtitleUrl, index == 0)
            } catch (_: Throwable) {
                // 单条字幕挂载失败不挡播放。
            }
        }
    }
}

/** LibVLC 全局单例：懒建、进程级复用、不释放。 */
private object VlcLibHolder {
    @Volatile
    private var instance: LibVLC? = null

    fun get(context: Context): LibVLC {
        val existing = instance
        if (existing != null) return existing
        return synchronized(this) {
            instance ?: LibVLC(
                context.applicationContext,
                arrayListOf("--network-caching=1000")
            ).also { instance = it }
        }
    }
}

internal class VlcPlayerFactory(
    private val messenger: BinaryMessenger
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        VlcPlayerView(context, messenger, viewId)
}

class VlcPlayerPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binding.platformViewRegistry.registerViewFactory(
            VLC_PLAYER_VIEW_TYPE,
            VlcPlayerFactory(binding.binaryMessenger)
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit
}
