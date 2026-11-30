package moyi

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.widget.FrameLayout
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import tv.danmaku.ijk.media.player.IMediaPlayer
import tv.danmaku.ijk.media.player.IjkMediaPlayer

const val IJK_PLAYER_VIEW_TYPE = "moyi/ijkplayer"

/**
 * IJK（ijkplayer 0.8.8）播放面：照 TvboxPlayerPlugin 的
 * Plugin＋Factory＋View 三件套写。画面是 SurfaceView，填充
 * 两档在原生侧按画框几何实现（与原 MDK 面同法）：完整显示
 * ＝画框按视频比例缩到整幅入框、居中留黑；铺满＝放大到盖满
 * 容器、居中裁边（容器 FrameLayout 剪裁溢出）。
 *
 * 原生库加载是这个核的历史病根（2026-11-30 早前在用户机加
 * 载不了被删）：Dart 侧建面前先探活置灰，这里 loadLibraries
 * 再兜一层，失败时经 onError 如实上报，不无声黑屏。
 */
internal class IjkPlayerView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int
) : PlatformView {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "$IJK_PLAYER_VIEW_TYPE/$viewId")
    private val root = FrameLayout(context).apply {
        setBackgroundColor(Color.BLACK)
    }
    private val surfaceView = SurfaceView(context)
    private val positionHandler = Handler(Looper.getMainLooper())
    private var player: IjkMediaPlayer? = null
    private var released = false
    private var prepared = false
    private var playWhenReady = true
    private var pendingSeekMs = 0L
    private var pendingSpeed = 1.0f
    private var fillScreen = false
    private var containerWidth = 0
    private var containerHeight = 0
    private var videoWidth = 0
    private var videoHeight = 0
    private var lastDuration = 0L
    private var lastPlaying: Boolean? = null
    private var lastBufferPercent = 0
    private var firstFrameSent = false

    private val positionRunnable = object : Runnable {
        override fun run() {
            if (released) return
            val current = player
            if (current != null && prepared) {
                try {
                    val position = current.currentPosition
                    if (position >= 0) channel.invokeMethod("onPosition", position)
                    val duration = current.duration
                    if (duration > 0) {
                        if (duration != lastDuration) {
                            lastDuration = duration
                            channel.invokeMethod("onDuration", duration)
                        }
                        channel.invokeMethod(
                            "onBuffered",
                            duration * lastBufferPercent / 100
                        )
                    }
                    sendPlaying(current.isPlaying)
                } catch (_: Throwable) {
                    // 播放器状态切换瞬间取值可能抛异常，下一 tick 再试。
                }
            }
            positionHandler.postDelayed(this, 500)
        }
    }

    init {
        root.addView(
            surfaceView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
                Gravity.CENTER
            )
        )
        root.addOnLayoutChangeListener { _, left, top, right, bottom, _, _, _, _ ->
            val width = right - left
            val height = bottom - top
            if (width != containerWidth || height != containerHeight) {
                containerWidth = width
                containerHeight = height
                applySurfaceSize()
            }
        }
        surfaceView.holder.addCallback(object : SurfaceHolder.Callback {
            override fun surfaceCreated(holder: SurfaceHolder) {
                try {
                    player?.setDisplay(holder)
                } catch (_: Throwable) {
                }
            }

            override fun surfaceChanged(
                holder: SurfaceHolder,
                format: Int,
                width: Int,
                height: Int
            ) = Unit

            override fun surfaceDestroyed(holder: SurfaceHolder) {
                try {
                    player?.setDisplay(null)
                } catch (_: Throwable) {
                }
            }
        })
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
                            open(url, headers, position)
                            result.success(null)
                        }
                    }
                    "play" -> {
                        playWhenReady = true
                        val current = player
                        if (current != null && prepared) {
                            try {
                                current.start()
                            } catch (_: Throwable) {
                            }
                        }
                        result.success(null)
                    }
                    "pause" -> {
                        playWhenReady = false
                        val current = player
                        if (current != null && prepared) {
                            try {
                                current.pause()
                            } catch (_: Throwable) {
                            }
                        }
                        result.success(null)
                    }
                    "seekTo" -> {
                        val position = call.argument<Number>("positionMs")?.toLong()
                        if (position == null) {
                            result.error("invalid_argument", "缺少进度", null)
                        } else {
                            val current = player
                            if (current != null && prepared) {
                                try {
                                    current.seekTo(position)
                                } catch (_: Throwable) {
                                }
                            } else {
                                pendingSeekMs = position
                            }
                            result.success(null)
                        }
                    }
                    "setSpeed" -> {
                        val speed = call.argument<Double>("speed")
                        if (speed == null) {
                            result.error("invalid_argument", "缺少倍速", null)
                        } else {
                            pendingSpeed = speed.toFloat()
                            val current = player
                            if (current != null && prepared) {
                                try {
                                    current.setSpeed(pendingSpeed)
                                } catch (_: Throwable) {
                                }
                            }
                            result.success(null)
                        }
                    }
                    "setFillScreen" -> {
                        fillScreen = call.argument<Boolean>("fill") ?: false
                        applySurfaceSize()
                        result.success(null)
                    }
                    "stop" -> {
                        val current = player
                        if (current != null) {
                            try {
                                current.stop()
                            } catch (_: Throwable) {
                            }
                            prepared = false
                        }
                        result.success(null)
                    }
                    "release" -> {
                        release()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Throwable) {
                result.error("ijk_player_error", error.message ?: error.toString(), null)
            }
        }
        positionHandler.postDelayed(positionRunnable, 500)
    }

    override fun getView(): View = root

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
                current.setDisplay(null)
                current.release()
            } catch (_: Throwable) {
            }
        }
        prepared = false
    }

    private fun sendPlaying(playing: Boolean) {
        if (lastPlaying == playing) return
        lastPlaying = playing
        channel.invokeMethod("onPlaying", playing)
    }

    private fun readHeaders(raw: Map<*, *>?): Map<String, String> {
        if (raw == null) return emptyMap()
        val headers = LinkedHashMap<String, String>()
        for ((key, value) in raw) {
            if (key != null && value != null) headers[key.toString()] = value.toString()
        }
        return headers
    }

    /// 画框几何（与原 MDK 面同口径）：完整显示时画框按视频
    /// 比例缩到恰好整幅入框；铺满时放大到盖满容器、居中裁边。
    /// 容器/视频尺寸未知时先 MATCH_PARENT 占位。
    private fun applySurfaceSize() {
        if (containerWidth <= 0 || containerHeight <= 0 ||
            videoWidth <= 0 || videoHeight <= 0
        ) {
            return
        }
        val aspect = videoWidth.toDouble() / videoHeight.toDouble()
        var rectW = containerWidth.toDouble()
        var rectH = rectW / aspect
        if (fillScreen) {
            if (rectH < containerHeight) {
                rectH = containerHeight.toDouble()
                rectW = rectH * aspect
            }
        } else {
            if (rectH > containerHeight) {
                rectH = containerHeight.toDouble()
                rectW = rectH * aspect
            }
        }
        val params = FrameLayout.LayoutParams(
            rectW.toInt().coerceAtLeast(1),
            rectH.toInt().coerceAtLeast(1),
            Gravity.CENTER
        )
        surfaceView.layoutParams = params
    }

    private fun open(url: String, headers: Map<String, String>, positionMs: Long) {
        if (!IjkLibHolder.ensureLoaded()) {
            channel.invokeMethod("onError", "本机 IJK 播放库加载失败")
            return
        }
        releasePlayerOnly()
        prepared = false
        playWhenReady = true
        pendingSeekMs = positionMs
        lastDuration = 0L
        lastBufferPercent = 0
        firstFrameSent = false
        videoWidth = 0
        videoHeight = 0
        val current = IjkMediaPlayer()
        player = current
        current.setOnPreparedListener { _ ->
            prepared = true
            try {
                val duration = current.duration
                if (duration > 0) {
                    lastDuration = duration
                    channel.invokeMethod("onDuration", duration)
                }
                if (pendingSeekMs > 0) {
                    current.seekTo(pendingSeekMs)
                    pendingSeekMs = 0L
                }
                if (pendingSpeed != 1.0f) current.setSpeed(pendingSpeed)
                if (playWhenReady) current.start()
            } catch (_: Throwable) {
            }
        }
        current.setOnCompletionListener { _ ->
            sendPlaying(false)
            channel.invokeMethod("onCompleted", null)
        }
        current.setOnErrorListener { _, what, extra ->
            // 网络类错误带上「网络」字样，宿主回退分类器据此
            // 判定（断网换核也没用，别白试）；其余给通用串。
            val message = if (extra == IMediaPlayer.MEDIA_ERROR_IO ||
                extra == IMediaPlayer.MEDIA_ERROR_TIMED_OUT
            ) {
                "网络连接失败（IJK 播放器错误 $what/$extra）"
            } else {
                "播放失败（IJK 播放器错误 $what/$extra）"
            }
            channel.invokeMethod("onError", message)
            true
        }
        current.setOnInfoListener { _, what, _ ->
            when (what) {
                IMediaPlayer.MEDIA_INFO_BUFFERING_START ->
                    channel.invokeMethod("onBuffering", true)
                IMediaPlayer.MEDIA_INFO_BUFFERING_END ->
                    channel.invokeMethod("onBuffering", false)
                IMediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START -> {
                    if (!firstFrameSent) {
                        firstFrameSent = true
                        channel.invokeMethod("onFirstFrame", null)
                    }
                }
            }
            true
        }
        current.setOnBufferingUpdateListener { _, percent ->
            lastBufferPercent = percent
        }
        current.setOnVideoSizeChangedListener { _, width, height, _, _ ->
            if (width > 0 && height > 0 &&
                (width != videoWidth || height != videoHeight)
            ) {
                videoWidth = width
                videoHeight = height
                channel.invokeMethod(
                    "onVideoSize",
                    mapOf("width" to width, "height" to height)
                )
                applySurfaceSize()
            }
        }
        try {
            // 硬解优先＋自动旋转/分辨率变更处理：救老格式与怪
            // 编码；解不了 ijk 内部回软解（FFmpeg 系）。
            current.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, "mediacodec", 1L)
            current.setOption(
                IjkMediaPlayer.OPT_CATEGORY_PLAYER,
                "mediacodec-auto-rotate",
                1L
            )
            current.setOption(
                IjkMediaPlayer.OPT_CATEGORY_PLAYER,
                "mediacodec-handle-resolution-change",
                1L
            )
            current.setOption(IjkMediaPlayer.OPT_CATEGORY_PLAYER, "opensles", 0L)
            current.setOption(
                IjkMediaPlayer.OPT_CATEGORY_FORMAT,
                "http-detect-range-support",
                0L
            )
            current.setOption(
                IjkMediaPlayer.OPT_CATEGORY_FORMAT,
                "timeout",
                30_000_000L
            )
            current.setScreenOnWhilePlaying(true)
            val holder = surfaceView.holder
            current.setDisplay(holder)
            val normalized = when {
                url.startsWith("http://") || url.startsWith("https://") ||
                    url.startsWith("file://") || url.startsWith("content://") -> url
                else -> "file://$url"
            }
            if (headers.isEmpty()) {
                current.setDataSource(appContext, Uri.parse(normalized))
            } else {
                current.setDataSource(appContext, Uri.parse(normalized), headers)
            }
            current.prepareAsync()
        } catch (error: Throwable) {
            channel.invokeMethod(
                "onError",
                "播放失败（IJK 播放器启动失败：${error.message ?: "未知错误"}）"
            )
        }
    }

    private fun releasePlayerOnly() {
        val current = player
        player = null
        if (current != null) {
            try {
                current.setDisplay(null)
                current.release()
            } catch (_: Throwable) {
            }
        }
    }
}

/** ijkplayer 原生库一次性加载：失败记住结论，别逐次重试刷异常。 */
private object IjkLibHolder {
    @Volatile
    private var loaded: Boolean? = null

    fun ensureLoaded(): Boolean {
        val existing = loaded
        if (existing != null) return existing
        return synchronized(this) {
            loaded ?: try {
                IjkMediaPlayer.loadLibrariesOnce(null)
                true
            } catch (_: Throwable) {
                false
            }.also { loaded = it }
        }
    }
}

internal class IjkPlayerFactory(
    private val messenger: BinaryMessenger
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        IjkPlayerView(context, messenger, viewId)
}

class IjkPlayerPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binding.platformViewRegistry.registerViewFactory(
            IJK_PLAYER_VIEW_TYPE,
            IjkPlayerFactory(binding.binaryMessenger)
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit
}
