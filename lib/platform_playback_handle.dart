import 'dart:async';

/// 平台视图软解核（VLC / IJK）共用的播放句柄基类：面板把各自
/// 原生控制器的值镜像进来，统一控件层（PlayerStateFeed）订阅
/// 这里的广播流；字段保留给宿主既有读点直接读快照。
///
/// 形状与 TvboxPlaybackHandle 对齐（EXO 那台句柄保持独立，本
/// 基类只服务 2026-11-30 全换新接的两个平台核，两边原生通道
/// 协议同构，没必要各写一份状态镜像）。子类只负责把
/// play/pause/seek/setSpeed 转发给自己的原生控制器。
abstract class PlatformPlaybackHandle {
  double speed = 1.0;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  bool completed = false;
  bool buffering = false;

  /// 已缓冲位置，供统一控件层画进度条缓冲段；原生侧没发过时
  /// 回落等于当前进度（Feed 侧处理）。
  Duration buffered = Duration.zero;
  int videoWidth = 0;
  int videoHeight = 0;

  /// 面板上次打开的计划标识：面板重建（切核切回/全屏重建）时
  /// 靠它认出「同一条」并从当前进度续开。
  String? openedSession;
  String? openedUrl;

  /// 首帧已渲染到画面（原生侧首帧事件到达时置真，每次打开
  /// 新计划前由面板复位）。
  bool firstFrameReady = false;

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

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration target);
  Future<void> setSpeed(double value);

  double get positionSeconds => position.inMilliseconds / 1000;

  double get durationSeconds => duration.inMilliseconds / 1000;
}
