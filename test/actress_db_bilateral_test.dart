// 双边通用对账（2026-11-28）：凡人整份三段文件（站点段＋演员
// 段＋磁力段）在火蚁这边的认库与导入口径——
// 1) 认库：文件带 schema_meta 的 actress_library 合并标记时，
//    合并档压过站点标记：站点段在前不许被「认到站点标记就地
//    停扫」短路判成站点库（会撞站点库格式/签名校验整单拒
//    收），站点段在后也不许靠判定优先级翻盘，一律判女优库；
// 2) 导入：凡人 bundle 形态（bundle_manifest 清单＋seg_ 前缀
//    分段表）走女优库导入路时，演员段整段改回原表名落库（计
//    数只算演员段，磁力线路随演员段的播放地址表进库），磁力
//    段与站点段整段不落库、清单表不落库。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_db_kind.dart';
import 'package:moyi/actress/actress_sql_import.dart';

/// 站点段（魔蚁站点库形态：station_meta 带 moyi-station-library
/// 标记）＋合并段（schema_meta 带 actress_library 标记）拼成的
/// 三段式样本，[stationFirst] 控制站点段在前还是在后。
String _trapSample({required bool stationFirst}) {
  const stationSegment = '''
CREATE TABLE station_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE station_items (site_id TEXT PRIMARY KEY, kind TEXT NOT NULL);
INSERT INTO station_meta (key, value) VALUES ('format', 'moyi-station-library');
INSERT INTO station_meta (key, value) VALUES ('format_version', '1');
INSERT INTO station_items (site_id, kind) VALUES ('site-1', 'py');
''';
  const mergedSegment = '''
CREATE TABLE schema_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO schema_meta (key, value) VALUES ('format', 'actress_library');
CREATE TABLE videos (vod_id TEXT PRIMARY KEY, vod_name TEXT);
CREATE TABLE actresses (name TEXT PRIMARY KEY);
CREATE TABLE video_play_urls (vod_id TEXT, play_url TEXT);
INSERT INTO videos VALUES ('MAG-1', '磁力作品');
INSERT INTO video_play_urls VALUES ('MAG-1', 'magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567');
''';
  final body = stationFirst
      ? '$stationSegment$mergedSegment'
      : '$mergedSegment$stationSegment';
  return 'PRAGMA foreign_keys=OFF;\nBEGIN TRANSACTION;\n$body'
      'COMMIT;\n';
}

/// 凡人整份 bundle 形态样本（与真实文件同构：bundle_manifest
/// 清单＋三段 seg_ 前缀表；演员段即合并库本体，磁力线路在演员
/// 段的播放地址表里；磁力段是同批磁力数据的独立成段；站点段
/// 是 seg_site_*）。
const _bundleSample = '''
BEGIN TRANSACTION;
CREATE TABLE bundle_manifest(
      id INTEGER PRIMARY KEY CHECK(id=1),
      bundle_format TEXT NOT NULL, format_version TEXT NOT NULL,
      core_version TEXT NOT NULL, bundle_version TEXT NOT NULL,
      segments TEXT NOT NULL, payload_sha256 TEXT NOT NULL,
      signature TEXT NOT NULL);
INSERT INTO "bundle_manifest" VALUES(1,'fanren_bundle','1','2026.11.27','20261127','site,actress,magnet','aabbcc','ddeeff');
CREATE TABLE seg_actress_schema_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO "seg_actress_schema_meta" VALUES('format','actress_library');
INSERT INTO "seg_actress_schema_meta" VALUES('core_version','2026.11.27');
CREATE TABLE seg_actress_videos (vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, m3u8_url TEXT, vod_remarks TEXT, vod_pubdate TEXT, vod_area TEXT, vod_year TEXT, vod_content TEXT, vod_play_from TEXT, vod_play_url TEXT, type_name TEXT, created_at TEXT);
INSERT INTO "seg_actress_videos" VALUES('AAA-001','作品一','https://example.com/1.jpg','','','2025-01-01','','2025','','http','https://example.com/1.m3u8','有码','');
INSERT INTO "seg_actress_videos" VALUES('AAA-002','作品二','https://example.com/2.jpg','','','2025-01-02','','2025','','magnet','magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567','有码','');
INSERT INTO "seg_actress_videos" VALUES('AAA-003','作品三','https://example.com/3.jpg','','','2025-01-03','','2025','','http','https://example.com/3.m3u8','国产原创','');
CREATE TABLE seg_actress_actresses (cate_id TEXT PRIMARY KEY, name TEXT, avatar TEXT, created_at TEXT, sex TEXT, roster_id TEXT, claimed INTEGER);
INSERT INTO "seg_actress_actresses" VALUES('/actresses/A','演员甲','https://example.com/a.jpg','','female','',0);
CREATE TABLE seg_actress_video_actress (vod_id TEXT, cate_id TEXT, PRIMARY KEY (vod_id, cate_id));
INSERT INTO "seg_actress_video_actress" VALUES('AAA-001','/actresses/A');
INSERT INTO "seg_actress_video_actress" VALUES('AAA-002','/actresses/A');
CREATE TABLE seg_actress_video_play_urls (vod_id TEXT, play_url TEXT, play_from TEXT, PRIMARY KEY (vod_id, play_url));
INSERT INTO "seg_actress_video_play_urls" VALUES('AAA-001','https://example.com/1.m3u8','http');
INSERT INTO "seg_actress_video_play_urls" VALUES('AAA-002','magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567','magnet');
INSERT INTO "seg_actress_video_play_urls" VALUES('AAA-002','magnet:?xt=urn:btih:89abcdef012345670123456789abcdef01234567','magnet');
INSERT INTO "seg_actress_video_play_urls" VALUES('AAA-003','https://example.com/3.m3u8','http');
CREATE TABLE seg_actress_video_category (vod_id TEXT PRIMARY KEY, main_category TEXT);
INSERT INTO "seg_actress_video_category" VALUES('AAA-001','有码');
INSERT INTO "seg_actress_video_category" VALUES('AAA-002','有码');
INSERT INTO "seg_actress_video_category" VALUES('AAA-003','国产原创');
CREATE TABLE seg_magnet_schema_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO "seg_magnet_schema_meta" VALUES('format','actress_library');
CREATE TABLE seg_magnet_videos (vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, m3u8_url TEXT, vod_remarks TEXT, vod_pubdate TEXT, vod_area TEXT, vod_year TEXT, vod_content TEXT, vod_play_from TEXT, vod_play_url TEXT, type_name TEXT, created_at TEXT);
INSERT INTO "seg_magnet_videos" VALUES('MAG-101','磁力作品一','','','','2025-02-01','','2025','','magnet','magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567','国产原创','');
INSERT INTO "seg_magnet_videos" VALUES('MAG-102','磁力作品二','','','','2025-02-02','','2025','','magnet','magnet:?xt=urn:btih:89abcdef012345670123456789abcdef01234567','国产原创','');
CREATE TABLE seg_magnet_video_play_urls (vod_id TEXT, play_url TEXT, play_from TEXT, PRIMARY KEY (vod_id, play_url));
INSERT INTO "seg_magnet_video_play_urls" VALUES('MAG-101','magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567','magnet');
INSERT INTO "seg_magnet_video_play_urls" VALUES('MAG-102','magnet:?xt=urn:btih:89abcdef012345670123456789abcdef01234567','magnet');
CREATE TABLE seg_site_schema_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO "seg_site_schema_meta" VALUES('format','fanren_station');
CREATE TABLE seg_site_stations(id TEXT PRIMARY KEY, name TEXT);
INSERT INTO "seg_site_stations" VALUES('site-1','站一');
INSERT INTO "seg_site_stations" VALUES('site-2','站二');
COMMIT;
''';

/// 记账假执行器（与 actress_merged_library_adapt_test 同款口
/// 径，再补改名/删表的账：整份文件导入的段落位要能查最终表
/// 集合与各表计数）。
class _SegmentExecutor implements SqlImportExecutor {
  final tables = <String>{};
  final counts = <String, int>{};

  static final _createRe = RegExp(
    r'CREATE TABLE\s+(?:IF NOT EXISTS\s+)?"?(\w+)',
    caseSensitive: false,
  );
  static final _renameRe = RegExp(
    r'ALTER TABLE\s+"?(\w+)"?\s+RENAME TO\s+"?(\w+)',
    caseSensitive: false,
  );
  static final _dropRe = RegExp(
    r'DROP TABLE\s+(?:IF EXISTS\s+)?"?(\w+)',
    caseSensitive: false,
  );
  static final _insertRe = RegExp(
    r'INSERT(?:\s+OR\s+\w+)?\s+INTO\s+"?(\w+)',
    caseSensitive: false,
  );

  void _apply(String sql) {
    final rename = _renameRe.firstMatch(sql);
    if (rename != null) {
      final from = rename.group(1)!.toLowerCase();
      final to = rename.group(2)!.toLowerCase();
      if (tables.remove(from)) tables.add(to);
      final moved = counts.remove(from);
      if (moved != null) counts[to] = (counts[to] ?? 0) + moved;
      return;
    }
    final drop = _dropRe.firstMatch(sql);
    if (drop != null) {
      final name = drop.group(1)!.toLowerCase();
      tables.remove(name);
      counts.remove(name);
      return;
    }
    final create = _createRe.firstMatch(sql);
    if (create != null) tables.add(create.group(1)!.toLowerCase());
    final insert = _insertRe.firstMatch(sql);
    if (insert != null) {
      final table = insert.group(1)!.toLowerCase();
      counts[table] = (counts[table] ?? 0) + 1;
    }
  }

  @override
  Future<void> execute(String sql) async => _apply(sql);

  @override
  Future<void> executeBatch(List<String> statements) async {
    for (final statement in statements) {
      _apply(statement);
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
          r'FROM\s+"?(\w+)',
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

void main() {
  group('三段整份文件认库（双边通用对账）', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync());
    tearDown(() => temp.deleteSync(recursive: true));

    Future<String> write(String name, String content) async {
      final file = File('${temp.path}/$name')..writeAsStringSync(content);
      return file.path;
    }

    test('站点段在前＋合并标记：判女优库，不被站点标记短路', () async {
      final sql = await write('三段.sql', _trapSample(stationFirst: true));
      expect(
        await detectActressDbFileKind(sql),
        ActressDbFileKind.actress,
      );
    });

    test('站点段在后＋合并标记：判女优库，不靠判定优先级翻盘', () async {
      final sql = await write('三段.sql', _trapSample(stationFirst: false));
      expect(
        await detectActressDbFileKind(sql),
        ActressDbFileKind.actress,
      );
    });

    test('站点段在前＋合并标记（.sql.gz）：判女优库', () async {
      final gz = File('${temp.path}/三段.sql.gz')
        ..writeAsBytesSync(
          gzip.encode(utf8.encode(_trapSample(stationFirst: true))),
        );
      expect(
        await detectActressDbFileKind(gz.path),
        ActressDbFileKind.actress,
      );
    });

    test('凡人 bundle 形态（seg_ 分段）：判女优库', () async {
      final sql = await write('凡人整份.sql', _bundleSample);
      expect(
        await detectActressDbFileKind(sql),
        ActressDbFileKind.actress,
      );
    });
  });

  group('三段整份文件导入（双边通用对账）', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync());
    tearDown(() => temp.deleteSync(recursive: true));

    test('bundle 形态整单导通：只落演员段计数，磁力段/站点段不落库', () async {
      final sql = File('${temp.path}/凡人整份.sql')
        ..writeAsStringSync(_bundleSample);
      final executor = _SegmentExecutor();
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
      // 计数只算演员段：作品 3（不是 3＋磁力段 2）、播放地址 4
      // （含演员段里的磁力线路 2 条）、演员 1。
      expect(result.videos, 3);
      expect(result.playUrls, 4);
      expect(result.actresses, 1);
      // 演员段改回原表名落库。
      expect(
        executor.tables,
        containsAll(<String>{
          'videos',
          'actresses',
          'video_actress',
          'video_play_urls',
          'video_category',
          'schema_meta',
        }),
      );
      // 磁力段、站点段、清单表整段不落库：最终表集合里不许有
      // seg_ 前缀表，也不许有 bundle_manifest。
      expect(
        executor.tables.where((t) => t.startsWith('seg_')),
        isEmpty,
      );
      expect(executor.tables, isNot(contains('bundle_manifest')));
    });
  });
}
