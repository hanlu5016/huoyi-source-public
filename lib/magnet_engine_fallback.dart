import 'dart:async';

import 'actress/actress_magnet_play.dart';
import 'magnet_engine_service.dart';

/// P2P 磁力点播的兜底判定层（2026-11-28 第一步）。
///
/// 落 SPIKE.md 第四节的 8 条触发条件（用户 2026-11-27 20:28
/// 续令「不行可以走 115 兜底」）：P2P 不是唯一路，任一条件
/// 命中就自动切回 115 离线链，用户只看到线路状态变化、不卡
/// 在播不了上。判定层与 115 三态判定同款结构：引擎客户端与
/// 115 点播链都可注入假实现，阈值是常量、单测可全覆盖。
///
/// 条件对照：
///  1 引擎未装/开关关 → P2P 线路不显示（详情页判定，不在本层）；
///  2 引擎拉起失败/回环无响应 → 切 115（服务层健康检查 3 次后
///    本层拿不到客户端即触发）；
///  3 取元数据超 30 秒 → 切 115，P2P 任务后台保留（不调
///    stopTask，拿到元数据也只留任务、不抢播）；
///  4 起播缓冲超 90 秒未达门槛 → 切 115，任务后台继续；
///  5 播放中速度持续过低 → 判定函数 shouldSwitchForLowSpeed
///    已落（纯函数+单测）；播放器内的速度采样接线要动播放器
///    遥测钩子，列第二步，本层先备好判定；
///  6 节点数为零持续 15 秒 → 切 115（任务保留）；
///  7 引擎崩溃/心跳断 → 状态连续取不到且健康检查不过 → 切
///    115；重新拉起由服务层在下次点播时做（连续崩的退避计数
///    在服务层端点/错误文件上体现，本层不重复造）；
///  8 115 已可播时排序永远 115 优先 → 详情页线路顺序口径，
///    P2P 是用户手动点的第二条路，本层不改排序。
///
/// 切换纪律：同一次点播最多自动切换 [MagnetP2pThresholds.maxSwitches]
/// 次（本层结构上只有 P2P→115 一个方向、天然不超）；切换不丢
/// 进度——起播前切换无进度可丢，播放中切换（条件 5）由播放器
/// 侧按当前秒数续播；所有切换都给中文状态行，不静默、不弹
/// 英文报错。

/// 兜底阈值（SPIKE 第四节定版，可在设置里微调的常量面）。
class MagnetP2pThresholds {
  const MagnetP2pThresholds({
    this.metadataTimeout = const Duration(seconds: 30),
    this.bufferTimeout = const Duration(seconds: 90),
    this.zeroPeerTimeout = const Duration(seconds: 15),
    this.pollInterval = const Duration(seconds: 1),
    this.maxSwitches = 2,
    this.lowSpeedWindow = const Duration(seconds: 20),
    this.lowSpeedFloorBps = 300 * 1024,
    this.lowSpeedBufferMargin = const Duration(seconds: 10),
  });

  /// 条件 3：取元数据（BEP 9）超时。
  final Duration metadataTimeout;

  /// 条件 4：起播缓冲超时。
  final Duration bufferTimeout;

  /// 条件 6：零节点持续时长。
  final Duration zeroPeerTimeout;

  /// 状态轮询间隔。
  final Duration pollInterval;

  /// 同次点播自动切换上限（防来回跳）。
  final int maxSwitches;

  /// 条件 5：低速观察窗。
  final Duration lowSpeedWindow;

  /// 条件 5：取不到码率时的兜底速度线（字节/秒）。
  final int lowSpeedFloorBps;

  /// 条件 5：缓冲余量低于此值才切。
  final Duration lowSpeedBufferMargin;
}

/// P2P 点播进行中的阶段（详情页 P2P 线路行照此显状态）。
enum MagnetP2pPhase { starting, parsing, buffering, ready, switchedToDrive, failed }

class MagnetP2pUpdate {
  const MagnetP2pUpdate(this.phase, this.message, {this.status});

  final MagnetP2pPhase phase;

  /// 中文状态行（实显，不假装）。
  final String message;
  final MagnetEngineTaskStatus? status;
}

/// 点播结论：三选一——P2P 可播（带回环地址）／已切 115（带
/// 115 链的原结论与切换说明）／两路都走不通（带中文原因）。
class MagnetP2pPlayResult {
  const MagnetP2pPlayResult._({
    this.p2pUrl,
    this.driveOutcome,
    this.switchNote = '',
    this.failureMessage = '',
    this.taskId,
  });

  factory MagnetP2pPlayResult.p2p(String url, {String? taskId}) =>
      MagnetP2pPlayResult._(p2pUrl: url, taskId: taskId);

  factory MagnetP2pPlayResult.drive(
    MagnetPlayOutcome outcome, {
    required String switchNote,
    String? taskId,
  }) => MagnetP2pPlayResult._(
    driveOutcome: outcome,
    switchNote: switchNote,
    taskId: taskId,
  );

  factory MagnetP2pPlayResult.failed(String message, {String? taskId}) =>
      MagnetP2pPlayResult._(failureMessage: message, taskId: taskId);

  /// P2P 回环流地址（非空即走 P2P 播）。
  final String? p2pUrl;

  /// 切回 115 后的点播结论（走原磁力点播链的处理口径）。
  final MagnetPlayOutcome? driveOutcome;

  /// 切换说明（中文，进详情页 P2P 线路行留痕）。
  final String switchNote;

  /// 两路都走不通时的中文原因。
  final String failureMessage;

  /// 引擎任务 id（页面销毁时停任务用；切 115 后台续传时为
  /// null 不停——条件 3/4/6 切走时任务保留，由调用方决定）。
  final String? taskId;

  bool get isP2p => p2pUrl != null && p2pUrl!.isNotEmpty;
  bool get isDrive => driveOutcome != null;
}

/// 115 兜底点播：就是现行磁力点播链（actress_magnet_play）。
typedef MagnetDriveFallback = Future<MagnetPlayOutcome> Function();

/// 引擎客户端来源：服务层 ensureRunning 成功才给得出。
typedef MagnetEngineClientProvider = Future<MagnetEngineClient?> Function();

/// 速度格式化（中文状态行用）。
String formatMagnetSpeed(int bps) {
  if (bps <= 0) return '0 KB/s';
  if (bps >= 1024 * 1024) {
    return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  return '${(bps / 1024).toStringAsFixed(0)} KB/s';
}

/// P2P 点播协调器：启动引擎 → 加磁力 → 轮询状态机 →
/// ready 给回环地址，任一兜底条件命中切 115。
class MagnetP2pCoordinator {
  MagnetP2pCoordinator({
    required MagnetEngineClientProvider clientProvider,
    required MagnetDriveFallback? fallback115,
    MagnetP2pThresholds thresholds = const MagnetP2pThresholds(),
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
  }) : _clientProvider = clientProvider,
       _fallback115 = fallback115,
       _thresholds = thresholds,
       _delay = delay ?? Future.delayed,
       _now = now ?? DateTime.now;

  final MagnetEngineClientProvider _clientProvider;
  final MagnetDriveFallback? _fallback115;
  final MagnetP2pThresholds _thresholds;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;

  /// 本次点播在引擎里的任务 id（加上后才有；页面销毁停任务用）。
  String? currentTaskId;

  /// 本次点播用到的引擎客户端（停任务用）。
  MagnetEngineClient? currentClient;

  int _switches = 0;

  /// 条件 5 的纯判定：观察窗内平均速度低于需求（取不到码率
  /// 时用兜底线）、且缓冲余量不足，才判「太慢要切」。
  static bool shouldSwitchForLowSpeed({
    required List<int> speedSamplesBps,
    required int requiredBps,
    required Duration bufferedAhead,
    MagnetP2pThresholds thresholds = const MagnetP2pThresholds(),
  }) {
    if (speedSamplesBps.isEmpty) return false;
    final avg =
        speedSamplesBps.reduce((a, b) => a + b) / speedSamplesBps.length;
    final floor = requiredBps > 0 ? requiredBps : thresholds.lowSpeedFloorBps;
    return avg < floor && bufferedAhead < thresholds.lowSpeedBufferMargin;
  }

  Future<MagnetP2pPlayResult> _switchToDrive(String note) async {
    if (_switches >= _thresholds.maxSwitches) {
      // 切换纪律：同次点播自动切换有上限，超了不再跳，
      // 直接报中文原因（本层结构上只切一次，这是防线）。
      return MagnetP2pPlayResult.failed(
        'P2P 没播成，自动切换次数已用完，稍后再试',
        taskId: currentTaskId,
      );
    }
    _switches++;
    final fallback = _fallback115;
    if (fallback == null) {
      return MagnetP2pPlayResult.failed(
        '$note；这台设备上 115 网盘也不可用，暂时播不了',
        taskId: currentTaskId,
      );
    }
    final outcome = await fallback();
    return MagnetP2pPlayResult.drive(
      outcome,
      switchNote: note,
      // 切 115 后任务在引擎里后台保留（条件 3/4/6），页面
      // 销毁时不要停它——taskId 不往结果里带。
    );
  }

  Future<MagnetP2pPlayResult> play({
    required String magnet,
    void Function(MagnetP2pUpdate)? onUpdate,
  }) async {
    _switches = 0;
    currentTaskId = null;
    currentClient = null;
    void update(MagnetP2pPhase phase, String message,
        {MagnetEngineTaskStatus? status}) {
      onUpdate?.call(MagnetP2pUpdate(phase, message, status: status));
    }

    update(MagnetP2pPhase.starting, '正在启动 P2P 引擎…');
    final client = await _clientProvider();
    if (client == null) {
      // 条件 2：引擎拉起失败/回环无响应（服务层已做 3 次
      // 健康检查），切 115。
      update(MagnetP2pPhase.switchedToDrive, 'P2P 引擎没起来，已切网盘');
      return _switchToDrive('P2P 引擎没起来，已切网盘');
    }
    currentClient = client;
    if (!await client.health()) {
      update(MagnetP2pPhase.switchedToDrive, 'P2P 引擎没响应，已切网盘');
      return _switchToDrive('P2P 引擎没响应，已切网盘');
    }
    final taskId = await client.addMagnet(magnet);
    if (taskId == null) {
      update(MagnetP2pPhase.switchedToDrive, 'P2P 加磁力失败，已切网盘');
      return _switchToDrive('P2P 加磁力失败，已切网盘');
    }
    currentTaskId = taskId;

    final startedAt = _now();
    DateTime? gotInfoAt;
    DateTime? zeroPeerSince;
    var lostStatusCount = 0;
    while (true) {
      MagnetEngineTaskStatus? status;
      try {
        status = await client.status(taskId);
      } catch (_) {
        status = null;
      }
      if (status == null) {
        // 条件 7：状态连续取不到，先复查健康；健康也不过
        // 就是引擎掉线，切 115。
        lostStatusCount++;
        if (lostStatusCount >= 2) {
          if (!await client.health()) {
            update(MagnetP2pPhase.switchedToDrive, 'P2P 引擎掉线，已切网盘');
            return _switchToDrive('P2P 引擎掉线，已切网盘');
          }
          lostStatusCount = 0;
        }
        await _delay(_thresholds.pollInterval);
        continue;
      }
      lostStatusCount = 0;
      final now = _now();
      switch (status.state) {
        case MagnetEngineTaskState.ready:
          update(MagnetP2pPhase.ready, 'P2P 已就绪，开始播放', status: status);
          return MagnetP2pPlayResult.p2p(
            client.playUrl(taskId),
            taskId: taskId,
          );
        case MagnetEngineTaskState.failed:
          update(MagnetP2pPhase.switchedToDrive, 'P2P 下载失败，已切网盘');
          return _switchToDrive('P2P 下载失败，已切网盘');
        case MagnetEngineTaskState.parsing:
          update(
            MagnetP2pPhase.parsing,
            '正在向节点取这条磁力的信息…',
            status: status,
          );
          if (now.difference(startedAt) > _thresholds.metadataTimeout) {
            // 条件 3：任务保留后台，不停。
            update(
              MagnetP2pPhase.switchedToDrive,
              '暂时取不到这条磁力的信息，已切网盘',
            );
            return _switchToDrive('暂时取不到这条磁力的信息（可能没人做种），已切网盘');
          }
        case MagnetEngineTaskState.buffering:
          gotInfoAt ??= now;
          update(
            MagnetP2pPhase.buffering,
            'P2P 缓冲中：节点 ${status.peers} 个 · ${formatMagnetSpeed(status.speedBps)}',
            status: status,
          );
          if (now.difference(gotInfoAt) > _thresholds.bufferTimeout) {
            // 条件 4：任务保留后台继续下，用户可手动切回。
            update(MagnetP2pPhase.switchedToDrive, '做种太少、速度太慢，已切网盘');
            return _switchToDrive('做种太少、速度太慢，已切网盘');
          }
        case MagnetEngineTaskState.unknown:
          update(MagnetP2pPhase.buffering, 'P2P 正在准备…', status: status);
      }
      // 条件 6：零节点持续超时（从加磁力起算，解析/缓冲都算）。
      if (status.peers <= 0) {
        zeroPeerSince ??= now;
        if (now.difference(zeroPeerSince) > _thresholds.zeroPeerTimeout) {
          update(MagnetP2pPhase.switchedToDrive, '暂无做种，已切网盘');
          return _switchToDrive('暂无做种，已切网盘');
        }
      } else {
        zeroPeerSince = null;
      }
      await _delay(_thresholds.pollInterval);
    }
  }
}
