import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'exo_subtitle.dart';
import 'native_pane_chrome.dart';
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

  Future<void> setSpeed(double value) {
    speed = value;
    return _controller?.setSpeed(value) ?? Future.value();
  }

  double get positionSeconds => position.inMilliseconds / 1000;

  double get durationSeconds => duration.inMilliseconds / 1000;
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

  /// 首帧渲染回调（待命面报预热完成用；正式面可不传）。
  final VoidCallback? onFirstFrame;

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
    _subscriptions.addAll([
      controller.positionStream.listen((position) {
        if (!mounted) return;
        widget.handle.position = position;
        _updateSubtitleLines();
        if (!_dragging) setState(() {});
      }),
      controller.durationStream.listen((duration) {
        if (!mounted) return;
        widget.handle.duration = duration;
        setState(() {});
      }),
      controller.playingStream.listen((playing) {
        if (!mounted) return;
        widget.handle.playing = playing;
        setState(() {});
      }),
      controller.bufferingStream.listen((buffering) {
        if (!mounted) return;
        _buffering = buffering;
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
      return AndroidView(
        viewType: widget.viewType,
        onPlatformViewCreated: _onViewCreated,
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: [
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
        if (_buffering)
          const Center(
            child: SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
          ),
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
