import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:fvp/fvp.dart' as fvp;
import 'package:video_player/video_player.dart';

/// MDK（fvp/libmdk）的注册与探活。
///
/// fvp 是 video_player 的平台实现替换件：`registerWith()` 一
/// 调，之后所有 VideoPlayerController 都由 libmdk 播。本树只
/// 有 MDK 面用 video_player（EXO 走原生面板、MPV 走
/// media_kit、IJK 走自有通道），所以注册只在 MDK 面首次打开
/// 时发生，不影响另外三核。
///
/// 注册前先探库：`registerWith()` 本身不立刻碰原生库，库缺失
/// 时 `Failed to load dynamic library 'libfvp.so'` 是在 fvp 内
/// 部的异步回调里抛的，外层 try/catch 兜不住（凡人侧同日实
/// 证）。探库口径与 fvp 0.39.1 自己的 `Libfvp._load` 逐字一
/// 致：Windows 用 fvp.dll、iOS/macOS 用 fvp.framework/fvp、
/// 其余 libfvp.so。探不到直接判不可用，走宿主的中文错误面＋
/// 核间回退，不再调 registerWith 免得漏异步异常。
class MdkRegistry {
  MdkRegistry._();

  static bool _registered = false;

  static bool get registered => _registered;

  /// fvp 原生库在当前进程能否加载（只探不注册）。
  static bool probeLibrary() {
    try {
      final String name;
      if (Platform.isWindows) {
        name = 'fvp.dll';
      } else if (Platform.isIOS || Platform.isMacOS) {
        name = 'fvp.framework/fvp';
      } else {
        name = 'libfvp.so';
      }
      ffi.DynamicLibrary.open(name).close();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 确保 fvp 已接管 video_player 平台实现；探库失败回
  /// false（不注册）。进程内只真注册一次。
  static bool ensureRegistered() {
    if (_registered) return true;
    if (!probeLibrary()) return false;
    fvp.registerWith();
    _registered = true;
    return true;
  }

  /// 测试用：清掉注册标记，下一问重新探库注册。
  static void resetForTest() {
    _registered = false;
  }
}

/// MDK 可用性探活的进程级缓存（与 IjkAvailability 同构）：首
/// 次问时真探一次，之后同进程复用结论（原生库能不能加载在
/// 一次运行内不会变）。切核对话框/下拉在拼选项前先 ensure()
/// 拿真值，别写死平台判断。
class MdkAvailability {
  MdkAvailability._();

  static bool? _cached;
  static Future<bool>? _inflight;

  /// 已探得的结论；还没探过回 null（调用方先乐观放行，探活
  /// 回来后自然改判）。
  static bool? get cachedOrNull => _cached;

  static Future<bool> ensure() {
    final cached = _cached;
    if (cached != null) return Future.value(cached);
    return _inflight ??= Future<bool>(() => MdkRegistry.probeLibrary())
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

/// MDK 播放句柄（与 IjkPlaybackHandle 同构）：面板把
/// VideoPlayerController 的值镜像进来，统一控件层
/// （PlayerStateFeed）订阅这里的广播流；字段保留给宿主既有
/// 读点直接读快照。openedSession/openedUrl 记面板上次打开的
/// 计划，面板重建（切核切回/全屏重建）时靠它认出「同一条」
/// 并从当前进度续开，与 IJK 面板平台视图重建时的口径一致。
class MdkPlaybackHandle {
  VideoPlayerController? _controller;
  double speed = 1.0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool completed = false;
  bool buffering = false;
  int videoWidth = 0;
  int videoHeight = 0;
  String? openedSession;
  String? openedUrl;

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

  void attach(VideoPlayerController controller) {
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
    return _controller?.setPlaybackSpeed(value) ?? Future.value();
  }

  double get positionSeconds => position.inMilliseconds / 1000;

  double get durationSeconds => duration.inMilliseconds / 1000;
}
