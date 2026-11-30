import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'alt_core_debug_log.dart';
import 'ijk_player_bridge.dart';
import 'models.dart';
import 'native_pane_chrome.dart';
import 'platform_playback_handle.dart';
import 'player_controls.dart';

/// IJK 播放句柄：转发给面板挂上的原生控制器。
class IjkPlaybackHandle extends PlatformPlaybackHandle {
  IjkPlayerController? _controller;

  void attach(IjkPlayerController controller) {
    _controller = controller;
  }

  void detach() {
    _controller = null;
  }

  @override
  Future<void> play() => _controller?.play() ?? Future.value();

  @override
  Future<void> pause() => _controller?.pause() ?? Future.value();

  @override
  Future<void> seek(Duration target) =>
      _controller?.seekTo(target) ?? Future.value();

  @override
  Future<void> setSpeed(double value) {
    speed = value;
    return _controller?.setSpeed(value) ?? Future.value();
  }
}

/// IJK 的统一状态源：把句柄快照/广播流按 [PlayerStateFeed]
/// 接口递给与 MPV 同一套控件层。IJK 没有独立的播放器音量
/// 通道，volume 给名义值 100、setVolume 为空操作（手势/系统
/// 音量走 AppDevice 通道，与核无关，与 EXO 面同口径）。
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
  Duration get buffer =>
      handle.buffered > handle.position ? handle.buffered : handle.position;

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
  Stream<Duration> get bufferStream => handle.bufferedStream;

  @override
  Future<void> seek(Duration position) => handle.seek(position);
  @override
  Future<void> setVolume(double volume) => Future<void>.value();
}

/// IJK 播放面：打开前先探活（三件套原生库任一加载不了直接
/// 转错误进宿主回退链，不建播放器、不无声黑屏——这正是它
/// 2026-11-30 早前被删的病根，回归的硬条件）；计划变了
/// （session/url 变）就经原生侧重开。外挂字幕不递交（ijk
/// 无可靠外挂字幕口），宿主在计划层给中文提示切 MPV/VLC。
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
    this.fillScreen = false,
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

  /// 外部控件层接管（播放页正式面）：宿主叠了统一控件层时，
  /// 面板自带条与缓冲圈不画。
  final bool externalChrome;

  /// 画面铺满：true = 画框放大盖满、居中裁边；false（默认）=
  /// 整幅完整显示入框。主播放器传共享偏好 fillScreen，原生
  /// 侧按画框几何实现。
  final bool fillScreen;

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
  bool _errorFired = false;

  @override
  void didUpdateWidget(IjkVideoPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    final plan = widget.plan;
    if (plan != null &&
        (plan.session != _openedSession || plan.url != _openedUrl) &&
        _controller != null) {
      _openedSession = plan.session;
      _openedUrl = plan.url;
      _openedAutoplay = widget.autoplay;
      unawaited(_open(plan, widget.startPosition));
    }
    // 画面铺满开关变化：立即下发原生画框几何，不等重开播。
    if (oldWidget.fillScreen != widget.fillScreen && _controller != null) {
      unawaited(_controller!.setFillScreen(widget.fillScreen));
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

  void _fireError(String message) {
    if (_errorFired || !mounted) return;
    _errorFired = true;
    // 原生错误落盘（与 VLC 同一份 alt_core_debug.log）。
    unawaited(
      altCoreDebugLog(
        'IJK 错误：$message url=${widget.plan?.url ?? _openedUrl ?? ''}',
      ),
    );
    widget.onError(message);
  }

  void _onViewCreated(int viewId) {
    final controller = IjkPlayerController.attach(viewId);
    _controller = controller;
    widget.handle.attach(controller);
    unawaited(controller.setFillScreen(widget.fillScreen));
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
      controller.bufferedStream.listen((buffered) {
        if (!mounted) return;
        widget.handle.updateBuffered(buffered);
      }),
      controller.videoSizeStream.listen((size) {
        if (!mounted) return;
        widget.handle.updateVideoSize(size.width, size.height);
      }),
      controller.completedStream.listen((_) {
        if (!mounted) return;
        widget.handle.completed = true;
        widget.onCompleted();
      }),
      controller.errorStream.listen((message) {
        if (!mounted) return;
        _fireError(message);
      }),
      controller.firstFrameStream.listen((_) {
        if (!mounted) return;
        widget.handle.firstFrameReady = true;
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
    widget.handle.firstFrameReady = false;
    _errorFired = false;
    // 探活在前：库加载不了就不建播放器，直接转错误进宿主
    // 回退链（回退环对探活不过的核有门控，不会再绕回来）。
    if (!await IjkAvailability.ensure()) {
      _fireError('本机 IJK 播放库加载失败');
      return;
    }
    if (!mounted || _controller != controller) return;
    await controller.open(
      url: plan.url,
      headers: plan.headers,
      positionMs: (startPosition * 1000).round(),
    );
    await controller.setSpeed(widget.handle.speed);
    await controller.setFillScreen(widget.fillScreen);
    if (!_openedAutoplay) {
      await controller.pause();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid) {
      return const ColoredBox(color: Colors.black);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // 黑底垫底：AndroidView 未出画/信箱区不许透出下层页面
        // 底色（与 EXO/MPV 面同口径）。
        const Positioned.fill(child: ColoredBox(color: Colors.black)),
        Positioned.fill(
          child: AndroidView(
            viewType: IjkPlayerController.viewType,
            onPlatformViewCreated: _onViewCreated,
          ),
        ),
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
