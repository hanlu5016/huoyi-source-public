import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/byte_line_stream.dart';

/// 导入解码边界 bug 回归（2026-11-28）：真机实报流式解码在段
/// 边界丢状态后，下一段以汉字续字节开头抛 FormatException:
/// Unexpected extension byte（女优库母本实报偏移 61440，恰是
/// 解压流按 30720 字节分段时第一个落在汉字中间的段界）。本组
/// 测试三层设防：
/// 1. 失效模式复现：无状态分段解码（每段换新解码器、段尾半个
///    字静默丢弃）在定点样本上必须抛同款错、偏移恰为段界——
///    这是修前那条失效链的样子，留作判别样本；
/// 2. byteLines（修复后的统一读法）在任意分块下都干净解码，
///    含同一个定点样本；
/// 3. importFile 端到端：汉字定点跨 30720 的夹具（.sql 与
///    .sql.gz）导入计数对账；真母本全链计数对账（文件不在
///    的环境跳过）。

class _Collect implements Sink<String> {
  final StringBuffer buf = StringBuffer();
  @override
  void add(String data) => buf.write(data);
  @override
  void close() {}
}

/// 无状态分段解码：每段用一个全新解码器独立解码、故意不
/// close（段尾未完的半个字留在解码器里随之丢弃）。返回
/// (出错段起始偏移, 错误)；全程无错返回 null。
(int, FormatException)? statelessSegmentDecode(
  List<int> bytes,
  int segmentSize,
) {
  var segmentStart = 0;
  while (segmentStart < bytes.length) {
    final end = segmentStart + segmentSize > bytes.length
        ? bytes.length
        : segmentStart + segmentSize;
    final collect = _Collect();
    final sink = const Utf8Decoder().startChunkedConversion(collect);
    try {
      sink.add(bytes.sublist(segmentStart, end));
    } on FormatException catch (e) {
      return (segmentStart, e);
    }
    segmentStart = end;
  }
  return null;
}

/// 把字节按固定块大小重新分块成流（模拟任意上游分块）。
Stream<List<int>> rechunk(List<int> bytes, int size) async* {
  var i = 0;
  while (i < bytes.length) {
    final end = i + size > bytes.length ? bytes.length : i + size;
    yield bytes.sublist(i, end);
    i = end;
  }
}

/// 计数型假执行器（与 actress_sql_import_test 的记录型同口径，
/// 这里只计数不留语句，真母本 480 万条全留会爆内存）。
class _CountingExecutor implements SqlImportExecutor {
  final tables = <String>{};
  final counts = <String, int>{};
  var closed = false;

  static String? _insertTable(String sql) {
    return RegExp(
      r'INSERT INTO\s+"?(\w+)',
      caseSensitive: false,
    ).firstMatch(sql)?.group(1)?.toLowerCase();
  }

  void _note(String sql) {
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
  Future<void> execute(String sql) async => _note(sql);

  @override
  Future<void> executeBatch(List<String> statements) async {
    for (final s in statements) {
      _note(s);
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql) async {
    if (sql.contains('sqlite_master')) {
      return [
        for (final t in tables) {'name': t},
      ];
    }
    if (sql.contains('table_info')) return const [];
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
  group('失效模式复现（无状态分段解码）', () {
    test('三字节汉字跨 30720 段界：抛 Unexpected extension byte、偏移恰为段界', () {
      // 定点样本：第 30719 字节起放一个三字节汉字「査」
      // (E6 9F BB)，它的首字节落在第一段段尾、后两字节落在
      // 第二段段首。
      final text = "${'a' * 30719}査${'b' * 64}\n第二行标题\n";
      final bytes = utf8.encode(text);
      expect(bytes.length, greaterThan(30722));
      expect(bytes[30719], 0xE6);
      expect(bytes[30720], 0x9F);
      final failure = statelessSegmentDecode(bytes, 30720);
      expect(failure, isNotNull);
      expect(failure!.$1, 30720);
      expect(failure.$2.message, 'Unexpected extension byte');
    });
  });

  group('byteLines 字节切行（修复读法）', () {
    test('同一定点样本：任意分块都干净解码、内容逐字一致', () async {
      final line1 = "${'a' * 30719}査${'b' * 64}";
      final text = '$line1\n第二行标题\n';
      final bytes = utf8.encode(text);
      for (final size in [1, 2, 3, 7, 4096, 30720, 65536, 1 << 20]) {
        final lines = await byteLines(rechunk(bytes, size)).toList();
        expect(lines, [line1, '第二行标题'], reason: 'chunk=$size');
      }
    });

    test('多行/CRLF/末行无换行：任意分块结果一致', () async {
      final text = '第一行 标题\r\n第二行\r\n第三行 无结尾';
      final bytes = utf8.encode(text);
      for (final size in [1, 2, 5, 64, 4096]) {
        final lines = await byteLines(rechunk(bytes, size)).toList();
        expect(
          lines,
          ['第一行 标题', '第二行', '第三行 无结尾'],
          reason: 'chunk=$size',
        );
      }
    });

    test('坏字节仍抛 FormatException（失败面与旧链一致）', () async {
      final bytes = <int>[...utf8.encode('正常行\n'), 0xFF, 0xFE, 0x0A];
      await expectLater(
        byteLines(rechunk(bytes, 4096)).toList(),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('importFile 对抗夹具（汉字定点跨 30720）', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('chunkdecode_import');
    });
    tearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    String buildFixture() {
      final head = StringBuffer()
        ..writeln('PRAGMA foreign_keys=OFF;')
        ..writeln('BEGIN TRANSACTION;')
        ..writeln(
          "CREATE TABLE videos(vod_id TEXT PRIMARY KEY, title TEXT, "
          "pic_url TEXT, m3u8_url TEXT, vod_remarks TEXT, "
          "vod_pubdate TEXT, vod_area TEXT, vod_year TEXT, "
          "vod_content TEXT, vod_play_from TEXT, vod_play_url TEXT, "
          "type_name TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP);",
        )
        ..writeln(
          "CREATE TABLE actresses(cate_id TEXT PRIMARY KEY, name TEXT, "
          "avatar TEXT, created_at TEXT DEFAULT CURRENT_TIMESTAMP, "
          "sex TEXT NOT NULL DEFAULT '', roster_id TEXT, claimed INTEGER);",
        )
        ..writeln(
          'CREATE TABLE video_actress(vod_id TEXT, cate_id TEXT, '
          'PRIMARY KEY(vod_id, cate_id));',
        )
        ..writeln(
          'CREATE TABLE video_play_urls (vod_id TEXT NOT NULL, '
          'play_url TEXT NOT NULL, '
          "play_from TEXT NOT NULL DEFAULT '', "
          'PRIMARY KEY (vod_id, play_url));',
        )
        ..writeln(
          "INSERT INTO actresses VALUES('act-1','演员甲',"
          "'https://x/a.jpg','2026-01-01 00:00:00','female',NULL,NULL);",
        );
      // 把「査」的首字节定点到全文第 30719 字节：前面全部内容
      // 的字节数 + 本条 INSERT 到标题前的字节数算出要垫多少 a。
      const insertPrefix = "INSERT INTO videos VALUES('pad-001','";
      final before = utf8.encode(head.toString()).length +
          utf8.encode(insertPrefix).length;
      final pad = 30719 - before;
      expect(pad, greaterThan(0));
      head
        ..writeln(
          "$insertPrefix${'a' * pad}査尾巴','https://x/p.jpg',"
          "'https://x/v.m3u8','HD','2026-01-01','日本','2026','内容',"
          "'whos.tv','https://x/v.m3u8','中文字幕','2026-01-01 00:00:00');",
        )
        ..writeln("INSERT INTO video_actress VALUES('pad-001','act-1');")
        ..writeln(
          "INSERT INTO video_play_urls VALUES('pad-001',"
          "'https://x/v.m3u8','whos.tv');",
        )
        ..writeln('COMMIT;');
      final sql = head.toString();
      // 定点自检：「査」(E6 9F BB) 必须恰从第 30719 字节开始。
      final allBytes = utf8.encode(sql);
      expect(allBytes[30719], 0xE6);
      expect(allBytes[30720], 0x9F);
      expect(allBytes[30721], 0xBB);
      return sql;
    }

    Future<void> runImport(String sqlPath) async {
      final executor = _CountingExecutor();
      final livePath = '${tempDir.path}/actress.db';
      await File(livePath).writeAsString('OLDDB');
      final importer = ActressSqlImporter(
        executorFactory: (tempPath) async {
          await File(tempPath).writeAsString('NEWDB');
          return executor;
        },
      );
      final result = await importer.importFile(
        sqlPath: sqlPath,
        dbPath: livePath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isTrue, reason: result.error);
      expect(result.videos, 1);
      expect(result.playUrls, 1);
      expect(executor.counts['videos'], 1);
    }

    test('.sql：汉字跨 30720 段界照常导入', () async {
      final path = '${tempDir.path}/fixture.sql';
      await File(path).writeAsString(buildFixture());
      await runImport(path);
    });

    test('.sql.gz：汉字跨 30720 段界照常导入', () async {
      final path = '${tempDir.path}/fixture.sql.gz';
      await File(path).writeAsBytes(gzip.encode(utf8.encode(buildFixture())));
      await runImport(path);
    });
  });

  group('真母本端到端计数对账', () {
    test(
      'actress-db-20261125-v3.sql.gz 全链导入计数',
      () async {
        final mother = File(
          '/home/hatch/workspace/moyi_actress_sql_import_20261125/'
          'actress-db-20261125-v3.sql.gz',
        );
        if (!mother.existsSync()) {
          markTestSkipped('母本不在本机，跳过');
          return;
        }
        final dir = Directory.systemTemp.createTempSync('mother_import');
        try {
          final executor = _CountingExecutor();
          final dbPath = '${dir.path}/actress.db';
          final importer = ActressSqlImporter(
            executorFactory: (tempPath) async {
              await File(tempPath).writeAsString('NEWDB');
              return executor;
            },
          );
          final result = await importer.importFile(
            sqlPath: mother.path,
            dbPath: dbPath,
            closeDatabase: () async {},
            onProgress: (_) {},
          );
          expect(result.ok, isTrue, reason: result.error);
          expect(executor.counts['videos'], 448277);
          expect(executor.counts['actresses'], 32276);
          expect(executor.counts['video_actress'], 609537);
          expect(executor.counts['video_play_urls'], 514572);
        } finally {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        }
      },
      timeout: const Timeout(Duration(minutes: 15)),
    );
  });
}
