import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/services.dart';

/// IJK（ijkplayer）的探活：原生库三件套（libijkplayer /
/// libijkffmpeg / libijksdl）在用户机（鸿蒙容器）2026-11-30
/// 实证加载不了、当日因此被删；本次随全换 OK 阵容回归，探活
/// ＋置灰是同批硬条件——建播放器之前先逐件试开，任一开不出
/// 直接判不可用（菜单置灰＋回退环跳过），不许无声失败。
class IjkLibraryProbe {
  IjkLibraryProbe._();

  static const List<String> libraries = [
    'libijkplayer.so',
    'libijkffmpeg.so',
    'libijksdl.so',
  ];

  /// ijkplayer 原生库三件套在当前进程能否全部加载（只探不建
  /// 播放器）。
  static bool probeLibrary() {
    if (!Platform.isAndroid) return false;
    for (final name in libraries) {
      try {
        ffi.DynamicLibrary.open(name).close();
      } catch (_) {
        return false;
      }
    }
    return true;
  }
}

/// IJK 可用性探活的进程级缓存：首次问时真探一次，之后同进程
/// 复用结论（原生库能不能加载在一次运行内不会变）。切核对话
/// 框/下拉在拼选项前先 ensure() 拿真值，别写死平台判断。
class IjkAvailability {
  IjkAvailability._();

  static bool? _cached;
  static Future<bool>? _inflight;

  /// 已探得的结论；还没探过回 null（调用方先乐观放行，探活
  /// 回来后自然改判）。
  static bool? get cachedOrNull => _cached;

  static Future<bool> ensure() {
    final cached = _cached;
    if (cached != null) return Future.value(cached);
    return _inflight ??= Future<bool>(() => IjkLibraryProbe.probeLibrary())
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

/// IJK 原生播放面（IjkPlayerPlugin）的通道控制器：与
/// TvboxPlayerController 同构（平台视图＋按视图编号的
/// MethodChannel），事件面按 PlayerStateFeed 的需要裁剪。
class IjkPlayerController {
  IjkPlayerController._(this._channel);

  static const String viewType = 'moyi/ijkplayer';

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
  final _firstFrameController = StreamController<void>.broadcast();
  bool _released = false;

  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration> get bufferedStream => _bufferedController.stream;
  Stream<({int width, int height})> get videoSizeStream =>
      _videoSizeController.stream;
  Stream<Duration> get durationStream => _durationController.stream;
  Stream<bool> get playingStream => _playingController.stream;
  Stream<bool> get bufferingStream => _bufferingController.stream;
  Stream<void> get completedStream => _completedController.stream;
  Stream<String> get errorStream => _errorController.stream;
  Stream<void> get firstFrameStream => _firstFrameController.stream;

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
      case 'onFirstFrame':
        _firstFrameController.add(null);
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

  /// 画面铺满：true = 画框放大盖满、居中裁边，false = 整幅
  /// 完整显示入框（与共享偏好 fillScreen 对齐，原生侧按画框
  /// 几何实现，与原 MDK 面同法）。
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
    await _firstFrameController.close();
  }
}
