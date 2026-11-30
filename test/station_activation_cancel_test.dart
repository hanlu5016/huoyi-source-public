import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_db_info.dart';
import 'package:moyi/actress/actress_db_manage_page.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/content_legado.dart';
import 'package:moyi/content_py.dart';
import 'package:moyi/content_registry.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/import_file_store.dart';
import 'package:moyi/station_builtin_baseline.dart';
import 'package:moyi/station_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 取消站点激活（2026-11-28 用户令）：内置站点版装上就能用。
/// 本组钉的是新口径：全新状态（从未导入过任何文件）下包内
/// 打底自动顶上、名单 112 站全部在列且打开门放行；盘上导入
/// 库优先于打底；删导入库回打底不回锁；手动再导入不弄坏
/// 状态；管理页呈「已随包内置」且打底不进勾选删除。

const _fixtureManifest = {'legado_8059_0', 'asmrhoney'};

/// 极小 SQL VALUES 解析（只服务固件解析，与 station_library_
/// test 同款）：字符串（'' 转义）、整数、NULL。
List<Object?> _parseValuesAt(String text, int openParen) {
  final values = <Object?>[];
  var i = openParen + 1;
  while (i < text.length) {
    final c = text[i];
    if (c == ' ' || c == '\n' || c == '\t' || c == ',') {
      i++;
      continue;
    }
    if (c == ')') break;
    if (c == "'") {
      final buf = StringBuffer();
      i++;
      while (i < text.length) {
        if (text[i] == "'") {
          if (i + 1 < text.length && text[i + 1] == "'") {
            buf.write("'");
            i += 2;
            continue;
          }
          i++;
          break;
        }
        buf.write(text[i]);
        i++;
      }
      values.add(buf.toString());
      continue;
    }
    if (text.startsWith('NULL', i)) {
      values.add(null);
      i += 4;
      continue;
    }
    final m = RegExp(r'-?\d+').matchAsPrefix(text, i);
    if (m != null) {
      values.add(int.parse(m.group(0)!));
      i = m.end;
      continue;
    }
    throw StateError('无法解析 VALUES');
  }
  return values;
}

({Map<String, String> meta, List<Map<String, Object?>> rows})
_parseStationSql(String sql) {
  final meta = <String, String>{};
  final rows = <Map<String, Object?>>[];
  var from = 0;
  while (true) {
    final idx = sql.indexOf('INSERT INTO station_meta', from);
    if (idx < 0) break;
    final open = sql.indexOf('(', sql.indexOf('VALUES', idx));
    final values = _parseValuesAt(sql, open);
    meta['${values[0]}'] = '${values[1]}';
    from = open + 1;
  }
  from = 0;
  const columns = [
    'site_id', 'kind', 'section', 'name', 'asset_path', 'source_type',
    'extra_json', 'byte_len', 'sha256', 'content',
  ];
  while (true) {
    final idx = sql.indexOf('INSERT INTO station_items', from);
    if (idx < 0) break;
    final open = sql.indexOf('(', sql.indexOf('VALUES', idx));
    final values = _parseValuesAt(sql, open);
    rows.add({for (var c = 0; c < columns.length; c++) columns[c]: values[c]});
    from = open + 1;
  }
  return (meta: meta, rows: rows);
}

/// 预灌执行器：写入语句一概忽略，版本门查询按预灌的固件
/// meta/rows 应答（测试宿主没有真库引擎，与本仓既有口径同）。
class _PreloadedExecutor implements SqlImportExecutor {
  _PreloadedExecutor(this.meta, this.rows);

  final Map<String, String> meta;
  final List<Map<String, Object?>> rows;

  @override
  Future<void> execute(String sql) async {}

  @override
  Future<void> executeBatch(List<String> statements) async {}

  @override
  Future<List<Map<String, Object?>>> query(String sql) async {
    if (sql.contains('station_meta')) {
      return [
        for (final e in meta.entries) {'key': e.key, 'value': e.value},
      ];
    }
    return [for (final row in rows) Map<String, Object?>.of(row)];
  }

  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;
  late String fixturePath;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('moyi_station_cancel');
    const provider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(provider, (call) async => tempDir.path);
    SharedPreferences.setMockInitialValues({});
    fixturePath = File(
      'test/fixtures/station_library_fixture.sql',
    ).absolute.path;
  });

  tearDownAll(() async {
    const provider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(provider, null);
    StationLibrary.debugDbPathOverride = null;
    StationLibrary.debugDiskLoader = null;
    StationLibrary.debugClearBuiltinProvider();
    await tempDir.delete(recursive: true);
  });

  setUp(() async {
    dbPath = '${tempDir.path}/station_library.db';
    StationLibrary.debugDbPathOverride = dbPath;
    StationLibrary.debugDiskLoader = null;
    StationLibrary.debugClearBuiltinProvider();
    StationLibrary.debugUnload();
    for (final p in [dbPath, '$dbPath.bak', '$dbPath.importing']) {
      final f = File(p);
      if (await f.exists()) await f.delete();
    }
  });

  tearDown(() {
    StationLibrary.debugDiskLoader = null;
    StationLibrary.debugClearBuiltinProvider();
    StationLibrary.debugUnload();
  });

  test('全新状态：包内打底顶上，名单 112 站全部在列、内容与包内资产逐字一致', () async {
    registerBuiltinStationLibrary();
    await StationLibrary.ensureLoaded();

    final manifest = ContentRegistry.stationLibraryManifestIds;
    expect(manifest, hasLength(112));
    expect(StationLibrary.usingBuiltinBaseline, isTrue);
    expect(StationLibrary.isImported, isTrue);
    expect(StationLibrary.itemCount, manifest.length);
    for (final id in manifest) {
      expect(StationLibrary.provides(id), isTrue, reason: id);
    }
    expect(
      StationLibrary.contentOf('legado_8059_0'),
      File('assets/legado_sources/legado_8059_0.json').readAsStringSync(),
    );
    expect(
      StationLibrary.contentOf('asmrhoney'),
      File('assets/audio_spiders/asmrhoney.py').readAsStringSync(),
    );
    expect(
      StationLibrary.contentOf('hongguo_audio'),
      File('assets/audio_spiders/hongguo.py').readAsStringSync(),
    );
  });

  test('打开门放行：听读 py 落盘走通、legado 不再抛未导入话术', () async {
    registerBuiltinStationLibrary();
    await StationLibrary.ensureLoaded();

    final landedPath = await ImportFileStore.pathOf('builtin_asmrhoney.py');
    if (await File(landedPath).exists()) await File(landedPath).delete();
    Object? pyError;
    try {
      await PyContentSource(
        id: 'asmrhoney',
        name: '🔞ASMRHoney',
        assetPath: 'assets/audio_spiders/asmrhoney.py',
      ).catalog('audio', 1);
    } catch (e) {
      pyError = e;
    }
    // 桥在测试宿主里不可用会另报错，但落盘必须已发生且逐字
    // 等于包内资产——打开门放行、字节来源是打底，得证。
    expect(
      pyError is AppFailure &&
          pyError.message == stationLibraryLockedMessage,
      isFalse,
    );
    expect(
      await File(landedPath).readAsString(),
      File('assets/audio_spiders/asmrhoney.py').readAsStringSync(),
    );

    Object? legadoError;
    try {
      await JsonContentSource(
        id: 'legado_8059_0',
        name: '978小说',
        assetPath: 'assets/legado_sources/legado_8059_0.json',
      ).categories();
    } catch (e) {
      legadoError = e;
    }
    expect(legadoError, isNotNull);
    expect(
      legadoError is AppFailure &&
          legadoError.message == stationLibraryLockedMessage,
      isFalse,
    );
  });

  test('盘上导入库优先于打底：盘上有什么用什么，不在盘上的不打底补', () async {
    StationLibrary.debugDiskLoader = () async => const [
      StationLibraryItem(
        siteId: 'legado_8059_0',
        kind: 'legado_json',
        section: 'novel',
        name: '978小说',
        assetPath: 'assets/legado_sources/legado_8059_0.json',
        sourceType: 0,
        extra: {},
        content: 'DISK_CONTENT',
      ),
      StationLibraryItem(
        siteId: 'asmrhoney',
        kind: 'audio_py',
        section: 'audio',
        name: '🔞ASMRHoney',
        assetPath: 'assets/audio_spiders/asmrhoney.py',
        sourceType: null,
        extra: {},
        content: 'DISK_PY',
      ),
    ];
    registerBuiltinStationLibrary();
    await StationLibrary.ensureLoaded();

    expect(StationLibrary.usingBuiltinBaseline, isFalse);
    expect(StationLibrary.contentOf('legado_8059_0'), 'DISK_CONTENT');
    expect(StationLibrary.contentOf('asmrhoney'), 'DISK_PY');
    final other = ContentRegistry.stationLibraryManifestIds.firstWhere(
      (id) => id != 'legado_8059_0' && id != 'asmrhoney',
    );
    expect(StationLibrary.provides(other), isFalse);
  });

  test('删导入库回打底：库与备份删净，名单站保持可用不回锁', () async {
    StationLibrary.debugDiskLoader = () async => const [
      StationLibraryItem(
        siteId: 'asmrhoney',
        kind: 'audio_py',
        section: 'audio',
        name: '🔞ASMRHoney',
        assetPath: 'assets/audio_spiders/asmrhoney.py',
        sourceType: null,
        extra: {},
        content: 'DISK_PY',
      ),
    ];
    registerBuiltinStationLibrary();
    await StationLibrary.ensureLoaded();
    expect(StationLibrary.usingBuiltinBaseline, isFalse);
    await File(dbPath).writeAsString('db');
    await File('$dbPath.bak').writeAsString('bak');

    await StationLibrary.deleteLibrary();

    expect(await File(dbPath).exists(), isFalse);
    expect(await File('$dbPath.bak').exists(), isFalse);
    expect(StationLibrary.usingBuiltinBaseline, isTrue);
    for (final id in ContentRegistry.stationLibraryManifestIds) {
      expect(StationLibrary.provides(id), isTrue, reason: id);
    }
  });

  test('手动再导入站点库不弄坏状态：导入成功后名单站仍全部可用', () async {
    registerBuiltinStationLibrary();
    await StationLibrary.ensureLoaded();
    expect(StationLibrary.itemCount, 112);

    final parsed = _parseStationSql(await File(fixturePath).readAsString());
    final importer = StationLibraryImporter(
      executorFactory: (path) async {
        await File(path).create(recursive: true);
        return _PreloadedExecutor(parsed.meta, parsed.rows);
      },
    );
    final result = await StationLibrary.importPickedFile(
      fixturePath,
      manifestIds: _fixtureManifest,
      currentCoreVersion: 999,
      importer: importer,
    );
    expect(result.ok, isTrue, reason: result.error);
    // 导入后重载：测试宿主读不了真库文件会回落到包内打底
    // （真机上是导入库接管，同样全量可用）——两条路名单站
    // 都一个不少，手动导入弄不坏状态。
    for (final id in ContentRegistry.stationLibraryManifestIds) {
      expect(StationLibrary.provides(id), isTrue, reason: id);
    }
  });

  testWidgets('管理页站点库区：打底态呈「已随包内置」、不进勾选删除', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ActressDbManagePage(
          dbPath: '/tmp/station_cancel_actress.db',
          closeDatabase: () async {},
          reloadDatabase: () async {},
          infoLoader: (_) async => const ActressDbInfo(exists: false),
          metaLoader: () async => null,
          stationStatusLoader: () async =>
              (imported: true, itemCount: 112, backupExists: false),
          stationMetaLoader: () async => null,
          stationBuiltinLoader: () async => true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.scrollUntilVisible(find.text('站点库'), 200);
    expect(find.textContaining('站点已随包内置'), findsOneWidget);
    expect(find.textContaining('不需要导入站点库'), findsOneWidget);
    expect(find.textContaining('还没有导入站点库'), findsNothing);
    await tester.scrollUntilVisible(find.text('删除已导入的库'), 200);
    expect(
      find.byKey(const ValueKey('delete-item-station')),
      findsNothing,
    );
  });
}
