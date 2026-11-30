import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'exo_render_mode.dart';
import 'exo_subtitle.dart';
import 'models.dart';

class TvboxPlayerController {
  TvboxPlayerController._(this._channel);

  static const String viewType = 'moyi/tvboxplayer';

  /// 纹理渲染版平台视图类型（原生侧从布局 inflate 出
  /// surface_type=texture_view 的 PlayerView）。
  static const String textureViewType = 'moyi/tvboxplayer_texture';

  /// 渲染方式 → 平台视图类型：切换渲染＝换视图类型，面板按
  /// 当前进度原地重开、立即生效。
  static String viewTypeForMode(ExoRenderMode mode) =>
      mode == ExoRenderMode.texture ? textureViewType : viewType;

  static bool get supported => Platform.isAndroid;

  final MethodChannel _channel;
  final _positionController = StreamController<Duration>.broadcast();
  final _bufferedController = StreamController<Duration>.broadcast();
  final _videoSizeController =
      StreamController<({int width, int height})>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _bufferingController = StreamController<bool>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _cueGroupController = StreamController<ExoSubtitleGroup>.broadcast();
  final _firstFrameController = StreamController<void>.broadcast();
  bool _released = false;

  Stream<Duration> get positionStream => _positionController.stream;

  /// 已缓冲位置（原生侧随位置 tick 转发 bufferedPosition），
  /// 供统一控件层画进度条缓冲段；旧版原生面不发时此流静默，
  /// 控件层回落用当前进度代替。
  Stream<Duration> get bufferedStream => _bufferedController.stream;

  /// 视频尺寸变化（原生侧 onVideoSizeChanged 转发），供统一
  /// 控件层顶栏信息行显示分辨率；旧版原生面不发时此流静默。
  Stream<({int width, int height})> get videoSizeStream =>
      _videoSizeController.stream;
  Stream<Duration> get durationStream => _durationController.stream;
  Stream<bool> get playingStream => _playingController.stream;
  Stream<bool> get bufferingStream => _bufferingController.stream;
  Stream<void> get completedStream => _completedController.stream;
  Stream<String> get errorStream => _errorController.stream;
  Stream<ExoSubtitleGroup> get cueGroupStream => _cueGroupController.stream;

  /// 首帧已渲染到画面（原生侧 onRenderedFirstFrame 转发）。
  /// 无缝预热的待命播放器靠它判定「预热完成，可以对调」。
  Stream<void> get firstFrameStream => _firstFrameController.stream;

  static TvboxPlayerController attach(
    int viewId, {
    String viewType = viewType,
  }) {
    final channel = MethodChannel('$viewType/$viewId');
    final controller = TvboxPlayerController._(channel);
    channel.setMethodCallHandler(controller._handleEvent);
    return controller;
  }

  Future<void> _handleEvent(MethodCall call) async {
    switch (call.method) {
      case 'onPosition':
        _positionController.add(
          Duration(milliseconds: (call.arguments as num).toInt()),
        );
      case 'onBuffered':
        _bufferedController.add(
          Duration(milliseconds: (call.arguments as num).toInt()),
        );
      case 'onVideoSize':
        final args = call.arguments;
        if (args is Map) {
          final width = (args['width'] as num?)?.toInt() ?? 0;
          final height = (args['height'] as num?)?.toInt() ?? 0;
          _videoSizeController.add((width: width, height: height));
        }
      case 'onDuration':
        _durationController.add(
          Duration(milliseconds: (call.arguments as num).toInt()),
        );
      case 'onPlaying':
        _playingController.add(call.arguments as bool);
      case 'onBuffering':
        _bufferingController.add(call.arguments as bool);
      case 'onCompleted':
        _completedController.add(null);
      case 'onError':
        _errorController.add(call.arguments as String? ?? '播放失败');
      case 'onCues':
        final group = ExoSubtitleGroup.fromChannelMap(call.arguments);
        if (group != null) _cueGroupController.add(group);
      case 'onFirstFrame':
        _firstFrameController.add(null);
    }
  }

  Future<void> open({
    required String url,
    Map<String, String> headers = const {},
    int positionMs = 0,
    String decoderMode = 'optimized',
    PlaybackDrm? drm,
  }) {
    if (_released) return Future.value();
    return _channel.invokeMethod('open', {
      'url': url,
      'headers': headers,
      'positionMs': positionMs,
      'decoderMode': decoderMode,
      // DRM 信息（可空）：原生侧据此给 MediaItem 配
      // DrmConfiguration / ClearKey 本地会话；null 时与旧行为一致。
      'drm': drm?.toJson(),
    });
  }

  Future<void> play() {
    if (_released) return Future.value();
    return _channel.invokeMethod('play');
  }

  Future<void> pause() {
    if (_released) return Future.value();
    return _channel.invokeMethod('pause');
  }

  Future<void> seekTo(Duration position) {
    if (_released) return Future.value();
    return _channel.invokeMethod('seekTo', {
      'positionMs': position.inMilliseconds,
    });
  }

  Future<void> setSpeed(double speed) {
    if (_released) return Future.value();
    return _channel.invokeMethod('setSpeed', {'speed': speed});
  }

  Future<void> setDecoderMode(String mode) {
    if (_released) return Future.value();
    return _channel.invokeMethod('setDecoderMode', {'decoderMode': mode});
  }

  /// 画面铺满：true = 原生 ZOOM 放大裁边，false = FIT 完整显示。
  Future<void> setFillScreen(bool fill) {
    if (_released) return Future.value();
    return _channel.invokeMethod('setFillScreen', {'fill': fill});
  }

  Future<void> stop() {
    if (_released) return Future.value();
    return _channel.invokeMethod('stop');
  }

  Future<void> release() async {
    if (_released) return;
    _released = true;
    try {
      await _channel.invokeMethod('release');
    } catch (_) {}
    await _positionController.close();
    await _bufferedController.close();
    await _videoSizeController.close();
    await _durationController.close();
    await _playingController.close();
    await _bufferingController.close();
    await _completedController.close();
    await _errorController.close();
    await _cueGroupController.close();
    await _firstFrameController.close();
  }
}
