import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/content_models.dart';
import 'package:moyi/content_registry.dart';
import 'package:moyi/import_file_store.dart';
import 'package:moyi/imported_site_record.dart';
import 'package:moyi/jar_bridge.dart';
import 'package:moyi/live_sources.dart';
import 'package:moyi/m3u_subscriptions.dart';
import 'package:moyi/models.dart';
import 'package:moyi/pool_site_landing.dart';
import 'package:moyi/pool_site_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 共池出池落位（2026-11-29 H6）验收：凡人口径段夹具走真链
/// （吸收→落位→登记表），py/legado/直播三类出登记与内容，
/// jar 按 v2 硬规矩只认指纹（同名不同份的 zakatv 样本必须
/// 按缺本体处理）、原生跳过计数、hongguo 归区不串、增量与
/// 墓碑、无段老包不回归、内置/自有冲突不覆盖。

const _pyCodeV1 = '''
from base.spider import BaseSpider

class Spider(BaseSpider):
    def homeContent(self, filter):
        return {"class": [{"type_id": "1", "type_name": "池测分类"}]}
    def categoryContent(self, tid, pg, filter, extend):
        return {"list": []}
''';

const _pyCodeV2 = '''
from base.spider import BaseSpider

class Spider(BaseSpider):
    def homeContent(self, filter):
        return {"class": [{"type_id": "2", "type_name": "池测分类二"}]}
    def categoryContent(self, tid, pg, filter, extend):
        return {"list": []}
''';

const _legadoJson = '{'
    '"bookSourceName":"池测书源",'
    '"bookSourceUrl":"https://fixture.invalid/poolbook",'
    '"bookSourceType":0,'
    '"searchUrl":"https://fixture.invalid/poolbook/search?q={{key}}",'
    '"ruleSearch":{"bookList":"class.item","name":"class.name","bookUrl":"class.url"},'
    '"ruleBookInfo":{"name":"class.title"},'
    '"ruleToc":{"chapterList":"class.chapter","chapterName":"class.name","chapterUrl":"class.url"},'
    '"ruleContent":{"content":"class.body"}'
    '}';

const _m3uText = '#EXTM3U\n'
    '#EXTINF:-1 group-title="池测组",池测频道一\n'
    'https://fixture.invalid/live/1.m3u8\n'
    '#EXTINF:-1 group-title="池测组",池测频道二\n'
    'https://fixture.invalid/live/2.m3u8\n';

String _sha(String text) => sha256.convert(utf8.encode(text)).toString();

Map<String, Object?> _station({
  required String siteId,
  required String canon,
  required String name,
  required String kind,
  required String zone,
  int adult = 0,
  int sort = 0,
  String verifyNote = '',
}) => {
  'site_id': siteId,
  'canon_id': canon,
  'name': name,
  'kind': kind,
  'zone': zone,
  'content_type': null,
  'is_adult': adult,
  'sort_order': sort,
  'home_url': null,
  'verify_note': verifyNote,
  'enabled_default': 1,
};

Map<String, Object?> _code({
  required String siteId,
  String? fileName,
  String? codeText,
  String ext = '',
  String className = '',
  String jarAssetId = '',
}) => {
  'site_id': siteId,
  'file_name': fileName,
  'code_text': codeText,
  'code_sha256': codeText == null ? '' : _sha(codeText),
  'ext': ext,
  'class_name': className,
  'jar_asset_id': jarAssetId,
  'code_size': codeText?.length ?? 0,
};

/// 段夹具 v1：py/legado/直播各一、jar 三行（一成、指纹不符、
/// 缺类）、原生 hongguo 一行（段 zone=audio，验归区）。
({List<Map<String, Object?>> stations, List<Map<String, Object?>> codes})
_fixtureV1() {
  final stations = <Map<String, Object?>>[
    _station(
      siteId: 'seed_pooltest_py',
      canon: 'pooltest_py',
      name: '池测影视',
      kind: 'pyImport',
      zone: 'video',
      sort: 10,
    ),
    _station(
      siteId: 'seed_pooltest_book',
      canon: 'pooltest_book',
      name: '池测书源',
      kind: 'legadoImport',
      zone: 'novel',
      sort: 20,
    ),
    _station(
      siteId: 'pooltest_live',
      canon: 'pooltest_live',
      name: '池测直播',
      kind: 'liveM3u',
      zone: 'live',
      sort: 30,
    ),
    _station(
      siteId: 'jar:one:PoolJarOk',
      canon: 'PoolJarOk',
      name: '池测jar站',
      kind: 'jarImport',
      zone: 'video',
      sort: 40,
    ),
    _station(
      siteId: 'jar:zakatv:PoolJarBad',
      canon: 'PoolJarBad',
      name: '池测坏jar',
      kind: 'jarImport',
      zone: 'video',
      sort: 50,
    ),
    _station(
      siteId: 'jar:one:PoolJarNoClass',
      canon: 'PoolJarNoClass',
      name: '池测缺类jar',
      kind: 'jarImport',
      zone: 'video',
      sort: 55,
    ),
    _station(
      siteId: 'hongguo',
      canon: 'hongguo',
      name: '红果',
      kind: 'nativeGate',
      zone: 'audio',
      sort: 60,
    ),
  ];
  final codes = <Map<String, Object?>>[
    _code(
      siteId: 'seed_pooltest_py',
      fileName: 'pooltest_py.py',
      codeText: _pyCodeV1,
    ),
    _code(
      siteId: 'seed_pooltest_book',
      fileName: 'pooltest_book.json',
      codeText: _legadoJson,
    ),
    _code(
      siteId: 'pooltest_live',
      fileName: 'pooltest_live.m3u',
      codeText: _m3uText,
    ),
    _code(
      siteId: 'jar:one:PoolJarOk',
      className: 'com.github.catvod.spider.PoolJarOk',
      jarAssetId: 'one',
      ext: '{"k":"v"}',
    ),
    _code(
      siteId: 'jar:zakatv:PoolJarBad',
      className: 'com.github.catvod.spider.PoolJarBad',
      jarAssetId: 'zakatv',
    ),
    _code(
      siteId: 'jar:one:PoolJarNoClass',
      className: 'com.github.catvod.spider.NotThere',
      jarAssetId: 'one',
    ),
  ];
  return (stations: stations, codes: codes);
}

/// 段夹具 v2：py 换新版、直播行换墓碑、其余原样。
({List<Map<String, Object?>> stations, List<Map<String, Object?>> codes})
_fixtureV2() {
  final v1 = _fixtureV1();
  final stations = <Map<String, Object?>>[
    for (final row in v1.stations)
      if (row['site_id'] == 'pooltest_live')
        _station(
          siteId: 'pooltest_live',
          canon: 'pooltest_live',
          name: '',
          kind: 'tombstone',
          zone: '',
          sort: 30,
          verifyNote: '2026-11-29T20:00:00',
        )
      else
        row,
  ];
  final codes = <Map<String, Object?>>[
    for (final row in v1.codes)
      if (row['site_id'] == 'seed_pooltest_py')
        _code(
          siteId: 'seed_pooltest_py',
          fileName: 'pooltest_py.py',
          codeText: _pyCodeV2,
        )
      else if (row['site_id'] != 'pooltest_live')
        row,
  ];
  return (stations: stations, codes: codes);
}

const _assetRows = [
  {
    'asset_id': 'jar:zakatv',
    'kind': 'jar',
    'file_name': 'zakatv.jar',
    // 段内真实登记值（凡人那份 zakatv）。
    'md5': 'fd800a963fde845dd0a5fe797d7d7516',
    'sha256':
        '2a351ac88de21ffd7a2459af155567df24f50e11ff67451cc5100c6d63252d35',
    'size_bytes': 8730503,
    'fs_ref': 'asset:assets/jars/zakatv.jar',
  },
  {
    'asset_id': 'jar:one',
    'kind': 'jar',
    'file_name': 'one.jar',
    'md5': 'aa11aa11aa11aa11aa11aa11aa11aa11',
    'sha256': 'bb22bb22bb22bb22bb22bb22bb22bb22',
    'size_bytes': 100,
    'fs_ref': 'asset:assets/jars/one.jar',
  },
];

PoolSegmentQuery _fakeQuery(
  ({List<Map<String, Object?>> stations, List<Map<String, Object?>> codes})
  fixture, {
  required String stamp,
  required String libraryVersion,
  bool withAdapters = false,
}) {
  return (sql) async {
    if (sql.contains('sqlite_master')) {
      return [
        {'name': 'seg_site_manifest'},
        {'name': 'seg_site_stations'},
        {'name': 'seg_site_station_code'},
        {'name': 'seg_site_station_assets'},
        if (withAdapters) {'name': 'seg_site_station_adapter'},
      ];
    }
    if (sql.contains('COUNT(*)')) {
      return [
        {'c': 3},
      ];
    }
    if (sql.contains('seg_site_stations')) return fixture.stations;
    if (sql.contains('seg_site_station_code')) return fixture.codes;
    if (sql.contains('seg_site_station_assets')) {
      return [for (final row in _assetRows) Map<String, Object?>.of(row)];
    }
    if (sql.contains('seg_site_manifest')) {
      return [
        {
          'segment': 'site',
          'format_version': '1',
          'core_version': '2026.11.29',
          'library_version': libraryVersion,
          'row_count': fixture.stations.length + fixture.codes.length + 2,
          'payload_sha256': stamp,
          'signature': 'fixture',
        },
      ];
    }
    return const [];
  };
}

/// 假 jar 本体：one 与段内登记指纹一致且含 PoolJarOk 类；
/// zakatv 是本机那份（指纹与段内登记不同、类却同名存在）——
/// v2 硬规矩下必须按缺本体处理，不许绑上。
Future<PoolJarInfo?> _fakeInspector(String jarAssetId) async {
  switch (jarAssetId) {
    case 'one':
      return const PoolJarInfo(
        md5: 'aa11aa11aa11aa11aa11aa11aa11aa11',
        sha256: 'bb22bb22bb22bb22bb22bb22bb22bb22',
        classNames: {'com.github.catvod.spider.PoolJarOk'},
      );
    case 'zakatv':
      return const PoolJarInfo(
        md5: '029005c7ce017dc0a412f2d079a29dab',
        sha256:
            '6858e0316858e0316858e0316858e0316858e0316858e0316858e0316858e031',
        classNames: {'com.github.catvod.spider.PoolJarBad'},
      );
  }
  return null;
}

Future<String?> _fakeResolver(String jarAssetId, PoolJarInfo info) async =>
    '/tmp/fake/$jarAssetId.jar';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('moyi_pool_site_test');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tempDir.path);
  });

  tearDownAll(() async {
    await tempDir.delete(recursive: true);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    for (final id in [
      'pooltest_py',
      'pooltest_book',
      'jar:one:PoolJarOk',
    ]) {
      SourceSite.importedSites.remove(id);
      SourceSite.importedPyFiles.remove(id);
      SourceSite.importedJsFiles.remove(id);
    }
    SourceSite.importedSites.removeWhere(
      (id, _) => id.startsWith('pooltest_dup'),
    );
    SourceSite.importedPyFiles.removeWhere(
      (id, _) => id.startsWith('pooltest_dup'),
    );
    JarBridge.unregister('jar:one:PoolJarOk');
    LiveSource.importedValues.removeWhere(
      (source) => source.id.startsWith('pooltest') || source.id == 'whos_lib_pool',
    );
    ContentRegistry.setPoolSources(const []);
  });

  Future<PoolLandingReport> syncWith(
    MemoryPoolStoreBackend backend, {
    bool hasActressLibrary = false,
  }) => PoolSiteLanding.synchronize(
    backend: backend,
    jarInspector: _fakeInspector,
    jarPathResolver: _fakeResolver,
    jarSupportedOverride: true,
    actressLibraryProbe: () async => hasActressLibrary,
  );

  test('段夹具 v1 全链落位：三类出登记、jar 按指纹分流、原生跳过、hongguo 不串区', () async {
    final backend = MemoryPoolStoreBackend();
    final snapshot = await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(_fixtureV1(), stamp: 'stamp-v1', libraryVersion: '20261129'),
      backend: backend,
    );
    expect(snapshot, isNotNull);
    expect(snapshot!.stations.length, 7);
    expect(snapshot.codes.length, 6);
    expect(snapshot.assets.length, 2);

    final report = await syncWith(backend);
    // 三段计数对平：7 行 = 落位 4 + 缺本体 1 + 缺类 1 + 原生跳过 1。
    expect(report.segmentStations, 7);
    expect(report.landedPy, 1);
    expect(report.landedLegado, 1);
    expect(report.landedLive, 1);
    expect(report.landedJar, 1);
    expect(report.jarUnavailableHash, 1);
    expect(report.jarUnavailableClass, 1);
    expect(report.skippedNative, 1);
    expect(
      report.landedTotal +
          report.jarUnavailableHash +
          report.jarUnavailableClass +
          report.skippedNative,
      7,
    );

    // py：登记进片库总表、文件落盘且内容逐字、按导入蜘蛛通路可寻址。
    final pySite = SourceSite.importedSites['pooltest_py'];
    expect(pySite, isNotNull);
    expect(pySite!.name, '池测影视');
    expect(pySite.importType, 'py');
    expect(pySite.description, startsWith(PoolSiteLanding.descriptionPrefix));
    final pyFileName = SourceSite.importedPyFiles['pooltest_py'];
    expect(pyFileName, 'pool_pooltest_py.py');
    final pyText = await File(
      await ImportFileStore.pathOf(pyFileName!),
    ).readAsString();
    expect(pyText, _pyCodeV1);
    expect(pyText, contains('categoryContent'));

    // legado：进阅读区来源表（池来源口），文件逐字。
    final novelSources = ContentRegistry.sourcesFor(ContentSection.novel);
    expect(novelSources.map((s) => s.id), contains('pooltest_book'));
    final bookSource = novelSources.firstWhere((s) => s.id == 'pooltest_book');
    expect(bookSource.name, '池测书源');

    // 直播：进直播总表、端点是本地文件、解析出 2 个频道。
    final live = LiveSource.allValues.firstWhere((s) => s.id == 'pooltest_live');
    expect(live.protocol, LiveProtocol.list);
    expect(live.endpoint, startsWith('file://'));
    final landed = await backend.readLanded();
    final liveLanded = landed.firstWhere((r) => r.siteId == 'pooltest_live');
    final liveText = await M3uFileStore.readText(liveLanded.fileName);
    expect(analyzeM3u(liveText, source: 'pooltest_live').channelCount, 2);

    // jar 成功行：桥登记＋片库登记都在，ext 原样。
    final jarSpec = JarBridge.specFor('jar:one:PoolJarOk');
    expect(jarSpec, isNotNull);
    expect(jarSpec!.className, 'com.github.catvod.spider.PoolJarOk');
    expect(jarSpec.ext, '{"k":"v"}');
    expect(SourceSite.importedSites['jar:one:PoolJarOk'], isNotNull);

    // jar 指纹不符行：类同名存在也不许绑——不登记、状态是缺本体。
    expect(JarBridge.specFor('jar:zakatv:PoolJarBad'), isNull);
    expect(SourceSite.importedSites['jar:zakatv:PoolJarBad'], isNull);
    expect(
      backend.statuses['jar:zakatv:PoolJarBad']!.$1,
      'missing_body_hash',
    );
    // jar 缺类行：指纹一致但类不在——同样不登记。
    expect(JarBridge.specFor('jar:one:PoolJarNoClass'), isNull);
    expect(
      backend.statuses['jar:one:PoolJarNoClass']!.$1,
      'missing_class',
    );

    // hongguo 归区：段里标 audio，火蚁本机是 drama 原生站——
    // 落位不许把它串进别的分区、不许造池登记，本机 drama 站原样。
    final hongguo = SourceSite.values.firstWhere((s) => s.id == 'hongguo');
    expect(hongguo.section, SourceSite.sectionDrama);
    expect(SourceSite.importedSites.containsKey('hongguo'), isFalse);
    expect(backend.statuses['hongguo']!.$1, 'skipped_native');
    expect(backend.statuses['hongguo']!.$2, contains('不串区'));
  });

  test('段夹具 v2：py 增量更新、未变保留、直播墓碑生效', () async {
    final backend = MemoryPoolStoreBackend();
    await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(_fixtureV1(), stamp: 'stamp-v1', libraryVersion: '20261129'),
      backend: backend,
    );
    await syncWith(backend);
    expect(
      LiveSource.allValues.map((s) => s.id),
      contains('pooltest_live'),
    );

    await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(_fixtureV2(), stamp: 'stamp-v2', libraryVersion: '20261130'),
      backend: backend,
    );
    final report = await syncWith(backend);
    expect(report.updated, 1);
    expect(report.tombstoned, 1);
    expect(report.kept, 2); // legado + jar 成功行未变
    expect(report.jarUnavailableHash, 1);
    expect(report.skippedNative, 1);

    // py 文件已换新版内容。
    final pyText = await File(
      await ImportFileStore.pathOf(
        SourceSite.importedPyFiles['pooltest_py']!,
      ),
    ).readAsString();
    expect(pyText, _pyCodeV2);

    // 墓碑：直播登记消失、账本行删除。
    expect(
      LiveSource.allValues.map((s) => s.id),
      isNot(contains('pooltest_live')),
    );
    final landed = await backend.readLanded();
    expect(landed.map((r) => r.siteId), isNot(contains('pooltest_live')));
    expect(backend.statuses['pooltest_live']!.$1, 'tombstone');
  });

  test('无站点段的老包：吸收为空、同步报无段，不动任何登记', () async {
    final backend = MemoryPoolStoreBackend();
    final snapshot = await PoolSiteStore.absorbSegmentFrom(
      (sql) async => throw StateError('no such table'),
      backend: backend,
    );
    expect(snapshot, isNull);
    final report = await syncWith(backend);
    expect(report.noSegment, isTrue);
    expect(report.landedTotal, 0);
  });

  test('冲突：内置同 id（hmav）的池行未采用，不覆盖内置登记', () async {
    final backend = MemoryPoolStoreBackend();
    final fixture = (
      stations: [
        _station(
          siteId: 'seed_hmav',
          canon: 'hmav',
          name: '池版河马',
          kind: 'pyImport',
          zone: 'video',
          sort: 1,
        ),
      ],
      codes: [
        _code(
          siteId: 'seed_hmav',
          fileName: 'hmav.py',
          codeText: _pyCodeV1,
        ),
      ],
    );
    await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(fixture, stamp: 'stamp-c1', libraryVersion: '20261129'),
      backend: backend,
    );
    final report = await syncWith(backend);
    expect(report.conflictsBundled, 1);
    expect(report.landedPy, 0);
    expect(backend.statuses['seed_hmav']!.$1, 'conflict_bundled');
    expect(await backend.readLanded(), isEmpty);
  });

  test('冲突：用户自有同 id 的池行未采用，用户登记原样保留', () async {
    final userRecord = ImportedSiteRecord(
      id: 'pooltest_py',
      name: '用户自己的池测站',
      type: ImportedSiteRecord.typePy,
      fileName: 'user_own.py',
      contentHash: 'x',
    );
    SharedPreferences.setMockInitialValues({
      'importedSites': jsonEncode([userRecord.toJson()]),
    });
    SourceSite.importedSites['pooltest_py'] = userRecord.asSite;
    SourceSite.importedPyFiles['pooltest_py'] = 'user_own.py';

    final backend = MemoryPoolStoreBackend();
    final fixture = (
      stations: [
        _station(
          siteId: 'seed_pooltest_py',
          canon: 'pooltest_py',
          name: '池测影视',
          kind: 'pyImport',
          zone: 'video',
          sort: 1,
        ),
      ],
      codes: [
        _code(
          siteId: 'seed_pooltest_py',
          fileName: 'pooltest_py.py',
          codeText: _pyCodeV1,
        ),
      ],
    );
    await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(fixture, stamp: 'stamp-c2', libraryVersion: '20261129'),
      backend: backend,
    );
    final report = await syncWith(backend);
    expect(report.conflictsOwn, 1);
    expect(report.landedPy, 0);
    expect(backend.statuses['seed_pooltest_py']!.$1, 'conflict_own');
    // 用户登记与文件映射一字未动。
    expect(SourceSite.importedSites['pooltest_py']!.name, '用户自己的池测站');
    expect(SourceSite.importedPyFiles['pooltest_py'], 'user_own.py');
    expect(await backend.readLanded(), isEmpty);
  });

  test('裁决2：同 canon 两行并存（身份认行 id），墓碑只删被指的那行', () async {
    final backend = MemoryPoolStoreBackend();
    final fixture = (
      stations: [
        _station(
          siteId: 'seed_dup_a',
          canon: 'pooltest_dup',
          name: '同组甲',
          kind: 'pyImport',
          zone: 'video',
          sort: 1,
        ),
        _station(
          siteId: 'seed_dup_b',
          canon: 'pooltest_dup',
          name: '同组乙',
          kind: 'pyImport',
          zone: 'video',
          sort: 2,
        ),
      ],
      codes: [
        _code(
          siteId: 'seed_dup_a',
          fileName: 'dup_a.py',
          codeText: _pyCodeV1,
        ),
        _code(
          siteId: 'seed_dup_b',
          fileName: 'dup_b.py',
          codeText: _pyCodeV2,
        ),
      ],
    );
    await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(fixture, stamp: 'stamp-d1', libraryVersion: '20261129'),
      backend: backend,
    );
    final report = await syncWith(backend);
    expect(report.landedPy, 2);
    // 两行各自占位：基准 id 归先行，另一行派生后缀 id。
    expect(SourceSite.importedSites['pooltest_dup']!.name, '同组甲');
    final derivedIds = SourceSite.importedSites.keys
        .where((id) => id.startsWith('pooltest_dup__'))
        .toList();
    expect(derivedIds, hasLength(1));
    expect(SourceSite.importedSites[derivedIds.single]!.name, '同组乙');
    final landed = await backend.readLanded();
    expect(landed, hasLength(2));
    expect(landed.map((r) => r.localId).toSet(), hasLength(2));

    // 墓碑只指乙行：乙的登记消失、甲原样保留。
    final fixture2 = (
      stations: [
        fixture.stations.first,
        _station(
          siteId: 'seed_dup_b',
          canon: 'pooltest_dup',
          name: '',
          kind: 'tombstone',
          zone: '',
          sort: 2,
          verifyNote: '2026-11-29T21:00:00',
        ),
      ],
      codes: [fixture.codes.first],
    );
    await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(fixture2, stamp: 'stamp-d2', libraryVersion: '20261130'),
      backend: backend,
    );
    final report2 = await syncWith(backend);
    expect(report2.tombstoned, 1);
    expect(SourceSite.importedSites['pooltest_dup']!.name, '同组甲');
    expect(
      SourceSite.importedSites.keys.any(
        (id) => id.startsWith('pooltest_dup__'),
      ),
      isFalse,
    );
    expect(await backend.readLanded(), hasLength(1));
  });

  test('裁决3：段内适配器扩展表如实计数上报，不落位不报错', () async {
    final backend = MemoryPoolStoreBackend();
    final fixture = (
      stations: [
        _station(
          siteId: 'seed_pooltest_py',
          canon: 'pooltest_py',
          name: '池测影视',
          kind: 'pyImport',
          zone: 'video',
          sort: 1,
        ),
      ],
      codes: [
        _code(
          siteId: 'seed_pooltest_py',
          fileName: 'pooltest_py.py',
          codeText: _pyCodeV1,
        ),
      ],
    );
    final snapshot = await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(
        fixture,
        stamp: 'stamp-a1',
        libraryVersion: '20261129',
        withAdapters: true,
      ),
      backend: backend,
    );
    expect(snapshot!.extraTables, {'seg_site_station_adapter': 3});
    final report = await syncWith(backend);
    expect(report.landedPy, 1);
    expect(report.extraSegmentTables, {'seg_site_station_adapter': 3});
    expect(report.adapterTableRows, 3);
    expect(report.summary, contains('适配器表共 3 行'));
  });

  test('F-6 livePlatform：ext 落位、whos_lib 无库标不可用/有库落位、无 ext 跳过、内置同 id 让位', () async {
    final backend = MemoryPoolStoreBackend();
    final fixture = (
      stations: [
        _station(
          siteId: 'pooltest_platform',
          canon: 'pooltest_platform',
          name: '池测平台',
          kind: 'livePlatform',
          zone: 'live',
          sort: 1,
        ),
        _station(
          siteId: 'whos_lib_pool',
          canon: 'whos_lib_pool',
          name: '池测本地库直播',
          kind: 'livePlatform',
          zone: 'live',
          sort: 2,
        ),
        _station(
          siteId: 'pooltest_platform_noext',
          canon: 'pooltest_platform_noext',
          name: '池测无ext平台',
          kind: 'livePlatform',
          zone: 'live',
          sort: 3,
        ),
        _station(
          siteId: 'bnzb',
          canon: 'bnzb',
          name: '百年直播',
          kind: 'livePlatform',
          zone: 'live',
          sort: 4,
        ),
      ],
      codes: [
        _code(
          siteId: 'pooltest_platform',
          ext: '{"protocol":"list",'
              '"endpoints":["https://fixture.invalid/plist.txt"],'
              '"group":"池测组"}',
        ),
        _code(
          siteId: 'whos_lib_pool',
          ext: '{"dependency":"local_actress_library",'
              '"protocol":"list","endpoints":[]}',
        ),
        _code(siteId: 'pooltest_platform_noext', ext: ''),
        _code(
          siteId: 'bnzb',
          ext: '{"protocol":"api",'
              '"endpoints":["https://fixture.invalid/bnzb"]}',
        ),
      ],
    );
    await PoolSiteStore.absorbSegmentFrom(
      _fakeQuery(fixture, stamp: 'stamp-f6', libraryVersion: '20261129'),
      backend: backend,
    );

    // 无本地女优库：whos_lib 行标不可用、不进直播总表、不计落位。
    final report = await syncWith(backend);
    expect(report.landedPlatform, 1);
    expect(report.unavailableDependency, 1);
    expect(report.skippedPlatform, 1);
    expect(report.conflictsBundled, 1);
    final platform = LiveSource.allValues.firstWhere(
      (s) => s.id == 'pooltest_platform',
    );
    expect(platform.protocol, LiveProtocol.list);
    expect(platform.endpoints, ['https://fixture.invalid/plist.txt']);
    expect(platform.group, '池测组');
    expect(
      LiveSource.allValues.map((s) => s.id),
      isNot(contains('whos_lib_pool')),
    );
    expect(backend.statuses['whos_lib_pool']!.$1, 'unavailable_dependency');
    expect(
      backend.statuses['pooltest_platform_noext']!.$1,
      'skipped_platform',
    );

    // 有本地女优库：whos_lib 行落位，端点是 whoslib:// 桥。
    final report2 = await syncWith(backend, hasActressLibrary: true);
    expect(report2.landedPlatform, 1);
    final whos = LiveSource.allValues.firstWhere((s) => s.id == 'whos_lib_pool');
    expect(whos.endpoints, ['whoslib://']);
    expect(whos.description, contains('依赖本地女优库'));
  });

  test('真资产核验：包内 zakatv 指纹与段内登记不一致（v2 前提）、one 一致且类在', () async {
    final zakatv = await PoolSiteLanding.inspectBundledJar('zakatv');
    expect(zakatv, isNotNull);
    // 火蚁包内实测指纹（INVENTORY §九④），与段内登记的
    // fd800a96… 不同——真段落位时 zakatv 行必须全数缺本体。
    expect(zakatv!.md5, '029005c7ce017dc0a412f2d079a29dab');
    expect(zakatv.md5, isNot('fd800a963fde845dd0a5fe797d7d7516'));
    expect(
      zakatv.classNames,
      contains('com.github.catvod.spider.ZakaMjv011Amns2'),
    );
    final one = await PoolSiteLanding.inspectBundledJar('one');
    expect(one, isNotNull);
    expect(one!.md5, 'af504c50de9f88246da9b086b5893c42');
    expect(one.classNames, contains('com.github.catvod.spider.One'));
    final youtube = await PoolSiteLanding.inspectBundledJar('youtube');
    expect(youtube, isNotNull);
    expect(youtube!.md5, 'd294ce251d3b2aa8528efff12cc4bf19');
    expect(
      youtube.classNames,
      contains('com.github.catvod.spider.YouTube'),
    );
  });
}
