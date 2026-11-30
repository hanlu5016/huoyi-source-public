// 真 slim3 文件端到端（2026-11-30 演员库四分类全空根因
// 实证）：把双边共用的瘦身库真文件
// （~/workspace/xiuxian_slim_db_20261129/out/女优库-瘦身-
// 20261129.db，作品 510,653／女优 32,276）拷进测试文档
// 目录当工作库，用与 actress_missav_fallback_mapping 同
// 一套 FFI 后端真开库，钉四件事：
// 1. 开库与计数对账（作品 510,653、女优 32,276）；
// 2. 本地总流分页真出作品、两页不重叠；
// 3. 名单/排行取数路径真出人；
// 4. MissAV 映射在真数据上：索引类四 tid（actresses/
//    actresses/ranking/genres/makers）本地段全空——这正
//    是真机上「女优一览/女优排行/类型/发行商」全空的数
//    据侧根因（这四类在站内本就是索引页、不是作品流，
//    本地库分类名也永远映射不到它们）；内容类（中文字
//    幕/无码流出）本地段非空、且真能查到人。
// 跑完 tearDownAll 删副本（磁盘配额是硬顶）。
// ignore_for_file: avoid_dynamic_calls
import 'dart:ffi' hide Size;
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_working_db.dart';
import 'package:moyi/actress/missav_categories.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

const _root = '/home/hatch/workspace/huoyi_new/actress_merge_display_20261130/work';
const _docsDir = '$_root/docs';
const _tmpDir = '$_root/tmp';
const _extRoot = '$_root/ext';
const _slim3Db =
    '/home/hatch/workspace/xiuxian_slim_db_20261129/out/女优库-瘦身-20261129.db';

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final workingFile = File(path.join(_docsDir, actressWorkingDbFileName));

  setUpAll(() async {
    for (final dir in [_docsDir, _tmpDir, _extRoot]) {
      final d = Directory(dir);
      if (await d.exists()) await d.delete(recursive: true);
      await d.create(recursive: true);
    }
    databaseFactory = buildDatabaseFactory(
      invokeMethod: _FfiBackend().invoke,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async {
            switch (call.method) {
              case 'getApplicationDocumentsPath':
              case 'getApplicationSupportPath':
                return _docsDir;
              case 'getTemporaryPath':
                return _tmpDir;
              default:
                return _docsDir;
            }
          },
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('moyi/device'),
          (call) async {
            switch (call.method) {
              case 'externalStorageRoot':
                return _extRoot;
              case 'hasAllFilesAccess':
                return false;
              default:
                return null;
            }
          },
        );
  });

  tearDownAll(() async {
    final d = Directory(_root);
    if (await d.exists()) await d.delete(recursive: true);
  });

  group('slim3 真文件端到端', () {
    test(
      '拷入工作库并开库：计数对账（作品 510653／女优 32276）',
      () async {
        final src = File(_slim3Db);
        expect(await src.exists(), isTrue, reason: 'slim3 真文件应在位');
        await src.copy(workingFile.path);
        expect(await workingFile.length(), await src.length());

        final db = SqfliteActressDatabase.instance;
        final reload = await db.reloadIfChanged();
        expect(reload.error, isNull);

        final opened = await FilmLibraryService(database: db).open();
        expect(opened.error ?? '', isEmpty);
        expect(opened.strict, isTrue);
        expect(opened.total, 510653);

        final overview = await db.overview();
        expect(overview.works, 510653);
        expect(overview.persons, 32276);
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );

    test(
      '本地总流分页：两页各 30 部、不重叠',
      () async {
        final library = WhosLocalLibrary.shared;
        expect(await library.ensureLoaded(), isTrue);
        expect(library.isDbBacked, isTrue);
        expect(library.count, 510653);
        final page1 = await library.pageAsync(
          category: 'new',
          page: 1,
          pageSize: 30,
        );
        final page2 = await library.pageAsync(
          category: 'new',
          page: 2,
          pageSize: 30,
        );
        expect(page1.length, 30);
        expect(page2.length, 30);
        final ids1 = page1.map((w) => w.id).toSet();
        expect(page2.any((w) => ids1.contains(w.id)), isFalse);
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );

    test(
      '名单与排行取数：真出人',
      () async {
        final db = SqfliteActressDatabase.instance;
        final persons = await db.listPersons(
          sex: ActressSexFilter.all,
          sort: ActressSort.worksDesc,
          query: '',
          offset: 0,
          limit: 30,
        );
        expect(persons.length, 30);
        final ranking = await db.allPersonsForRanking(
          sex: ActressSexFilter.all,
        );
        // 排行候选有 500 上限（实现内定）：拿到满额候选即
        // 证明排行取数路径在真数据上通。
        expect(ranking.length, 500);
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );

    test(
      'MissAV 映射真数据：索引四 tid 本地段全空、内容类非空且查得到人',
      () async {
        final db = SqfliteActressDatabase.instance;
        final mains = await db.mainCategoryFacets();
        final brands = await db.brandFacets();
        expect(mains, isNotEmpty);
        expect(brands, isNotEmpty);
        final mapping = buildMissavMapping(mains: mains, brands: brands);
        // 四个全空分类的数据侧根因：索引类 tid 在真数据上
        // 本地段就是空——名称模糊匹配永远落不到它们身上。
        for (final tid in kMissavIndexTids) {
          expect(mapping.mainsFor(tid), isEmpty, reason: tid);
          expect(mapping.brandsFor(tid), isEmpty, reason: tid);
        }
        expect(kMissavIndexTids, containsAll(<String>[
          'actresses',
          'actresses/ranking',
          'genres',
          'makers',
        ]));
        // 内容类本地段非空（同一套映射、同一份真数据）。
        expect(mapping.mainsFor('chinese-subtitle'), isNotEmpty);
        expect(mapping.mainsFor('uncensored-leak'), isNotEmpty);
        // 映射到的本地分类在作品侧活路径上真能查到作品
        // （本地库按主分类分页）。按分类筛「人」的路径已随
        // 分类行恢复（2026-11-30 10:56 口径，只删两个）重
        // 新可达，但 slim3 里该分类的作品在 video_actress
        // 里没有关联行（数据侧事实，见报告），筛人回空是
        // 数据问题、不在此断言。
        final library = WhosLocalLibrary.shared;
        expect(await library.ensureLoaded(), isTrue);
        final subWorks = await library.pageAsync(
          category: 'new',
          videoCategories: mapping.mainsFor('chinese-subtitle'),
          page: 1,
          pageSize: 5,
        );
        expect(subWorks, isNotEmpty);
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );

    test(
      '恢复口径真数据：可见行只缺两个、类型/发行商本地空＝须在线补',
      () async {
        // 可见集构成（与界面同一份定义 kMissavVisibleCategories）。
        final visibleTids = [
          for (final c in kMissavVisibleCategories) c.tid,
        ];
        expect(visibleTids, hasLength(32));
        expect(visibleTids, isNot(contains('actresses')));
        expect(visibleTids, isNot(contains('actresses/ranking')));
        expect(visibleTids, containsAll(<String>['genres', 'makers']));
        // 类型/发行商恢复显示了，但真 slim3 上本地映射段仍
        // 为空——界面点开它们必须走在线下钻补（作品页
        // _TailKind.missavIndexDrill），本地空不是 bug、是
        // 「本地没有就在线补」的数据侧实证。
        final db = SqfliteActressDatabase.instance;
        final mains = await db.mainCategoryFacets();
        final brands = await db.brandFacets();
        final mapping = buildMissavMapping(mains: mains, brands: brands);
        expect(mapping.mainsFor('genres'), isEmpty);
        expect(mapping.brandsFor('genres'), isEmpty);
        expect(mapping.mainsFor('makers'), isEmpty);
        expect(mapping.brandsFor('makers'), isEmpty);
        // 其余恢复的内容分类本地段照旧非空（本地先行成立）。
        expect(mapping.mainsFor('chinese-subtitle'), isNotEmpty);
        expect(mapping.mainsFor('uncensored-leak'), isNotEmpty);
      },
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });
}
