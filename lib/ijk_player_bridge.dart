import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

class IjkPlayerController {
  IjkPlayerController._(this._channel);

  static const String viewType = 'moyi/ijkplayer';
  static bool get supported => Platform.isAndroid;

  final MethodChannel _channel;
  final _positionController = StreamController<Duration>.broadcast();
  final _durationController = StreamController<Duration>.broadcast();
  final _playingController = StreamController<bool>.broadcast();
  final _bufferingController = StreamController<bool>.broadcast();
  final _completedController = StreamController<void>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _videoSizeController =
      StreamController<({int width, int height})>.broadcast();
  bool _released = false;

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration> get durationStream => _durationController.stream;
  Stream<bool> get playingStream => _playingController.stream;
  Stream<bool> get bufferingStream => _bufferingController.stream;
  Stream<void> get completedStream => _completedController.stream;
  Stream<String> get errorStream => _errorController.stream;

  /// 视频尺寸（原生 onVideoSizeChanged 转发）：Dart 侧靠它把
  /// 画框按 cover 放大实现默认铺满；旧版原生面不发时静默。
  Stream<({int width, int height})> get videoSizeStream =>
      _videoSizeController.stream;

  static IjkPlayerController attach(int viewId) {
    final channel = MethodChannel('$viewType/$viewId');
    final controller = IjkPlayerController._(channel);
    channel.setMethodCallHandler(controller._handleEvent);
    return controller;
  }

  Future<void> _handleEvent(MethodCall call) async {
    switch (call.method) {
      case 'onPosition':
        _positionController.add(
          Duration(milliseconds: (call.arguments as num).toInt()),
        );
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
      case 'onVideoSize':
        final args = call.arguments;
        if (args is Map) {
          final width = (args['width'] as num?)?.toInt() ?? 0;
          final height = (args['height'] as num?)?.toInt() ?? 0;
          _videoSizeController.add((width: width, height: height));
        }
    }
  }

  Future<void> open({
    required String url,
    Map<String, String> headers = const {},
    int positionMs = 0,
  }) {
    if (_released) return Future.value();
    return _channel.invokeMethod('open', {
      'url': url,
      'headers': headers,
      'positionMs': positionMs,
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
    await _durationController.close();
    await _playingController.close();
    await _bufferingController.close();
    await _completedController.close();
    await _errorController.close();
    await _videoSizeController.close();
  }

  /// 原生探活通道：真加载 ijk 原生库＋真建一个 IjkMediaPlayer
  /// 再释放，成败回 bool（通道名与 IjkPlayerPlugin 注册的
  /// `moyi/ijkplayer_probe` 对齐）。仅 Android 有意义，调用方
  /// 须与 Platform.isAndroid 合并判定。
  static const MethodChannel probeChannel = MethodChannel(
    'moyi/ijkplayer_probe',
  );

  /// 探活一次。原生未接探活通道的老包回 MissingPluginException：
  /// 不因探活缺失误杀——回 true 沿用平台判断，真打开失败另有
  /// 面板兜底（_open 异常转 onError 进核间回退链）。通道回错或
  /// 超时按不可用处理。
  static Future<bool> probeNativeAvailable() async {
    try {
      final ok = await probeChannel
          .invokeMethod<bool>('probe')
          .timeout(const Duration(seconds: 5));
      return ok ?? false;
    } on MissingPluginException {
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// IJK 可用性探活的进程级缓存：首次问时真探一次，之后同进程
/// 复用结论（原生库能不能加载在一次运行内不会变）。切核对话
/// 框/下拉在拼选项前先 ensure() 拿真值，别再写死平台判断。
class IjkAvailability {
  IjkAvailability._();

  static bool? _cached;
  static Future<bool>? _inflight;

  /// 已探得的结论；还没探过回 null（调用方按平台判断先行乐
  /// 观放行，探活回来后自然改判）。
  static bool? get cachedOrNull => _cached;

  static Future<bool> ensure() {
    final cached = _cached;
    if (cached != null) return Future.value(cached);
    return _inflight ??= IjkPlayerController.probeNativeAvailable()
        .then((value) {
          _cached = value;
          _inflight = null;
          return value;
        })
        .onError((_, _) {
          _inflight = null;
          return false;
        });
  }

  /// 测试用：清掉缓存与在途探活，下一问重新探。
  static void resetForTest() {
    _cached = null;
    _inflight = null;
  }
}
