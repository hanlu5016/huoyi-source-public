import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/actress/actress_av_style.dart';
import 'package:moyi/actress/actress_magnet_enrich.dart';
import 'package:moyi/actress/actress_magnet_play.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/cloud_drive/cloud_115_offline.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart';
import 'package:moyi/magnet_engine_fallback.dart';
import 'package:moyi/magnet_engine_service.dart';

const _hashId = 'magnet-1663f760dd9aabbccddeeff0011223344556677';
const _magnet =
    'magnet:?xt=urn:btih:1663f760dd9aabbccddeeff0011223344556677';

class _FakeEngineClient implements MagnetEngineClient {
  _FakeEngineClient({this.healthy = true});

  final bool healthy;

  @override
  Future<bool> health() async => healthy;

  @override
  Future<String?> addMagnet(
    String magnet, {
    List<String> peers = const [],
  }) async => 'task1';

  @override
  Future<MagnetEngineTaskStatus?> status(String taskId) async =>
      const MagnetEngineTaskStatus(
        state: MagnetEngineTaskState.ready,
        peers: 5,
        speedBps: 5 * 1024 * 1024,
        downloaded: 100,
        total: 100,
      );

  @override
  Future<void> stopTask(String taskId) async {}

  @override
  String playUrl(String taskId) => 'http://127.0.0.1:18080/play/$taskId';
}

class _FakeGateway implements Pan115Gateway {
  int submitCalls = 0;
  String? lastSubmitted;

  @override
  Future<bool> isLoggedIn() async => true;

  @override
  Future<CloudDriveFile?> findFileByCode(String code) async => null;

  @override
  Future<CloudDirectLink?> directLink(CloudDriveFile file) async => null;

  @override
  Future<List<Pan115OfflineTask>> listOfflineTasks() async => const [];

  @override
  Future<bool> submitOffline(String url) async {
    submitCalls++;
    lastSubmitted = url;
    return true;
  }

  @override
  Future<Set<String>> submittedHashes() async => const {};

  @override
  Future<void> recordSubmitted(String hash) async {}
}

MagnetEnrichRecord _record(String code, {String cover = '', String title = ''}) {
  return MagnetEnrichRecord(
    codeKey: canonicalAvCodeKey(code),
    codeDisplay: code,
    cover: cover,
    title: title,
    source: 'local',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('显示清洗：哈希永远不当标题', () {
    test('isMagnetHashText 认哈希串、不认真番号与真标题', () {
      expect(isMagnetHashText(_hashId), isTrue);
      expect(isMagnetHashText(_magnet), isTrue);
      expect(isMagnetHashText('1663f760dd9aabbccddeeff0011223344556677'), isTrue);
      expect(isMagnetHashText('CWPBD-09'), isFalse);
      expect(isMagnetHashText('[无码字幕]猫步毒药 水森翠'), isFalse);
      expect(isMagnetHashText(''), isFalse);
    });

    test('magnetSafeDisplayTitle：真标题优先，哈希标题回落番号，再回落占位', () {
      expect(
        magnetSafeDisplayTitle('[无码字幕]猫步毒药 水森翠', _hashId),
        '[无码字幕]猫步毒药 水森翠',
      );
      // 标题本身就是哈希、番号栏位有真番号 → 番号当标题。
      expect(magnetSafeDisplayTitle(_hashId, 'CWPBD-07'), 'CWPBD-07');
      // 两处都是哈希 → 中性占位，绝不回落哈希。
      expect(magnetSafeDisplayTitle(_hashId, _hashId), '未命名作品');
      expect(magnetSafeDisplayTitle('', ''), '未命名作品');
    });

    test('magnetCardDisplayCode：栏位是哈希时改显标题里的真番号', () {
      expect(
        magnetCardDisplayCode(
          rawCode: _hashId,
          title: '[无码字幕]CWPBD-09 猫步毒药',
        ),
        'CWPBD-09',
      );
      expect(
        magnetCardDisplayCode(rawCode: 'CWPBD-07', title: '随便什么标题'),
        'CWPBD-07',
      );
      // 标题里提不出番号 → 空（占位只印 NV，不印哈希）。
      expect(
        magnetCardDisplayCode(rawCode: _hashId, title: 'Some Western Title'),
        '',
      );
    });

    test('magnetWorkCode：番号藏在标题里也能提出来', () {
      expect(
        magnetWorkCode(
          vodId: _hashId,
          title: '[无码字幕]CWPBD-09 猫步毒药',
          rawCode: _hashId,
        ),
        'CWPBD-09',
      );
      // Tokyo-hot 形认 n 号原形，不误截 HOT-0999。
      expect(
        magnetWorkCode(vodId: _hashId, title: 'Tokyo-hot n0999 山手栞'),
        'N0999',
      );
      // 停用词两位段不误认番号。
      expect(
        magnetWorkCode(vodId: _hashId, title: 'Some Show EP-01 Special'),
        isNull,
      );
      expect(
        magnetWorkCode(vodId: _hashId, title: 'Some Western Title'),
        isNull,
      );
    });

    testWidgets('AvWorkCard：标题=哈希的夹具，卡上不见哈希、显占位名', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 120,
                child: AvWorkCard(
                  cover: '',
                  title: _hashId,
                  code: _hashId,
                  date: '',
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.text('未命名作品'), findsWidgets);
      for (final widget in tester.widgetList<Text>(find.byType(Text))) {
        expect(widget.data ?? '', isNot(contains('1663f760')));
      }
    });

    testWidgets('AvWorkCard：番号标签显示真番号而非哈希', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 120,
                child: AvWorkCard(
                  cover: '',
                  title: '[无码字幕]CWPBD-09 猫步毒药',
                  code: _hashId,
                  date: '',
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      // 占位框与番号标签都显真番号（两处都合规）。
      expect(find.text('CWPBD-09'), findsWidgets);
      for (final widget in tester.widgetList<Text>(find.byType(Text))) {
        expect(widget.data ?? '', isNot(contains('1663f760')));
      }
    });
  });

  group('按需口径：没打开不获取、打开只补这一部、修过不重取', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    MagnetEnrichService serviceWith({
      required Future<MagnetEnrichRecord?> Function(String) local,
      required Future<MagnetEnrichRecord?> Function(String) online,
      DateTime Function()? now,
    }) {
      return MagnetEnrichService(
        localLookup: local,
        onlineLookup: online,
        prefsLoader: SharedPreferences.getInstance,
        now: now,
      );
    }

    test('列表只读路径（peek/显示清洗）产生零次获取', () async {
      var localCalls = 0;
      var onlineCalls = 0;
      final service = serviceWith(
        local: (code) async {
          localCalls++;
          return null;
        },
        online: (code) async {
          onlineCalls++;
          return null;
        },
      );
      // 模拟列表滚动出卡：只 peek 与算显示值。
      service.peekWork(vodId: _hashId, title: '[无码字幕]CWPBD-09 猫步毒药');
      service.peekCode('CWPBD-09');
      magnetCardDisplayCode(rawCode: _hashId, title: '[无码字幕]CWPBD-09 猫步毒药');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(localCalls, 0);
      expect(onlineCalls, 0);
    });

    test('打开作品：本地关联命中就不走在线，结果落缓存、二次打开不重取', () async {
      var localCalls = 0;
      var onlineCalls = 0;
      final service = serviceWith(
        local: (code) async {
          localCalls++;
          return _record(
            code,
            cover: 'https://img.example/cwpbd09.jpg',
            title: '猫步毒药 CWPBD-09',
          );
        },
        online: (code) async {
          onlineCalls++;
          return null;
        },
      );
      final first = await service.resolveOnOpen('CWPBD-09');
      expect(first, isNotNull);
      expect(first!.cover, 'https://img.example/cwpbd09.jpg');
      expect(localCalls, 1);
      expect(onlineCalls, 0);
      // 二次打开：覆盖层直接回，零获取。
      final second = await service.resolveOnOpen('CWPBD-09');
      expect(second!.cover, 'https://img.example/cwpbd09.jpg');
      expect(localCalls, 1);
      expect(onlineCalls, 0);
      // 列表 peek 也能读到已修值（只读）。
      expect(service.peekCode('CWPBD-09')?.cover, contains('cwpbd09'));
    });

    test('本地没有才走在线链，在线结果同样落缓存', () async {
      var onlineCalls = 0;
      final service = serviceWith(
        local: (code) async => null,
        online: (code) async {
          onlineCalls++;
          return MagnetEnrichRecord(
            codeKey: canonicalAvCodeKey(code),
            codeDisplay: code,
            cover: 'https://javdb.example/n0999.jpg',
            title: 'Tokyo-hot n0999',
            source: 'javdb',
          );
        },
      );
      final record = await service.resolveOnOpen('n0999');
      expect(record?.source, 'javdb');
      expect(record?.cover, contains('n0999'));
      await service.resolveOnOpen('n0999');
      expect(onlineCalls, 1);
    });

    test('两路都落空：留痕，窗口内不重搜，过期后才许再试', () async {
      var now = DateTime(2026, 11, 29, 21);
      var localCalls = 0;
      final service = serviceWith(
        local: (code) async {
          localCalls++;
          return null;
        },
        online: (code) async => null,
        now: () => now,
      );
      expect(await service.resolveOnOpen('CWPBD-07'), isNull);
      expect(localCalls, 1);
      // 同日再打开：失败窗口内，不重搜。
      expect(await service.resolveOnOpen('CWPBD-07'), isNull);
      expect(localCalls, 1);
      // 4 天后（过了 3 天下限）：允许再试一次。
      now = now.add(const Duration(days: 4));
      expect(await service.resolveOnOpen('CWPBD-07'), isNull);
      expect(localCalls, 2);
    });

    test('同番号并发打开只查一次', () async {
      var localCalls = 0;
      final service = serviceWith(
        local: (code) async {
          localCalls++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return _record(code, cover: 'https://img.example/x.jpg');
        },
        online: (code) async => null,
      );
      final results = await Future.wait([
        service.resolveOnOpen('CWPBD-09'),
        service.resolveOnOpen('CWPBD-09'),
      ]);
      expect(localCalls, 1);
      expect(results[0]?.cover, contains('x.jpg'));
      expect(results[1]?.cover, contains('x.jpg'));
    });
  });

  group('播放面：磁力三腿衔接', () {
    const thresholds = MagnetP2pThresholds(
      pollInterval: Duration.zero,
      metadataTimeout: Duration(milliseconds: 200),
      bufferTimeout: Duration(milliseconds: 200),
      zeroPeerTimeout: Duration(milliseconds: 200),
    );

    MagnetLineLauncher launcher({
      required bool engineReady,
      MagnetEngineClient? client,
      Pan115Gateway? gateway,
    }) {
      return MagnetLineLauncher(
        engineReady: () async => engineReady,
        clientProvider: () async => client,
        gateway: gateway,
        thresholds: thresholds,
        delay: (_) async {},
      );
    }

    test('P2P 直连第一路：引擎健康且任务就绪 → 回环播放地址', () async {
      final outcome = await launcher(
        engineReady: true,
        client: _FakeEngineClient(),
        gateway: _FakeGateway(),
      ).play(code: 'CWPBD-09', magnetUrls: const [_magnet]);
      expect(outcome.kind, MagnetLineOutcomeKind.p2p);
      expect(outcome.p2pUrl, 'http://127.0.0.1:18080/play/task1');
    });

    test('直连失败自动落 115 离线：引擎不健康 → 提交离线一次', () async {
      final gateway = _FakeGateway();
      final outcome = await launcher(
        engineReady: true,
        client: _FakeEngineClient(healthy: false),
        gateway: gateway,
      ).play(code: 'CWPBD-09', magnetUrls: const [_magnet]);
      expect(outcome.kind, MagnetLineOutcomeKind.drive);
      expect(outcome.driveOutcome?.kind, MagnetPlayOutcomeKind.submitted);
      expect(gateway.submitCalls, 1);
      expect(gateway.lastSubmitted, _magnet);
    });

    test('没装引擎时直接走 115 离线链', () async {
      final gateway = _FakeGateway();
      final outcome = await launcher(
        engineReady: false,
        gateway: gateway,
      ).play(code: 'CWPBD-09', magnetUrls: const [_magnet]);
      expect(outcome.kind, MagnetLineOutcomeKind.drive);
      expect(outcome.driveOutcome?.kind, MagnetPlayOutcomeKind.submitted);
      expect(gateway.submitCalls, 1);
    });

    test('引擎与网盘都无 → 中文失败说明，不默默失败', () async {
      final outcome = await launcher(
        engineReady: false,
      ).play(code: 'CWPBD-09', magnetUrls: const [_magnet]);
      expect(outcome.kind, MagnetLineOutcomeKind.failed);
      expect(outcome.message, contains('磁力引擎没有装'));
    });

    test('没有磁力链接 → 明确失败', () async {
      final outcome = await launcher(
        engineReady: true,
        client: _FakeEngineClient(),
        gateway: _FakeGateway(),
      ).play(code: 'CWPBD-09', magnetUrls: const ['https://x.example/v.mp4']);
      expect(outcome.kind, MagnetLineOutcomeKind.failed);
      expect(outcome.message, contains('没有磁力链接'));
    });
  });
}
