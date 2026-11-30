// 网盘刮削封控节奏验收（2026-11-30 用户令）：
// - 页单位：一页取回＋这页的刮削首轮＋广告处置全干完才算一页完
// - 页与页之间停 5 分钟（pageRestDuration）再取下一页
// - 撞限流：立即转整段休息，休完重试同一页，不短退避硬撞
// - 登出即停：休息中登出，醒来不再取页、落盘休息登记清掉
// - 重启续休：落盘没休完的休息，新轮取第一页前先休完
// - 进度条休息态：如实显示「已暂停 5 分钟防封控」，不消失不假装在跑

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/scrape_ad_disposal.dart';
import 'package:moyi/cloud_scrape/scrape_auto_runner.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_pacing_store.dart';
import 'package:moyi/cloud_scrape/scrape_progress_bar.dart';
import 'package:moyi/cloud_scrape/scrape_service.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';

class _OfflineHttp extends ScrapeHttp {
  @override
  Future<bool> acceptCover(String url, {required int minWidth}) async => true;

  @override
  Future<String?> getText(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async => null;
}

class _Adapter extends ScrapeAdapter {
  var calls = 0;

  /// 非空时只有这些番号算识别成功，其余返回未找到（终局未识别）。
  Set<String>? succeedCodes;

  @override
  String get id => 'javdb';

  @override
  Set<ScrapeKind> get kinds => const {ScrapeKind.coded};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls++;
    final ok = succeedCodes;
    if (ok != null && !ok.contains(query.code)) return null;
    return const ScrapedMeta(
      title: '刮到的标题',
      coverUrl: 'https://img/w800.jpg',
      overview: '简介',
      actresses: ['甲'],
      rating: 4.1,
    );
  }
}

CloudScrapeService _service(_Adapter adapter, ScrapeStore store) {
  final settings = ScrapeSettings(
    siteEnabled: const {'javdb': true},
    chains: const {
      ScrapeKind.coded: ['javdb'],
    },
  );
  final engine = ScrapeEngine(
    http: _OfflineHttp(),
    settings: settings,
    adapters: {'javdb': adapter},
  );
  return CloudScrapeService(settings: settings, store: store, engine: engine);
}

ScrapeDiscoverItem _file(String pid, String id, String name) =>
    ScrapeDiscoverItem(key: '$pid:$id', fileName: name, isFolder: false);

ScrapeFolderPage _page(List<ScrapeDiscoverItem> items, bool hasMore) =>
    ScrapeFolderPage(items: items, hasMore: hasMore);

/// 延时门控：只有「休息级」延时（≥1 分钟）被门控，其余立即放行；
/// 每段休息给一个 Completer，测试按序放行并据此断言节奏。
class _Gate {
  final restGates = <Completer<void>>[];

  Future<void> call(Duration d) async {
    if (d >= const Duration(minutes: 1)) {
      final c = Completer<void>();
      restGates.add(c);
      await c.future;
    }
  }
}

CloudScrapeAutoRunner _pacingRunner(
  _Adapter adapter,
  ScrapeStore store, {
  required ScrapeFolderLister lister,
  required _Gate gate,
  ScrapeAdMover? adMover,
  ScrapePacingStore? pacingStore,
}) {
  return CloudScrapeAutoRunner.forTest(
    service: _service(adapter, store),
    store: store,
    folderLister: lister,
    adMover: adMover,
    adStore: AdDisposalStore.inMemory(),
    pacingStore: pacingStore ?? ScrapePacingStore.inMemory(),
    backoffs: const [Duration.zero, Duration.zero],
    delayer: gate.call,
    pageRestDuration: const Duration(minutes: 5),
  );
}

Future<void> _until(bool Function() cond, {int max = 600}) async {
  for (var i = 0; i < max; i++) {
    if (cond()) return;
    await Future<void>.delayed(Duration.zero);
  }
  fail('等待条件超时');
}

Future<void> _tick([int n = 120]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('限流判定（运行器与界面共用）', () {
    test('限流文案与 429 命中、普通失败不误伤', () {
      expect(
        isScrapeRateLimitError(
          Exception('115 文件列表获取失败：请求太频繁，请稍后再试'),
        ),
        isTrue,
      );
      expect(isScrapeRateLimitError(Exception('HTTP 429')), isTrue);
      expect(isScrapeRateLimitError(Exception('Too Many Requests')), isTrue);
      expect(isScrapeRateLimitError(Exception('rate limit exceeded')), isTrue);
      expect(isScrapeRateLimitError(Exception('网络断了')), isFalse);
      expect(isScrapeRateLimitError(Exception('文件不存在')), isFalse);
    });
  });

  group('封控节奏（页单位＋5 分钟休息）', () {
    test('第一页刮完先进休息，休完才取第二页；快照如实 resting', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final gate = _Gate();
      final calls = <String>[];
      final runner = _pacingRunner(
        adapter,
        store,
        gate: gate,
        lister: (pid, folderId, page) async {
          calls.add('$folderId|$page');
          if (page == 1) {
            return _page([_file(pid, 'a', 'SSIS-001.mp4')], true);
          }
          return _page([_file(pid, 'b', 'SSIS-002.mp4')], false);
        },
      );
      await runner.startRound('pan115');
      await _until(() => gate.restGates.length == 1);
      // 休息中：不许取第二页。
      expect(calls, ['|1']);
      final snap = runner.currentProgress.byProvider['pan115'];
      expect(snap?.phase, ScrapePhase.resting);
      expect(snap?.restMinutes, 5);
      expect(snap?.restUntilMs, greaterThan(0));
      expect(snap?.done, 1);
      expect(snap?.active, isTrue, reason: '休息中进度不许消失装完事');
      gate.restGates.single.complete();
      await runner.drainForTest();
      expect(calls, ['|1', '|2']);
      expect(await store.get('pan115:b'), isNotNull);
    });

    test('撞限流：立即转整段休息，休完重试同一页，不短退避硬撞', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final gate = _Gate();
      final attempts = <String>[];
      var page2Attempts = 0;
      final runner = _pacingRunner(
        adapter,
        store,
        gate: gate,
        lister: (pid, folderId, page) async {
          attempts.add('$folderId|$page');
          if (page == 1) {
            return _page([_file(pid, 'a', 'SSIS-001.mp4')], true);
          }
          page2Attempts++;
          if (page2Attempts == 1) {
            throw Exception('115 文件列表获取失败：请求太频繁，请稍后再试');
          }
          return _page([_file(pid, 'b', 'SSIS-002.mp4')], false);
        },
      );
      await runner.startRound('pan115');
      // 第一段是页间休息。
      await _until(() => gate.restGates.length == 1);
      gate.restGates[0].complete();
      // 第二页首取撞限流 → 立即转入第二段休息（限流休息）。
      await _until(() => gate.restGates.length == 2);
      expect(attempts, ['|1', '|2'], reason: '限流后不许立即重试硬撞');
      expect(
        runner.currentProgress.byProvider['pan115']?.phase,
        ScrapePhase.resting,
      );
      gate.restGates[1].complete();
      await runner.drainForTest();
      expect(attempts, ['|1', '|2', '|2'], reason: '休完重试的是同一页');
      expect(await store.get('pan115:b'), isNotNull);
    });

    test('登出即停：休息中登出，醒来不再取页、落盘休息登记清掉', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final pacing = ScrapePacingStore.inMemory();
      final gate = _Gate();
      final calls = <String>[];
      final runner = _pacingRunner(
        adapter,
        store,
        gate: gate,
        pacingStore: pacing,
        lister: (pid, folderId, page) async {
          calls.add('$folderId|$page');
          return _page([
            _file(pid, 'f$page', 'SSIS-${100 + page}.mp4'),
          ], true);
        },
      );
      await runner.startRound('pan115');
      await _until(() => gate.restGates.length == 1);
      expect(calls, ['|1']);
      expect(await pacing.restUntilMs('pan115'), greaterThan(0));
      runner.clearProvider('pan115');
      gate.restGates.single.complete();
      await _tick();
      expect(calls, ['|1'], reason: '登出后休息醒来不许再取页');
      expect(await pacing.restUntilMs('pan115'), 0);
    });

    test('页单位含广告处置：未识别文件的移动没跑完，不算一页完', () async {
      final adapter = _Adapter()..succeedCodes = {'SSIS-001'};
      final store = ScrapeStore.inMemory();
      final gate = _Gate();
      final calls = <String>[];
      final moveCalls = <String>[];
      final moveGate = Completer<void>();
      var firstMove = true;
      final runner = _pacingRunner(
        adapter,
        store,
        gate: gate,
        adMover: (pid, key) async {
          moveCalls.add(key);
          if (firstMove) {
            firstMove = false;
            await moveGate.future;
          }
          return true;
        },
        lister: (pid, folderId, page) async {
          calls.add('$folderId|$page');
          if (page == 1) {
            return _page([
              _file(pid, 'a', 'SSIS-001.mp4'),
              _file(pid, 'bad', 'SSIS-999.mp4'),
            ], true);
          }
          return _page([_file(pid, 'b', 'SSIS-002.mp4')], false);
        },
      );
      await runner.startRound('pan115');
      await _until(() => moveCalls.isNotEmpty);
      // 广告处置还在跑：不许进休息、更不许取第二页。
      expect(calls, ['|1']);
      expect(gate.restGates, isEmpty, reason: '广告没处置完不算一页完');
      moveGate.complete();
      await _until(() => gate.restGates.length == 1);
      expect(calls, ['|1'], reason: '进休息后才轮到取第二页');
      gate.restGates.single.complete();
      await runner.drainForTest();
      expect(calls, ['|1', '|2']);
    });

    test('重启续休：落盘没休完的休息，新轮取第一页前先休完', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final pacing = ScrapePacingStore.inMemory();
      await pacing.setRestUntilMs(
        'pan115',
        DateTime.now().millisecondsSinceEpoch +
            const Duration(minutes: 5).inMilliseconds,
      );
      final gate = _Gate();
      final calls = <String>[];
      final runner = _pacingRunner(
        adapter,
        store,
        gate: gate,
        pacingStore: pacing,
        lister: (pid, folderId, page) async {
          calls.add('$folderId|$page');
          return _page([_file(pid, 'a', 'SSIS-001.mp4')], false);
        },
      );
      await runner.startRound('pan115');
      await _until(() => gate.restGates.length == 1);
      expect(calls, isEmpty, reason: '没休完前不许取第一页（重启不绕封控）');
      gate.restGates.single.complete();
      await runner.drainForTest();
      expect(calls, ['|1']);
      expect(await pacing.restUntilMs('pan115'), 0);
    });
  });

  group('进度条休息态', () {
    testWidgets('如实显示已暂停防封控＋已完成计数，条不消失', (tester) async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final gate = _Gate();
      final runner = _pacingRunner(
        adapter,
        store,
        gate: gate,
        lister: (pid, folderId, page) async {
          if (page == 1) {
            return _page([_file(pid, 'a', 'SSIS-001.mp4')], true);
          }
          return _page([_file(pid, 'b', 'SSIS-002.mp4')], false);
        },
      );
      await runner.startRound('pan115');
      for (var i = 0; i < 200; i++) {
        await tester.pump();
        if (runner.currentProgress.byProvider['pan115']?.phase ==
            ScrapePhase.resting) {
          break;
        }
      }
      expect(
        runner.currentProgress.byProvider['pan115']?.phase,
        ScrapePhase.resting,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScrapeProgressBar(
              runner: runner,
              displayNames: const {'pan115': '115网盘'},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('scrape-progress-bar')), findsOneWidget);
      expect(find.text('115网盘 已暂停 5 分钟防封控'), findsOneWidget);
      expect(find.text('已完成 1/1'), findsOneWidget);
    });
  });
}
