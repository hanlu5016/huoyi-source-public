// 网盘自动整理验收（2026-11-30 10:22 用户令）：
// - 规划：散文件归「媒体库/女优专辑/番号夹」、无女优按
//   「番号＋标题」、已在专辑内的锚定不外搬、已整理幂等、
//   开关关/无番号/未刮成不动、夹名清洗。
// - 运行器全链（夹具网盘）：散文件归夹、同番号多份同夹、
//   专辑内归夹、整理排在广告处置之后且计入页单位、动不
//   了的记账跳过、记录位置同步更新。
// - 引擎按路径移动（内存假盘）：逐级建夹只建一次、移动
//   后凭记录直达播放（不调列表接口）、百度移后路径回填、
//   按原位置可回退、动不了回 null。

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyi/cloud_drive/cloud_credential_store.dart';
import 'package:moyi/cloud_drive/cloud_drive_engine.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart';
import 'package:moyi/cloud_scrape/scrape_ad_disposal.dart';
import 'package:moyi/cloud_scrape/scrape_auto_runner.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_organize.dart';
import 'package:moyi/cloud_scrape/scrape_service.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';
import 'package:moyi/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ----------------------------------------------------------------
// 规划器
// ----------------------------------------------------------------

ScrapeRecord _record({
  String code = 'SSIS-001',
  String status = 'scraped',
  List<String> actresses = const ['三上悠亚'],
  String title = '某标题',
}) => ScrapeRecord(
  key: 'pan115:f1',
  fileName: 'SSIS-001.mp4',
  kind: ScrapeKind.coded,
  code: code,
  status: status,
  updatedAtMs: 1,
  meta: ScrapedMeta(title: title, actresses: actresses),
);

ScrapeItemRef _item({
  String folderId = '',
  String folderName = '',
  String folderPath = '/',
}) => ScrapeItemRef(
  key: 'pan115:f1',
  fileName: 'SSIS-001.mp4',
  providerId: 'pan115',
  folderId: folderId,
  folderName: folderName,
  folderPath: folderPath,
);

void _plannerTests() {
  group('整理规划', () {
    test('散文件＋有女优 → 媒体库/女优/番号夹', () {
      final plan = planOrganize(
        record: _record(),
        ref: _item(),
        settings: ScrapeSettings(),
      );
      expect(plan.action, OrganizeAction.move);
      expect(plan.segments, ['媒体库', '三上悠亚', 'SSIS-001 三上悠亚']);
      expect(plan.anchorFolderId, '');
      expect(plan.targetPath, '/媒体库/三上悠亚/SSIS-001 三上悠亚');
    });

    test('多女优取第一位（主女优）', () {
      final plan = planOrganize(
        record: _record(actresses: ['甲', '乙']),
        ref: _item(),
        settings: ScrapeSettings(),
      );
      expect(plan.segments, ['媒体库', '甲', 'SSIS-001 甲']);
    });

    test('无女优 → 番号＋标题直接放媒体库下', () {
      final plan = planOrganize(
        record: _record(actresses: const [], title: '只有标题'),
        ref: _item(),
        settings: ScrapeSettings(),
      );
      expect(plan.segments, ['媒体库', 'SSIS-001 只有标题']);
      expect(plan.targetPath, '/媒体库/SSIS-001 只有标题');
    });

    test('无女优无标题 → 只番号建夹', () {
      final plan = planOrganize(
        record: _record(actresses: const [], title: ''),
        ref: _item(),
        settings: ScrapeSettings(),
      );
      expect(plan.segments, ['媒体库', 'SSIS-001']);
    });

    test('已在现成女优专辑内 → 锚定专辑、只在内部归番号夹', () {
      final plan = planOrganize(
        record: _record(),
        ref: _item(
          folderId: 'alb1',
          folderName: '三上悠亚',
          folderPath: '/三上悠亚',
        ),
        settings: ScrapeSettings(),
      );
      expect(plan.action, OrganizeAction.move);
      expect(plan.segments, ['SSIS-001 三上悠亚']);
      expect(plan.anchorFolderId, 'alb1');
      expect(plan.targetPath, '/三上悠亚/SSIS-001 三上悠亚');
    });

    test('在媒体库内别人的专辑里 → 同样锚定不外搬', () {
      final plan = planOrganize(
        record: _record(),
        ref: _item(
          folderId: 'alb9',
          folderName: '别人',
          folderPath: '/媒体库/别人',
        ),
        settings: ScrapeSettings(),
      );
      expect(plan.action, OrganizeAction.move);
      expect(plan.anchorFolderId, 'alb9');
      expect(plan.targetPath, '/媒体库/别人/SSIS-001 三上悠亚');
    });

    test('已在番号夹内 → 不动', () {
      final plan = planOrganize(
        record: _record(),
        ref: _item(
          folderId: 'cf1',
          folderName: 'SSIS-001 三上悠亚',
          folderPath: '/媒体库/三上悠亚/SSIS-001 三上悠亚',
        ),
        settings: ScrapeSettings(),
      );
      expect(plan.action, OrganizeAction.none);
    });

    test('账本已整理且还待在目标夹 → 不动', () {
      final plan = planOrganize(
        record: _record(),
        ref: _item(folderId: 'fld9', folderName: '杂物', folderPath: '/杂物'),
        settings: ScrapeSettings(),
        organizedToFolderId: 'fld9',
      );
      expect(plan.action, OrganizeAction.none);
    });

    test('开关关 / 无番号 / 未刮成 → 不动', () {
      expect(
        planOrganize(
          record: _record(),
          ref: _item(),
          settings: ScrapeSettings(autoOrganize: false),
        ).action,
        OrganizeAction.none,
      );
      expect(
        planOrganize(
          record: _record(code: ''),
          ref: _item(),
          settings: ScrapeSettings(),
        ).action,
        OrganizeAction.none,
      );
      expect(
        planOrganize(
          record: _record(status: 'failed'),
          ref: _item(),
          settings: ScrapeSettings(),
        ).action,
        OrganizeAction.none,
      );
    });

    test('夹名清洗：女优名带路径分隔符不许穿层', () {
      final plan = planOrganize(
        record: _record(actresses: ['甲/乙']),
        ref: _item(),
        settings: ScrapeSettings(),
      );
      expect(plan.action, OrganizeAction.move);
      for (final seg in plan.segments) {
        expect(seg.contains('/'), isFalse);
        expect(seg.contains('\\'), isFalse);
      }
      expect(plan.segments[1], '甲 乙');
    });
  });
}

// ----------------------------------------------------------------
// 运行器全链（夹具网盘）
// ----------------------------------------------------------------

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
  final events = <String>[];

  @override
  String get id => 'javdb';

  @override
  Set<ScrapeKind> get kinds => const {ScrapeKind.coded};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    events.add('fetch:${query.code}');
    switch (query.code) {
      case 'SSIS-001':
        return const ScrapedMeta(
          title: '标题一',
          coverUrl: 'https://img/1.jpg',
          actresses: ['三上悠亚'],
        );
      case 'SSIS-002':
        return const ScrapedMeta(
          title: '标题二',
          coverUrl: 'https://img/2.jpg',
          actresses: ['三上悠亚'],
        );
      default:
        return null; // ABP-123 等：链跑完没刮成 → 终局未识别
    }
  }
}

class _FixtureDrive {
  final events = <String>[];
  final organizeCalls = <(String, List<String>, String, String)>[];
  final createdPaths = <String>{};
  final createCounts = <String, int>{};
  var failOrganizeFor = <String>{};

  /// 夹具目录：根目录散文件＋杂物夹（同番号第二份）＋女优
  /// 专辑夹（内有一部）。
  Future<ScrapeFolderPage> list(
    String providerId,
    String folderId,
    int page,
  ) async {
    events.add('list:$folderId');
    ScrapeDiscoverItem file(String id, String name) =>
        ScrapeDiscoverItem(key: 'pan115:$id', fileName: name, isFolder: false);
    switch (folderId) {
      case '':
        return ScrapeFolderPage(
          hasMore: false,
          items: [
            file('f1', 'SSIS-001.mp4'),
            file('f2', 'ABP-123.mp4'),
            file('f3', 'random.mp4'),
            const ScrapeDiscoverItem(
              key: 'pan115:dZa',
              fileName: '杂物',
              isFolder: true,
              folderId: 'dZa',
            ),
            const ScrapeDiscoverItem(
              key: 'pan115:alb1',
              fileName: '三上悠亚',
              isFolder: true,
              folderId: 'alb1',
            ),
          ],
        );
      case 'dZa':
        return ScrapeFolderPage(
          hasMore: false,
          items: [file('f4', 'SSIS-001.mp4')],
        );
      case 'alb1':
        return ScrapeFolderPage(
          hasMore: false,
          items: [file('f5', 'SSIS-002.mp4')],
        );
      default:
        return const ScrapeFolderPage(hasMore: false, items: []);
    }
  }

  Future<OrganizeMoveOutcome?> organize(
    String providerId,
    String itemKey,
    List<String> segments,
    String anchorFolderId,
    String anchorPath,
  ) async {
    events.add('org:$itemKey');
    organizeCalls.add((itemKey, segments, anchorFolderId, anchorPath));
    if (failOrganizeFor.contains(itemKey)) return null;
    final base = anchorPath.isEmpty || anchorPath == '/'
        ? ''
        : anchorPath;
    final path = '$base/${segments.join('/')}';
    // 逐级建夹记账：同一条路径链只建一次（与引擎路径缓存
    // 同口径），多份同夹靠它断言。
    var walk = base;
    for (final seg in segments) {
      walk = '$walk/$seg';
      if (createdPaths.add(walk)) {
        createCounts[walk] = (createCounts[walk] ?? 0) + 1;
      }
    }
    return OrganizeMoveOutcome(folderId: 'fld:$path', path: path);
  }
}

CloudScrapeService _service(_Adapter adapter, ScrapeStore store, {
  bool autoOrganize = true,
}) {
  final settings = ScrapeSettings(
    autoOrganize: autoOrganize,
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

void _runnerTests() {
  group('运行器整理全链', () {
    test('散文件归专辑/番号夹、同番号多份同夹、专辑内不外搬、'
        '整理在广告处置之后且计入页单位、记录位置同步', () async {
      final drive = _FixtureDrive();
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final adStore = AdDisposalStore.inMemory();
      final organizeStore = OrganizeStore.inMemory();
      final runner = CloudScrapeAutoRunner.forTest(
        service: _service(adapter, store),
        store: store,
        folderLister: drive.list,
        adMover: (providerId, itemKey) async {
          drive.events.add('ad:$itemKey');
          return true;
        },
        adStore: adStore,
        organizeMover: drive.organize,
        organizeStore: organizeStore,
        backoffs: const [Duration.zero, Duration.zero],
      );
      await runner.onStationsRefreshed(['pan115']);
      await runner.drainForTest();

      // 三部刮成全部整理成功。
      expect(runner.organizeMovedCount, 3);
      expect(runner.organizeSkippedCount, 0);
      final byKey = {
        for (final c in drive.organizeCalls) c.$1: c,
      };
      // 根目录散文件 → 媒体库/女优/番号夹（自根锚定）。
      expect(byKey['pan115:f1']!.$2, ['媒体库', '三上悠亚', 'SSIS-001 三上悠亚']);
      expect(byKey['pan115:f1']!.$3, '');
      // 杂物夹里的同番号第二份 → 同一个目标夹（同夹并存）。
      expect(byKey['pan115:f4']!.$2, byKey['pan115:f1']!.$2);
      // 专辑内的 → 锚定专辑夹、只在内部建番号夹。
      expect(byKey['pan115:f5']!.$2, ['SSIS-002 三上悠亚']);
      expect(byKey['pan115:f5']!.$3, 'alb1');

      // 账本：三条 moved，原/新位置齐全。
      final entries = organizeStore.entries;
      expect(entries.where((e) => e.moved).length, 3);
      final albumEntry = entries.firstWhere((e) => e.key == 'pan115:f5');
      expect(albumEntry.fromPath, '/三上悠亚');
      expect(albumEntry.toPath, '/三上悠亚/SSIS-002 三上悠亚');
      final rootEntry = entries.firstWhere((e) => e.key == 'pan115:f1');
      expect(rootEntry.fromPath, '/');
      expect(rootEntry.toPath, '/媒体库/三上悠亚/SSIS-001 三上悠亚');

      // 记录位置同步到新位置（海报墙「各自在哪」的数据源）。
      final rec1 = await store.get('pan115:f1');
      expect(rec1?.folderPath, '/媒体库/三上悠亚/SSIS-001 三上悠亚');
      final rec4 = await store.get('pan115:f4');
      expect(rec4?.folderPath, '/媒体库/三上悠亚/SSIS-001 三上悠亚');
      final rec5 = await store.get('pan115:f5');
      expect(rec5?.folderPath, '/三上悠亚/SSIS-002 三上悠亚');

      // 顺序：广告处置（ABP-123 与 random）全部先于任何整
      // 理；且根目录页的整理干完才去翻下一个夹（页单位含
      // 移动——用户原话「移动完成停5分钟再刮」）。
      final ev = drive.events;
      final adIdx = ev.lastIndexWhere((e) => e.startsWith('ad:'));
      final orgIdx = ev.indexWhere((e) => e.startsWith('org:'));
      expect(adIdx, greaterThanOrEqualTo(0));
      expect(orgIdx, greaterThan(adIdx));
      final orgF1 = ev.indexOf('org:pan115:f1');
      final listZa = ev.indexOf('list:dZa');
      expect(listZa, greaterThan(orgF1));
      // 未识别两条确已处置（整理没有误吞广告流程）。
      expect(adStore.entries.length, 2);
    });

    test('动不了的跳过记账、不挡队列；记录位置不变', () async {
      final drive = _FixtureDrive()..failOrganizeFor = {'pan115:f1'};
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final organizeStore = OrganizeStore.inMemory();
      final runner = CloudScrapeAutoRunner.forTest(
        service: _service(adapter, store),
        store: store,
        folderLister: drive.list,
        adMover: (providerId, itemKey) async => true,
        adStore: AdDisposalStore.inMemory(),
        organizeMover: drive.organize,
        organizeStore: organizeStore,
        backoffs: const [Duration.zero, Duration.zero],
      );
      await runner.onStationsRefreshed(['pan115']);
      await runner.drainForTest();

      expect(runner.organizeSkippedCount, 1);
      expect(runner.organizeMovedCount, 2);
      final skipped = organizeStore.entries.firstWhere(
        (e) => e.key == 'pan115:f1',
      );
      expect(skipped.status, 'skipped');
      expect(skipped.toPath, '/媒体库/三上悠亚/SSIS-001 三上悠亚');
      final rec1 = await store.get('pan115:f1');
      expect(rec1?.folderPath, '/'); // 还在根目录，没被写错位置
    });

    test('自动整理关 → 一件不移、不落账', () async {
      final drive = _FixtureDrive();
      final adapter = _Adapter();
      final store = ScrapeStore.inMemory();
      final organizeStore = OrganizeStore.inMemory();
      final runner = CloudScrapeAutoRunner.forTest(
        service: _service(adapter, store, autoOrganize: false),
        store: store,
        folderLister: drive.list,
        adMover: (providerId, itemKey) async => true,
        adStore: AdDisposalStore.inMemory(),
        organizeMover: drive.organize,
        organizeStore: organizeStore,
        backoffs: const [Duration.zero, Duration.zero],
      );
      await runner.onStationsRefreshed(['pan115']);
      await runner.drainForTest();

      expect(drive.organizeCalls, isEmpty);
      expect(organizeStore.entries, isEmpty);
      expect(runner.organizeMovedCount, 0);
    });

    test('账本落盘可回读（回退依据不丢）', () async {
      final dir = await Directory.systemTemp.createTemp('organize_store_');
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/organize.json';
      final store = OrganizeStore.atPath(path);
      await store.add(
        const OrganizeEntry(
          providerId: 'pan115',
          key: 'pan115:f1',
          fileName: 'SSIS-001.mp4',
          fromFolderId: '',
          fromPath: '/',
          toFolderId: 'fld9',
          toPath: '/媒体库/三上悠亚/SSIS-001 三上悠亚',
          status: 'moved',
          atMs: 42,
        ),
      );
      final reopened = OrganizeStore.atPath(path);
      await reopened.ensureLoaded();
      expect(reopened.movedToFolderId('pan115:f1'), 'fld9');
      expect(reopened.entries.single.fromPath, '/');
      expect(reopened.entries.single.toPath, '/媒体库/三上悠亚/SSIS-001 三上悠亚');
    });
  });
}

// ----------------------------------------------------------------
// 引擎按路径移动（内存假盘）
// ----------------------------------------------------------------

class _FakeDriveProvider implements CloudDriveProvider {
  _FakeDriveProvider(this.id);

  @override
  final String id;
  @override
  String get displayName => id;
  @override
  String get appName => id;
  @override
  String get rootFolderId => '0';

  @override
  void Function(String, CloudCredentials)? onCredentialsRefreshed;

  @override
  void Function(String, String)? onSessionExpired;

  final Map<String, List<CloudDriveFile>> folders = {};
  final List<String> createFolderCalls = [];
  var listCalls = 0;
  var failMoveUnsupported = false;
  var _folderSeq = 0;

  @override
  Future<QrLoginSession> startQrLogin(http.Client client) =>
      throw UnimplementedError();

  @override
  Future<QrPollResult> pollQrLogin(
    http.Client client,
    QrLoginSession session,
  ) => throw UnimplementedError();

  @override
  Future<CloudFolderPage> listFolder(
    http.Client client,
    CloudCredentials credentials,
    String folderId,
    int page,
  ) async {
    listCalls++;
    return CloudFolderPage(files: folders[folderId] ?? const [], hasMore: false);
  }

  @override
  Future<List<CloudDriveFile>> search(
    http.Client client,
    CloudCredentials credentials,
    String keyword,
    String folderId,
  ) async =>
      (folders[folderId] ?? const [])
          .where((f) => f.name.contains(keyword))
          .toList();

  @override
  Future<CloudDirectLink> directLink(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
  ) async {
    if (id == 'baidu') {
      // 照真百度口径：取链靠 extra 里的 path，缺了直接报错。
      final path = file.extra['path'] ?? '';
      if (path.isEmpty) throw StateError('缺少文件路径');
      return CloudDirectLink(
        url: 'https://baidu.example.com/play?path=$path',
        headers: const {},
      );
    }
    return CloudDirectLink(
      url: 'https://cdn.example.com/${file.id}.mp4',
      headers: const {},
    );
  }

  @override
  Future<String> createFolder(
    http.Client client,
    CloudCredentials credentials,
    String parentFolderId,
    String name,
  ) async {
    createFolderCalls.add('$parentFolderId/$name');
    final newId = 'fld${++_folderSeq}';
    folders.putIfAbsent(parentFolderId, () => []).add(
      CloudDriveFile(
        id: newId,
        name: name,
        isFolder: true,
        kind: CloudFileKind.folder,
      ),
    );
    folders[newId] = [];
    return newId;
  }

  @override
  Future<void> moveFile(
    http.Client client,
    CloudCredentials credentials,
    CloudDriveFile file,
    String targetFolderId,
  ) async {
    if (failMoveUnsupported) throw UnsupportedError('不支持移动');
    for (final list in folders.values) {
      list.removeWhere((f) => f.id == file.id);
    }
    folders.putIfAbsent(targetFolderId, () => []).add(file);
  }
}

CloudDriveFile _driveFile(
  String id,
  String name, {
  Map<String, String> extra = const {},
}) => CloudDriveFile(
  id: id,
  name: name,
  isFolder: false,
  kind: CloudFileKind.video,
  sizeBytes: 100 * 1024 * 1024,
  durationSeconds: 1800,
  extra: extra,
);

void _engineTests() {
  group('引擎按路径移动（自动整理）', () {
    late _FakeDriveProvider pan;
    late _FakeDriveProvider baidu;
    late CloudDriveEngine engine;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final credentialStore = CloudCredentialStore(prefs);
      await credentialStore.save(
        'pan115',
        const CloudCredentials(fields: {'cookie': 'UID=x'}, savedAtMs: 1),
      );
      await credentialStore.save(
        'baidu',
        const CloudCredentials(fields: {'cookie': 'BDUSS=y'}, savedAtMs: 1),
      );
      pan = _FakeDriveProvider('pan115');
      pan.folders['0'] = [
        _driveFile('v1', 'SSIS-001.mp4'),
        _driveFile('v2', 'SSIS-001.mp4'),
      ];
      baidu = _FakeDriveProvider('baidu');
      baidu.folders['0'] = [
        _driveFile('b1', 'SSIS-009.mp4', extra: {'path': '/旧夹/SSIS-009.mp4'}),
      ];
      engine = CloudDriveEngine(
        credentialStore: credentialStore,
        httpClient: MockClient((_) async => http.Response('', 200)),
        showSuspectedAds: () => false,
        providers: {'pan115': pan, 'baidu': baidu},
      );
    });

    Future<void> cacheRoot(String providerId) => engine.catalog(
      source: 'cloud:$providerId',
      page: 1,
      query: '',
      category: '',
    );

    test('逐级建夹只建一次、同路径第二份零建夹，两份同夹并存', () async {
      await cacheRoot('pan115');
      const segments = ['媒体库', '三上悠亚', 'SSIS-001 三上悠亚'];
      final r1 = await engine.moveFileIntoFolderPath(
        providerId: 'pan115',
        dramaId: 'pan115:v1',
        segments: segments,
      );
      expect(r1, isNotNull);
      expect(r1!.path, '/媒体库/三上悠亚/SSIS-001 三上悠亚');
      expect(pan.createFolderCalls, hasLength(3));
      final r2 = await engine.moveFileIntoFolderPath(
        providerId: 'pan115',
        dramaId: 'pan115:v2',
        segments: segments,
      );
      expect(r2, isNotNull);
      expect(r2!.folderId, r1.folderId);
      expect(r2.path, r1.path);
      expect(
        pan.createFolderCalls,
        hasLength(3),
        reason: '第二份全程命中路径缓存、不许重复建夹',
      );
      final inTarget = pan.folders[r1.folderId]!;
      expect(inTarget.map((f) => f.id), containsAll(['v1', 'v2']));
    });

    test('移动后凭记录直达播放：prime＋详情＋取链全程不调列表接口', () async {
      await cacheRoot('pan115');
      final r = await engine.moveFileIntoFolderPath(
        providerId: 'pan115',
        dramaId: 'pan115:v1',
        segments: const ['媒体库', '三上悠亚', 'SSIS-001 三上悠亚'],
      );
      expect(r, isNotNull);
      final listCallsAfterMove = pan.listCalls;
      final ok = engine.primeFileFromScrapeRecord(
        providerId: 'pan115',
        fileId: 'v1',
        fileName: 'SSIS-001.mp4',
      );
      expect(ok, isTrue);
      const drama = Drama(
        id: 'pan115:v1',
        source: 'cloud:pan115',
        title: 'SSIS-001',
        kind: 'video',
      );
      final detail = await engine.detail(drama);
      expect(detail.episodes, hasLength(1));
      final plan = await engine.resolve(drama, detail.episodes.first);
      expect(plan.url, 'https://cdn.example.com/v1.mp4');
      expect(pan.listCalls, listCallsAfterMove, reason: '直达不许再调列表接口');
    });

    test('百度移后路径回填：取链用的是新位置路径', () async {
      await cacheRoot('baidu');
      final r = await engine.moveFileIntoFolderPath(
        providerId: 'baidu',
        dramaId: 'baidu:b1',
        segments: const ['媒体库', '三上悠亚', 'SSIS-009 三上悠亚'],
      );
      expect(r, isNotNull);
      const drama = Drama(
        id: 'baidu:b1',
        source: 'cloud:baidu',
        title: 'SSIS-009',
        kind: 'video',
      );
      final detail = await engine.detail(drama);
      final plan = await engine.resolve(drama, detail.episodes.first);
      expect(
        plan.url,
        contains('/媒体库/三上悠亚/SSIS-009 三上悠亚/SSIS-009.mp4'),
      );
    });

    test('按原位置可回退：锚回原夹、空段直达', () async {
      await cacheRoot('pan115');
      final r = await engine.moveFileIntoFolderPath(
        providerId: 'pan115',
        dramaId: 'pan115:v1',
        segments: const ['媒体库', '三上悠亚', 'SSIS-001 三上悠亚'],
      );
      expect(r, isNotNull);
      final back = await engine.moveFileIntoFolderPath(
        providerId: 'pan115',
        dramaId: 'pan115:v1',
        segments: const [],
        anchorFolderId: '0',
        anchorPath: '/',
      );
      expect(back, isNotNull);
      expect(back!.folderId, '0');
      expect(back.path, '/');
      expect(pan.folders['0']!.map((f) => f.id), contains('v1'));
      expect(
        pan.folders[r!.folderId]!.map((f) => f.id),
        isNot(contains('v1')),
      );
    });

    test('动不了回 null：未缓存条目、未知网盘、移动不支持', () async {
      await cacheRoot('pan115');
      expect(
        await engine.moveFileIntoFolderPath(
          providerId: 'pan115',
          dramaId: 'pan115:nosuch',
          segments: const ['媒体库'],
        ),
        isNull,
      );
      expect(
        await engine.moveFileIntoFolderPath(
          providerId: 'nosuch',
          dramaId: 'nosuch:v1',
          segments: const ['媒体库'],
        ),
        isNull,
      );
      pan.failMoveUnsupported = true;
      expect(
        await engine.moveFileIntoFolderPath(
          providerId: 'pan115',
          dramaId: 'pan115:v1',
          segments: const ['媒体库'],
        ),
        isNull,
      );
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  _plannerTests();
  _runnerTests();
  _engineTests();
}
