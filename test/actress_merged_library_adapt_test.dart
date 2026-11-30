// 合并库（女优＋磁力）导入适配（2026-11-28）测试：
// 1) 自动登记切片计划（纯函数）：分类自作品实际分类派生、
//    兜底片与撞名并入、已有同名不动、只补缺；
// 2) 整库导入成功后控制器触发自动登记（假存储记账）；
// 3) core_version 不设门：合并形态夹具（schema_meta 带
//    core_version=2099.01.01）在真导入器（记账执行器）下整
//    单导通——本树导入链只做结构校验（缺表/没作品/没地址
//    才拒），版本值只随库留痕、不参与比对。
// 真 sqlite 层的登记 SQL 端到端按本仓惯例另行用 sqlite3 重
// 放验证（见本批报告），flutter test 里 sqflite 打不开真库。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_magnet_library.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';

/// 记账假执行器（与 actress_db_unified_test 同款口径）。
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
        RegExp(
              r'FROM\s+(\w+)',
              caseSensitive: false,
            ).firstMatch(sql)?.group(1)?.toLowerCase() ??
        '';
    return [
      {'COUNT(*)': counts[table] ?? 0},
    ];
  }

  @override
  Future<void> close() async {}
}

/// 可控结果的假导入器（控制器触发测试用）。
class _FakeImporter extends ActressSqlImporter {
  _FakeImporter(this.result);
  final ActressSqlImportResult result;

  @override
  Future<ActressSqlImportResult> importFile({
    required String sqlPath,
    required String dbPath,
    required Future<void> Function() closeDatabase,
    void Function(ActressSqlImportProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async => result;
}

/// 记账假磁力存储：只记 ensureAutoRegistered 的调用。
class _RecordingMagnetStore implements MagnetLibraryStore {
  final autoRegisterCalls = <String>[];
  var closeCalls = 0;

  @override
  Future<List<MagnetLibraryRecord>> listLibraries() async => const [];

  @override
  Future<MagnetMergeResult> mergeFromStaging({
    required String stagingPath,
    required String name,
    required String sourceName,
  }) async => const MagnetMergeResult(ok: false, error: '测试假实现不合并');

  @override
  Future<MagnetRemoveResult> removeLibrary(int libraryId) async =>
      const MagnetRemoveResult(removedWorks: 0, removedPlayUrls: 0);

  @override
  Future<MagnetAutoRegisterResult> ensureAutoRegistered({
    required String sourceName,
  }) async {
    autoRegisterCalls.add(sourceName);
    return const MagnetAutoRegisterResult(
      registeredSlices: ['国产原创'],
      works: 3,
      playUrls: 4,
    );
  }

  @override
  Future<void> close() async {
    closeCalls++;
  }
}

void main() {
  group('自动登记切片计划（magnetAutoRegisterPlan）', () {
    test('全部主分类出片 + 无分类磁力作品进兜底片', () {
      final plan = magnetAutoRegisterPlan(
        realCategories: ['国产原创', '有码', '欧美'],
        hasUncategorizedMagnetWorks: true,
        fallbackName: '合并库',
        existingSliceNames: const {},
      );
      expect(plan.slices, ['国产原创', '有码', '欧美', '合并库']);
      expect(plan.absorbUncategorized, {'合并库'});
    });

    test('没有无分类磁力作品时不生兜底片', () {
      final plan = magnetAutoRegisterPlan(
        realCategories: ['国产原创', '有码'],
        hasUncategorizedMagnetWorks: false,
        fallbackName: '合并库',
        existingSliceNames: const {},
      );
      expect(plan.slices, ['国产原创', '有码']);
      expect(plan.absorbUncategorized, isEmpty);
    });

    test('兜底名撞真分类名时并入该片，不另起一片', () {
      final plan = magnetAutoRegisterPlan(
        realCategories: ['国产原创', '合并库'],
        hasUncategorizedMagnetWorks: true,
        fallbackName: '合并库',
        existingSliceNames: const {},
      );
      expect(plan.slices, ['国产原创', '合并库']);
      expect(plan.absorbUncategorized, {'合并库'});
    });

    test('已有同名切片一律不动（只补缺、幂等）', () {
      final plan = magnetAutoRegisterPlan(
        realCategories: ['国产原创', '有码'],
        hasUncategorizedMagnetWorks: true,
        fallbackName: '合并库',
        existingSliceNames: {'有码', '合并库'},
      );
      expect(plan.slices, ['国产原创']);
      expect(plan.absorbUncategorized, isEmpty);
    });

    test('兜底名为空走缺省「未分类」', () {
      final plan = magnetAutoRegisterPlan(
        realCategories: const [],
        hasUncategorizedMagnetWorks: true,
        fallbackName: '',
        existingSliceNames: const {},
      );
      expect(plan.slices, ['未分类']);
      expect(plan.absorbUncategorized, {'未分类'});
    });

    test('磁力作品全有分类且分类已登记齐时计划为空', () {
      final plan = magnetAutoRegisterPlan(
        realCategories: ['国产原创'],
        hasUncategorizedMagnetWorks: false,
        fallbackName: '合并库',
        existingSliceNames: {'国产原创'},
      );
      expect(plan.slices, isEmpty);
    });
  });

  group('整库导入后自动登记 + 版本不设门', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync());
    tearDown(() => temp.deleteSync(recursive: true));

    test('导入成功后控制器触发一次自动登记（带来源文件名）', () async {
      final sql = File('${temp.path}/合并库.sql')
        ..writeAsStringSync('-- dummy');
      final store = _RecordingMagnetStore();
      final controller = ActressDbTaskController();
      controller.importerFactory = () => _FakeImporter(
        const ActressSqlImportResult(
          ok: true,
          videos: 10,
          actresses: 2,
          playUrls: 12,
        ),
      );
      controller.magnetStoreOpener = (_) async => store;
      controller.saveMeta = (_) async {};
      final result = await controller.startSqlImport(
        sqlPath: sql.path,
        dbPath: '${temp.path}/女优库.db',
        closeDatabase: () async {},
      );
      expect(result?.ok, isTrue);
      expect(store.autoRegisterCalls, ['合并库.sql']);
      expect(store.closeCalls, 1);
    });

    test('导入失败时不触发自动登记', () async {
      final sql = File('${temp.path}/坏库.sql')
        ..writeAsStringSync('-- dummy');
      final store = _RecordingMagnetStore();
      final controller = ActressDbTaskController();
      controller.importerFactory = () => _FakeImporter(
        const ActressSqlImportResult(ok: false, error: '缺表：videos'),
      );
      controller.magnetStoreOpener = (_) async => store;
      controller.saveMeta = (_) async {};
      final result = await controller.startSqlImport(
        sqlPath: sql.path,
        dbPath: '${temp.path}/女优库.db',
        closeDatabase: () async {},
      );
      expect(result?.ok, isFalse);
      expect(store.autoRegisterCalls, isEmpty);
    });

    test('core_version=2099 的合并形态文件整单导通（版本只留痕不比对）', () async {
      final sample = await File(
        'test/fixtures/actress_sample.sql',
      ).readAsString();
      final merged = StringBuffer()
        ..writeln(
          'CREATE TABLE schema_meta (key TEXT PRIMARY KEY, '
          'value TEXT NOT NULL);',
        )
        ..writeln(
          "INSERT INTO schema_meta (key, value) VALUES "
          "('format', 'actress_library');",
        )
        ..writeln(
          "INSERT INTO schema_meta (key, value) VALUES "
          "('library_version', '20261128merge');",
        )
        ..writeln(
          "INSERT INTO schema_meta (key, value) VALUES "
          "('core_version', '2099.01.01');",
        )
        ..write(sample)
        ..writeln(
          "INSERT INTO video_play_urls (vod_id, play_url, play_from) "
          "VALUES ('ssis-001', "
          "'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567', "
          "'magnet');",
        );
      final sql = File('${temp.path}/合并库2099.sql')
        ..writeAsStringSync(merged.toString());
      final executor = _RecordingExecutor();
      final importer = ActressSqlImporter(
        executorFactory: (tempPath) async {
          await File(tempPath).writeAsString('NEWDB');
          return executor;
        },
      );
      final result = await importer.importFile(
        sqlPath: sql.path,
        dbPath: '${temp.path}/女优库.db',
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isTrue, reason: result.error ?? '');
      expect(result.videos, 300);
      // schema_meta 作为多出来的表被收下（留痕），不触发任何
      // 版本拒收；磁力行与 http 行同表进库。
      expect(executor.tables, contains('schema_meta'));
      expect(executor.counts['schema_meta'], 3);
    });
  });
}
