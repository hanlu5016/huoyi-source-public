import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'mdk_player_bridge.dart';
import 'models.dart';
import 'native_pane_chrome.dart';
import 'player_controls.dart';

/// MDK 的统一状态源（与 [IjkPlayerStateFeed] 同构）。video_
/// player 没有已缓冲位置事件：buffer 回落当前进度（缓冲段不
/// 单独画），如实降级、不编造；volume 同 IJK：名义值＋空操作
/// （video_player 的值里不带音量读数）。
class MdkPlayerStateFeed implements PlayerStateFeed {
  MdkPlayerStateFeed(this.handle);

  final MdkPlaybackHandle handle;

  @override
  bool get playing => handle.playing;
  @override
  bool get buffering => handle.buffering;
  @override
  double get volume => 100;
  @override
  int get videoWidth => handle.videoWidth;
  @override
  int get videoHeight => handle.videoHeight;
  @override
  Duration get position => handle.position;
  @override
  Duration get duration => handle.duration;
  @override
  Duration get buffer => handle.position;

  @override
  Stream<bool> get playingStream => handle.playingStream;
  @override
  Stream<bool> get bufferingStream => handle.bufferingStream;
  @override
  Stream<double> get volumeStream => const Stream<double>.empty();
  @override
  Stream<void> get videoParamsStream => handle.videoSizeStream;
  @override
  Stream<Duration> get positionStream => handle.positionStream;
  @override
  Stream<Duration> get durationStream => handle.durationStream;
  @override
  Stream<Duration> get bufferStream => handle.positionStream;

  @override
  Future<void> seek(Duration position) => handle.seek(position);
  @override
  Future<void> setVolume(double volume) => Future<void>.value();
}

/// MDK 播放面（与 IjkVideoPane 同构）：控制器由面板持有，
/// 计划变了（session/url 变）就拆旧建新；面板重建遇到同一条
/// 计划时按句柄里的进度续开。打开失败一律转 onError 进宿主
/// 既有核间回退链，不静默黑屏。
class MdkVideoPane extends StatefulWidget {
  const MdkVideoPane({
    super.key,
    required this.plan,
    required this.startPosition,
    required this.autoplay,
    required this.handle,
    required this.onCompleted,
    required this.onError,
    this.onBack,
    this.onFullscreen,
    this.isFullscreen = false,
    this.externalChrome = false,
  });

  final PlaybackPlan? plan;
  final double startPosition;
  final bool autoplay;
  final MdkPlaybackHandle handle;
  final VoidCallback onCompleted;
  final ValueChanged<String> onError;
  final VoidCallback? onBack;
  final VoidCallback? onFullscreen;
  final bool isFullscreen;

  /// 外部控件层接管（播放页正式面）：宿主叠了统一控件层时，
  /// 面板自带条与缓冲圈不画（与 IjkVideoPane 同名标志）。
  final bool externalChrome;

  @override
  State<MdkVideoPane> createState() => _MdkVideoPaneState();
}

class _MdkVideoPaneState extends State<MdkVideoPane> {
  VideoPlayerController? _controller;
  String? _openedSession;
  String? _openedUrl;
  bool _openedAutoplay = true;
  bool _dragging = false;
  bool _buffering = false;
  bool _errorFired = false;
  bool _completedFired = false;

  @override
  void initState() {
    super.initState();
    final plan = widget.plan;
    if (plan != null) {
      // 面板重建（切核切回等）遇到同一条计划：从句柄当前进
      // 度续开、播停态随句柄，与 IJK 平台视图重建口径一致。
      final recreated =
          widget.handle.openedSession == plan.session &&
          widget.handle.openedUrl == plan.url;
      final startPosition = recreated
          ? widget.handle.positionSeconds
          : widget.startPosition;
      _openedSession = plan.session;
      _openedUrl = plan.url;
      _openedAutoplay = recreated ? widget.handle.playing : widget.autoplay;
      unawaited(_open(plan, startPosition));
    }
  }

  @override
  void didUpdateWidget(MdkVideoPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final plan = widget.plan;
    if (plan != null &&
        (plan.session != _openedSession || plan.url != _openedUrl)) {
      _openedSession = plan.session;
      _openedUrl = plan.url;
      _openedAutoplay = widget.autoplay;
      unawaited(_open(plan, widget.startPosition));
    }
  }

  @override
  void dispose() {
    widget.handle.detach();
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_sync);
      unawaited(controller.dispose());
    }
    super.dispose();
  }

  void _fireError(String message) {
    if (_errorFired || !mounted) return;
    _errorFired = true;
    widget.onError(message);
  }

  Future<void> _open(PlaybackPlan plan, double startPosition) async {
    widget.handle.completed = false;
    _completedFired = false;
    _errorFired = false;
    // fvp 注册（探库在前）：库不在/加载不了就不注册，直接
    // 转错误进宿主回退链，免得 fvp 内部异步回调漏异常。
    if (!MdkRegistry.ensureRegistered()) {
      _fireError('MDK 播放库加载失败，请切换其他播放器');
      return;
    }
    final old = _controller;
    if (old != null) {
      _controller = null;
      widget.handle.detach();
      old.removeListener(_sync);
      unawaited(old.dispose());
    }
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(plan.url),
      httpHeaders: plan.headers,
    );
    _controller = controller;
    widget.handle.attach(controller);
    widget.handle.openedSession = plan.session;
    widget.handle.openedUrl = plan.url;
    controller.addListener(_sync);
    try {
      await controller.initialize();
    } catch (_) {
      // 初始化失败（原生侧建播放器失败/地址不可达等）：转正
      // 常错误事件，宿主照既有口径进核间回退链并给提示。
      _fireError('MDK 播放器启动失败');
      return;
    }
    if (!mounted || _controller != controller) return;
    _sync();
    try {
      if (startPosition > 0) {
        await controller.seekTo(
          Duration(milliseconds: (startPosition * 1000).round()),
        );
      }
      await controller.setPlaybackSpeed(widget.handle.speed);
      if (_openedAutoplay) {
        await controller.play();
      } else {
        await controller.pause();
      }
    } catch (_) {
      _fireError('MDK 播放器启动失败');
    }
  }

  /// 控制器值 → 句柄镜像（与 IJK 面板订阅原生流同位）。播完
  /// 判定：video_player 没有完播事件，位置抵到时长尾 250ms
  /// 内算完播（宿主 _onMdkCompleted 还会按 2 秒口径复核是真
  /// 完播还是中途断流）。
  void _sync() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final value = controller.value;
    widget.handle.updateDuration(value.duration);
    widget.handle.updatePosition(value.position);
    widget.handle.updatePlaying(value.isPlaying);
    widget.handle.updateBuffering(value.isBuffering);
    widget.handle.updateVideoSize(
      value.size.width.round(),
      value.size.height.round(),
    );
    _buffering = value.isBuffering;
    if (value.hasError) {
      // 原始错误文本透传：宿主的核间回退分类器靠它判解码/
      // 网络/格式（与 MPV stream.error 同口径）。
      _fireError(value.errorDescription ?? '播放失败');
      return;
    }
    final duration = value.duration;
    if (!_completedFired &&
        duration > Duration.zero &&
        value.position >= duration - const Duration(milliseconds: 250)) {
      _completedFired = true;
      widget.handle.completed = true;
      widget.onCompleted();
    }
    // 拖进度时不逐帧重建（控制条内部自管拖动态），与 IJK 面
    // 板位置流的口径一致。
    if (!_dragging) setState(() {});
  }

  /// 默认铺满画框（2026-11-30 用户令，四核同口径）：把画框
  /// 按视频比例放大到恰好盖满面板、居中裁边，与 IJK 的画框
  /// 放大同一套算法（EXO 走原生 ZOOM、MPV 走 cover）。尺寸
  /// 还没到时画框＝面板大小（原样显示）。
  Widget _coverSurface() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final vw = widget.handle.videoWidth;
        final vh = widget.handle.videoHeight;
        var rectW = constraints.maxWidth;
        var rectH = constraints.maxHeight;
        if (vw > 0 && vh > 0 && rectW > 0 && rectH > 0) {
          final aspect = vw / vh;
          rectH = rectW / aspect;
          if (rectH < constraints.maxHeight) {
            rectH = constraints.maxHeight;
            rectW = rectH * aspect;
          }
        }
        final controller = _controller;
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.center,
            minWidth: rectW,
            maxWidth: rectW,
            minHeight: rectH,
            maxHeight: rectH,
            child: controller != null && controller.value.isInitialized
                ? VideoPlayer(controller)
                : const ColoredBox(color: Colors.black),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // 黑底垫底，与 MPV/EXO/IJK 对齐（防信箱区透出页面底色）。
        const Positioned.fill(child: ColoredBox(color: Colors.black)),
        Positioned.fill(child: _coverSurface()),
        // 外部控件层接管时缓冲圈由控件层同位画，面板不重复画。
        if (_buffering && !widget.externalChrome)
          const Center(
            child: SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          ),
        if (!widget.externalChrome)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: NativePaneControlBar(
              position: widget.handle.position,
              duration: widget.handle.duration,
              playing: widget.handle.playing,
              speed: widget.handle.speed,
              onBack: widget.onBack,
              onFullscreen: widget.onFullscreen,
              isFullscreen: widget.isFullscreen,
              backKey: const ValueKey('mdk-back'),
              fullscreenKey: const ValueKey('mdk-fullscreen'),
              onPlayPause: () {
                if (widget.handle.playing) {
                  unawaited(widget.handle.pause());
                } else {
                  unawaited(widget.handle.play());
                }
              },
              onDragStateChanged: (dragging) => _dragging = dragging,
              onSeek: (target) => unawaited(widget.handle.seek(target)),
              onSpeedSelected: (speed) {
                setState(() {});
                unawaited(widget.handle.setSpeed(speed));
              },
            ),
          ),
      ],
    );
  }
}
