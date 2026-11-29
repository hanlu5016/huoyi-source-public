import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'ijk_player_bridge.dart';
import 'models.dart';
import 'native_pane_chrome.dart';

class IjkPlaybackHandle {
  IjkPlayerController? _controller;
  double speed = 1.0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool completed = false;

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
        widget.handle.position = position;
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
    await controller.open(
      url: plan.url,
      headers: plan.headers,
      positionMs: (startPosition * 1000).round(),
    );
    await controller.setSpeed(widget.handle.speed);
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
        Positioned.fill(
          child: AndroidView(
            viewType: IjkPlayerController.viewType,
            onPlatformViewCreated: _onViewCreated,
          ),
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
