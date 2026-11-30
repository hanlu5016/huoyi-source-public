/// 软解核（VLC/IJK）起播看门狗（纯逻辑，可单测）：计划装上后
/// 若在 [timeout] 内始终没出首帧、没进入播放、进度不动，判该
/// 核本次起播失败。
///
/// 存在理由：libVLC 在部分容器里打开流会既不报错也不出画
/// （2026-11-30 用户鸿蒙机真机实证：切 VLC 无限转圈→黑屏），
/// 而既有的播放中卡顿看门狗（PlaybackHealth）只盯「已在播但
/// 进度冻结」，对「从未起播」恒不触发；宿主原有的错误回退链
/// 又只被动等原生错误事件——挂死形态下永远等不到。这台专补
/// 起播段：宿主每秒问一次，超时即由宿主走与原生错误同一条路
/// （判失败→核间回退/错误屏），不许无限转圈或黑屏挂死。
class AltCoreStartupWatchdog {
  AltCoreStartupWatchdog({this.timeout = const Duration(seconds: 30)});

  final Duration timeout;

  String? _key;
  DateTime? _armedAt;
  bool _fired = false;

  bool get armed => _key != null;

  /// 装上一条新计划时布防。[key] 是计划标识（场次＋地址）：
  /// 同一条计划因重建重复装不重置计时，换计划才重新布防。
  void arm(String key, DateTime now) {
    if (_key == key) return;
    _key = key;
    _armedAt = now;
    _fired = false;
  }

  void disarm() {
    _key = null;
    _armedAt = null;
    _fired = false;
  }

  /// 每秒问一次：已起播（首帧/播放中/进度>0 任一为真）→ 撤防
  /// 回 false；超时仍未起播 → 只回一次 true，之后恒 false
  /// （宿主处理完失败会换计划重新布防）。
  bool check({required DateTime now, required bool started}) {
    if (_key == null || _fired) return false;
    if (started) {
      disarm();
      return false;
    }
    if (now.difference(_armedAt!) >= timeout) {
      _fired = true;
      return true;
    }
    return false;
  }
}
