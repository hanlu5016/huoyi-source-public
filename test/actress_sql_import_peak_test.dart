import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_sql_import.dart';

/// 导入峰值与进度口径回归（2026-11-29 导入闪退修复）：
/// - 临时连接的提速 PRAGMA 不许再开 256MB 页缓存 + 256MB
///   内存映射：真文件本机复现时旧口径 RSS 灌数据段约
///   400MB、建索引段跳到 520MB 以上，鸿蒙容器限额紧、进程
///   在收尾段被杀（用户实报导入八成多闪退）。本测把降档
///   后的口径钉死：cache_size=-32768（32MB）、mmap_size=0。
/// - .sql.gz 的进度字节必须按压缩字节计（与 totalBytes 同
///   口径）：旧实现数解压后字节，刚读一小段 bytesRead 就超
///   过文件总长、百分比钳到 100% 与实际进度对不上。本测断
///   言导完时 bytesRead 恰等于 .gz 文件长度（旧实现会等于
///   解压后长度、本测即红）。
///
/// 假执行器与 actress_sql_import_test.dart 同款：只记 SQL、
/// 不碰真 sqlite。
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

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('sql_import_peak_');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<SqlImportExecutor> Function(String) factoryFor(
    _RecordingExecutor executor,
  ) {
    return (tempPath) async {
      await File(tempPath).writeAsString('NEWDB');
      return executor;
    };
  }

  const dump =
      'CREATE TABLE videos(vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, m3u8_url TEXT, vod_play_url TEXT, type_name TEXT);\n'
      'CREATE TABLE actresses(cate_id TEXT PRIMARY KEY, name TEXT, avatar TEXT);\n'
      'CREATE TABLE video_actress(vod_id TEXT, cate_id TEXT);\n'
      'CREATE TABLE video_play_urls(vod_id TEXT, play_url TEXT);\n'
      "INSERT INTO videos VALUES('v1','片一','p','m','u','成人影片');\n"
      "INSERT INTO actresses VALUES('a1','甲','av');\n"
      "INSERT INTO video_actress VALUES('v1','a1');\n"
      "INSERT INTO video_play_urls VALUES('v1','u');\n";

  test('临时连接页缓存降到 32MB、内存映射关闭（防容器内存杀进程）', () async {
    final sql = File('${tempDir.path}/small.sql');
    await sql.writeAsString(dump);
    final executor = _RecordingExecutor();
    final importer = ActressSqlImporter(
      executorFactory: factoryFor(executor),
    );
    final result = await importer.importFile(
      sqlPath: sql.path,
      dbPath: '${tempDir.path}/女优库.db',
      closeDatabase: () async {},
      onProgress: (_) {},
    );
    expect(result.ok, isTrue, reason: result.error);
    final pragmas = executor.singles
        .where((s) => s.startsWith('PRAGMA'))
        .toList();
    expect(pragmas, contains('PRAGMA cache_size=-32768'));
    expect(pragmas, contains('PRAGMA mmap_size=0'));
    expect(pragmas, isNot(contains('PRAGMA cache_size=-262144')));
    expect(pragmas, isNot(contains('PRAGMA mmap_size=268435456')));
  });

  test('.sql.gz 进度字节按压缩字节计：导完 bytesRead 等于文件长度', () async {
    final gz = File('${tempDir.path}/small.sql.gz');
    await gz.writeAsBytes(gzip.encode(utf8.encode(dump)));
    final gzLength = await gz.length();
    expect(gzLength, lessThan(utf8.encode(dump).length));
    final executor = _RecordingExecutor();
    final progress = <ActressSqlImportProgress>[];
    final importer = ActressSqlImporter(
      executorFactory: factoryFor(executor),
    );
    final result = await importer.importFile(
      sqlPath: gz.path,
      dbPath: '${tempDir.path}/女优库.db',
      closeDatabase: () async {},
      onProgress: progress.add,
    );
    expect(result.ok, isTrue, reason: result.error);
    expect(result.videos, 1);
    expect(progress, isNotEmpty);
    for (final p in progress) {
      expect(p.bytesRead, lessThanOrEqualTo(p.totalBytes));
      expect(p.fraction, lessThanOrEqualTo(1.0));
    }
    // 导入段的最终进度：读满整个 .gz 文件（压缩字节口径）。
    final importing = progress.where((p) => p.phase == '正在导入').toList();
    expect(importing, isNotEmpty);
    expect(importing.last.bytesRead, gzLength);
    expect(importing.last.totalBytes, gzLength);
  });
}
