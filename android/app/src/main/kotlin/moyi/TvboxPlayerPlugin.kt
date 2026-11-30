package moyi

import android.content.Context
import android.graphics.Color
import android.view.LayoutInflater
import android.os.Handler
import android.os.Looper
import android.view.View
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.text.Cue
import androidx.media3.common.text.CueGroup
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.drm.DefaultDrmSessionManager
import androidx.media3.exoplayer.drm.DrmSessionManager
import androidx.media3.exoplayer.drm.DrmSessionManagerProvider
import androidx.media3.exoplayer.drm.FrameworkMediaDrm
import androidx.media3.exoplayer.drm.LocalMediaDrmCallback
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

const val TVBOX_PLAYER_VIEW_TYPE = "moyi/tvboxplayer"
const val TVBOX_PLAYER_VIEW_TYPE_TEXTURE = "moyi/tvboxplayer_texture"

@OptIn(UnstableApi::class)
internal class SoftwarePreferredCodecSelector : MediaCodecSelector {
    override fun getDecoderInfos(
        mimeType: String,
        requiresSecureDecoder: Boolean,
        requiresTunnelingDecoder: Boolean
    ) = MediaCodecSelector.DEFAULT
        .getDecoderInfos(mimeType, requiresSecureDecoder, requiresTunnelingDecoder)
        .sortedByDescending { info ->
            info.name.startsWith("OMX.google.") || info.name.startsWith("c2.google.")
        }
}

@OptIn(UnstableApi::class)
internal class TvboxPlayerView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    texture: Boolean = false,
    viewType: String = TVBOX_PLAYER_VIEW_TYPE
) : PlatformView {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "$viewType/$viewId")
    // 渲染方式（2026-11-30 用户令）：表面版代码直建（默认
    // surface_view）；纹理版从布局 inflate（surface_type 只能
    // 经布局属性指定，Media3 无编程 setter）。
    private val playerView = (
        if (texture) {
            LayoutInflater.from(context)
                .inflate(R.layout.moyi_player_view_texture, null) as PlayerView
        } else {
            PlayerView(context)
        }
    ).apply {
        useController = false
        // 播放区底色钉死黑：未出画/信箱区不许透出下层页面底色
        // （2026-11-30 用户实报 EXO 白边，与 MPV 黑底对齐）。
        setBackgroundColor(Color.BLACK)
        setShutterBackgroundColor(Color.BLACK)
        // 默认完整显示（FIT＝整幅入框、留带黑边）：早先写死
        // ZOOM 铺满把竖屏短剧裁掉一大截（2026-11-30 用户实
        // 报），缺省就此改掉；铺满改走 Dart 侧共享偏好
        // fillScreen，经 setFillScreen 通道手动开启才 ZOOM。
        resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
        // 字幕改由 Dart 层叠放渲染（同组多 cue 不重叠），原生
        // SubtitleView 隐藏，否则同一组 cue 会画两遍。构建时验。
        subtitleView?.visibility = View.GONE
    }
    private val positionHandler = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private var released = false
    private var lastDuration = 0L
    private var lastUrl = ""
    private var lastHeaders: Map<String, String> = emptyMap()
    private var lastDecoderMode = "optimized"
    private var lastDrm: DrmArgs? = null
    private var wasPlaying = false

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            if (state == Player.STATE_READY) {
                sendDuration()
                channel.invokeMethod("onPlaying", player?.isPlaying ?: false)
            }
            if (state == Player.STATE_ENDED) {
                channel.invokeMethod("onCompleted", null)
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            channel.invokeMethod("onPlaying", isPlaying)
        }

        override fun onIsLoadingChanged(isLoading: Boolean) {
            channel.invokeMethod("onBuffering", isLoading)
        }

        // 首帧已渲染：Dart 侧无缝预热的待命播放器靠它判定预热
        // 完成（暂停在起点把首帧备好，切换时直接 play）。构建时验。
        override fun onRenderedFirstFrame() {
            channel.invokeMethod("onFirstFrame", null)
        }

        // 视频尺寸：Dart 控件层顶栏信息行要显示分辨率（与 MPV
        // 控件层同款），此前 EXO 路径没有这个数。
        override fun onVideoSizeChanged(videoSize: VideoSize) {
            channel.invokeMethod(
                "onVideoSize",
                mapOf("width" to videoSize.width, "height" to videoSize.height)
            )
        }

        override fun onPlayerError(error: PlaybackException) {
            channel.invokeMethod("onError", error.message ?: "播放失败")
        }

        // 字幕组变化时原样转发给 Dart 层叠放渲染；只实现 CueGroup
        // 这一版 onCues（已废弃的 List<Cue> 版与它同时触发，勿重复实现）。
        // 空组也转发，Dart 侧据此清掉上一组字幕。构建时验。
        override fun onCues(cueGroup: CueGroup) {
            val cueList = ArrayList<Map<String, Any?>>()
            for (cue in cueGroup.cues) {
                val text = cue.text?.toString() ?: ""
                if (text.isEmpty()) continue
                val map = HashMap<String, Any?>()
                map["text"] = text
                if (cue.line != Cue.DIMEN_UNSET) map["line"] = cue.line.toDouble()
                if (cue.position != Cue.DIMEN_UNSET) {
                    map["position"] = cue.position.toDouble()
                }
                cueList.add(map)
            }
            channel.invokeMethod(
                "onCues",
                mapOf(
                    "presentationTimeUs" to cueGroup.presentationTimeUs,
                    "cues" to cueList
                )
            )
        }
    }

    private val positionRunnable = object : Runnable {
        override fun run() {
            if (released) return
            val current = player
            if (current != null) {
                channel.invokeMethod("onPosition", current.currentPosition)
                // 已缓冲位置：Dart 控件层进度条的缓冲段要这个数
                // （与 MPV 的 buffer 同义），此前 EXO 路径没发。
                channel.invokeMethod("onBuffered", current.bufferedPosition)
                sendDuration()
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
                            val mode = call.argument<String>("decoderMode") ?: "optimized"
                            val drm = readDrm(call.argument<Map<*, *>>("drm"))
                            open(url, headers, position, mode, true, drm)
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
                            player?.seekTo(position)
                            result.success(null)
                        }
                    }
                    "setSpeed" -> {
                        val speed = call.argument<Double>("speed")
                        if (speed == null) {
                            result.error("invalid_argument", "缺少倍速", null)
                        } else {
                            player?.setPlaybackSpeed(speed.toFloat())
                            result.success(null)
                        }
                    }
                    "setFillScreen" -> {
                        val fill = call.argument<Boolean>("fill") ?: false
                        playerView.resizeMode = if (fill) {
                            AspectRatioFrameLayout.RESIZE_MODE_ZOOM
                        } else {
                            AspectRatioFrameLayout.RESIZE_MODE_FIT
                        }
                        result.success(null)
                    }
                    "setDecoderMode" -> {
                        val mode = call.argument<String>("decoderMode")
                        if (mode == null) {
                            result.error("invalid_argument", "缺少解码模式", null)
                        } else if (mode != lastDecoderMode && lastUrl.isNotEmpty()) {
                            val position = player?.currentPosition ?: 0L
                            wasPlaying = player?.isPlaying ?: false
                            open(lastUrl, lastHeaders, position, mode, wasPlaying, lastDrm)
                            result.success(null)
                        } else {
                            lastDecoderMode = mode
                            result.success(null)
                        }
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
                result.error("tvbox_player_error", error.message ?: error.toString(), null)
            }
        }
        positionHandler.postDelayed(positionRunnable, 500)
    }

    override fun getView(): View = playerView

    override fun dispose() {
        release()
    }

    private fun release() {
        if (released) return
        released = true
        positionHandler.removeCallbacks(positionRunnable)
        channel.setMethodCallHandler(null)
        player?.removeListener(listener)
        player?.release()
        player = null
        playerView.player = null
    }

    // DRM 参数（Dart 侧 PlaybackDrm.toJson 的形状）：type/key/
    // headers/forceKey。key 已在 Dart 侧归一化：服务器型是许可证
    // 地址，ClearKey 本地键是 JWK JSON 字符串（以 { 开头）。
    private data class DrmArgs(
        val type: String,
        val key: String,
        val headers: Map<String, String>,
        val forceKey: Boolean
    )

    private fun readDrm(raw: Map<*, *>?): DrmArgs? {
        if (raw == null) return null
        val type = raw["type"]?.toString()?.trim().orEmpty()
        val key = raw["key"]?.toString()?.trim().orEmpty()
        if (type.isEmpty() || key.isEmpty()) return null
        @Suppress("UNCHECKED_CAST")
        val headers = readHeaders(raw["headers"] as? Map<*, *>)
        return DrmArgs(type, key, headers, raw["forceKey"] == true)
    }

    private fun drmUuid(type: String): java.util.UUID? = when {
        type.contains("widevine", ignoreCase = true) -> C.WIDEVINE_UUID
        type.contains("playready", ignoreCase = true) -> C.PLAYREADY_UUID
        type.contains("clearkey", ignoreCase = true) -> C.CLEARKEY_UUID
        else -> null
    }

    private fun readHeaders(raw: Map<*, *>?): Map<String, String> {
        if (raw == null) return emptyMap()
        val headers = LinkedHashMap<String, String>()
        for ((key, value) in raw) {
            if (key != null && value != null) headers[key.toString()] = value.toString()
        }
        return headers
    }

    private fun renderersFactory(decoderMode: String): DefaultRenderersFactory {
        val factory = DefaultRenderersFactory(appContext)
        if (decoderMode == "software") {
            // 备用通道（EXO 播放通道，2026-11-30）：救系统通道
            // 的格式兼容——有画没声、黑屏只有声、老格式播不了。
            // 三件叠加：①软解优先的解码器选择（Google 软件
            // 解码器排前）；②解码失败自动回退——某个解码器
            // 初始化/解码失败时换其他解码器重试，而不是直接
            // 报错停播；③扩展渲染优先——构建里有扩展渲染器
            // （如 FFmpeg 音频）时优先用；当前安装包未打进
            // FFmpeg 扩展（build.gradle 只有 media3-exoplayer/
            // hls/dash/ui），此项现为无操作、留作接扩展的口，
            // 现行实际生效的是①＋②。
            factory.setMediaCodecSelector(SoftwarePreferredCodecSelector())
            factory.setEnableDecoderFallback(true)
            factory.setExtensionRendererMode(
                DefaultRenderersFactory.EXTENSION_RENDERER_MODE_PREFER
            )
        }
        return factory
    }

    private fun open(
        url: String,
        headers: Map<String, String>,
        positionMs: Long,
        decoderMode: String,
        play: Boolean,
        drm: DrmArgs? = null
    ) {
        val normalized = when {
            url.startsWith("http://") || url.startsWith("https://") ||
                url.startsWith("file://") || url.startsWith("content://") -> url
            else -> "file://$url"
        }
        lastUrl = normalized
        lastHeaders = headers
        lastDecoderMode = decoderMode
        lastDrm = drm
        lastDuration = 0L
        player?.removeListener(listener)
        player?.release()
        val httpFactory = DefaultHttpDataSource.Factory()
            .setConnectTimeoutMs(30000)
            .setReadTimeoutMs(30000)
        if (headers.isNotEmpty()) httpFactory.setDefaultRequestProperties(headers)
        // 115 直链契约：取链 UA 是空串，播放也必须发空 UA（f=1 校验）。
        // 计划头里带了空 UA 时显式 setUserAgent("")，把意图钉死在代码里，
        // 不依赖 DefaultHttpDataSource 对默认请求属性的处理顺序；空串
        // 到底在线上发成空值还是被连接层换成平台默认 UA，真机才能裁决。
        val planUserAgent = headers.entries
            .firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value
        if (planUserAgent != null && planUserAgent.isEmpty()) {
            httpFactory.setUserAgent("")
        }
        // 文本轨默认只选带语言的：MKV 内嵌 ASS 常无语言标记，须显式
        // 允许未定语言轨，否则字幕轨根本不被选中。构建时验。
        val trackSelector = DefaultTrackSelector(appContext).apply {
            parameters = buildUponParameters()
                .setRendererDisabled(C.TRACK_TYPE_TEXT, false)
                .setSelectUndeterminedTextLanguage(true)
                .build()
        }
        // DRM：按 type 选方案 UUID。服务器型（Widevine/PlayReady/
        // ClearKey 许可证端点）走 MediaItem.DrmConfiguration +
        // 默认会话管理（HttpMediaDrmCallback 向许可证地址发请求、
        // 系统 MediaDrm 真正解密）；ClearKey 本地键（JWK JSON）
        // 默认管理走不通，换 LocalMediaDrmCallback 在本地应答
        // 密钥请求。无 drm 或 type 不认时与旧行为完全一致。
        var localClearKeyJwk: ByteArray? = null
        val itemBuilder = MediaItem.Builder().setUri(normalized)
        val drmUuid = drm?.let { drmUuid(it.type) }
        if (drm != null && drmUuid != null) {
            val isLocalClearKey = drmUuid == C.CLEARKEY_UUID &&
                drm.key.trimStart().startsWith("{")
            if (isLocalClearKey) {
                localClearKeyJwk = drm.key.toByteArray(Charsets.UTF_8)
            }
            val configBuilder = MediaItem.DrmConfiguration.Builder(drmUuid)
                .setMultiSession(drmUuid != C.CLEARKEY_UUID)
                .setForceDefaultLicenseUri(drm.forceKey)
            if (!isLocalClearKey) {
                configBuilder.setLicenseUri(drm.key)
                if (drm.headers.isNotEmpty()) {
                    configBuilder.setLicenseRequestHeaders(drm.headers)
                }
            }
            itemBuilder.setDrmConfiguration(configBuilder.build())
        }
        val sourceFactory = DefaultMediaSourceFactory(httpFactory)
        val jwk = localClearKeyJwk
        if (jwk != null) {
            // 本 provider 只在本地 ClearKey（jwk 非空）时安装，进到这里的
            // 媒体项必然是 ClearKey，不再回读 DrmConfiguration 字段
            // （media3 1.4.1 的 DrmSessionManagerProvider.get 收 MediaItem，
            // 且 DrmConfiguration 无 schemeUuid 字段——云构建实证）。
            sourceFactory.setDrmSessionManagerProvider(
                object : DrmSessionManagerProvider {
                    override fun get(mediaItem: MediaItem): DrmSessionManager {
                        return DefaultDrmSessionManager.Builder()
                            .setUuidAndExoMediaDrmProvider(
                                C.CLEARKEY_UUID,
                                FrameworkMediaDrm.DEFAULT_PROVIDER
                            )
                            .setMultiSession(false)
                            .build(LocalMediaDrmCallback(jwk))
                    }
                }
            )
        }
        val current = ExoPlayer.Builder(appContext)
            .setTrackSelector(trackSelector)
            .setRenderersFactory(renderersFactory(decoderMode))
            .setMediaSourceFactory(sourceFactory)
            .build()
        player = current
        current.addListener(listener)
        playerView.player = current
        playerView.subtitleView?.visibility = View.GONE
        current.setMediaItem(itemBuilder.build())
        current.playWhenReady = play
        if (positionMs > 0) current.seekTo(positionMs)
        current.prepare()
    }

    private fun sendDuration() {
        val duration = player?.duration ?: 0L
        if (duration > 0 && duration != lastDuration) {
            lastDuration = duration
            channel.invokeMethod("onDuration", duration)
        }
    }
}

internal class TvboxPlayerFactory(
    private val messenger: BinaryMessenger,
    private val texture: Boolean = false,
    private val viewType: String = TVBOX_PLAYER_VIEW_TYPE
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        TvboxPlayerView(context, messenger, viewId, texture, viewType)
}

class TvboxPlayerPlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        binding.platformViewRegistry.registerViewFactory(
            TVBOX_PLAYER_VIEW_TYPE,
            TvboxPlayerFactory(binding.binaryMessenger)
        )
        binding.platformViewRegistry.registerViewFactory(
            TVBOX_PLAYER_VIEW_TYPE_TEXTURE,
            TvboxPlayerFactory(
                binding.binaryMessenger,
                texture = true,
                viewType = TVBOX_PLAYER_VIEW_TYPE_TEXTURE
            )
        )
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) = Unit
}
