import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';

/// 2026-11-29 终端用户实报案（截图 15615）：数据库管理页导入
/// 一份 .sql.gz 后显示「导入失败：Null check operator used on
/// a null value」，当前库为空、暂存文件留着可重试。
///
/// 根因：通用库归一化 _normalizeToStandard 对作品表的播放地址
/// 列用 `!` 强取。宽容分类（classifyGenericTables）的退一步
/// 分支会选出「标题在主表、播放地址在副表」的作品表——这种
/// 表自己没有地址列，强取即崩，英文异常原文被当成失败原因
/// 显示给用户。本文件用同形夹具钉住：修前红（错误就是那句
/// 英文）、修后绿（中文拒收原因、原库不动）。
class _PragmaExecutor implements SqlImportExecutor {
  _PragmaExecutor(this.columnsByTable);

  /// 表名 → (列名, 是否主键) 列表，喂 PRAGMA table_info。
  final Map<String, List<(String, int)>> columnsByTable;
  final tables = <String>{};
  var closed = false;

  @override
  Future<void> execute(String sql) async {
    final name = RegExp(
      r'CREATE TABLE\s+(?:IF NOT EXISTS\s+)?"?(\w+)',
      caseSensitive: false,
    ).firstMatch(sql)?.group(1)?.toLowerCase();
    if (name != null) tables.add(name);
  }

  @override
  Future<void> executeBatch(List<String> statements) async {
    for (final s in statements) {
      await execute(s);
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql) async {
    if (sql.contains('sqlite_master')) {
      return [for (final t in tables) {'name': t}];
    }
    final pragma = RegExp(
      r'PRAGMA table_info\("?(\w+)"?\)',
      caseSensitive: false,
    ).firstMatch(sql);
    if (pragma != null) {
      final cols = columnsByTable[pragma.group(1)!.toLowerCase()] ?? [];
      return [
        for (final (name, pk) in cols) {'name': name, 'pk': pk},
      ];
    }
    if (sql.contains('schema_meta')) return const [];
    return [
      {'COUNT(*)': 0},
    ];
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

void main() {
  // 夹具结构：作品元数据表 movies（有标题、没地址列）＋地址
  // 副表 files（movie_id 指回、url 是地址）——其他工具导出的
  // 库很常见的形状，正是宽容分类退一步分支的目标形状。
  const fixtureColumns = <String, List<String>>{
    'movies': ['id', 'title', 'code'],
    'files': ['id', 'movie_id', 'url'],
  };

  test('宽容分类确实会选出自己没地址列的作品表（触发形状成立）', () {
    final schema = classifyGenericTables(fixtureColumns);
    expect(schema.worksTable, isNotNull);
    expect(schema.worksTable!.table, 'movies');
    expect(schema.worksTable!.columnFor(GenericDbRole.title), 'title');
    // 关键：作品表自己没有播放地址列，地址只在副表关系里。
    expect(schema.worksTable!.columnFor(GenericDbRole.playUrl), isNull);
    expect(
      schema.relationFor(GenericDbRole.playUrl)?.table,
      'files',
    );
  });

  test('导这种库：不再崩英文空值异常，给中文拒收原因', () async {
    final dir = await Directory.systemTemp.createTemp('null_case_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final sqlFile = File('${dir.path}/lib.sql');
    await sqlFile.writeAsString('''
CREATE TABLE movies (id INTEGER PRIMARY KEY, title TEXT, code TEXT);
CREATE TABLE files (id INTEGER PRIMARY KEY, movie_id INTEGER, url TEXT);
INSERT INTO movies VALUES (1, '片名一', 'ABC-001');
INSERT INTO files VALUES (1, 1, 'https://example.com/a.m3u8');
''');
    final executor = _PragmaExecutor({
      'movies': [('id', 1), ('title', 0), ('code', 0)],
      'files': [('id', 1), ('movie_id', 0), ('url', 0)],
    });
    final importer = ActressSqlImporter(
      executorFactory: (_) async => executor,
    );
    final result = await importer.importFile(
      sqlPath: sqlFile.path,
      dbPath: '${dir.path}/work.db',
      closeDatabase: () async {},
      onProgress: (_) {},
    );
    expect(result.ok, isFalse);
    expect(result.error, isNot(contains('Null check')));
    expect(result.error, contains('认不出这份库的结构'));
    // 换库没发生：目标库文件不该被顶替成半成品。
    expect(await File('${dir.path}/work.db').exists(), isFalse);
  });

  test('话术兜底：任何空值强解异常都不许原文露给用户', () {
    final friendly = ActressDbTaskController.friendlySqlImportError(
      'Null check operator used on a null value',
    );
    expect(friendly, isNot(contains('Null check')));
    expect(friendly, contains('没认出来'));
  });
}
