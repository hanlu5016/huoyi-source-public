import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'exo_subtitle.dart';
import 'native_pane_chrome.dart';
import 'player_controls.dart';
import 'live_subtitle_engine.dart';
import 'live_subtitle_service.dart';
import 'live_subtitle_settings.dart';
import 'models.dart';
import 'playback_preferences.dart';
import 'tvbox_player_bridge.dart';

class TvboxPlaybackHandle {
  TvboxPlayerController? _controller;
  double speed = 1.0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool completed = false;
  bool buffering = false;

  /// 已缓冲位置（原生侧 bufferedPosition），供统一控件层画
  /// 进度条缓冲段；原生侧没发过时回落等于当前进度。
  Duration buffered = Duration.zero;
  int videoWidth = 0;
  int videoHeight = 0;

  /// 状态广播：统一控件层（PlayerStateFeed）订阅这一组流。
  /// 面板写状态一律走下面的 update* 方法，字段本身保留给
  /// player_screen 等既有读点直接读快照。
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _bufferingController = StreamController<bool>.broadcast();
  final _bufferedController = StreamController<Duration>.broadcast();
  final _videoSizeController = StreamController<void>.broadcast();

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration> get durationStream => _durationController.stream;
  Stream<bool> get playingStream => _playingController.stream;
  Stream<bool> get bufferingStream => _bufferingController.stream;
  Stream<Duration> get bufferedStream => _bufferedController.stream;
  Stream<void> get videoSizeStream => _videoSizeController.stream;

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

  void updateBuffered(Duration value) {
    if (buffered == value) return;
    buffered = value;
    _bufferedController.add(value);
  }

  void updateVideoSize(int width, int height) {
    if (videoWidth == width && videoHeight == height) return;
    videoWidth = width;
    videoHeight = height;
    _videoSizeController.add(null);
  }

  /// 首帧已渲染到画面（待命预热完成判据）。每次打开新 plan 前
  /// 由面板复位，首帧事件到达时置真。
  bool firstFrameReady = false;

  void attach(TvboxPlayerController controller) {
    _controller = controller;
  }

  void detach() {
    _controller = null;
  }

  Future<void> play() => _controller?.play() ?? Future.value();

  Future<void> pause() => _controller?.pause() ?? Future.value();

  Future<void> stop() => _controller?.stop() ?? Future.value();

  Future<void> seek(Duration target) =>
      _controller?.seekTo(target) ?? Future.value();

  /// 切换 EXO 播放通道（原生 decoderMode）：原生侧收到后
  /// 按当前进度、保播放态原地重开，立即生效（见原生
  /// setDecoderMode 处理）。没挂面板时静默。
  Future<void> setDecoderMode(String mode) =>
      _controller?.setDecoderMode(mode) ?? Future.value();

  Future<void> setSpeed(double value) {
    speed = value;
    return _controller?.setSpeed(value) ?? Future.value();
  }

  double get positionSeconds => position.inMilliseconds / 1000;

  double get durationSeconds => duration.inMilliseconds / 1000;
}

/// EXO（tvbox 原生面）的统一状态源：把句柄快照/广播流按
/// [PlayerStateFeed] 接口递给与 MPV 同一套控件层。EXO 没有
/// 独立的播放器音量通道，volume 给名义值 100、setVolume 为
/// 空操作（手势/系统音量走 AppDevice 通道，与核无关）。
class TvboxPlayerStateFeed implements PlayerStateFeed {
  TvboxPlayerStateFeed(this.handle);

  final TvboxPlaybackHandle handle;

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

class TvboxVideoPane extends StatefulWidget {
  const TvboxVideoPane({
    super.key,
    required this.plan,
    required this.startPosition,
    required this.autoplay,
    required this.decoderMode,
    required this.handle,
    required this.onCompleted,
    required this.onError,
    this.viewType = TvboxPlayerController.viewType,
    this.onBack,
    this.onFullscreen,
    this.isFullscreen = false,
    this.headless = false,
    this.onFirstFrame,
    this.externalChrome = false,
    this.fillScreen = false,
  });

  final PlaybackPlan? plan;
  final double startPosition;
  final bool autoplay;
  final TelevisionDecoder decoderMode;
  final TvboxPlaybackHandle handle;
  final VoidCallback onCompleted;
  final ValueChanged<String> onError;
  final String viewType;
  final VoidCallback? onBack;
  final VoidCallback? onFullscreen;
  final bool isFullscreen;

  /// 待命模式（无缝预热用）：只渲染画面本身，不画控制条/字幕/
  /// 缓冲圈，不起实时字幕服务。对调晋升为正式面时由父级把
  /// 本标志改回 false，面板补起实时字幕（见 didUpdateWidget）。
  final bool headless;

  /// 外部控件层接管（播放页正式面）：宿主在面板之上叠了与 MPV
  /// 同一套 PlayerControls，面板自带的极简控制条与缓冲圈就不画
  /// （防双条双圈），只剩画面＋字幕层。直播页/观影室等仍走
  /// 默认 false 的自带条，不受影响。
  final bool externalChrome;

  /// 首帧渲染回调（待命面报预热完成用；正式面可不传）。
  final VoidCallback? onFirstFrame;

  /// 画面铺满：true = 原生 ZOOM 放大裁边；false（默认）= FIT
  /// 整幅完整显示。主播放器传共享偏好 fillScreen；直播/一起看
  /// 等不传的面走默认 false，与 Kotlin 侧建视图缺省 FIT 一致
  /// （早先 Kotlin 写死 ZOOM 默认铺满，竖屏画面被裁，2026-11-30 改）。
  final bool fillScreen;

  @override
  State<TvboxVideoPane> createState() => _TvboxVideoPaneState();
}

class _TvboxVideoPaneState extends State<TvboxVideoPane> {
  TvboxPlayerController? _controller;
  String? _openedSession;
  String? _openedUrl;
  bool _openedAutoplay = true;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _dragging = false;
  bool _buffering = false;
  final _subtitleBuffer = ExoSubtitleBuffer();
  List<String> _subtitleLines = const [];
  // 字幕偏移：树里没有现成的字幕偏移设置项，不虚构；0 即按 CueGroup
  // 时间轴自动对齐，偏移逻辑在 ExoSubtitleBuffer 里，入口待拍板。
  static const _subtitleOffsetMs = 0;

  // 实时字幕：与内嵌字幕共用同一个叠加层，有实时字幕时优先
  // 显示实时字幕，没有时回落到内嵌字幕，不另起一层叠画。
  LiveSubtitleSettings? _liveSettings;
  LiveSubtitleService? _liveSubtitle;
  final List<StreamSubscription<dynamic>> _liveSubscriptions = [];
  String _livePartial = '';

  @override
  void initState() {
    super.initState();
    unawaited(_loadLiveSubtitleSettings());
  }

  Future<void> _loadLiveSubtitleSettings() async {
    final settings = await LiveSubtitleSettings.load();
    if (mounted) setState(() => _liveSettings = settings);
  }

  @override
  void didUpdateWidget(TvboxVideoPane oldWidget) {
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
    // 待命面晋升为正式面：开播时是待命模式、没起实时字幕，
    // 晋升后按当前进度补起，与正式面打开时的行为对齐。
    if (oldWidget.headless &&
        !widget.headless &&
        plan != null &&
        _controller != null) {
      unawaited(
        _startLiveSubtitle(plan, widget.handle.positionSeconds),
      );
    }
    // 画面铺满开关变化：立即下发原生缩放模式，不等重开播。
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
    unawaited(_stopLiveSubtitle());
    widget.handle.detach();
    unawaited(_controller?.release());
    _controller = null;
    super.dispose();
  }

  void _onViewCreated(int viewId) {
    final controller = TvboxPlayerController.attach(
      viewId,
      viewType: widget.viewType,
    );
    _controller = controller;
    widget.handle.attach(controller);
    unawaited(controller.setFillScreen(widget.fillScreen));
    _subscriptions.addAll([
      controller.positionStream.listen((position) {
        if (!mounted) return;
        widget.handle.updatePosition(position);
        _updateSubtitleLines();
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
        widget.onError(message);
      }),
      controller.cueGroupStream.listen((group) {
        if (!mounted) return;
        _subtitleBuffer.push(group);
        if (_updateSubtitleLines()) setState(() {});
      }),
      controller.firstFrameStream.listen((_) {
        if (!mounted) return;
        widget.handle.firstFrameReady = true;
        widget.onFirstFrame?.call();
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
    _subtitleBuffer.clear();
    _subtitleLines = const [];
    await _stopLiveSubtitle();
    await controller.open(
      url: plan.url,
      headers: plan.headers,
      positionMs: (startPosition * 1000).round(),
      decoderMode: widget.decoderMode.name,
      drm: plan.drm,
    );
    await controller.setSpeed(widget.handle.speed);
    await controller.setFillScreen(widget.fillScreen);
    if (!_openedAutoplay) {
      await controller.pause();
    }
    // 待命面不起实时字幕服务：同一集只能有一份识别在跑，
    // 晋升为正式面时在 didUpdateWidget 里补起。
    if (!widget.headless) {
      await _startLiveSubtitle(plan, startPosition);
    }
  }

  /// 实时字幕：只在总开关开着、平台支持、源不是播放器侧内存
  /// 密钥解密时才启动（内存密钥解密的源后台取不到音轨）。
  Future<void> _startLiveSubtitle(PlaybackPlan plan, double startPosition) async {
    final settings = _liveSettings;
    if (settings == null || !settings.enabled) return;
    if (!liveSubtitleEngineSupported) return;
    if (plan.decryptionKey.isNotEmpty) return;
    final service = LiveSubtitleService(settings: settings);
    _liveSubtitle = service;
    _liveSubscriptions.add(
      service.cueStream.listen((_) {
        if (mounted) _updateSubtitleLines();
      }),
    );
    _liveSubscriptions.add(
      service.partialStream.listen((partial) {
        if (!mounted) return;
        _livePartial = partial;
        _updateSubtitleLines();
      }),
    );
    await service.start(
      url: plan.url,
      headers: plan.headers,
      startPosition: Duration(milliseconds: (startPosition * 1000).round()),
    );
  }

  Future<void> _stopLiveSubtitle() async {
    for (final subscription in _liveSubscriptions) {
      await subscription.cancel();
    }
    _liveSubscriptions.clear();
    final service = _liveSubtitle;
    _liveSubtitle = null;
    if (service != null) await service.dispose();
    _livePartial = '';
  }

  /// 取当前播放进度对应的实时字幕行；没有则返回空，回落内嵌字幕。
  /// 有确认字幕时不画临时行，避免同一句话在两行里重复。
  List<String> _liveLinesAt(Duration position) {
    final service = _liveSubtitle;
    if (service == null || !service.isRunning) return const [];
    final cue = service.cueAt(position);
    if (cue != null) {
      return cue.displayLines();
    }
    if (_livePartial.isNotEmpty) return [_livePartial];
    return const [];
  }

  /// 按当前位置刷新应显示的字幕行；行内容变化时返回 true。
  /// 位置 tick 与 cue 到达两路都走这里，偏移只影响取组不影响 tick。
  /// 有实时字幕时优先显示实时行，否则回落到内嵌字幕。
  bool _updateSubtitleLines() {
    final liveLines = _liveLinesAt(widget.handle.position);
    final lines = liveLines.isNotEmpty
        ? liveLines
        : layoutExoSubtitleLines(
            _subtitleBuffer.activeCuesAt(
              widget.handle.position.inMilliseconds,
              offsetMs: _subtitleOffsetMs,
            ),
          );
    if (lines.length == _subtitleLines.length) {
      var same = true;
      for (var i = 0; i < lines.length; i++) {
        if (lines[i] != _subtitleLines[i]) {
          same = false;
          break;
        }
      }
      if (same) return false;
    }
    _subtitleLines = lines;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!Platform.isAndroid) {
      return const ColoredBox(color: Colors.black);
    }
    if (widget.headless) {
      // 待命面只出画面：控制条、字幕、缓冲圈一概不画，
      // 它被正式面盖在下层，用户看不见。
      return ColoredBox(
        color: Colors.black,
        child: AndroidView(
          viewType: widget.viewType,
          onPlatformViewCreated: _onViewCreated,
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // 黑底垫底：AndroidView 未出画/信箱区不许透出下层页面
        // 底色（2026-11-30 用户实报白边，与 MPV 黑底对齐；
        // Kotlin 侧 PlayerView 也已钉黑，双保险）。
        const Positioned.fill(child: ColoredBox(color: Colors.black)),
        Positioned.fill(
          child: AndroidView(
            viewType: widget.viewType,
            onPlatformViewCreated: _onViewCreated,
          ),
        ),
        // Exo 字幕只画这一层：原生 SubtitleView 已在 Kotlin 侧隐藏。
        // 放控制条之下，底边距盖过控制条，字幕不被控制条遮住。
        Positioned.fill(
          child: ExoSubtitleOverlay(lines: _subtitleLines),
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
            backKey: const ValueKey('tvbox-back'),
            fullscreenKey: const ValueKey('tvbox-fullscreen'),
            onPlayPause: () {
              if (widget.handle.playing) {
                unawaited(widget.handle.pause());
              } else {
                unawaited(widget.handle.play());
              }
            },
            onDragStateChanged: (dragging) => _dragging = dragging,
            onSeek: (target) => unawaited(widget.handle.seek(target)),
            onSeekSettled: (target) {
              // 拖进度条后重新锚一次实时字幕时间轴。
              _liveSubtitle?.reanchor(target);
            },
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
