/// 系统画中画的纯策略层：宽高比编码、进窗资格、通道参数与动作解析。
///
/// 主播放页与西瓜播放页原本各自内联同一套口径，这里收成一处，
/// 与原生 MainActivity 的 `configurePictureInPicture` /
/// `enterPictureInPicture` 参数面逐字对齐。红果播放页接线时也走
/// 这里，保证三个面进窗行为一致。
library;

/// 宽高比钳制边界：与两播放页既有口径一致（1/2.39 与 2.39），
/// 也是系统对画中画宽高比的接受范围。
const double pipMinAspectRatio = 1 / 2.39;
const double pipMaxAspectRatio = 2.39;

/// 宽高比未知/非法时的回退（16:9）。
const double pipFallbackAspectRatio = 16 / 9;

/// 原生 Rational 用的整数宽高对。
class PipAspectSize {
  const PipAspectSize(this.width, this.height);

  final int width;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is PipAspectSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => 'PipAspectSize($width, $height)';
}

/// 视频宽高比 → 千分比整数对：横屏 (1000·r, 1000)，竖屏反之。
/// 非有限/非正数退 16:9；超出系统接受范围先钳制再编码。
PipAspectSize pipAspectSize(double? aspectRatio) {
  final raw = (aspectRatio != null && aspectRatio.isFinite && aspectRatio > 0)
      ? aspectRatio
      : pipFallbackAspectRatio;
  final ratio = raw.clamp(pipMinAspectRatio, pipMaxAspectRatio).toDouble();
  if (ratio >= 1) {
    return PipAspectSize((1000 * ratio).round(), 1000);
  }
  return PipAspectSize(1000, (1000 / ratio).round());
}

/// 能否用画中画：与两播放页 `_canUsePictureInPicture` 既有口径一致
/// （非电视、安卓、设备支持）。
bool pipCanUse({
  required bool television,
  required bool android,
  required bool supported,
}) {
  return !television && android && supported;
}

/// 此刻能否发起进窗：在可用之上再叠播放页既有守卫
/// （未关闭、未加载中、无错误、面板未开）。
bool pipCanEnter({
  required bool canUse,
  required bool closed,
  required bool loading,
  required bool hasError,
  required bool panelOpen,
}) {
  return canUse && !closed && !loading && !hasError && !panelOpen;
}

/// `configurePictureInPicture` 的通道参数：键名与原生侧逐字对齐。
/// [enabled] = 自动进窗布防（偏好开＋可用＋正在播），原生据此提前
/// 下达 setPictureInPictureParams（S 起 autoEnter、S 以下靠
/// onUserLeaveHint 兜底）；[playing] 决定小窗动作按钮显示
/// 播放还是暂停。
Map<String, Object> pipConfigureArguments({
  required bool enabled,
  required bool playing,
  required double? aspectRatio,
}) {
  final size = pipAspectSize(aspectRatio);
  return <String, Object>{
    'enabled': enabled,
    'playing': playing,
    'width': size.width,
    'height': size.height,
  };
}

/// 小窗动作：原生 RemoteAction 经广播回到 Dart 的
/// `pictureInPictureAction` 调用，参数 {'action': 'play'|'pause'}。
enum PipRemoteAction { play, pause, unknown }

PipRemoteAction pipRemoteActionFromArguments(Object? arguments) {
  if (arguments is Map) {
    final action = arguments['action'];
    if (action == 'play') return PipRemoteAction.play;
    if (action == 'pause') return PipRemoteAction.pause;
  }
  return PipRemoteAction.unknown;
}

/// 收到小窗动作后该不该切换播放态：已在目标态时不动
/// （小窗按钮图标按建 params 时的播放态生成，可能滞后一拍）。
bool pipActionNeedsToggle(PipRemoteAction action, {required bool playing}) {
  return switch (action) {
    PipRemoteAction.play => !playing,
    PipRemoteAction.pause => playing,
    PipRemoteAction.unknown => false,
  };
}
