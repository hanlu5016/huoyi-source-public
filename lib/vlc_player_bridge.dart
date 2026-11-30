import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/services.dart';

/// VLC（libVLC）的探活：libvlc.so 是 45MB 单体大库，在用户机
/// （鸿蒙容器）能否加载没有先例——照 MDK/IJK 同规格，注册/建
/// 播放器之前先用 DynamicLibrary.open 试开，开不出直接判不
/// 可用（菜单置灰＋回退环跳过），不许无声失败。
class VlcLibraryProbe {
  VlcLibraryProbe._();

  /// libvlc 原生库在当前进程能否加载（只探不建播放器）。
  static bool probeLibrary() {
    if (!Platform.isAndroid) return false;
    try {
      ffi.DynamicLibrary.open('libvlc.so').close();
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// VLC 可用性探活的进程级缓存：首次问时真探一次，之后同进程
/// 复用结论（原生库能不能加载在一次运行内不会变）。切核对话
/// 框/下拉在拼选项前先 ensure() 拿真值，别写死平台判断。
class VlcAvailability {
  VlcAvailability._();

  static bool? _cached;
  static Future<bool>? _inflight;

  /// 已探得的结论；还没探过回 null（调用方先乐观放行，探活
  /// 回来后自然改判）。
  static bool? get cachedOrNull => _cached;

  static Future<bool> ensure() {
    final cached = _cached;
    if (cached != null) return Future.value(cached);
    return _inflight ??= Future<bool>(() => VlcLibraryProbe.probeLibrary())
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

/// VLC 递不到的计划请求头（纯函数，可单测）：libVLC 只有
/// UA 与 Referer 两个 HTTP 递交口（原生侧代码实证），计划头
/// 里除这两个之外的**非空**头都递不到。返回小写头名列表，
/// 非空即表示这条流在 VLC 里可能被源站拒载或挂起，面板据此
/// 起播前预判跳过 VLC 走回退（2026-11-30 第二报兜底）。
List<String> vlcUndeliverableHeaders(Map<String, String> headers) {
  return headers.entries
      .where((entry) => entry.value.trim().isNotEmpty)
      .map((entry) => entry.key.toLowerCase())
      .where(
        (key) => key != 'user-agent' && key != 'referer' && key != 'referrer',
      )
      .toList();
}

/// VLC 原生播放面（VlcPlayerPlugin）的通道控制器：与
/// TvboxPlayerController 同构（平台视图＋按视图编号的
/// MethodChannel），事件面按 PlayerStateFeed 的需要裁剪。
class VlcPlayerController {
  VlcPlayerController._(this._channel);

  static const String viewType = 'moyi/vlcplayer';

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

  static VlcPlayerController attach(int viewId) {
    final channel = MethodChannel('$viewType/$viewId');
    final controller = VlcPlayerController._(channel);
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

  /// 打开一条流。[subtitles] 是外挂字幕地址列表：libVLC 原生
  /// 渲染字幕（含 .sub/VobSub），打开后由原生侧逐条挂载。
  Future<void> open({
    required String url,
    Map<String, String> headers = const {},
    int positionMs = 0,
    List<String> subtitles = const [],
  }) {
    if (_released) return Future.value();
    return _channel.invokeMethod('open', {
      'url': url,
      'headers': headers,
      'positionMs': positionMs,
      'subtitles': subtitles,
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

  /// 画面铺满：true = 原生 FIT_SCREEN 放大裁边，false =
  /// BEST_FIT 整幅完整显示（与共享偏好 fillScreen 对齐）。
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
