// 网盘刮削后台自动队列验收（2026-11-29 批）：
// - 带前缀文件名提出正番号（与番号归一批同口径）
// - 触发矩阵：登录轮/目录喂入/回前台补跑
// - 增量跳过：同指纹不重刮、改名（同 id）重刮
// - 失败退避、登出清队
// - 翻页发现：多页目录翻到底＋子夹递归、第二轮只补新文件、
//   页数保险上限、登出即停
// - 进度快照真计数＋顶部进度条组件出现/推进/消失

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/filename_type.dart';
import 'package:moyi/cloud_scrape/scrape_ad_disposal.dart';
import 'package:moyi/cloud_scrape/scrape_auto_runner.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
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
  final fetchedCodes = <String>[];
  final events = <String>[];
  var failAll = false;

  /// 非空时只有这些番号算识别成功，其余返回未找到。
  Set<String>? succeedCodes;
  Completer<void>? gate;

  @override
  String get id => 'javdb';

  @override
  Set<ScrapeKind> get kinds => const {ScrapeKind.coded};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls++;
    fetchedCodes.add(query.code);
    events.add('fetch:${query.code}');
    final g = gate;
    if (g != null) await g.future;
    if (failAll) return null;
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

CloudScrapeAutoRunner _runner(
  _Adapter adapter,
  ScrapeStore store, {
  ScrapeFolderLister? lister,
  ScrapeAdMover? adMover,
  AdDisposalStore? adStore,
  List<Duration>? backoffs,
  int maxPagesPerFolder = 200,
}) {
  return CloudScrapeAutoRunner.forTest(
    service: _service(adapter, store),
    store: store,
    folderLister: lister,
    adMover: adMover,
    adStore: adStore ?? AdDisposalStore.inMemory(),
    backoffs: backoffs ?? const [Duration.zero, Duration.zero],
    maxPagesPerFolder: maxPagesPerFolder,
  );
}

ScrapeItemRef _ref(
  String key,
  String name, [
  String pid = 'pan115',
  bool isFolder = false,
  String folderId = '',
]) => ScrapeItemRef(
  key: key,
  fileName: name,
  providerId: pid,
  isFolder: isFolder,
  folderId: folderId,
);

ScrapeDiscoverItem _file(String pid, String id, String name) =>
    ScrapeDiscoverItem(key: '$pid:$id', fileName: name, isFolder: false);

ScrapeDiscoverItem _folder(String pid, String id, String drill) =>
    ScrapeDiscoverItem(
      key: '$pid:$id',
      fileName: id,
      isFolder: true,
      folderId: drill,
    );

ScrapeFolderPage _page(List<ScrapeDiscoverItem> items, bool hasMore) =>
    ScrapeFolderPage(items: items, hasMore: hasMore);

Future<void> _tick([int n = 60]) async {
  for (var i = 0; i < n; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('带前缀文件名分型（番号归一）', () {
    test('001hmnf-071.mp4 → 有码正番号 HMNF-071', () {
      final q = classifyFileName('001hmnf-071.mp4');
      expect(q.kind, ScrapeKind.coded);
      expect(q.code, 'HMNF-071');
    });

    test('016DHT-0282.mp4 → 有码正番号 DHT-0282', () {
      final q = classifyFileName('016DHT-0282.mp4');
      expect(q.kind, ScrapeKind.coded);
      expect(q.code, 'DHT-0282');
    });

    test('259LUXU-1234.mp4 → 素人标签整段保留', () {
      final q = classifyFileName('259LUXU-1234.mp4');
      expect(q.kind, ScrapeKind.amateur);
      expect(q.code, '259LUXU-1234');
    });

    test('200GANA-3068.mp4 → 素人标签整段保留', () {
      final q = classifyFileName('200GANA-3068.mp4');
      expect(q.kind, ScrapeKind.amateur);
      expect(q.code, '200GANA-3068');
    });

    test('无前缀普通番号不变', () {
      final q = classifyFileName('HMNF-071.mp4');
      expect(q.kind, ScrapeKind.coded);
      expect(q.code, 'HMNF-071');
    });

    test('stripDistributorPrefix 本体', () {
      expect(stripDistributorPrefix('001HMNF-071'), 'HMNF-071');
      expect(stripDistributorPrefix('259LUXU-1234'), '259LUXU-1234');
      expect(stripDistributorPrefix('SSIS-001'), 'SSIS-001');
    });
  });

  group('触发与呈现', () {
    test('登录轮：列取器根目录新文件自动刮完落缓存并广播', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final runner = _runner(
        adapter,
        store,
        lister: (pid, folderId, page) async => _page([
          _file(pid, 'a', 'SSIS-001.mp4'),
          _file(pid, 'b', 'SSIS-002.mp4'),
        ], false),
      );
      final seen = <ScrapeRecord>[];
      final sub = runner.records.listen(seen.add);
      await runner.onStationsRefreshed(['pan115']);
      await runner.drainForTest();
      expect(adapter.calls, 2);
      expect(seen.map((r) => r.key), containsAll(['pan115:a', 'pan115:b']));
      final record = await store.get('pan115:a');
      expect(record?.scraped, isTrue);
      expect(record?.meta?.title, '刮到的标题');
      // 指纹落进记录（增量跳过的依据）。
      expect(
        record?.fingerprint,
        'pan115|pan115:a|SSIS-001.mp4',
      );
      await sub.cancel();
    });

    test('目录喂入：同指纹第二轮不重刮', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final runner = _runner(adapter, store);
      await runner.offerDirectory('pan115', [_ref('k1', 'SSIS-001.mp4')]);
      await runner.drainForTest();
      expect(adapter.calls, 1);
      await runner.offerDirectory('pan115', [_ref('k1', 'SSIS-001.mp4')]);
      await runner.drainForTest();
      expect(adapter.calls, 1);
    });

    test('同 id 改名（指纹变）重刮且不吃旧记录', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final runner = _runner(adapter, store);
      await runner.offerDirectory('pan115', [_ref('k1', 'SSIS-001.mp4')]);
      await runner.drainForTest();
      await runner.offerDirectory('pan115', [_ref('k1', 'SSIS-009.mp4')]);
      await runner.drainForTest();
      expect(adapter.calls, 2);
      expect(adapter.fetchedCodes, ['SSIS-001', 'SSIS-009']);
      final record = await store.get('k1');
      expect(record?.fingerprint, 'pan115|k1|SSIS-009.mp4');
    });

    test('登录态差分：新登录入册、退出移除', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final runner = _runner(adapter, store);
      await runner.onStationsRefreshed(['pan115']);
      expect(runner.knownProviders, {'pan115'});
      await runner.onStationsRefreshed(const <String>[]);
      expect(runner.knownProviders, isEmpty);
    });

    test('登出清队：排队中的不再跑，在途的跑完为止', () async {
      final adapter = _Adapter()..gate = Completer<void>();
      final store = ScrapeStore.inMemory();
      final runner = _runner(adapter, store);
      await runner.offerDirectory('pan115', [
        _ref('k1', 'SSIS-001.mp4'),
        _ref('k2', 'SSIS-002.mp4'),
        _ref('k3', 'SSIS-003.mp4'),
      ]);
      await _tick();
      // 并发 2：两条在途被闸门挡住，一条还在队里。
      expect(adapter.calls, 2);
      expect(runner.pendingCount, 1);
      runner.clearProvider('pan115');
      expect(runner.pendingCount, 0);
      adapter.gate!.complete();
      await runner.drainForTest();
      expect(adapter.calls, 2);
    });

    test('失败退避后回前台补跑', () async {
      final adapter = _Adapter()..failAll = true;
      final store = ScrapeStore.inMemory();
      final runner = _runner(
        adapter,
        store,
        backoffs: const [Duration(minutes: 10)],
      );
      await runner.offerDirectory('pan115', [_ref('k1', 'SSIS-001.mp4')]);
      await runner.drainForTest();
      expect(adapter.calls, 1);
      expect(runner.pendingCount, 1);
      runner.onAppResumed();
      await runner.drainForTest();
      expect(adapter.calls, 2);
    });

    test('进度快照是真计数：跑时 total 含在途、跑完 done=total', () async {
      final adapter = _Adapter()..gate = Completer<void>();
      final store = ScrapeStore.inMemory();
      final runner = _runner(adapter, store);
      await runner.offerDirectory('pan115', [
        _ref('k1', 'SSIS-001.mp4'),
        _ref('k2', 'SSIS-002.mp4'),
      ]);
      await _tick();
      var snap = runner.currentProgress;
      expect(snap.byProvider['pan115']?.phase, ScrapePhase.scraping);
      expect(snap.byProvider['pan115']?.done, 0);
      expect(snap.byProvider['pan115']?.total, 2);
      expect(snap.active, isTrue);
      adapter.gate!.complete();
      await runner.drainForTest();
      snap = runner.currentProgress;
      expect(snap.byProvider['pan115']?.done, 2);
      expect(snap.byProvider['pan115']?.total, 2);
      expect(snap.active, isFalse);
    });
  });

  group('翻页发现', () {
    Map<String, ScrapeFolderPage> fixturePages(String pid) => {
      '|1': _page([
        _file(pid, 'a', 'SSIS-001.mp4'),
        _folder(pid, 'F1', 'f1'),
      ], true),
      '|2': _page([_file(pid, 'b', 'SSIS-002.mp4')], true),
      '|3': _page([_file(pid, 'c', 'SSIS-003.mp4')], false),
      'f1|1': _page([_file(pid, 'd', 'SSIS-004.mp4')], true),
      'f1|2': _page([_file(pid, 'e', 'SSIS-005.mp4')], false),
    };

    test('3 页根目录＋子夹 2 页：翻到底、全入队刮完', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final pages = fixturePages('quark');
      final calls = <String>[];
      final runner = _runner(
        adapter,
        store,
        lister: (pid, folderId, page) async {
          calls.add('$folderId|$page');
          return pages['$folderId|$page'] ?? _page(const [], false);
        },
      );
      await runner.onStationsRefreshed(['quark']);
      await runner.drainForTest();
      expect(calls, ['|1', '|2', '|3', 'f1|1', 'f1|2']);
      expect(
        adapter.fetchedCodes.toSet(),
        {'SSIS-001', 'SSIS-002', 'SSIS-003', 'SSIS-004', 'SSIS-005'},
      );
      final progress = runner.currentProgress.byProvider['quark'];
      // 发现计数含文件夹行本身（6 条）；处理完计数同为 6。
      expect(progress?.discovered, 6);
      expect(progress?.done, 6);
      expect(progress?.total, 6);
    });

    test('第二轮发现只补新文件', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final pages = fixturePages('quark');
      final runner = _runner(
        adapter,
        store,
        lister: (pid, folderId, page) async =>
            pages['$folderId|$page'] ?? _page(const [], false),
      );
      await runner.onStationsRefreshed(['quark']);
      await runner.drainForTest();
      expect(adapter.calls, 5);
      pages['|3'] = _page([
        _file('quark', 'c', 'SSIS-003.mp4'),
        _file('quark', 'f', 'SSIS-006.mp4'),
      ], false);
      await runner.startRound('quark');
      await runner.drainForTest();
      expect(adapter.fetchedCodes.sublist(5), ['SSIS-006']);
    });

    test('单夹页数保险上限：撞顶停翻并记账', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final calls = <int>[];
      final runner = _runner(
        adapter,
        store,
        maxPagesPerFolder: 3,
        lister: (pid, folderId, page) async {
          calls.add(page);
          return _page([
            _file(pid, 'f$page', 'SSIS-${100 + page}.mp4'),
          ], true);
        },
      );
      await runner.startRound('quark');
      await runner.drainForTest();
      expect(calls, [1, 2, 3]);
      expect(runner.discoveryCapped('quark'), isTrue);
    });

    test('登出即停：翻页中途登出不再请求下一页', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final gate = Completer<void>();
      final calls = <int>[];
      final runner = _runner(
        adapter,
        store,
        lister: (pid, folderId, page) async {
          calls.add(page);
          if (page == 2) await gate.future;
          return _page([
            _file(pid, 'f$page', 'SSIS-${100 + page}.mp4'),
          ], true);
        },
      );
      await runner.startRound('quark');
      await _tick();
      expect(calls, [1, 2]);
      runner.clearProvider('quark');
      gate.complete();
      await runner.drainForTest();
      expect(calls, [1, 2]);
    });
  });

  group('广告处置（21:29 终局未识别＋21:33 类型直判）', () {
    test('三类文件：已识别不动、未识别可移真移、不可移转虚拟、日志齐全、低优先', () async {
      final adapter = _Adapter()..succeedCodes = {'SSIS-001'};
      final store = ScrapeStore.inMemory();
      final adStore = AdDisposalStore.inMemory();
      final moveCalls = <String>[];
      final runner = _runner(
        adapter,
        store,
        adStore: adStore,
        adMover: (pid, key) async {
          moveCalls.add(key);
          adapter.events.add('move:$key');
          return key != 'k3';
        },
      );
      await runner.offerDirectory('quark', [
        _ref('k1', 'SSIS-001.mp4', 'quark', false, 'f9'),
        _ref('k2', 'SSIS-777.mp4', 'quark', false, 'f9'),
        _ref('k3', 'SSIS-888.mp4', 'quark', false, 'f9'),
      ]);
      await runner.drainForTest();
      // 已识别的没被动过。
      expect(moveCalls, containsAll(['k2', 'k3']));
      expect(moveCalls, isNot(contains('k1')));
      // 日志齐全：原夹、模式、原因、时间都在。
      final e2 = adStore.entryOf('k2');
      expect(e2?.mode, 'real');
      expect(e2?.reason, 'unidentified');
      expect(e2?.fromFolderId, 'f9');
      expect(e2?.fileName, 'SSIS-777.mp4');
      expect(e2?.atMs, greaterThan(0));
      final e3 = adStore.entryOf('k3');
      expect(e3?.mode, 'virtual');
      expect(adStore.virtualKeys, {'k3'});
      expect(runner.adMovedCount, 1);
      expect(runner.adVirtualCount, 1);
      // 低优先：所有识别都跑完后才开始移动。
      final lastFetch = adapter.events.lastIndexWhere(
        (e) => e.startsWith('fetch:'),
      );
      final firstMove = adapter.events.indexWhere(
        (e) => e.startsWith('move:'),
      );
      expect(firstMove, greaterThan(lastFetch));
    });

    test('文件夹行终局未识别也不处置', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final adStore = AdDisposalStore.inMemory();
      final moveCalls = <String>[];
      final runner = _runner(
        adapter,
        store,
        adStore: adStore,
        adMover: (pid, key) async {
          moveCalls.add(key);
          return true;
        },
      );
      await runner.offerDirectory('quark', [
        _ref('kf', '随便夹', 'quark', true),
      ]);
      await runner.drainForTest();
      expect(moveCalls, isEmpty);
      expect(adStore.entries, isEmpty);
    });

    test('已处置过的条目（改名再失败）不重复移、不重复记账', () async {
      final adapter = _Adapter()..succeedCodes = {};
      final store = ScrapeStore.inMemory();
      final adStore = AdDisposalStore.inMemory();
      final moveCalls = <String>[];
      final runner = _runner(
        adapter,
        store,
        adStore: adStore,
        adMover: (pid, key) async {
          moveCalls.add(key);
          return true;
        },
      );
      await runner.offerDirectory('quark', [
        _ref('k1', 'SSIS-777.mp4', 'quark'),
      ]);
      await runner.drainForTest();
      expect(moveCalls, ['k1']);
      await runner.offerDirectory('quark', [
        _ref('k1', 'SSIS-778.mp4', 'quark'),
      ]);
      await runner.drainForTest();
      expect(moveCalls, ['k1']);
      expect(adStore.entries.length, 1);
    });

    test('番号夹内 exe/apk/html/txt 按类型直判、视频不动', () async {
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final adStore = AdDisposalStore.inMemory();
      final moveCalls = <String>[];
      final pages = <String, ScrapeFolderPage>{
        '|1': _page([_folder('quark', 'SSIS-001 某标题', 'f1')], false),
        'f1|1': _page([
          _file('quark', 'v', 'SSIS-001.mp4'),
          _file('quark', 'x1', 'x.exe'),
          _file('quark', 'x2', 'y.apk'),
          _file('quark', 'x3', 'z.html'),
          _file('quark', 'x4', 'w.txt'),
        ], false),
      };
      final runner = _runner(
        adapter,
        store,
        adStore: adStore,
        adMover: (pid, key) async {
          moveCalls.add(key);
          return true;
        },
        lister: (pid, folderId, page) async =>
            pages['$folderId|$page'] ?? _page(const [], false),
      );
      await runner.onStationsRefreshed(['quark']);
      await runner.drainForTest();
      expect(moveCalls.toSet(), {'quark:x1', 'quark:x2', 'quark:x3', 'quark:x4'});
      expect(adStore.entries.length, 4);
      expect(
        adStore.entries.every((e) => e.reason == 'type' && e.mode == 'real'),
        isTrue,
      );
      expect(
        adStore.entries.every((e) => e.fromFolderId == 'f1'),
        isTrue,
      );
      // 视频正常刮到、没被处置；四件非视频根本没进刮削。
      expect((await store.get('quark:v'))?.scraped, isTrue);
      expect(await store.get('quark:x1'), isNull);
      expect(runner.adMovedCount, 4);
    });

    test('夹外同类文件不扩判：只观察计数＋留样本', () async {
      final adapter = _Adapter()..succeedCodes = {'SSIS-999', 'SSIS-998'};
      final store = ScrapeStore.inMemory();
      final adStore = AdDisposalStore.inMemory();
      final moveCalls = <String>[];
      final pages = <String, ScrapeFolderPage>{
        '|1': _page([
          _file('quark', 'r', 'SSIS-999.exe'),
          _folder('quark', '杂物箱', 'f2'),
        ], false),
        'f2|1': _page([_file('quark', 's', 'SSIS-998.txt')], false),
      };
      final runner = _runner(
        adapter,
        store,
        adStore: adStore,
        adMover: (pid, key) async {
          moveCalls.add(key);
          return true;
        },
        lister: (pid, folderId, page) async =>
            pages['$folderId|$page'] ?? _page(const [], false),
      );
      await runner.onStationsRefreshed(['quark']);
      await runner.drainForTest();
      // 两件都识别成功、原地不动、没进处置账。
      expect(moveCalls, isNot(contains('quark:r')));
      expect(moveCalls, isNot(contains('quark:s')));
      expect(adStore.entryOf('quark:r'), isNull);
      expect(adStore.entryOf('quark:s'), isNull);
      // 观察账：计数 2、样本带夹名。
      expect(runner.outsideTypeHitCount, 2);
      expect(runner.outsideTypeHitSamples.length, 2);
      expect(
        runner.outsideTypeHitSamples.any((s) => s.contains('SSIS-999.exe')),
        isTrue,
      );
      expect(
        runner.outsideTypeHitSamples.any((s) => s.contains('杂物箱')),
        isTrue,
      );
    });
  });

  group('顶部进度条组件', () {
    testWidgets('队列跑起时出现且计数推进、跑完进入完成态', (tester) async {
      final adapter = _Adapter()..gate = Completer<void>();
      final store = ScrapeStore.inMemory();
      final runner = _runner(adapter, store);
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
      expect(find.byKey(const ValueKey('scrape-progress-bar')), findsNothing);
      await runner.offerDirectory('pan115', [
        _ref('k1', 'SSIS-001.mp4'),
        _ref('k2', 'SSIS-002.mp4'),
      ]);
      await tester.pump();
      expect(find.byKey(const ValueKey('scrape-progress-bar')), findsOneWidget);
      expect(find.text('115网盘 正在刮削'), findsOneWidget);
      expect(find.text('0/2'), findsOneWidget);
      adapter.gate!.complete();
      await runner.drainForTest();
      await tester.pump();
      expect(find.text('115网盘 刮削完成'), findsOneWidget);
      expect(find.text('2/2'), findsOneWidget);
    });
  });
}
