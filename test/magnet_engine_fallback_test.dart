import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_magnet_play.dart';
import 'package:moyi/magnet_engine_fallback.dart';
import 'package:moyi/magnet_engine_service.dart';

/// 假引擎客户端：状态脚本逐条喂，脚本耗尽后重复最后一条。
class _FakeEngineClient implements MagnetEngineClient {
  _FakeEngineClient({
    this.statuses = const [],
    this.healthResult = true,
    this.healthScript,
    this.addResult = 'task1',
    this.statusReturnsNull = false,
  });

  final List<MagnetEngineTaskStatus?> statuses;
  bool healthResult;

  /// 健康检查脚本：按调用次序返回值，耗尽后重复最后一条。
  final List<bool>? healthScript;
  final String? addResult;
  final bool statusReturnsNull;
  var statusCalls = 0;
  var stopCalls = 0;
  var healthCalls = 0;

  @override
  Future<bool> health() async {
    healthCalls++;
    final script = healthScript;
    if (script != null && script.isNotEmpty) {
      final index = healthCalls - 1;
      return script[index < script.length ? index : script.length - 1];
    }
    return healthResult;
  }

  @override
  Future<String?> addMagnet(String magnet, {List<String> peers = const []}) async =>
      addResult;

  @override
  Future<MagnetEngineTaskStatus?> status(String taskId) async {
    statusCalls++;
    if (statusReturnsNull) return null;
    if (statuses.isEmpty) return null;
    final index = statusCalls - 1;
    return statuses[index < statuses.length ? index : statuses.length - 1];
  }

  @override
  Future<void> stopTask(String taskId) async {
    stopCalls++;
  }

  @override
  String playUrl(String taskId) => 'http://127.0.0.1:9/play/$taskId?token=t';
}

/// 假时钟：delay 直接推进时间，轮询循环不用真等。
class _FakeClock {
  var _now = DateTime(2026, 11, 28);

  DateTime now() => _now;

  Future<void> delay(Duration duration) async {
    _now = _now.add(duration);
  }
}

MagnetEngineTaskStatus _status(
  MagnetEngineTaskState state, {
  int peers = 3,
  int speedBps = 1024 * 1024,
}) => MagnetEngineTaskStatus(
  state: state,
  peers: peers,
  speedBps: speedBps,
  fileSize: 1000,
  total: 1000,
);

void main() {
  group('MagnetP2pCoordinator', () {
    late _FakeClock clock;
    var fallbackCalls = 0;

    MagnetDriveFallback fallback() => () async {
      fallbackCalls++;
      return MagnetPlayOutcome.submitted('已提交 115 离线下载');
    };

    MagnetP2pCoordinator coordinator({
      required MagnetEngineClient? client,
      MagnetDriveFallback? fb,
      MagnetP2pThresholds thresholds = const MagnetP2pThresholds(
        metadataTimeout: Duration(seconds: 30),
        bufferTimeout: Duration(seconds: 90),
        zeroPeerTimeout: Duration(seconds: 15),
        pollInterval: Duration(seconds: 1),
      ),
    }) => MagnetP2pCoordinator(
      clientProvider: () async => client,
      fallback115: fb ?? fallback(),
      thresholds: thresholds,
      delay: clock.delay,
      now: clock.now,
    );

    setUp(() {
      clock = _FakeClock();
      fallbackCalls = 0;
    });

    test('ready 路径：解析→缓冲→可播，给回环地址，不切 115', () async {
      final client = _FakeEngineClient(
        statuses: [
          _status(MagnetEngineTaskState.parsing),
          _status(MagnetEngineTaskState.buffering),
          _status(MagnetEngineTaskState.ready),
        ],
      );
      final updates = <MagnetP2pUpdate>[];
      final result = await coordinator(
        client: client,
      ).play(magnet: 'magnet:?xt=urn:btih:x', onUpdate: updates.add);
      expect(result.isP2p, isTrue);
      expect(result.p2pUrl, contains('/play/task1'));
      expect(result.taskId, 'task1');
      expect(fallbackCalls, 0);
      expect(
        updates.map((u) => u.phase),
        containsAllInOrder([
          MagnetP2pPhase.starting,
          MagnetP2pPhase.parsing,
          MagnetP2pPhase.buffering,
          MagnetP2pPhase.ready,
        ]),
      );
    });

    test('条件2：引擎起不来（拿不到客户端）→ 切 115', () async {
      final result = await coordinator(client: null).play(magnet: 'magnet:?x');
      expect(result.isDrive, isTrue);
      expect(result.switchNote, contains('引擎没起来'));
      expect(fallbackCalls, 1);
    });

    test('条件2：健康检查不过 → 切 115', () async {
      final client = _FakeEngineClient(healthResult: false);
      final result = await coordinator(
        client: client,
      ).play(magnet: 'magnet:?x');
      expect(result.isDrive, isTrue);
      expect(result.switchNote, contains('引擎没响应'));
      expect(fallbackCalls, 1);
    });

    test('加磁力失败 → 切 115', () async {
      final client = _FakeEngineClient(addResult: null);
      final result = await coordinator(
        client: client,
      ).play(magnet: 'magnet:?x');
      expect(result.isDrive, isTrue);
      expect(result.switchNote, contains('加磁力失败'));
    });

    test('条件3：取元数据超 30 秒 → 切 115 且任务保留（不停任务）', () async {
      final client = _FakeEngineClient(
        statuses: [_status(MagnetEngineTaskState.parsing, peers: 2)],
      );
      final result = await coordinator(
        client: client,
      ).play(magnet: 'magnet:?x');
      expect(result.isDrive, isTrue);
      expect(result.switchNote, contains('取不到这条磁力的信息'));
      expect(fallbackCalls, 1);
      expect(client.stopCalls, 0, reason: '条件3 切走时任务要在引擎里保留');
    });

    test('条件4：缓冲超 90 秒 → 切 115 且任务保留', () async {
      final client = _FakeEngineClient(
        statuses: [_status(MagnetEngineTaskState.buffering, peers: 2)],
      );
      final result = await coordinator(
        client: client,
      ).play(magnet: 'magnet:?x');
      expect(result.isDrive, isTrue);
      expect(result.switchNote, contains('做种太少'));
      expect(client.stopCalls, 0);
    });

    test('条件6：零节点持续 15 秒 → 先于元数据超时切 115', () async {
      final client = _FakeEngineClient(
        statuses: [_status(MagnetEngineTaskState.parsing, peers: 0)],
      );
      final result = await coordinator(
        client: client,
      ).play(magnet: 'magnet:?x');
      expect(result.isDrive, isTrue);
      expect(result.switchNote, contains('暂无做种'));
      // 假时钟下应在元数据超时（30 秒）之前就切走。
      expect(client.statusCalls, lessThan(30));
    });

    test('条件7：状态连续取不到且健康不过 → 引擎掉线切 115', () async {
      // 起播前健康检查过，状态丢失复查时健康已不过。
      final client = _FakeEngineClient(
        statusReturnsNull: true,
        healthScript: const [true, false],
      );
      final result = await coordinator(
        client: client,
      ).play(magnet: 'magnet:?x');
      expect(result.isDrive, isTrue);
      expect(result.switchNote, contains('引擎掉线'));
      expect(client.healthCalls, greaterThanOrEqualTo(2));
    });

    test('引擎失败且没有 115 兜底 → 中文失败原因', () async {
      final coord = MagnetP2pCoordinator(
        clientProvider: () async => null,
        fallback115: null,
        delay: clock.delay,
        now: clock.now,
      );
      final result = await coord.play(magnet: 'magnet:?x');
      expect(result.isP2p, isFalse);
      expect(result.isDrive, isFalse);
      expect(result.failureMessage, contains('115 网盘也不可用'));
    });

    test('切换上限为 0 时不再切，直接报失败', () async {
      final coord = MagnetP2pCoordinator(
        clientProvider: () async => null,
        fallback115: fallback(),
        thresholds: const MagnetP2pThresholds(maxSwitches: 0),
        delay: clock.delay,
        now: clock.now,
      );
      final result = await coord.play(magnet: 'magnet:?x');
      expect(result.isDrive, isFalse);
      expect(result.failureMessage, contains('切换次数已用完'));
      expect(fallbackCalls, 0);
    });
  });

  group('shouldSwitchForLowSpeed（条件5 纯判定）', () {
    test('窗内平均低于兜底线且缓冲余量不足 → 切', () {
      expect(
        MagnetP2pCoordinator.shouldSwitchForLowSpeed(
          speedSamplesBps: [100 * 1024, 120 * 1024, 80 * 1024],
          requiredBps: 0,
          bufferedAhead: const Duration(seconds: 5),
        ),
        isTrue,
      );
    });

    test('缓冲余量充足 → 不切', () {
      expect(
        MagnetP2pCoordinator.shouldSwitchForLowSpeed(
          speedSamplesBps: [100 * 1024, 90 * 1024],
          requiredBps: 0,
          bufferedAhead: const Duration(seconds: 30),
        ),
        isFalse,
      );
    });

    test('速度够 → 不切；有码率按码率判', () {
      expect(
        MagnetP2pCoordinator.shouldSwitchForLowSpeed(
          speedSamplesBps: [2 * 1024 * 1024],
          requiredBps: 0,
          bufferedAhead: const Duration(seconds: 1),
        ),
        isFalse,
      );
      expect(
        MagnetP2pCoordinator.shouldSwitchForLowSpeed(
          speedSamplesBps: [400 * 1024],
          requiredBps: 500 * 1024,
          bufferedAhead: const Duration(seconds: 1),
        ),
        isTrue,
      );
    });

    test('没有采样 → 不切', () {
      expect(
        MagnetP2pCoordinator.shouldSwitchForLowSpeed(
          speedSamplesBps: const [],
          requiredBps: 0,
          bufferedAhead: Duration.zero,
        ),
        isFalse,
      );
    });
  });

  test('formatMagnetSpeed 中文状态行格式', () {
    expect(formatMagnetSpeed(0), '0 KB/s');
    expect(formatMagnetSpeed(512 * 1024), '512 KB/s');
    expect(formatMagnetSpeed(3 * 1024 * 1024), '3.0 MB/s');
  });
}
