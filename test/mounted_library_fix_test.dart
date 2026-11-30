// 挂载库两 bug 修复验收（2026-11-30 真机实报）：
// - Bug B：瘦身形库（videos 无播放列、地址在 video_play_urls
//   副表、分类是行内列）——分类计数与作品列表必须对账：
//   计数 N、列表同 N 可翻页、播放地址经跨表关联补到、拆成
//   多线路。此前 items() 只认作品表自身播放列，这种库列表
//   恒空而计数正常。
// - 播放/封面同在一张副表的外来形：两样都经关联补到。
// - Bug A：打开大库无限转圈——开库超时要落中文原因＋重试
//   （重试能恢复）；分类统计慢/超时不挡首屏作品、不报错。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/mounted_library.dart';
import 'package:moyi/actress/mounted_library_page.dart';
import 'package:moyi/local_store.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

import 'fixtures.dart';

/// 假 sqflite 后端（在 mounted_library_test 的版本上加了跨
/// 表关联应答与分类查询延迟）：作品行以别名键存，items 查
/// 询的 SQL 里真带了副表子查询时才把副表的播放/封面填进
/// __play/__cover——读取器不问副表就拿不到，如实复现真库。
class _FixFakeBackend {
  _FixFakeBackend({
    required this.schema,
    required this.rowsByTable,
    required this.categoriesByTable,
    this.relationPlay = const {},
    this.relationCover = const {},
    this.categoriesDelay = Duration.zero,
  });

  final Map<String, List<({String name, int pk})>> schema;
  final Map<String, List<Map<String, Object?>>> rowsByTable;
  final Map<String, List<({String name, int count})>> categoriesByTable;

  /// 副表名 → (行键 → 该作品在副表里的播放地址列)。
  final Map<String, Map<Object, List<String>>> relationPlay;

  /// 副表名 → (行键 → 该作品在副表里的封面）。
  final Map<String, Map<Object, String>> relationCover;

  final Duration categoriesDelay;

  var _nextId = 0;

  String _tableOf(String sql) {
    final matches = RegExp(r'FROM "([^"]+)"').allMatches(sql).toList();
    return matches.isEmpty ? '' : matches.last.group(1) ?? '';
  }

  List<Map<String, Object?>> _respond(String sql, List<Object?> args) {
    final upper = sql.toUpperCase();
    if (upper.contains('SQLITE_MASTER')) {
      if (upper.contains('COUNT(')) {
        return [
          {'COUNT(*)': schema.length},
        ];
      }
      return [for (final table in schema.keys) {'name': table}];
    }
    if (upper.startsWith('PRAGMA')) {
      final table = RegExp(r'"([^"]+)"').firstMatch(sql)?.group(1) ?? '';
      return [
        for (final col in schema[table] ?? const [])
          {'name': col.name, 'pk': col.pk, 'type': 'TEXT'},
      ];
    }
    if (upper.contains('ROWID')) return const [];
    if (upper.contains('GROUP BY')) {
      final table = _tableOf(sql);
      return [
        for (final c in categoriesByTable[table] ?? const [])
          {'name': c.name, 'c': c.count},
      ];
    }
    final table = _tableOf(sql);
    List<Map<String, Object?>> rows = [
      ...(rowsByTable[table] ?? const <Map<String, Object?>>[]),
    ];
    final category = args.whereType<String>().firstOrNull;
    if (category != null) {
      rows = [for (final row in rows) if (row['__cat'] == category) row];
    }
    if (upper.contains('COUNT(*) AS C')) {
      return [
        {'c': rows.length},
      ];
    }
    if (upper.contains('__TITLE')) {
      final filled = <Map<String, Object?>>[
        for (final stored in rows)
          {
            ...stored,
            for (final entry in relationPlay.entries)
              if (upper.contains(entry.key.toUpperCase()))
                '__play': (entry.value[stored['__mk']] ?? const []).join(
                  '\$\$\$',
                ),
            for (final entry in relationCover.entries)
              if (upper.contains(entry.key.toUpperCase()))
                '__cover': entry.value[stored['__mk']] ?? '',
          },
      ];
      final limit = args.length >= 2
          ? (args[args.length - 2] as num).toInt()
          : filled.length;
      final offset = args.isNotEmpty ? (args.last as num).toInt() : 0;
      return filled.skip(offset).take(limit).toList();
    }
    return const [];
  }

  Future<dynamic> invoke(String method, [Object? arguments]) async {
    final args = (arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (method) {
      case 'openDatabase':
        return ++_nextId;
      case 'closeDatabase':
        return null;
      case 'query':
        final sql = (args['sql'] as String?) ?? '';
        final sqlArgs = (args['arguments'] as List?)?.cast<Object?>() ?? [];
        if (sql.toUpperCase().contains('GROUP BY') &&
            categoriesDelay > Duration.zero) {
          await Future<void>.delayed(categoriesDelay);
        }
        return _respond(sql, sqlArgs);
      case 'execute':
      case 'insert':
        return null;
      case 'update':
      case 'delete':
        return 0;
      case 'getDatabasesPath':
        return Directory.systemTemp.path;
      case 'databaseExists':
        return true;
      case 'batch':
        return const [];
      default:
        return null;
    }
  }
}

void _installBackend(_FixFakeBackend backend) {
  databaseFactory = buildDatabaseFactory(invokeMethod: backend.invoke);
}

/// 瘦身形夹具：videos(vod_id/title/pic_url/category/tags)
/// 无播放列；video_play_urls(vod_id/play_url/play_from) 存
/// 全部地址；分类计数 有码 3／无码 2／国产原创 1。
_FixFakeBackend _slimBackend({Duration categoriesDelay = Duration.zero}) {
  Map<String, Object?> work(String id, String title, String cat) => {
    '__mk': id,
    '__title': title,
    '__cover': 'https://img.example/$id.jpg',
    '__cat': cat,
    '__code': id,
  };
  return _FixFakeBackend(
    schema: {
      'schema_meta': [(name: 'key', pk: 1), (name: 'value', pk: 0)],
      'videos': [
        (name: 'vod_id', pk: 1),
        (name: 'title', pk: 0),
        (name: 'pic_url', pk: 0),
        (name: 'category', pk: 0),
        (name: 'tags', pk: 0),
      ],
      'actresses': [
        (name: 'cate_id', pk: 1),
        (name: 'name', pk: 0),
        (name: 'avatar', pk: 0),
      ],
      'video_actress': [(name: 'vod_id', pk: 0), (name: 'cate_id', pk: 0)],
      'video_play_urls': [
        (name: 'vod_id', pk: 0),
        (name: 'play_url', pk: 0),
        (name: 'play_from', pk: 0),
      ],
    },
    rowsByTable: {
      'videos': [
        work('ABC-001', '瘦身作品甲', '有码'),
        work('ABC-002', '瘦身作品乙', '有码'),
        work('ABC-003', '瘦身作品丙', '有码'),
        work('UNC-001', '瘦身作品丁', '无码'),
        work('UNC-002', '瘦身作品戊', '无码'),
        work('GCH-001', '瘦身作品己', '国产原创'),
      ],
    },
    categoriesByTable: {
      'videos': [
        (name: '有码', count: 3),
        (name: '无码', count: 2),
        (name: '国产原创', count: 1),
      ],
    },
    relationPlay: {
      'video_play_urls': {
        'ABC-001': [
          'https://cdn.example/abc1/a.m3u8',
          'https://cdn2.example/abc1/b.m3u8',
        ],
        'ABC-002': ['https://cdn.example/abc2/a.m3u8'],
        'ABC-003': ['https://cdn.example/abc3/a.m3u8'],
        'UNC-001': ['https://cdn.example/unc1/a.m3u8'],
        'UNC-002': ['https://cdn.example/unc2/a.m3u8'],
        'GCH-001': ['https://cdn.example/gch1/a.m3u8'],
      },
    },
    categoriesDelay: categoriesDelay,
  );
}

File _fakeFile(String name) {
  final file = File(path.join(Directory.systemTemp.path, name))
    ..writeAsStringSync('fake');
  addTearDown(() => file.deleteSync());
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    databaseFactory = null;
  });

  group('Bug B：瘦身形库计数与列表对账', () {
    test('分类计数 N、列表同 N 可翻页、播放地址经副表补到', () async {
      _installBackend(_slimBackend());
      final file = _fakeFile('mounted_fix_slim.db');
      final result = await MountedLibraryReader.open(file.path);
      expect(result.isOk, isTrue, reason: result.error ?? '');
      final reader = result.reader!;
      addTearDown(reader.close);
      expect(reader.tableName, 'videos');

      final categories = await reader.categories();
      expect(categories, [
        (name: '有码', count: 3),
        (name: '无码', count: 2),
        (name: '国产原创', count: 1),
      ]);
      expect(await reader.count(), 6);

      // 逐分类对账：计数 == 分页读尽的条数。
      for (final category in categories) {
        expect(
          await reader.count(category: category.name),
          category.count,
          reason: '${category.name} 计数对账',
        );
        final paged = <MountedLibraryItem>[];
        var offset = 0;
        while (true) {
          final page = await reader.items(
            category: category.name,
            offset: offset,
            limit: 2,
          );
          paged.addAll(page);
          if (page.length < 2) break;
          offset += 2;
        }
        expect(paged, hasLength(category.count), reason: '${category.name} 列表对账');
        expect(
          [for (final item in paged) item.category],
          everyElement(category.name),
        );
      }

      // 播放地址不在作品表：经 video_play_urls 关联补到，
      // 两行地址拆成两条线路、顺序与地址不丢。
      final items = await reader.items(category: '有码');
      expect(items.first.title, '瘦身作品甲');
      expect(items.first.cover, 'https://img.example/ABC-001.jpg');
      expect(items.first.episodes, hasLength(2));
      expect(items.first.episodes[0].url, 'https://cdn.example/abc1/a.m3u8');
      expect(items.first.episodes[1].url, 'https://cdn2.example/abc1/b.m3u8');
      expect(items.first.episodes[0].sourceLabel, '线路1');
      expect(items.first.episodes[1].sourceLabel, '线路2');
      expect(items[1].episodes.single.url, 'https://cdn.example/abc2/a.m3u8');
    });

    test('播放与封面同在副表：两样都经关联补到', () async {
      _installBackend(
        _FixFakeBackend(
          schema: {
            'movies': [(name: 'id', pk: 1), (name: 'title', pk: 0)],
            'files': [
              (name: 'movie_id', pk: 0),
              (name: 'url', pk: 0),
              (name: 'poster', pk: 0),
            ],
          },
          rowsByTable: {
            'movies': [
              {'__mk': 1, '__title': '分表作品甲', '__code': 1},
              {'__mk': 2, '__title': '分表作品乙', '__code': 2},
            ],
          },
          categoriesByTable: const {},
          relationPlay: {
            'files': {
              1: ['https://cdn.example/m1.m3u8'],
              2: ['https://cdn.example/m2.m3u8'],
            },
          },
          relationCover: {
            'files': {1: 'https://img.example/m1.jpg', 2: 'https://img.example/m2.jpg'},
          },
        ),
      );
      final file = _fakeFile('mounted_fix_split.db');
      final result = await MountedLibraryReader.open(file.path);
      expect(result.isOk, isTrue, reason: result.error ?? '');
      final reader = result.reader!;
      addTearDown(reader.close);
      final items = await reader.items();
      expect(items, hasLength(2));
      expect(items[0].cover, 'https://img.example/m1.jpg');
      expect(items[0].episodes.single.url, 'https://cdn.example/m1.m3u8');
      expect(items[1].cover, 'https://img.example/m2.jpg');
    });
  });

  group('Bug A：首屏有界', () {
    Future<({LocalStore store, Directory temp})> pageFixture(
      WidgetTester tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      final temp = Directory.systemTemp.createTempSync();
      addTearDown(() => temp.deleteSync(recursive: true));
      return (store: store, temp: temp);
    }

    Widget page({
      required File file,
      required LocalStore store,
      required Directory temp,
      MountedReaderOpener? opener,
      Duration openTimeout = const Duration(seconds: 25),
      Duration categoriesTimeout = const Duration(seconds: 30),
    }) {
      return MaterialApp(
        home: MountedLibraryPage(
          entry: MountedLibraryEntry(
            path: file.path,
            name: '大库测试.db',
            sizeBytes: 4,
            mountedAtMs: 0,
          ),
          repository: FixtureRepository(),
          store: store,
          readerOpener: opener,
          overlayStore: MountedOverlayStore(
            directoryResolver: () async => temp,
          ),
          openTimeout: openTimeout,
          categoriesTimeout: categoriesTimeout,
        ),
      );
    }

    testWidgets('瘦身形：分类条带计数、点分类出列表（组件层对账）', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      _installBackend(_slimBackend());
      final file = _fakeFile('mounted_fix_slim_page.db');
      final fixture = await pageFixture(tester);
      await tester.pumpWidget(
        page(file: file, store: fixture.store, temp: fixture.temp),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      await tester.pump();
      expect(find.text('有码 3'), findsOneWidget);
      expect(find.text('瘦身作品甲'), findsOneWidget);
      await tester.tap(find.text('有码 3'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      expect(find.text('瘦身作品甲'), findsOneWidget);
      expect(find.text('瘦身作品丙'), findsOneWidget);
      expect(find.text('瘦身作品丁'), findsNothing);
      expect(find.text('这个分类下没有作品'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('开库超时：落中文原因＋重试，重试后恢复', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      _installBackend(_slimBackend());
      final file = _fakeFile('mounted_fix_timeout.db');
      final fixture = await pageFixture(tester);
      var slow = true;
      await tester.pumpWidget(
        page(
          file: file,
          store: fixture.store,
          temp: fixture.temp,
          openTimeout: const Duration(milliseconds: 300),
          opener: (path) async {
            if (slow) {
              await Future<void>.delayed(const Duration(seconds: 2));
            }
            return MountedLibraryReader.open(path);
          },
        ),
      );
      // 推进假时钟越过开库超时线（页面的 .timeout 在假时钟
      // 区计时，runAsync 的真实等待推不动它）。
      await tester.pump(const Duration(milliseconds: 400));
      // 不再是无限转圈：有原因、有重试。
      expect(find.textContaining('打开超时了'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      slow = false;
      await tester.tap(find.text('重试'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pump();
      expect(find.text('瘦身作品甲'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      // 冲掉第一轮慢开库留下的延迟定时器（假时钟挂账）。
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('分类统计慢：首屏作品先出、不报错、分类可缺席', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      _installBackend(
        _slimBackend(categoriesDelay: const Duration(seconds: 2)),
      );
      final file = _fakeFile('mounted_fix_slowcats.db');
      final fixture = await pageFixture(tester);
      await tester.pumpWidget(
        page(
          file: file,
          store: fixture.store,
          temp: fixture.temp,
          categoriesTimeout: const Duration(milliseconds: 300),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 800)),
      );
      await tester.pump();
      // 作品先出，分类胶囊缺席也不挡浏览、不出错误态。
      expect(find.text('瘦身作品甲'), findsOneWidget);
      expect(find.text('有码 3'), findsNothing);
      expect(find.textContaining('超时'), findsNothing);
      expect(find.text('重试'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      // 冲掉分类统计那笔 2 秒延迟应答的定时器（假时钟挂账）。
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
