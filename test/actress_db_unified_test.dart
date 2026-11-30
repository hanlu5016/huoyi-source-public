// 统一导入口 + 勾选删除（2026-11-28 用户令）：
//   一、导入口只留一个：按文件内容识别（站点库认格式标记、
//       磁力库认磁力链接、女优库认表结构），认出后走各自原路，
//       认不出给中文说明；三个旧导入按钮撤掉。
//   二、删除改勾选式：已导入项逐项列出（女优库/站点库/每个
//       磁力分类），勾哪项删哪项，没勾的一律不动，确认框写清
//       勾了哪几项。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_db_info.dart';
import 'package:moyi/actress/actress_db_kind.dart';
import 'package:moyi/actress/actress_db_manage_page.dart';
import 'package:moyi/actress/actress_magnet_library.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';
import 'package:moyi/station_library.dart';

const _stationSample = '''
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE station_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE station_items (site_id TEXT PRIMARY KEY, kind TEXT NOT NULL);
INSERT INTO station_meta (key, value) VALUES ('format', 'moyi-station-library');
INSERT INTO station_meta (key, value) VALUES ('format_version', '1');
COMMIT;
''';

const _magnetSample = '''
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE videos (vod_id TEXT PRIMARY KEY, vod_name TEXT);
CREATE TABLE actresses (name TEXT PRIMARY KEY);
CREATE TABLE video_play_urls (vod_id TEXT, play_url TEXT);
INSERT INTO videos VALUES ('MAG-1', '磁力作品');
INSERT INTO video_play_urls VALUES ('MAG-1', 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567');
COMMIT;
''';

/// 合并库样本（女优库＋磁力同表合一）：schema_meta 段放在大量
/// 磁力行之后（标记位置不影响判定），format 值可换（护栏用例
/// 换成 other_format 时不许吃合并库档）。
String _mergedSample(String format) {
  final buffer = StringBuffer('''
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE TABLE videos (vod_id TEXT PRIMARY KEY, vod_name TEXT);
CREATE TABLE actresses (name TEXT PRIMARY KEY);
CREATE TABLE video_play_urls (vod_id TEXT, play_url TEXT);
CREATE TABLE schema_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO videos VALUES ('HTTP-1', '普通作品');
INSERT INTO video_play_urls VALUES ('HTTP-1', 'https://example.com/a.m3u8');
''');
  for (var i = 0; i < 300; i++) {
    buffer.writeln(
      "INSERT INTO video_play_urls VALUES ('MAG-$i', "
      "'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567');",
    );
  }
  buffer.writeln(
    "INSERT INTO schema_meta (key, value) VALUES ('format', '$format');",
  );
  buffer.writeln('COMMIT;');
  return buffer.toString();
}

/// 记账假执行器（与 actress_sql_import_precheck_test 同款口径）：
/// flutter test 里 sqflite 工厂未初始化，真导入器开不了真库，
/// 控制器级真导入统一走这个假执行器（只记 SQL 不碰 sqlite）。
class _RecordingExecutor implements SqlImportExecutor {
  final tables = <String>{};
  final counts = <String, int>{};

  static String? _insertTable(String sql) {
    return RegExp(
      r'INSERT INTO\s+"?(\w+)',
      caseSensitive: false,
    ).firstMatch(sql)?.group(1)?.toLowerCase();
  }

  @override
  Future<void> execute(String sql) async {
    final upper = sql.trimLeft().toUpperCase();
    if (upper.startsWith('CREATE TABLE')) {
      final name = RegExp(
        r'CREATE TABLE\s+"?(\w+)',
        caseSensitive: false,
      ).firstMatch(sql)?.group(1)?.toLowerCase();
      if (name != null) tables.add(name);
    }
    final table = _insertTable(sql);
    if (table != null) counts[table] = (counts[table] ?? 0) + 1;
  }

  @override
  Future<void> executeBatch(List<String> statements) async {
    for (final statement in statements) {
      final table = _insertTable(statement);
      if (table == null) continue;
      counts[table] = (counts[table] ?? 0) + 1;
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql) async {
    if (sql.contains('sqlite_master')) {
      return [
        for (final t in tables) {'name': t},
      ];
    }
    final table =
        RegExp(r'FROM\s+(\w+)', caseSensitive: false)
            .firstMatch(sql)
            ?.group(1)
            ?.toLowerCase() ??
        '';
    return [
      {'COUNT(*)': counts[table] ?? 0},
    ];
  }

  @override
  Future<void> close() async {}
}

class _FakeMagnetStore implements MagnetLibraryStore {
  _FakeMagnetStore(this.records);

  final List<MagnetLibraryRecord> records;
  final List<int> removedIds = [];

  @override
  Future<List<MagnetLibraryRecord>> listLibraries() async =>
      List.of(records);

  @override
  Future<MagnetMergeResult> mergeFromStaging({
    required String stagingPath,
    required String name,
    required String sourceName,
  }) async =>
      const MagnetMergeResult(ok: false, error: '测试假实现不合并');

@override
  Future<MagnetAutoRegisterResult> ensureAutoRegistered({
    required String sourceName,
  }) async => const MagnetAutoRegisterResult(skippedReason: '假存储不登记');

  @override
  Future<MagnetRemoveResult> removeLibrary(int libraryId) async {
    removedIds.add(libraryId);
    final index = records.indexWhere((r) => r.id == libraryId);
    final removed = index >= 0 ? records.removeAt(index) : null;
    return MagnetRemoveResult(
      removedWorks: removed?.works ?? 0,
      removedPlayUrls: removed?.playUrls ?? 0,
    );
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('按内容识别文件类型', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync());
    tearDown(() => temp.deleteSync(recursive: true));

    Future<String> write(String name, String content) async {
      final file = File('${temp.path}/$name')..writeAsStringSync(content);
      return file.path;
    }

    test('站点库样本认成站点库（.sql 与 .sql.gz）', () async {
      final sql = await write('站点.sql', _stationSample);
      expect(await detectActressDbFileKind(sql), ActressDbFileKind.station);
      final gz = File('${temp.path}/站点.sql.gz')
        ..writeAsBytesSync(gzip.encode(utf8.encode(_stationSample)));
      expect(
        await detectActressDbFileKind(gz.path),
        ActressDbFileKind.station,
      );
    });

    test('女优库固件认成女优库（.sql 与 .sql.gz）', () async {
      const fixture = 'test/fixtures/actress_sample.sql';
      expect(
        await detectActressDbFileKind(fixture),
        ActressDbFileKind.actress,
      );
      final gz = File('${temp.path}/女优库.sql.gz')
        ..writeAsBytesSync(
          gzip.encode(await File(fixture).readAsBytes()),
        );
      expect(
        await detectActressDbFileKind(gz.path),
        ActressDbFileKind.actress,
      );
    });

    test('磁力样本认成磁力库', () async {
      final sql = await write('磁力库.sql', _magnetSample);
      expect(await detectActressDbFileKind(sql), ActressDbFileKind.magnet);
    });

    test('合并库样本认成女优库（磁力行再多也不判磁力）', () async {
      final sql = await write('合并库.sql', _mergedSample('actress_library'));
      expect(await detectActressDbFileKind(sql), ActressDbFileKind.actress);
      final gz = File('${temp.path}/合并库.sql.gz')
        ..writeAsBytesSync(
          gzip.encode(utf8.encode(_mergedSample('actress_library'))),
        );
      expect(
        await detectActressDbFileKind(gz.path),
        ActressDbFileKind.actress,
      );
    });

    test('大量磁力行但无 schema_meta 标记仍判磁力库', () async {
      final sql = await write(
        '纯磁力.sql',
        _mergedSample('actress_library').replaceAll('schema_meta', 'x_meta'),
      );
      expect(await detectActressDbFileKind(sql), ActressDbFileKind.magnet);
    });

    test('schema_meta 在但 format 不是 actress_library 不吃合并档', () async {
      final sql = await write('别的格式.sql', _mergedSample('other_format'));
      expect(await detectActressDbFileKind(sql), ActressDbFileKind.magnet);
    });

    test('认不出：杂文件与只有磁力链接没有表结构的', () async {
      final junk = await write('杂.sql', 'hello\nworld\n');
      expect(
        await detectActressDbFileKind(junk),
        ActressDbFileKind.unknown,
      );
      final linkOnly = await write(
        '链接.sql',
        'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567\n',
      );
      expect(
        await detectActressDbFileKind(linkOnly),
        ActressDbFileKind.unknown,
      );
    });

    test('损坏的 .sql.gz 在识别这一步就抛错，不往下导', () async {
      final bytes = gzip.encode(utf8.encode(_magnetSample));
      bytes[30] = bytes[30] ^ 0xFF;
      final bad = File('${temp.path}/坏.sql.gz')..writeAsBytesSync(bytes);
      await expectLater(
        detectActressDbFileKind(bad.path),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('管理页统一导入口与勾选删除', () {
    late Directory temp;
    late String dbPath;
    setUp(() {
      temp = Directory.systemTemp.createTempSync();
      dbPath = '${temp.path}/女优库.db';
      File(dbPath).writeAsStringSync('FAKEDB');
    });
    tearDown(() => temp.deleteSync(recursive: true));

    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 12; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
    }

    Widget page({
      ActressDbTaskController? controller,
      Future<ActressDbInfo> Function(String)? infoLoader,
      Future<String?> Function()? pickSqlFile,
      Future<ActressDbFileKind> Function(String)? dbKindDetector,
      Future<StationLibraryImportResult> Function(String)?
          stationImportFromPath,
      Future<MagnetLibraryStore> Function(String)? magnetStoreOpener,
      Future<void> Function()? stationDeleter,
      Future<({bool imported, int itemCount, bool backupExists})>
          Function()?
          stationStatusLoader,
    }) {
      return MaterialApp(
        home: ActressDbManagePage(
          dbPath: dbPath,
          closeDatabase: () async {},
          reloadDatabase: () async {},
          controller: controller ?? ActressDbTaskController(),
          infoLoader: infoLoader ??
              (_) async => const ActressDbInfo(
                    exists: true,
                    fileBytes: 2048,
                    videos: 10,
                    actresses: 3,
                    playUrls: 12,
                  ),
          metaLoader: () async => null,
          pickSqlFile: pickSqlFile,
          dbKindDetector: dbKindDetector,
          stationImportFromPath: stationImportFromPath,
          magnetStoreOpener: magnetStoreOpener,
          stationDeleter: stationDeleter,
          stationStatusLoader: stationStatusLoader ??
              () async =>
                  (imported: false, itemCount: 0, backupExists: false),
          stationMetaLoader: () async => null,
        ),
      );
    }

    void tallViewport(WidgetTester tester) {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }

    testWidgets('全页只有一个导入口，三个旧导入按钮都没了', (tester) async {
      tallViewport(tester);
      await tester.pumpWidget(page());
      await settle(tester);
      expect(find.text('导入数据库'), findsOneWidget);
      expect(find.text('选文件导入'), findsOneWidget);
      expect(find.text('导入 .sql 数据库'), findsNothing);
      expect(find.text('导入磁力分类库'), findsNothing);
      expect(find.text('导入站点库'), findsNothing);
      expect(find.text('删除数据库'), findsNothing);
      expect(find.text('删除站点库'), findsNothing);
    });

    testWidgets('识别出站点库：走站点库导入并回结果', (tester) async {
      tallViewport(tester);
      String? importedPath;
      await tester.pumpWidget(
        page(
          pickSqlFile: () async => '/tmp/魔蚁站点.sql',
          dbKindDetector: (_) async => ActressDbFileKind.station,
          stationImportFromPath: (path) async {
            importedPath = path;
            return const StationLibraryImportResult(
              ok: true,
              itemCount: 112,
            );
          },
        ),
      );
      await settle(tester);
      await tester.tap(find.text('选文件导入'));
      await settle(tester);
      expect(importedPath, '/tmp/魔蚁站点.sql');
      expect(find.textContaining('已导入站点库：共 112 条'), findsOneWidget);
    });

    testWidgets('认不出：给中文说明且不导任何库', (tester) async {
      tallViewport(tester);
      final controller = ActressDbTaskController();
      await tester.pumpWidget(
        page(
          controller: controller,
          pickSqlFile: () async => '/tmp/杂文件.sql',
          dbKindDetector: (_) async => ActressDbFileKind.unknown,
        ),
      );
      await settle(tester);
      await tester.tap(find.text('选文件导入'));
      await settle(tester);
      expect(find.textContaining('认不出'), findsWidgets);
      expect(controller.sqlImportResult, isNull);
      expect(controller.magnetImportResult, isNull);
      expect(File(dbPath).existsSync(), isTrue);
    });

    testWidgets('识别出磁力库但还没有女优库：拦下并说明先导女优库', (
      tester,
    ) async {
      tallViewport(tester);
      await tester.pumpWidget(
        page(
          infoLoader: (_) async => const ActressDbInfo(exists: false),
          pickSqlFile: () async => '/tmp/磁力库.sql',
          dbKindDetector: (_) async => ActressDbFileKind.magnet,
        ),
      );
      await settle(tester);
      await tester.tap(find.text('选文件导入'));
      await settle(tester);
      expect(find.textContaining('还没有女优库'), findsWidgets);
    });

    testWidgets('真识别 + 真导入：女优库固件经统一入口整库导入成功', (
      tester,
    ) async {
      tallViewport(tester);
      final controller = ActressDbTaskController();
      controller.importerFactory = () => ActressSqlImporter(
        executorFactory: (tempPath) async {
          await File(tempPath).writeAsString('NEWDB');
          return _RecordingExecutor();
        },
      );
      await tester.pumpWidget(
        page(
          controller: controller,
          infoLoader: (_) async => const ActressDbInfo(exists: false),
          pickSqlFile: () async => 'test/fixtures/actress_sample.sql',
          // 不注入 dbKindDetector：走真识别（固件应认成女优库）。
        ),
      );
      await settle(tester);
      // 点击与它触发的真文件读写（识别流式扫 + 预检 + 灌库）必须
      // 在同一个 runAsync 块里，假异步区里真 IO 不返回（老坑）。
      await tester.runAsync(() async {
        await tester.tap(find.text('选文件导入'));
        for (var i = 0; i < 60; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          await tester.pump(const Duration(milliseconds: 50));
          if (controller.sqlImportResult != null) break;
        }
      });
      expect(controller.sqlImportResult?.ok, isTrue);
      expect(find.textContaining('已导入：300 部作品'), findsWidgets);
    });

    testWidgets('勾选删除：只删勾中的磁力分类，其余分类与女优库、站点库不动', (
      tester,
    ) async {
      tallViewport(tester);
      final store = _FakeMagnetStore([
        const MagnetLibraryRecord(
          id: 1,
          name: '甲库',
          category: '分类甲',
          sourceName: '甲库.sql',
          importedAtMillis: 0,
          works: 5,
          playUrls: 5,
        ),
        const MagnetLibraryRecord(
          id: 2,
          name: '乙库',
          category: '分类乙',
          sourceName: '乙库.sql',
          importedAtMillis: 0,
          works: 7,
          playUrls: 7,
        ),
      ]);
      var stationDeleteCalls = 0;
      final controller = ActressDbTaskController();
      await tester.pumpWidget(
        page(
          controller: controller,
          magnetStoreOpener: (_) async => store,
          stationDeleter: () async => stationDeleteCalls++,
          stationStatusLoader: () async =>
              (imported: true, itemCount: 112, backupExists: false),
        ),
      );
      await settle(tester);
      // 三类项都在清单里：女优库、站点库、两个磁力分类。
      expect(find.byKey(const ValueKey('delete-item-actress')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('delete-item-station')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('delete-item-magnet:1')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('delete-item-magnet:2')),
          findsOneWidget);
      // 只勾分类甲。
      await tester.tap(find.byKey(const ValueKey('delete-item-magnet:1')));
      await settle(tester);
      await tester.tap(find.textContaining('删除所选'));
      await settle(tester);
      // 确认框写清只勾了分类甲（断言限定在弹窗内，页面背景里
      // 本来就有分类乙的行）。
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('这次勾选的是：磁力分类「分类甲」'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('分类乙'),
        ),
        findsNothing,
      );
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('删除'),
        ),
      );
      await settle(tester);
      // 只删了分类甲：乙的作品数原样，女优库文件还在，站点库没删。
      expect(store.removedIds, [1]);
      expect(store.records, hasLength(1));
      expect(store.records.single.category, '分类乙');
      expect(store.records.single.works, 7);
      expect(File(dbPath).existsSync(), isTrue);
      expect(stationDeleteCalls, 0);
      // 页面上分类甲的行与勾选项都没了，分类乙还在。
      expect(find.byKey(const ValueKey('delete-item-magnet:1')),
          findsNothing);
      expect(find.byKey(const ValueKey('delete-item-magnet:2')),
          findsOneWidget);
      expect(find.text('分类乙'), findsWidgets);
    });
  });
}
