// MissAV 分类真机失效验收（2026-11-29）：原场景是覆盖装
// 后靠 MYTV/db 旁置 .db 兜底直读；2026-11-29 晚定版收口
// （女优库只认导入版）后，本文件的全链场景改走「同一份库
// 复制到内部工作库路径＝已导入态」，映射与筛选断言不变；
// 另加一条否定钉子：没导入时旁置 .db 不再冒充女优库。
// 钉住四件事：
// 1. 已导入工作库→分类→MissAV 映射→本地分页全链可用，
//    且反复取数不开库重开（_ensureFilmOpen 守卫）；
// 2. 名单侧（SqfliteActressDatabase）同一份工作库：主分
//    类/厂牌清单现算、按映射集合筛人只留有该类作品的人；
// 3. 没导入（只有旁置 .db）时名单侧报「还没有导入数据
//    库」、取数抛 ActressNoExternalDbException，不出数；
// 4. 主页部件：工作库态冷启、在线全灭，点分类出本地列表；
//    无本地又无在线的分类出中文降级说明＋重试，不无声空置。
// 夹具 = 微型真合并库（工地 missav_map_fix_20261129/work，
// schema 与母库一致：11 部作品/2 位女优）。
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_working_db.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/missav_categories.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_fallback.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

import 'fixtures.dart';

const _root = '/home/hatch/workspace/huoyi_new/missav_map_fix_20261129/work';
const _docsDir = '$_root/docs';
const _extRoot = '$_root/fixture';
const _fixtureDb = '$_extRoot/MYTV/db/女优库.db';

typedef _OpenNative = Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>);
typedef _CloseNative = Int32 Function(Pointer<Void>);
typedef _PrepareNative = Int32 Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Int32,
  Pointer<Pointer<Void>>,
  Pointer<Pointer<Utf8>>,
);
typedef _StepNative = Int32 Function(Pointer<Void>);
typedef _FinalizeNative = Int32 Function(Pointer<Void>);
typedef _ResetNative = Int32 Function(Pointer<Void>);
typedef _BindTextNative = Int32 Function(
  Pointer<Void>,
  Int32,
  Pointer<Utf8>,
  Int32,
  Pointer<Void>,
);
typedef _BindIntNative = Int32 Function(Pointer<Void>, Int32, Int64);
typedef _BindDoubleNative = Int32 Function(Pointer<Void>, Int32, Double);
typedef _BindNullNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColCountNative = Int32 Function(Pointer<Void>);
typedef _ColNameNative = Pointer<Utf8> Function(Pointer<Void>, Int32);
typedef _ColTypeNative = Int32 Function(Pointer<Void>, Int32);
typedef _ColTextNative = Pointer<Utf8> Function(Pointer<Void>, Int32);
typedef _ColIntNative = Int64 Function(Pointer<Void>, Int32);
typedef _ColDoubleNative = Double Function(Pointer<Void>, Int32);
typedef _ExecNative = Int32 Function(
  Pointer<Void>,
  Pointer<Utf8>,
  Pointer<Void>,
  Pointer<Void>,
  Pointer<Pointer<Utf8>>,
);
typedef _ErrmsgNative = Pointer<Utf8> Function(Pointer<Void>);
typedef _ChangesNative = Int32 Function(Pointer<Void>);
typedef _LastIdNative = Int64 Function(Pointer<Void>);

class _Sqlite {
  _Sqlite._() {
    final lib = DynamicLibrary.open('libsqlite3.so.0');
    open = lib.lookupFunction<_OpenNative, int Function(Pointer<Utf8>, Pointer<Pointer<Void>>)>('sqlite3_open');
    close = lib.lookupFunction<_CloseNative, int Function(Pointer<Void>)>('sqlite3_close_v2');
    prepare = lib.lookupFunction<_PrepareNative, int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Pointer<Void>>, Pointer<Pointer<Utf8>>)>('sqlite3_prepare_v2');
    step = lib.lookupFunction<_StepNative, int Function(Pointer<Void>)>('sqlite3_step');
    finalize = lib.lookupFunction<_FinalizeNative, int Function(Pointer<Void>)>('sqlite3_finalize');
    reset = lib.lookupFunction<_ResetNative, int Function(Pointer<Void>)>('sqlite3_reset');
    bindText = lib.lookupFunction<_BindTextNative, int Function(Pointer<Void>, int, Pointer<Utf8>, int, Pointer<Void>)>('sqlite3_bind_text');
    bindInt = lib.lookupFunction<_BindIntNative, int Function(Pointer<Void>, int, int)>('sqlite3_bind_int64');
    bindDouble = lib.lookupFunction<_BindDoubleNative, int Function(Pointer<Void>, int, double)>('sqlite3_bind_double');
    bindNull = lib.lookupFunction<_BindNullNative, int Function(Pointer<Void>, int)>('sqlite3_bind_null');
    colCount = lib.lookupFunction<_ColCountNative, int Function(Pointer<Void>)>('sqlite3_column_count');
    colName = lib.lookupFunction<_ColNameNative, Pointer<Utf8> Function(Pointer<Void>, int)>('sqlite3_column_name');
    colType = lib.lookupFunction<_ColTypeNative, int Function(Pointer<Void>, int)>('sqlite3_column_type');
    colText = lib.lookupFunction<_ColTextNative, Pointer<Utf8> Function(Pointer<Void>, int)>('sqlite3_column_text');
    colInt = lib.lookupFunction<_ColIntNative, int Function(Pointer<Void>, int)>('sqlite3_column_int64');
    colDouble = lib.lookupFunction<_ColDoubleNative, double Function(Pointer<Void>, int)>('sqlite3_column_double');
    exec = lib.lookupFunction<_ExecNative, int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Utf8>>)>('sqlite3_exec');
    errmsg = lib.lookupFunction<_ErrmsgNative, Pointer<Utf8> Function(Pointer<Void>)>('sqlite3_errmsg');
    changes = lib.lookupFunction<_ChangesNative, int Function(Pointer<Void>)>('sqlite3_changes');
    lastId = lib.lookupFunction<_LastIdNative, int Function(Pointer<Void>)>('sqlite3_last_insert_rowid');
  }

  static final instance = _Sqlite._();

  late final int Function(Pointer<Utf8>, Pointer<Pointer<Void>>) open;
  late final int Function(Pointer<Void>) close;
  late final int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Pointer<Void>>, Pointer<Pointer<Utf8>>) prepare;
  late final int Function(Pointer<Void>) step;
  late final int Function(Pointer<Void>) finalize;
  late final int Function(Pointer<Void>) reset;
  late final int Function(Pointer<Void>, int, Pointer<Utf8>, int, Pointer<Void>) bindText;
  late final int Function(Pointer<Void>, int, int) bindInt;
  late final int Function(Pointer<Void>, int, double) bindDouble;
  late final int Function(Pointer<Void>, int) bindNull;
  late final int Function(Pointer<Void>) colCount;
  late final Pointer<Utf8> Function(Pointer<Void>, int) colName;
  late final int Function(Pointer<Void>, int) colType;
  late final Pointer<Utf8> Function(Pointer<Void>, int) colText;
  late final int Function(Pointer<Void>, int) colInt;
  late final double Function(Pointer<Void>, int) colDouble;
  late final int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Void>, Pointer<Void>, Pointer<Pointer<Utf8>>) exec;
  late final Pointer<Utf8> Function(Pointer<Void>) errmsg;
  late final int Function(Pointer<Void>) changes;
  late final int Function(Pointer<Void>) lastId;
}

class _Db {
  _Db(String filePath) {
    final s = _Sqlite.instance;
    final pathPtr = filePath.toNativeUtf8();
    final out = calloc<Pointer<Void>>();
    // sqlite3_open 总是读写+可建；只读验收场景靠上层约束，
    // 这里统一读写打开（验收文件都在工作目录，可写）。
    final rc = s.open(pathPtr, out);
    calloc.free(pathPtr);
    if (rc != 0) {
      calloc.free(out);
      throw StateError('sqlite3_open($filePath) rc=$rc');
    }
    handle = out.value;
    calloc.free(out);
  }

  late final Pointer<Void> handle;
  bool _closed = false;

  String get _err {
    final p = _Sqlite.instance.errmsg(handle);
    return p == nullptr ? '' : p.toDartString();
  }

  void exec(String sql) {
    final s = _Sqlite.instance;
    final ptr = sql.toNativeUtf8();
    final rc = s.exec(handle, ptr, nullptr, nullptr, nullptr);
    calloc.free(ptr);
    if (rc != 0) throw StateError('exec rc=$rc: $_err :: $sql');
  }

  Pointer<Void> _prepare(String sql, List<Object?> args) {
    final s = _Sqlite.instance;
    final sqlPtr = sql.toNativeUtf8();
    final out = calloc<Pointer<Void>>();
    final rc = s.prepare(handle, sqlPtr, -1, out, nullptr);
    calloc.free(sqlPtr);
    if (rc != 0) {
      calloc.free(out);
      throw StateError('prepare rc=$rc: $_err :: $sql');
    }
    final stmt = out.value;
    calloc.free(out);
    final textPtrs = <Pointer<Utf8>>[];
    try {
      for (var i = 0; i < args.length; i++) {
        final arg = args[i];
        final idx = i + 1;
        if (arg == null) {
          s.bindNull(stmt, idx);
        } else if (arg is int) {
          s.bindInt(stmt, idx, arg);
        } else if (arg is double) {
          s.bindDouble(stmt, idx, arg);
        } else if (arg is bool) {
          s.bindInt(stmt, idx, arg ? 1 : 0);
        } else {
          final p = arg.toString().toNativeUtf8();
          textPtrs.add(p);
          s.bindText(stmt, idx, p, -1, nullptr);
        }
      }
      return stmt;
    } finally {
      // bind 用 SQLITE_STATIC 语义（析构=nullptr）：文本内存
      // 必须活到 step 完——由调用方在 finalize 后统一释放的
      // 责任转到 _run/_query 内部处理，这里把指针挂到语句
      // 对象旁的表里。
      _stmtTexts[stmt.address] = textPtrs;
    }
  }

  final _stmtTexts = <int, List<Pointer<Utf8>>>{};

  void _release(Pointer<Void> stmt) {
    final s = _Sqlite.instance;
    s.finalize(stmt);
    final texts = _stmtTexts.remove(stmt.address);
    if (texts != null) {
      for (final p in texts) {
        calloc.free(p);
      }
    }
  }

  /// 执行一条语句（不取行）。
  void run(String sql, [List<Object?> args = const []]) {
    final s = _Sqlite.instance;
    final stmt = _prepare(sql, args);
    try {
      var rc = s.step(stmt);
      if (rc != 100 && rc != 101) {
        throw StateError('step rc=$rc: $_err :: $sql');
      }
    } finally {
      _release(stmt);
    }
  }

  List<Map<String, Object?>> query(String sql, [List<Object?> args = const []]) {
    final s = _Sqlite.instance;
    final stmt = _prepare(sql, args);
    try {
      final count = s.colCount(stmt);
      final names = [
        for (var i = 0; i < count; i++) s.colName(stmt, i).toDartString(),
      ];
      final rows = <Map<String, Object?>>[];
      while (true) {
        final rc = s.step(stmt);
        if (rc == 101) break;
        if (rc != 100) throw StateError('step rc=$rc: $_err :: $sql');
        final row = <String, Object?>{};
        for (var i = 0; i < count; i++) {
          final type = s.colType(stmt, i);
          row[names[i]] = switch (type) {
            1 => s.colInt(stmt, i),
            2 => s.colDouble(stmt, i),
            3 => s.colText(stmt, i).toDartString(),
            _ => null,
          };
        }
        rows.add(row);
      }
      return rows;
    } finally {
      _release(stmt);
    }
  }

  int scalarInt(String sql) {
    final rows = query(sql);
    if (rows.isEmpty) return 0;
    final v = rows.first.values.first;
    return (v as num?)?.toInt() ?? 0;
  }

  void closeDb() {
    if (_closed) return;
    _closed = true;
    _Sqlite.instance.close(handle);
  }
}

class _FfiBackend {
  final _dbs = <int, _Db>{};
  int _nextId = 0;

  Future<dynamic> invoke(String method, [Object? arguments]) async {
    final args = (arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (method) {
      case 'openDatabase':
        final id = ++_nextId;
        _dbs[id] = _Db(args['path'] as String);
        return id;
      case 'closeDatabase':
        final id = args['id'];
        if (id is int) _dbs.remove(id)?.closeDb();
        return null;
      case 'query':
        final db = _dbs[args['id']];
        if (db == null) throw StateError('database_closed ${args['id']}');
        return db.query(
          (args['sql'] as String?) ?? '',
          (args['arguments'] as List?)?.cast<Object?>() ?? const [],
        );
      case 'execute':
        final db = _dbs[args['id']];
        if (db == null) throw StateError('database_closed ${args['id']}');
        db.run(
          (args['sql'] as String?) ?? '',
          (args['arguments'] as List?)?.cast<Object?>() ?? const [],
        );
        return null;
      case 'insert':
        final db = _dbs[args['id']];
        if (db == null) throw StateError('database_closed ${args['id']}');
        db.run(
          (args['sql'] as String?) ?? '',
          (args['arguments'] as List?)?.cast<Object?>() ?? const [],
        );
        return _Sqlite.instance.lastId(db.handle);
      case 'update':
      case 'delete':
        final db = _dbs[args['id']];
        if (db == null) throw StateError('database_closed ${args['id']}');
        db.run(
          (args['sql'] as String?) ?? '',
          (args['arguments'] as List?)?.cast<Object?>() ?? const [],
        );
        return _Sqlite.instance.changes(db.handle);
      case 'batch':
        final ops = (args['operations'] as List?) ?? const [];
        final results = <Object?>[];
        for (final op in ops) {
          final m = (op as Map).cast<String, Object?>();
          results.add(await invoke(m['method'] as String? ?? '', m));
        }
        return results;
      case 'getDatabasesPath':
        return _docsDir;
      case 'databaseExists':
        return File(args['path'] as String).existsSync();
      case 'deleteDatabase':
        final f = File(args['path'] as String);
        if (f.existsSync()) f.deleteSync();
        return null;
      default:
        return null;
    }
  }
}

/// MissAV 在线段全灭的假仓库（真机上 MissAV 被盾/断网的
/// 等价夹具）：分类回空、目录抛错。
class _DeadRepo extends FixtureRepository {
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    throw StateError('missav unreachable');
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];
}

class _FakeJavdb extends JavdbApiClient {
  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async => const [];
}

/// 数 open() 次数的影视库服务：_ensureFilmOpen 的守卫若
/// 失效，每次取数都会关库重开一遍（open 计数随之涨），
/// 守卫对了开一次就够。
class _CountingFilmService extends FilmLibraryService {
  _CountingFilmService({required super.database});

  var openCount = 0;

  @override
  Future<FilmLibraryOpenResult> open() async {
    openCount++;
    return super.open();
  }
}

/// 把夹具库复制到内部工作库路径（＝已导入态）/收尾删
/// 除并关连接（回没导入态）。
Future<void> _installWorkingFixture() async {
  final working = File(path.join(_docsDir, actressWorkingDbFileName));
  await working.parent.create(recursive: true);
  await File(_fixtureDb).copy(working.path);
}

Future<void> _removeWorkingFixture() async {
  await SqfliteActressDatabase.instance.close();
  final working = File(path.join(_docsDir, actressWorkingDbFileName));
  if (working.existsSync()) working.deleteSync();
}

/// 名单侧断言（工作库态）：清单现算 + 按映射集合筛人
/// 只留有该类作品的人。
Future<void> _expectPersonsFiltering(String stateLabel) async {
  final db = SqfliteActressDatabase.instance;
  final mains = await db.mainCategoryFacets();
  expect(
    {for (final f in mains) f.name: f.count},
    containsPair('无码', 3),
    reason: stateLabel,
  );
  expect(
    {for (final f in mains) f.name: f.count},
    containsPair('高清中字字幕', 2),
    reason: stateLabel,
  );
  final brands = await db.brandFacets();
  expect(
    {for (final f in brands) f.brand: f.count},
    containsPair('gana', 2),
    reason: stateLabel,
  );
  expect(
    {for (final f in brands) f.brand: f.count},
    containsPair('fc2', 2),
    reason: stateLabel,
  );

  Future<List<String>> names({
    List<String> categoryNames = const [],
    List<String> categoryBrands = const [],
  }) async {
    final persons = await db.listPersons(
      sex: ActressSexFilter.all,
      sort: ActressSort.worksDesc,
      query: '',
      categoryNames: categoryNames,
      categoryBrands: categoryBrands,
      offset: 0,
      limit: 30,
    );
    return [for (final p in persons) p.displayName];
  }

  expect(await names(), containsAll(['女优甲', '女优乙']), reason: stateLabel);
  // 中文字幕（主分类 高清中字字幕）：只有女优甲名下有。
  expect(
    await names(categoryNames: ['高清中字字幕']),
    ['女优甲'],
    reason: stateLabel,
  );
  // 无码流出（主分类 无码）：只有女优甲名下有——成员真被
  // 筛，不是全名单冒充。
  expect(await names(categoryNames: ['无码']), ['女优甲'], reason: stateLabel);
  // GANA（厂牌）：只有女优乙名下有。
  expect(
    await names(categoryBrands: ['gana']),
    ['女优乙'],
    reason: stateLabel,
  );
}

Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() until, {
  int rounds = 40,
}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (until()) return;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (call) async {
      switch (call.method) {
        case 'getApplicationDocumentsDirectory':
          return _docsDir;
        case 'getExternalStorageDirectory':
          return '$_extRoot/Android/data/com.seku.huoyi/files';
        case 'getTemporaryDirectory':
          return _docsDir;
      }
      return null;
    });
    const device = MethodChannel('moyi/device');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(device, (call) async {
      switch (call.method) {
        case 'externalStorageRoot':
          return _extRoot;
        case 'hasAllFilesAccess':
          return true;
      }
      return null;
    });
    databaseFactory = buildDatabaseFactory(
      invokeMethod: _FfiBackend().invoke,
    );
  });

  tearDownAll(() async {
    await SqfliteActressDatabase.instance.close();
    databaseFactory = null;
  });

  setUp(() {
    NvkuEntryCache.clearForTest();
  });

  test('链路：已导入工作库→分类→映射→本地分页（原合并库）', () async {
    await _installWorkingFixture();
    addTearDown(_removeWorkingFixture);
    final reload = await SqfliteActressDatabase.instance.reloadIfChanged(
      force: true,
    );
    expect(reload.error, isNull);

    final svc = FilmLibraryService(
      database: SqfliteActressDatabase.instance,
    );
    final opened = await svc.open();
    expect(opened.error, isNull);
    expect(opened.strict, isTrue);
    expect(opened.total, 11);
    final cats = await svc.categories();
    expect(
      {for (final c in cats) c.$1: c.$2},
      containsPair('无码', 3),
    );
    expect(
      {for (final c in cats) c.$1: c.$2},
      containsPair('高清中字字幕', 2),
    );
    await svc.close();

    final library = WhosLocalLibrary.shared;
    final loaded = await library.ensureLoaded();
    expect(loaded, isTrue);
    expect(library.isDbBacked, isTrue);
    expect(library.count, 11);

    final mains = await library.mainCategoriesAsync();
    final locals = await whosLocalCategoriesAsync(library);
    int countOf(String name) {
      final i = name.lastIndexOf(' · ');
      return i < 0 ? 0 : int.tryParse(name.substring(i + 3).trim()) ?? 0;
    }

    final mapping = buildMissavMapping(
      mains: mains,
      brands: [
        for (final c in locals)
          if (c.id.startsWith('brand:'))
            (
              brand: c.id.substring('brand:'.length).trim(),
              count: countOf(c.name),
            ),
      ],
    );
    expect(mapping.mainsFor('uncensored-leak'), ['无码']);
    expect(mapping.mainsFor('chinese-subtitle'), ['高清中字字幕']);
    expect(mapping.brandsFor('gana'), contains('gana'));
    expect(mapping.brandsFor('fc2'), contains('fc2'));

    final uncensored = await library.pageAsync(
      videoCategories: mapping.mainsFor('uncensored-leak'),
      page: 1,
      pageSize: 30,
    );
    expect(uncensored.length, 3);

    final gana = await library.pageAsync(
      videoCategories: mapping.mainsFor('gana'),
      brands: mapping.brandsFor('gana'),
      page: 1,
      pageSize: 30,
    );
    expect(gana.length, 2);

    final subtitle = await library.pageAsync(
      videoCategories: mapping.mainsFor('chinese-subtitle'),
      page: 1,
      pageSize: 30,
    );
    expect(subtitle.length, 2);

    // 反复取页（_ensureFilmOpen 守卫按实际打开路径判）后仍稳。
    for (var i = 0; i < 3; i++) {
      final again = await library.pageAsync(
        videoCategories: const ['无码'],
        page: 1,
        pageSize: 30,
      );
      expect(again.length, 3, reason: '第 $i 次重取');
    }
    final timeline = await library.pageAsync(
      category: whosLocalNewCategory,
      page: 1,
      pageSize: 30,
    );
    expect(timeline.length, 11);
  });

  test('工作库态反复取数不开库重开（_ensureFilmOpen 守卫）', () async {
    await _installWorkingFixture();
    addTearDown(_removeWorkingFixture);
    final svc = _CountingFilmService(
      database: SqfliteActressDatabase.instance,
    );
    addTearDown(svc.close);
    for (var i = 0; i < 3; i++) {
      final rows = await svc.listLibraryFilms(offset: 0, limit: 30);
      expect(rows.length, 11, reason: '第 $i 次取数');
    }
    // 并发取数互相关掉对方连接时，查询会抛 database_closed
    // 被吞成空列表——并发三路都必须拿满。
    final batch = await Future.wait([
      svc.listLibraryFilms(offset: 0, limit: 30),
      svc.listLibraryFilms(
        videoCategories: const ['无码'],
        offset: 0,
        limit: 30,
      ),
      svc.listLibraryFilms(offset: 0, limit: 30),
    ]);
    expect(batch[0].length, 11);
    expect(batch[1].length, 3);
    expect(batch[2].length, 11);
    expect(svc.openCount, 1);
  });

  test('名单侧：没导入时旁置 .db 不冒充女优库（定版收口）', () async {
    await _removeWorkingFixture();
    // MYTV/db 里仍放着原合并库 .db（_fixtureDb 一直在）：
    // 定版后它不再被女优库读，只经挂载库简易模式可用。
    expect(File(_fixtureDb).existsSync(), isTrue);
    final reload = await SqfliteActressDatabase.instance.reloadIfChanged(
      force: true,
    );
    expect(reload.error, isNotNull);
    expect(reload.error, contains('还没有导入数据库'));
    // 分类口没库回空是界面既有口径：旁置库分类一条不漏进来。
    final facets = await SqfliteActressDatabase.instance
        .mainCategoryFacets();
    expect(facets, isEmpty);
  });

  testWidgets('页面：工作库态冷启、在线全灭，点分类出本地列表', (tester) async {
    // 装夹具是真实文件 IO：假时钟区里直接 await 会死锁，走 runAsync。
    await tester.runAsync(_installWorkingFixture);
    addTearDown(_removeWorkingFixture);
    tester.view.physicalSize = const Size(2800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ActressNvkuPage(
          repository: _DeadRepo(),
          store: store,
          database: SqfliteActressDatabase.instance,
          javdbClient: _FakeJavdb(),
        ),
      ),
    );
    await _settleUntil(
      tester,
      () => find.text('无码作品一').evaluate().isNotEmpty,
    );
    // 默认（新作上市）= 库内总流：本地作品出得来。
    expect(find.text('无码作品一'), findsOneWidget);
    expect(find.text('GANA本地作一'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('nvku-chip-missav:uncensored-leak')));
    await _settleUntil(
      tester,
      () =>
          find.text('无码作品一').evaluate().isNotEmpty &&
          find.text('GANA本地作一').evaluate().isEmpty,
    );
    expect(find.text('无码作品一'), findsOneWidget);
    expect(find.text('无码作品二'), findsOneWidget);
    expect(find.text('GANA本地作一'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('nvku-chip-missav:gana')));
    await _settleUntil(
      tester,
      () => find.text('GANA本地作一').evaluate().isNotEmpty,
    );
    expect(find.text('GANA本地作一'), findsOneWidget);
    expect(find.text('无码作品一'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('nvku-chip-missav:chinese-subtitle')),
    );
    await _settleUntil(
      tester,
      () => find.text('中字作品一').evaluate().isNotEmpty,
    );
    expect(find.text('中字作品一'), findsOneWidget);
    expect(find.text('GANA本地作一'), findsNothing);

    // 无本地映射、在线又全灭的分类（VR）：不许无声空置——
    // 出中文降级说明＋重试钮。
    await tester.tap(find.byKey(const ValueKey('nvku-chip-missav:genres/VR')));
    await _settleUntil(
      tester,
      () => find.byKey(const ValueKey('nvku-empty-note')).evaluate().isNotEmpty,
    );
    expect(find.byKey(const ValueKey('nvku-empty-note')), findsOneWidget);
    expect(
      find.text('本地库里没有「VR」的作品，在线也暂时没取到，可以点重试再试一次'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('nvku-empty-retry')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    // 头像加载的 600ms 重试定时器在假时钟里还挂着，冲掉
    // 再收尾（不冲会在测试结束校验时报 pending timer）。
    await tester.pump(const Duration(seconds: 2));
  });

  test('名单侧：同一份库作已导入工作库，筛选同口径', () async {
    await _installWorkingFixture();
    addTearDown(_removeWorkingFixture);
    final reload = await SqfliteActressDatabase.instance.reloadIfChanged(
      force: true,
    );
    expect(reload.error, isNull);
    await _expectPersonsFiltering('工作库态');
  });
}
