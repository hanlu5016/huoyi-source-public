import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'ijk_player_bridge.dart';
import 'models.dart';
import 'native_pane_chrome.dart';
import 'player_controls.dart';

class IjkPlaybackHandle {
  IjkPlayerController? _controller;
  double speed = 1.0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool completed = false;
  bool buffering = false;
  int videoWidth = 0;
  int videoHeight = 0;

  /// 状态广播：统一控件层（PlayerStateFeed）订阅这一组流。
  /// 面板写状态一律走下面的 update* 方法，字段保留给既有
  /// 读点直接读快照（与 TvboxPlaybackHandle 同构）。
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _bufferingController = StreamController<bool>.broadcast();
  final _videoSizeController = StreamController<void>.broadcast();

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration> get durationStream => _durationController.stream;
  Stream<bool> get playingStream => _playingController.stream;
  Stream<bool> get bufferingStream => _bufferingController.stream;
  Stream<void> get videoSizeStream => _videoSizeController.stream;

  void updateVideoSize(int width, int height) {
    if (videoWidth == width && videoHeight == height) return;
    videoWidth = width;
    videoHeight = height;
    _videoSizeController.add(null);
  }

  void updatePosition(Duration value) {
    if (position == value) return;
    position = value;
    _positionController.add(value);
  }

  void updateDuration(Duration value) {
    if (duration == value) return;
    duration = value;
    _durationController.add(value);
  }

  void updatePlaying(bool value) {
    if (playing == value) return;
    playing = value;
    _playingController.add(value);
  }

  void updateBuffering(bool value) {
    if (buffering == value) return;
    buffering = value;
    _bufferingController.add(value);
  }

  void attach(IjkPlayerController controller) {
    _controller = controller;
  }

  void detach() {
    _controller = null;
  }

  Future<void> play() => _controller?.play() ?? Future.value();

  Future<void> pause() => _controller?.pause() ?? Future.value();

  Future<void> seek(Duration target) =>
      _controller?.seekTo(target) ?? Future.value();

  Future<void> setSpeed(double value) {
    speed = value;
    return _controller?.setSpeed(value) ?? Future.value();
  }

  double get positionSeconds => position.inMilliseconds / 1000;

  double get durationSeconds => duration.inMilliseconds / 1000;
}

/// IJK 的统一状态源（与 [TvboxPlayerStateFeed] 同构）。IJK 桥
/// 没有已缓冲位置事件：buffer 回落当前进度（缓冲段不单独画），
/// 如实降级、不编造；视频尺寸桥已转发（顶栏分辨率＋铺满画框
/// 都用它）。volume 同 EXO：名义值＋空操作。
class IjkPlayerStateFeed implements PlayerStateFeed {
  IjkPlayerStateFeed(this.handle);

  final IjkPlaybackHandle handle;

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

class IjkVideoPane extends StatefulWidget {
  const IjkVideoPane({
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
  final IjkPlaybackHandle handle;
  final VoidCallback onCompleted;
  final ValueChanged<String> onError;
  final VoidCallback? onBack;
  final VoidCallback? onFullscreen;
  final bool isFullscreen;

  /// 外部控件层接管（播放页正式面）：与 TvboxVideoPane 同名
  /// 标志——宿主叠了统一控件层时，面板自带条与缓冲圈不画。
  final bool externalChrome;

  @override
  State<IjkVideoPane> createState() => _IjkVideoPaneState();
}

class _IjkVideoPaneState extends State<IjkVideoPane> {
  IjkPlayerController? _controller;
  String? _openedSession;
  String? _openedUrl;
  bool _openedAutoplay = true;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _dragging = false;
  bool _buffering = false;

  @override
  void didUpdateWidget(IjkVideoPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final plan = widget.plan;
    if (plan != null &&
        (plan.session != _openedSession ||
            plan.url != oldWidget.plan?.url) &&
        _controller != null) {
      _openedSession = plan.session;
      _openedUrl = plan.url;
      _openedAutoplay = widget.autoplay;
      unawaited(_open(plan, widget.startPosition));
    }
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    widget.handle.detach();
    unawaited(_controller?.release());
    _controller = null;
    super.dispose();
  }

  void _onViewCreated(int viewId) {
    final controller = IjkPlayerController.attach(viewId);
    _controller = controller;
    widget.handle.attach(controller);
    _subscriptions.addAll([
      controller.positionStream.listen((position) {
        if (!mounted) return;
        widget.handle.updatePosition(position);
        if (!_dragging) setState(() {});
      }),
      controller.durationStream.listen((duration) {
        if (!mounted) return;
        widget.handle.updateDuration(duration);
        setState(() {});
      }),
      controller.playingStream.listen((playing) {
        if (!mounted) return;
        widget.handle.updatePlaying(playing);
        setState(() {});
      }),
      controller.bufferingStream.listen((buffering) {
        if (!mounted) return;
        _buffering = buffering;
        widget.handle.updateBuffering(buffering);
        setState(() {});
      }),
      controller.completedStream.listen((_) {
        if (!mounted) return;
        widget.handle.completed = true;
        widget.onCompleted();
      }),
      controller.errorStream.listen((message) {
        if (!mounted) return;
        widget.onError(message);
      }),
      controller.videoSizeStream.listen((size) {
        if (!mounted) return;
        widget.handle.updateVideoSize(size.width, size.height);
        setState(() {});
      }),
    ]);
    final plan = widget.plan;
    if (plan != null) {
      final recreated =
          _openedSession == plan.session && _openedUrl == plan.url;
      final startPosition = recreated
          ? widget.handle.positionSeconds
          : widget.startPosition;
      _openedSession = plan.session;
      _openedUrl = plan.url;
      _openedAutoplay = recreated ? widget.handle.playing : widget.autoplay;
      unawaited(_open(plan, startPosition));
    }
  }

  Future<void> _open(PlaybackPlan plan, double startPosition) async {
    final controller = _controller;
    if (controller == null) return;
    widget.handle.completed = false;
    try {
      await controller.open(
        url: plan.url,
        headers: plan.headers,
        positionMs: (startPosition * 1000).round(),
      );
      await controller.setSpeed(widget.handle.speed);
      if (!_openedAutoplay) {
        await controller.pause();
      }
    } catch (_) {
      // 打开失败（原生库加载失败/插件异常等）必须转成正常错
      // 误事件：宿主照既有口径进核间回退链并给提示。此前没
      // 兜底、又是 unawaited 调用，错误被静默吞掉，只剩黑屏。
      if (mounted) widget.onError('IJK 播放器启动失败');
    }
  }

  /// 默认铺满画框（2026-11-30 用户令，三核同口径）：ijk 在其
  /// 画框内按原始比例完整显示，把画框按视频比例放大到恰好
  /// 盖满面板、居中裁边，效果与 EXO 的原生 ZOOM、MPV 的
  /// cover 一致。尺寸还没到时画框＝面板大小（原样显示），
  /// 尺寸一到只改 OverflowBox 约束、不动组件结构，平台视图
  /// 不重建。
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
        return ClipRect(
          child: OverflowBox(
            alignment: Alignment.center,
            minWidth: rectW,
            maxWidth: rectW,
            minHeight: rectH,
            maxHeight: rectH,
            child: AndroidView(
              viewType: IjkPlayerController.viewType,
              onPlatformViewCreated: _onViewCreated,
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid) {
      return const ColoredBox(color: Colors.black);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // 黑底垫底，与 MPV/EXO 对齐（防信箱区透出页面底色）。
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
            backKey: const ValueKey('ijk-back'),
            fullscreenKey: const ValueKey('ijk-fullscreen'),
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
