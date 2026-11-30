// 瘦身库（2026-11-29 新增并行格式，format='actress_library_slim'）
// App 侧认库验收（单元层）：
// 1) 识别明细：瘦身标记单独成位，不被合并标记 actress_library
//    的子串吞掉；kind 仍归女优库一档（同一条导入路）；识别
//    次序与其余档位不变。
// 2) 导入器瘦身快路：瘦身 .sql 原样过——不归一化（无改名、
//    无补建可选表）、缺列索引跳过、四数对平。
// 3) 纯助手：瘦身分类条件与标签整段匹配的 SQL/参数形。
// 4) html_nvku 通道在瘦身结构上列感知：不点名缺列、排除谓
//    词降级、播放地址兜底不靠 rowid、标签走行内列。
// 真文件全量验收（slim3 .sql.gz 真导 + 读层驱动）在验收脚
// 手架里跑，数字记在改造报告里，不在本文件。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_db_kind.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/html_host/html_nvku.dart';

/// 瘦身形态样本（与正式成品同构：schema_meta 标记
/// actress_library_slim、四主表 WITHOUT ROWID、videos 行内
/// 分类/标签、无双胞胎播放列、无 video_category/video_tag）。
const _slimSample = '''
BEGIN TRANSACTION;
CREATE TABLE schema_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO schema_meta VALUES('format','actress_library_slim');
INSERT INTO schema_meta VALUES('library_version','20261129slim3');
CREATE TABLE actresses(cate_id TEXT PRIMARY KEY, name TEXT, avatar TEXT, sex TEXT) WITHOUT ROWID;
INSERT INTO actresses VALUES('c1','演员甲','https://img.example/a1.jpg','female');
INSERT INTO actresses VALUES('c2','演员乙','https://img.example/a2.jpg','male');
CREATE TABLE videos(vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, category TEXT, tags TEXT, stills TEXT) WITHOUT ROWID;
INSERT INTO videos VALUES('abc-001','作品一','https://img.example/v1.jpg','有码','巨乳|中文字幕',NULL);
INSERT INTO videos VALUES('abc-002','作品二','https://img.example/v2.jpg','无码流出','巨乳',NULL);
INSERT INTO videos VALUES('xyz-003','作品三','https://img.example/v3.jpg','国产','剧情|巨乳',NULL);
CREATE TABLE video_play_urls(vod_id TEXT, play_url TEXT, play_from TEXT, PRIMARY KEY(vod_id, play_url)) WITHOUT ROWID;
INSERT INTO video_play_urls VALUES('abc-001','https://cdn.example/abc-001.m3u8','站点甲');
INSERT INTO video_play_urls VALUES('abc-001','magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567','站点甲');
INSERT INTO video_play_urls VALUES('abc-002','https://cdn.example/abc-002.m3u8','站点甲');
INSERT INTO video_play_urls VALUES('xyz-003','https://cdn.example/xyz-003.m3u8','站点乙');
CREATE TABLE video_actress(vod_id TEXT, cate_id TEXT, PRIMARY KEY(vod_id, cate_id)) WITHOUT ROWID;
INSERT INTO video_actress VALUES('abc-001','c1');
INSERT INTO video_actress VALUES('abc-002','c1');
INSERT INTO video_actress VALUES('xyz-003','c2');
CREATE TABLE tags(tag_name TEXT PRIMARY KEY) WITHOUT ROWID;
INSERT INTO tags VALUES('巨乳');
INSERT INTO tags VALUES('中文字幕');
COMMIT;
''';

/// 合并库形态样本（原格式对照）：标记 actress_library，
/// videos 带双胞胎播放列与 type_name。
const _mergedSample = '''
BEGIN TRANSACTION;
CREATE TABLE schema_meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO schema_meta VALUES('format','actress_library');
CREATE TABLE videos (vod_id TEXT PRIMARY KEY, title TEXT, pic_url TEXT, m3u8_url TEXT, vod_play_url TEXT, vod_play_from TEXT, vod_pubdate TEXT, type_name TEXT);
CREATE TABLE actresses (cate_id TEXT PRIMARY KEY, name TEXT, avatar TEXT, sex TEXT);
CREATE TABLE video_play_urls (vod_id TEXT, play_url TEXT, play_from TEXT);
CREATE TABLE video_actress (vod_id TEXT, cate_id TEXT);
COMMIT;
''';

/// 记录型假执行器：解析 CREATE TABLE 拿列、数 INSERT 行数、
/// 按查询形状答导入器的探针（table_info / schema_meta /
/// sqlite_master / 汇总表聚合）。答不出列信息时导入器按老
/// 口径走，本假件按真瘦身结构答全。
class _SlimExecutor implements SqlImportExecutor {
  final tables = <String>{};
  final columns = <String, List<String>>{};
  final ddl = <String, String>{};
  final counts = <String, int>{};
  final executed = <String>[];
  final actressRows = <Map<String, Object?>>[];
  final linkRows = <(String, String)>[]; // (vod_id, cate_id)
  String? metaFormat;

  static final _createRe = RegExp(
    r'CREATE TABLE\s+(?:IF NOT EXISTS\s+)?"?(\w+)"?\s*\((.*)\)',
    caseSensitive: false,
    dotAll: true,
  );
  static final _insertRe = RegExp(
    r'INSERT(?:\s+OR\s+\w+)?\s+INTO\s+"?(\w+)"?',
    caseSensitive: false,
  );

  static List<String> _splitValues(String body) {
    final out = <String>[];
    var depth = 0;
    var inQuote = false;
    var start = 0;
    for (var i = 0; i < body.length; i++) {
      final ch = body[i];
      if (inQuote) {
        if (ch == "'") inQuote = false;
      } else if (ch == "'") {
        inQuote = true;
      } else if (ch == '(') {
        depth++;
      } else if (ch == ')') {
        depth--;
      } else if (ch == ',' && depth == 0) {
        out.add(body.substring(start, i).trim());
        start = i + 1;
      }
    }
    out.add(body.substring(start).trim());
    return out;
  }

  static String _unquote(String v) {
    v = v.trim();
    if (v.length >= 2 && v.startsWith("'") && v.endsWith("'")) {
      return v.substring(1, v.length - 1).replaceAll("''", "'");
    }
    return v;
  }

  void _apply(String sql) {
    executed.add(sql);
    final create = _createRe.firstMatch(sql);
    if (create != null) {
      final name = create.group(1)!.toLowerCase();
      tables.add(name);
      ddl[name] = sql;
      final cols = <String>[];
      for (final part in _splitValues(create.group(2)!)) {
        final first = part.trim().split(RegExp(r'\s+')).first.toLowerCase();
        if (['primary', 'foreign', 'unique', 'check', 'constraint']
            .contains(first)) {
          continue;
        }
        if (first.isNotEmpty) cols.add(first.replaceAll('"', ''));
      }
      columns[name] = cols;
      return;
    }
    final insert = _insertRe.firstMatch(sql);
    if (insert != null) {
      final table = insert.group(1)!.toLowerCase();
      counts[table] = (counts[table] ?? 0) + 1;
      final open = sql.indexOf('(', sql.toUpperCase().indexOf('VALUES'));
      final close = sql.lastIndexOf(')');
      if (open < 0 || close <= open) return;
      final values = [
        for (final v in _splitValues(sql.substring(open + 1, close)))
          _unquote(v),
      ];
      if (table == 'schema_meta' && values.length >= 2) {
        if (values[0] == 'format') metaFormat = values[1];
      } else if (table == 'actresses' && values.length >= 4) {
        actressRows.add({
          'cate_id': values[0],
          'name': values[1],
          'avatar': values[2],
          'sex': values[3],
        });
      } else if (table == 'video_actress' && values.length >= 2) {
        linkRows.add((values[0], values[1]));
      }
    }
  }

  @override
  Future<void> execute(String sql) async => _apply(sql);

  @override
  Future<void> executeBatch(List<String> statements) async {
    for (final s in statements) {
      _apply(s);
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql) async {
    final upper = sql.toUpperCase();
    if (upper.startsWith('PRAGMA TABLE_INFO')) {
      final table =
          RegExp(r'\("?(\w+)"?\)').firstMatch(sql)?.group(1)?.toLowerCase() ??
              '';
      return [
        for (final c in columns[table] ?? const <String>[])
          {'name': c, 'pk': 0},
      ];
    }
    if (upper.startsWith('PRAGMA INDEX_LIST')) return const [];
    if (sql.contains("key = 'format'")) {
      return [
        if (metaFormat != null) {'value': metaFormat},
      ];
    }
    if (sql.contains('actress_rollup_meta')) return const [];
    if (sql.contains('SELECT sql FROM sqlite_master')) {
      final table =
          RegExp(r"name = '(\w+)'").firstMatch(sql)?.group(1) ?? '';
      final text = ddl[table];
      return [
        if (text != null) {'sql': text},
      ];
    }
    if (sql.contains('sqlite_master')) {
      return [for (final t in tables) {'name': t}];
    }
    if (sql.contains('GROUP BY va.cate_id')) {
      final byCate = <String, int>{};
      for (final (_, cate) in linkRows) {
        byCate[cate] = (byCate[cate] ?? 0) + 1;
      }
      return [
        for (final e in byCate.entries)
          {'cate_id': e.key, 'n': e.value, 'd': ''},
      ];
    }
    if (sql.contains('(SELECT COUNT(*) FROM actresses) AS a')) {
      return [
        {'a': counts['actresses'] ?? 0, 'v': counts['video_actress'] ?? 0},
      ];
    }
    if (sql.contains('FROM actress_rollup')) {
      return [
        {'c': counts['actress_rollup'] ?? 0, 'COUNT(*)': 0},
      ];
    }
    // 汇总表 people 查询（带 cate_id AS cate_id 的整表读）；
    // 计数类 FROM actresses 查询不许被它抢走，落到下面通用
    // 计数分支。
    if (sql.contains('cate_id AS cate_id')) {
      return [
        for (final row in actressRows)
          {
            'name': row['name'],
            'cate_id': row['cate_id'],
            'avatar': row['avatar'],
            'sex': row['sex'],
          },
      ];
    }
    final table =
        RegExp(
          r'FROM\s+"?(\w+)',
          caseSensitive: false,
        ).firstMatch(sql)?.group(1)?.toLowerCase() ??
        '';
    return [
      {'COUNT(*)': counts[table] ?? 0, 'c': counts[table] ?? 0},
    ];
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('瘦身识别明细', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync());
    tearDown(() => temp.deleteSync(recursive: true));

    test('瘦身 .sql：kind 归女优库、slimLibrary 单独成位', () async {
      final file = File('${temp.path}/瘦身.sql')
        ..writeAsStringSync(_slimSample);
      final detail = await detectActressDbFileKindDetail(file.path);
      expect(detail.kind, ActressDbFileKind.actress);
      expect(detail.slimLibrary, isTrue);
      // 旧入口行为不变：仍判女优库一档。
      expect(
        await detectActressDbFileKind(file.path),
        ActressDbFileKind.actress,
      );
    });

    test('瘦身 .sql.gz：同样认出瘦身位', () async {
      final file = File('${temp.path}/瘦身.sql.gz')
        ..writeAsBytesSync(gzip.encode(utf8.encode(_slimSample)));
      final detail = await detectActressDbFileKindDetail(file.path);
      expect(detail.kind, ActressDbFileKind.actress);
      expect(detail.slimLibrary, isTrue);
    });

    test('合并库 .sql：kind 女优库、slimLibrary 为假（子串不吞）', () async {
      final file = File('${temp.path}/合并.sql')
        ..writeAsStringSync(_mergedSample);
      final detail = await detectActressDbFileKindDetail(file.path);
      expect(detail.kind, ActressDbFileKind.actress);
      expect(detail.slimLibrary, isFalse);
    });
  });

  group('导入器瘦身快路', () {
    late Directory temp;
    setUp(() => temp = Directory.systemTemp.createTempSync());
    tearDown(() => temp.deleteSync(recursive: true));

    test('瘦身样本原样导通：四数对平、无归一化、缺列索引跳过', () async {
      final sql = File('${temp.path}/瘦身.sql')
        ..writeAsStringSync(_slimSample);
      final executor = _SlimExecutor();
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
      expect(result.videos, 3);
      expect(result.playUrls, 4);
      expect(result.actresses, 2);
      expect(result.skipped, 0);
      // 不归一化：源表不许被改名（汇总表 actress_rollup_new
      // 换成正式名是收尾落库的正常动作，不在此列），也不补
      // 建可选表。
      expect(
        executor.executed.where(
          (s) => RegExp(
            r'ALTER TABLE\s+"?(videos|actresses|video_play_urls|video_actress|schema_meta|tags)"?\s+RENAME',
            caseSensitive: false,
          ).hasMatch(s),
        ),
        isEmpty,
      );
      expect(executor.tables, isNot(contains('video_category')));
      expect(executor.tables, isNot(contains('video_tag')));
      // 缺列索引跳过：发行日期/播放来源/类型三条不许建。
      final indexSqls = executor.executed
          .where((s) => s.toUpperCase().startsWith('CREATE INDEX'))
          .join('\n');
      expect(indexSqls, isNot(contains('idx_moyi_v_pubdate')));
      expect(indexSqls, isNot(contains('idx_moyi_v_play_from')));
      expect(indexSqls, isNot(contains('idx_moyi_v_type_vod')));
      // 列在的索引照建（人名索引）。
      expect(indexSqls, contains('idx_moyi_act_name'));
    });
  });

  group('瘦身纯助手', () {
    test('分类条件：有码/无码走行内分类 LIKE、普通走精确', () {
      final (mosaicSql, mosaicArgs) =
          actressSlimCategoryCondition('actresses.name', '有码');
      expect(mosaicSql, contains('v9.category LIKE ?'));
      expect(mosaicArgs, ['%有码%']);
      final (plainSql, plainArgs) =
          actressSlimCategoryCondition('actresses.name', '国产');
      expect(plainSql, contains("COALESCE(v9.category, '') = ?"));
      expect(plainArgs, ['国产']);
    });

    test('分类集合条件：主分类名与厂牌前缀 OR 且整体加括号', () {
      final result = actressSlimCategorySetCondition(
        'actresses.name',
        mains: ['无码'],
        brands: ['abc'],
      );
      expect(result, isNotNull);
      final (sql, args) = result!;
      expect(sql.startsWith('('), isTrue);
      expect(sql.endsWith(')'), isTrue);
      expect(sql, contains(' OR '));
      expect(args, ['%无码%', 'abc-%']);
    });

    test('标签整段匹配参数四形态、通配符转义', () {
      expect(
        slimTagMatchArgs('巨乳'),
        ['巨乳', '巨乳|%', '%|巨乳', '%|巨乳|%'],
      );
      // 第一参是原名（整串精确匹配用），LIKE 三形态里通配
      // 符先转义。
      final escaped = slimTagMatchArgs('50%_x');
      expect(escaped.first, '50%_x');
      expect(escaped[1], r'50\%\_x|%');
      expect(
        slimTagMatchSql('v.tags'),
        contains("ESCAPE '\\'"),
      );
    });

    test('稳定哈希：同文同值、异文异值', () {
      expect(stableTextHash('abc-001'), stableTextHash('abc-001'));
      expect(stableTextHash('abc-001'), isNot(stableTextHash('abc-002')));
    });
  });

  group('html_nvku 瘦身结构', () {
    test('列表/标签/详情在瘦身列集上不点名缺列', () async {
      final db = _SlimNvkuFake();
      final service = HtmlNvkuService(opener: () async => db.query);

      final list = await service.handle({'op': 'list', 'kind': 'latest'});
      expect(list['ok'], isTrue);
      final items = (list['items'] as List).cast<Map<String, dynamic>>();
      expect(items, hasLength(1));
      // 播放地址从 video_play_urls 兜底补上（行内 play 为空）。
      expect(items.first['play'], 'https://cdn.example/abc-001.m3u8');
      // 全程 SQL 不许点名瘦身格式没有的列。
      for (final (sql, _) in db.calls) {
        expect(sql, isNot(contains('type_name')));
        expect(sql, isNot(contains('vod_pubdate')));
        expect(sql, isNot(contains('m3u8_url')));
        expect(sql, isNot(contains('ORDER BY rowid')));
      }

      final tags = await service.handle({'op': 'tags'});
      expect(tags['ok'], isTrue);
      final tagList = (tags['tags'] as List).cast<Map<String, dynamic>>();
      expect(
        tagList.map((t) => t['name']),
        containsAll(['巨乳', '中文字幕']),
      );
      final juru = tagList.firstWhere((t) => t['name'] == '巨乳');
      expect(juru['count'], 3);

      final detail = await service.handle({
        'op': 'detail',
        'vodId': 'abc-001',
      });
      expect(detail['ok'], isTrue);
      final item = (detail['item'] as Map).cast<String, dynamic>();
      expect(item['tags'], ['巨乳', '中文字幕']);
      expect(
        (item['playUrls'] as List),
        contains('https://cdn.example/abc-001.m3u8'),
      );
    });
  });
}

/// html_nvku 瘦身假件：按瘦身结构答 table_info / 表清单 /
/// 列表行 / 标签原料行 / 播放地址行，并记录全部 SQL。
class _SlimNvkuFake {
  final calls = <(String, List<Object?>?)>[];

  static const _slimTables = {
    'videos',
    'video_play_urls',
    'video_actress',
    'actresses',
    'tags',
    'schema_meta',
  };
  static const _slimVideoCols = [
    'vod_id',
    'title',
    'pic_url',
    'category',
    'tags',
    'stills',
  ];

  Future<List<Map<String, Object?>>> query(
    String sql, [
    List<Object?>? args,
  ]) async {
    calls.add((sql, args));
    if (sql.contains('PRAGMA table_info')) {
      return [for (final c in _slimVideoCols) {'name': c}];
    }
    if (sql.contains('sqlite_master')) {
      return [for (final t in _slimTables) {'name': t}];
    }
    if (sql.contains('FROM video_play_urls')) {
      return [
        {'play_url': 'https://cdn.example/abc-001.m3u8'},
      ];
    }
    if (sql.contains('SELECT tags FROM videos')) {
      if (sql.contains('WHERE vod_id')) {
        return [
          {'tags': '巨乳|中文字幕'},
        ];
      }
      return [
        {'tags': '巨乳|中文字幕'},
        {'tags': '巨乳'},
        {'tags': '剧情|巨乳'},
      ];
    }
    if (sql.contains('SELECT a.name AS name FROM video_actress')) {
      return [
        {'name': '演员甲'},
      ];
    }
    if (sql.contains('FROM videos v')) {
      return [
        {
          'vodId': 'abc-001',
          'title': '作品一',
          'pic': 'https://img.example/v1.jpg',
          'play': '',
          'date': '',
          'typeName': '',
          'actress': '演员甲',
        },
      ];
    }
    return [];
  }
}
