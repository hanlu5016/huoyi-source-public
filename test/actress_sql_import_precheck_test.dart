import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_db_info.dart';
import 'package:moyi/actress/actress_db_manage_page.dart';
import 'package:moyi/actress/actress_magnet_library.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';
import 'package:moyi/actress/actress_table_update.dart';

/// 2026-11-28 导入失败修复批的测试：
/// 1) 导入前预检——好文件放行、改坏/截断的 .sql.gz 整单拒收且
///    报错是中文结论、临时库执行器根本不被创建；
/// 2) gzip 内容丢了 .gz 后缀（改名成 .sql）按魔数认、照常导；
/// 3) 话术映射——FormatException 一族翻中文、Bad state 前缀剥掉；
/// 4) 暂存保真——暂存名保住 .sql.gz、暂存副本与源文件逐字节同；
/// 5) 磁力区状态单一来源——过期成功结果不和空态同屏打架。

/// 记账假执行器（与 actress_sql_import_test 同款口径）：只记 SQL
/// 不碰真 sqlite；校验查询按记下的行数回答。
class _RecordingExecutor implements SqlImportExecutor {
  final batches = <List<String>>[];
  final singles = <String>[];
  final tables = <String>{};
  final counts = <String, int>{};
  var closed = false;

  static String? _insertTable(String sql) {
    return RegExp(
      r'INSERT INTO\s+"?(\w+)',
      caseSensitive: false,
    ).firstMatch(sql)?.group(1)?.toLowerCase();
  }

  @override
  Future<void> execute(String sql) async {
    singles.add(sql);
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
    batches.add(List<String>.of(statements));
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
  Future<void> close() async {
    closed = true;
  }
}

/// 可控成功/失败的假导入器（控制器测试用）。
class _FakeImporter extends ActressSqlImporter {
  _FakeImporter(this.result);
  final ActressSqlImportResult result;
  var calls = 0;

  @override
  Future<ActressSqlImportResult> importFile({
    required String sqlPath,
    required String dbPath,
    required Future<void> Function() closeDatabase,
    void Function(ActressSqlImportProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    calls++;
    return result;
  }
}

class _FakeMagnetStore implements MagnetLibraryStore {
  _FakeMagnetStore(this.records);
  final List<MagnetLibraryRecord> records;

  @override
  Future<List<MagnetLibraryRecord>> listLibraries() async => records;

  @override
  Future<MagnetMergeResult> mergeFromStaging({
    required String stagingPath,
    required String name,
    required String sourceName,
  }) =>
      throw UnimplementedError();

@override
  Future<MagnetAutoRegisterResult> ensureAutoRegistered({
    required String sourceName,
  }) async => const MagnetAutoRegisterResult(skippedReason: '假存储不登记');

  @override
  Future<MagnetRemoveResult> removeLibrary(int libraryId) async =>
      const MagnetRemoveResult(removedWorks: 0, removedPlayUrls: 0);

  @override
  Future<void> close() async {}
}

void main() {
  group('导入前预检', () {
    late Directory tempDir;
    late List<int> sqlBytes;
    late List<int> gzBytes;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('precheck_test_');
      sqlBytes = File('test/fixtures/actress_sample.sql').readAsBytesSync();
      gzBytes = gzip.encode(sqlBytes);
    });

    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    Future<ActressSqlImportResult> runImport(
      String fileName,
      List<int> bytes, {
      required int Function() factoryCalls,
      required _RecordingExecutor executor,
      bool Function()? isCancelled,
    }) async {
      final sqlPath = '${tempDir.path}/$fileName';
      await File(sqlPath).writeAsBytes(bytes, flush: true);
      final livePath = '${tempDir.path}/女优库.db';
      await File(livePath).writeAsString('OLDDB');
      final importer = ActressSqlImporter(
        executorFactory: (tempPath) async {
          factoryCalls();
          await File(tempPath).writeAsString('NEWDB');
          return executor;
        },
      );
      return importer.importFile(
        sqlPath: sqlPath,
        dbPath: livePath,
        closeDatabase: () async {},
        onProgress: (_) {},
        isCancelled: isCancelled,
      );
    }

    test('好 .sql.gz 放行：预检过、导入成、进度报过检查阶段', () async {
      final executor = _RecordingExecutor();
      var factoryCalls = 0;
      final sqlPath = '${tempDir.path}/good.sql.gz';
      await File(sqlPath).writeAsBytes(gzBytes, flush: true);
      final livePath = '${tempDir.path}/女优库.db';
      await File(livePath).writeAsString('OLDDB');
      final progress = <ActressSqlImportProgress>[];
      final importer = ActressSqlImporter(
        executorFactory: (tempPath) async {
          factoryCalls++;
          await File(tempPath).writeAsString('NEWDB');
          return executor;
        },
      );
      final result = await importer.importFile(
        sqlPath: sqlPath,
        dbPath: livePath,
        closeDatabase: () async {},
        onProgress: progress.add,
      );
      expect(result.ok, isTrue, reason: result.error);
      expect(result.videos, 300);
      expect(factoryCalls, 1);
      expect(
        progress.any((p) => p.phase == '正在检查文件'),
        isTrue,
        reason: '预检要计入进度显示，别让用户以为卡死',
      );
    });

    test('好 .sql 放行', () async {
      final executor = _RecordingExecutor();
      var factoryCalls = 0;
      final result = await runImport(
        'good.sql',
        sqlBytes,
        factoryCalls: () => factoryCalls++,
        executor: executor,
      );
      expect(result.ok, isTrue, reason: result.error);
      expect(factoryCalls, 1);
    });

    test('gzip 内容改名成 .sql：按魔数认、照常导', () async {
      final executor = _RecordingExecutor();
      var factoryCalls = 0;
      final result = await runImport(
        'renamed.sql',
        gzBytes,
        factoryCalls: () => factoryCalls++,
        executor: executor,
      );
      expect(result.ok, isTrue, reason: result.error);
      expect(result.videos, 300);
    });

    test('改坏的 .sql.gz：预检整单拒收、执行器不创建、原库不动', () async {
      final bad = List<int>.of(gzBytes);
      bad[bad.length * 2 ~/ 5] ^= 0xFF;
      final executor = _RecordingExecutor();
      var factoryCalls = 0;
      final result = await runImport(
        'bad.sql.gz',
        bad,
        factoryCalls: () => factoryCalls++,
        executor: executor,
      );
      expect(result.ok, isFalse);
      expect(result.error, actressSqlFileDamagedMessage);
      expect(result.error, isNot(contains('FormatException')));
      expect(factoryCalls, 0, reason: '预检拒收就不许建临时库灌一半');
      expect(
        await File('${tempDir.path}/女优库.db').readAsString(),
        'OLDDB',
      );
    });

    test('截断的 .sql.gz（只剩六成）：流读完不报错也要靠尾部对账拒收', () async {
      final truncated = gzBytes.sublist(0, gzBytes.length * 3 ~/ 5);
      final executor = _RecordingExecutor();
      var factoryCalls = 0;
      final result = await runImport(
        'truncated.sql.gz',
        truncated,
        factoryCalls: () => factoryCalls++,
        executor: executor,
      );
      expect(result.ok, isFalse);
      expect(result.error, actressSqlFileDamagedMessage);
      expect(factoryCalls, 0);
    });

    test('只剩 gzip 头的假文件：拒收', () async {
      final fake = <int>[0x1F, 0x8B, 0x08, 0, 0, 0, 0, 0, 0, 3, 1, 2, 3];
      final executor = _RecordingExecutor();
      var factoryCalls = 0;
      final result = await runImport(
        'fake.sql.gz',
        fake,
        factoryCalls: () => factoryCalls++,
        executor: executor,
      );
      expect(result.ok, isFalse);
      expect(result.error, actressSqlFileDamagedMessage);
      expect(factoryCalls, 0);
    });

    test('预检中取消：按已取消收尾、不建库', () async {
      final executor = _RecordingExecutor();
      var factoryCalls = 0;
      final result = await runImport(
        'good.sql.gz',
        gzBytes,
        factoryCalls: () => factoryCalls++,
        executor: executor,
        isCancelled: () => true,
      );
      expect(result.ok, isFalse);
      expect(result.error, '已取消，数据库未改动');
      expect(factoryCalls, 0);
    });
  });

  group('话术映射补漏', () {
    test('FormatException 一族翻成文件损坏中文', () {
      expect(
        ActressDbTaskController.friendlySqlImportError(
          'FormatException: Unexpected extension byte (at offset 61440)',
        ),
        actressSqlFileDamagedMessage,
      );
      expect(
        ActressDbTaskController.friendlySqlImportError(
          'FormatException: Filter error, bad data',
        ),
        actressSqlFileDamagedMessage,
      );
    });

    test('Bad state 英文前缀剥掉、中文结论保留', () {
      expect(
        ActressDbTaskController.friendlySqlImportError(
          'Bad state: 数据库文件删不掉，可能仍被占用',
        ),
        '数据库文件删不掉，可能仍被占用',
      );
    });

    test('原有口径不误伤：中文结论与空间不足照旧', () {
      expect(
        ActressDbTaskController.friendlySqlImportError('缺表：videos，不是女优库'),
        '缺表：videos，不是女优库',
      );
      expect(
        ActressDbTaskController.friendlySqlImportError(
          'No space left on device',
        ),
        contains('存储空间不足'),
      );
    });
  });

  group('暂存保真与结果作废', () {
    late Directory tempDir;
    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('staging_test_');
    });
    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    test('暂存名保住 .sql.gz、副本与源文件逐字节一致', () async {
      final gzBytes = gzip.encode(
        File('test/fixtures/actress_sample.sql').readAsBytesSync(),
      );
      final srcPath = '${tempDir.path}/actress-db.sql.gz';
      await File(srcPath).writeAsBytes(gzBytes, flush: true);
      final controller = ActressDbTaskController();
      controller.saveMeta = (_) async {};
      controller.importerFactory = () => _FakeImporter(
        const ActressSqlImportResult(ok: false, error: '故意失败'),
      );
      final dbPath = '${tempDir.path}/女优库.db';
      await controller.startSqlImport(
        sqlPath: srcPath,
        dbPath: dbPath,
        closeDatabase: () async {},
      );
      expect(controller.stagedSqlAvailable, isTrue);
      final staged = controller.stagedSqlPath;
      expect(staged, isNotNull);
      expect(staged!.endsWith('女优库待导入.sql.gz'), isTrue);
      final stagedBytes = await File(staged).readAsBytes();
      expect(listEquals(stagedBytes, gzBytes), isTrue);
    });

    test('换库成功：旧库的磁力/表格结果一并作废', () async {
      final controller = ActressDbTaskController();
      controller.saveMeta = (_) async {};
      controller.importerFactory = () => _FakeImporter(
        const ActressSqlImportResult(
          ok: true,
          videos: 3,
          actresses: 2,
          playUrls: 4,
        ),
      );
      controller.magnetImportResult = const MagnetMergeResult(
        ok: true,
        categories: ['4K原版'],
        addedWorks: 10,
        totalWorks: 10,
      );
      controller.tableUpdateResult = const ActressTableUpdateResult(
        ok: true,
        added: 1,
      );
      final srcPath = '${tempDir.path}/a.sql';
      await File(srcPath).writeAsString('SELECT 1;');
      await controller.startSqlImport(
        sqlPath: srcPath,
        dbPath: '${tempDir.path}/女优库.db',
        closeDatabase: () async {},
      );
      expect(controller.magnetImportResult, isNull);
      expect(controller.tableUpdateResult, isNull);
    });
  });

  group('磁力区状态单一来源（管理页）', () {
    late Directory temp;
    late String dbPath;
    setUp(() {
      temp = Directory.systemTemp.createTempSync();
      dbPath = '${temp.path}/女优库.db';
      File(dbPath).writeAsStringSync('FAKEDB');
    });
    tearDown(() => temp.deleteSync(recursive: true));

    Future<void> pumpPage(
      WidgetTester tester,
      ActressDbTaskController controller,
    ) async {
      tester.view.physicalSize = const Size(900, 2600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: ActressDbManagePage(
              dbPath: dbPath,
              closeDatabase: () async {},
              reloadDatabase: () async {},
              controller: controller,
              infoLoader: (_) async => const ActressDbInfo(
                exists: true,
                fileBytes: 2048,
                videos: 10,
                actresses: 3,
                playUrls: 12,
              ),
              metaLoader: () async => null,
            ),
          ),
        );
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump(const Duration(milliseconds: 50));
        }
      });
    }

    testWidgets('过期成功结果＋当前库无登记：只显示空态，不打架', (tester) async {
      final controller = ActressDbTaskController();
      controller.magnetStoreOpener = (_) async => _FakeMagnetStore(const []);
      controller.magnetImportResult = const MagnetMergeResult(
        ok: true,
        categories: [
          '4K原版',
          'VR视频区',
          '三级写真',
          '亚洲无码原创',
          '亚洲有码原创',
          '动漫原创',
          '国产原创',
          '欧美无码',
          '素人有码系列',
          '韩国主播',
          '高清中字字幕',
        ],
        addedWorks: 96364,
        totalWorks: 96364,
      );
      await pumpPage(tester, controller);
      expect(find.textContaining('还没有导入过磁力分类库'), findsOneWidget);
      expect(find.textContaining('已导入 11 个分类'), findsNothing);
    });

    testWidgets('当前库有登记：显示登记列表、不显示空态', (tester) async {
      final controller = ActressDbTaskController();
      controller.magnetStoreOpener = (_) async => _FakeMagnetStore(const [
        MagnetLibraryRecord(
          id: 1,
          name: '磁力库',
          category: '4K原版',
          sourceName: '磁力库.sql.gz',
          importedAtMillis: 0,
          works: 100,
          playUrls: 100,
        ),
      ]);
      await pumpPage(tester, controller);
      expect(find.textContaining('还没有导入过磁力分类库'), findsNothing);
      expect(find.textContaining('4K原版'), findsWidgets);
    });

    testWidgets('失败结果＋当前库无登记：失败照常显示（刚发生的事）', (tester) async {
      final controller = ActressDbTaskController();
      controller.magnetStoreOpener = (_) async => _FakeMagnetStore(const []);
      controller.magnetImportResult = const MagnetMergeResult(
        ok: false,
        error: '文件校验没通过',
      );
      await pumpPage(tester, controller);
      expect(find.textContaining('导入失败：文件校验没通过'), findsOneWidget);
      expect(find.textContaining('还没有导入过磁力分类库'), findsOneWidget);
    });
  });
}
