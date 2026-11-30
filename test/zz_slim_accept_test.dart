// 一次性真文件验收脚手架（跑完删除，数字记入改造报告）：
// A) slim3 .sql.gz 走火蚁导入器真导（dart:ffi 直连系统
//    libsqlite3 的执行器），计数对平 slim3 新账；
// B) 导入落成的瘦身工作库上驱动真读层（SqfliteActressDatabase
//    + FilmLibraryService + dbEntryForCode + HtmlNvkuService，
//    sqflite 后端同样走 FFI 真库），全链不缺列；
// C) 原完整库 .sql.gz 再真导一遍（零改动线回归），计数全平。
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_working_db.dart';
import 'package:moyi/actress/code_meta_section.dart';
import 'package:moyi/html_host/html_nvku.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

const _workRoot = '/home/hatch/workspace/huoyi_new/slim_app_adapt_20261129/work/accept';
const _slimSqlGz =
    '/home/hatch/workspace/xiuxian_slim_db_20261129/out/女优库-瘦身-20261129.sql.gz';
const _fullSqlGz =
    '/home/hatch/workspace/xiuxian_db_merge_magnet_20261128/out/女优库-磁力合并-20261128.sql.gz';

// ---------------------------------------------------------------------------
// libsqlite3 FFI 最小封装
// ---------------------------------------------------------------------------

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
  _Db(String filePath, {bool readOnly = false}) {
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

/// 导入器执行器（FFI 真库）。
class _FfiImportExecutor implements SqlImportExecutor {
  _FfiImportExecutor(String path) : _db = _Db(path);

  final _Db _db;

  @override
  Future<void> execute(String sql) async => _db.run(sql);

  @override
  Future<void> executeBatch(List<String> statements) async {
    _db.exec('BEGIN');
    try {
      for (final sql in statements) {
        _db.run(sql);
      }
      _db.exec('COMMIT');
    } catch (_) {
      _db.exec('ROLLBACK');
      rethrow;
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(String sql) async => _db.query(sql);

  @override
  Future<void> close() async => _db.closeDb();
}

/// sqflite 后端（buildDatabaseFactory 的 invokeMethod，FFI 真库）。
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
        return _workRoot;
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

int _vmHwmKb() {
  final text = File('/proc/self/status').readAsStringSync();
  for (final line in text.split('\n')) {
    if (line.startsWith('VmHWM:')) {
      return int.parse(line.replaceAll(RegExp(r'[^0-9]'), ''));
    }
  }
  return 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final workDir = Directory(_workRoot);
  late String workingDbPath;
  late _FfiBackend backend;

  setUpAll(() async {
    workDir.createSync(recursive: true);
    workingDbPath = path.join(_workRoot, actressWorkingDbFileName);
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getApplicationDocumentsDirectory') {
        return _workRoot;
      }
      return null;
    });
    backend = _FfiBackend();
    databaseFactory = buildDatabaseFactory(invokeMethod: backend.invoke);
  });

  tearDownAll(() async {
    await SqfliteActressDatabase.instance.close();
    databaseFactory = null;
  });

  test(
    'A. slim3 .sql.gz 真导：计数对平 slim3 新账',
    () async {
      final stale = File(workingDbPath);
      if (stale.existsSync()) stale.deleteSync();
      final importer = ActressSqlImporter(
        executorFactory: (tempPath) async => _FfiImportExecutor(tempPath),
      );
      final result = await importer.importFile(
        sqlPath: _slimSqlGz,
        dbPath: workingDbPath,
        closeDatabase: () async {},
        onProgress: (_) {},
      );
      expect(result.ok, isTrue, reason: result.error ?? '');
      expect(result.videos, 510653);
      expect(result.playUrls, 616330);
      expect(result.actresses, 32276);

      final probe = _Db(workingDbPath);
      try {
        expect(probe.scalarInt('SELECT COUNT(*) FROM video_actress'), 606408);
        expect(
          probe.scalarInt(
            "SELECT COUNT(DISTINCT vod_id) FROM video_play_urls "
            "WHERE play_url LIKE 'magnet:%'",
          ),
          94668,
        );
        final meta = probe.query(
          "SELECT value FROM schema_meta WHERE key = 'library_version'",
        );
        expect(meta.first['value'], '20261129slim3');
        final indexes = {
          for (final r in probe.query(
            "SELECT name FROM sqlite_master WHERE type = 'index'",
          ))
            r['name']?.toString() ?? '',
        };
        expect(indexes, contains('idx_moyi_act_name'));
        expect(indexes, isNot(contains('idx_moyi_v_pubdate')));
        expect(indexes, isNot(contains('idx_moyi_v_play_from')));
        expect(indexes, isNot(contains('idx_moyi_v_type_vod')));
      } finally {
        probe.closeDb();
      }
      // ignore: avoid_print
      print('A 峰值 RSS VmHWM: ${(_vmHwmKb() / 1024).toStringAsFixed(0)} MB');
    },
    timeout: const Timeout(Duration(minutes: 30)),
  );

  test(
    'B. 瘦身工作库读层全链不缺列',
    () async {
      final probe = _Db(workingDbPath);
      final distinctNames =
          probe.scalarInt('SELECT COUNT(DISTINCT name) FROM actresses');
      final maleNames = probe.scalarInt(
        'SELECT COUNT(*) FROM (SELECT name FROM actresses '
        "GROUP BY name HAVING SUM(CASE WHEN sex = 'male' THEN 1 ELSE 0 END) > 0)",
      );
      final categorized =
          probe.scalarInt("SELECT COUNT(*) FROM videos WHERE category <> ''");
      probe.closeDb();

      final db = SqfliteActressDatabase.instance;
      await db.close();
      expect(await db.countPersons(sex: ActressSexFilter.all, query: ''),
          distinctNames);
      expect(db.isVideoLibrary, isTrue);
      // slim3 的 actresses 有 sex 列（数据侧回填）：性别筛走
      // 原生列口径，男/女数与直查对平。
      expect(await db.countPersons(sex: ActressSexFilter.male, query: ''),
          maleNames);
      expect(
        await db.countPersons(sex: ActressSexFilter.female, query: ''),
        distinctNames - maleNames,
      );

      final persons = await db.listPersons(
        sex: ActressSexFilter.all,
        sort: ActressSort.worksDesc,
        query: '',
        offset: 0,
        limit: 10,
      );
      expect(persons, hasLength(10));
      final first = persons.first;
      expect(first.worksCount, greaterThan(0));
      final byId = await db.personById(first.localId);
      expect(byId, isNotNull);
      expect(byId!.displayName, first.displayName);
      final works = await db.worksForPerson(
        first.localId,
        offset: 0,
        limit: 5,
      );
      expect(works, isNotEmpty);
      expect(
        await db.countWorks(first.localId),
        first.worksCount,
      );
      final personCats = await db.workCategories(first.localId);
      expect(personCats, isNotEmpty);

      final facets = await db.mainCategoryFacets();
      // facets 与原格式同口径：空分类也成一组（母库同样有
      // 18,676 部空主分类），总和是全部作品数；dbCategories
      // 则过滤空分类（两侧同口径）。
      expect(facets.fold<int>(0, (sum, f) => sum + f.count), 510653);
      final cats = await db.dbCategories();
      expect(cats.fold<int>(0, (sum, c) => sum + c.$2), categorized);
      final tags = await db.dbTags();
      expect(tags.length, greaterThan(100));
      final keys = await db.distinctWorkKeysForName(first.displayName);
      expect(keys, isNotEmpty);
      expect(keys.every((k) => k.contains('|')), isTrue);

      // 影视库服务全链。
      final svc = FilmLibraryService(database: db);
      final opened = await svc.open();
      expect(opened.error, isNull, reason: opened.error ?? '');
      expect(opened.strict, isTrue);
      expect(opened.total, 510653);
      final filmCats = await svc.categories();
      expect(
        filmCats.fold<int>(0, (sum, c) => sum + c.$2),
        categorized,
      );
      expect(await svc.sites(), isNotEmpty);
      expect(await svc.countFilms(), 510653);
      final films = await svc.listFilms(offset: 0, limit: 5);
      expect(films, hasLength(5));
      expect(
        films.where((f) => f.playUrl.startsWith('http')).length,
        greaterThanOrEqualTo(3),
      );
      final libFilms = await svc.listLibraryFilms(offset: 0, limit: 5);
      expect(libFilms, hasLength(5));
      final byCode = await svc.entriesForCode('003T28-262');
      expect(byCode, isNotEmpty);
      final lines = await svc.playUrlsFor('003t28-262');
      expect(lines, isNotEmpty);
      await svc.close();

      // 片库详情本地反查（列感知）：瘦身库上靠封面即可回条目。
      final meta = await dbEntryForCode('003T28-262');
      expect(meta, isNotNull);
      expect(meta!.cover, isNotEmpty);

      // HTML 宿主通道在瘦身工作库上全 op 可用。
      final nvku = HtmlNvkuService(
        opener: () async {
          final raw = await openDatabase(
            workingDbPath,
            readOnly: true,
            singleInstance: false,
          );
          return (sql, [args]) => raw.rawQuery(sql, args);
        },
      );
      final list = await nvku.handle({'op': 'list', 'kind': 'latest'});
      expect(list['ok'], isTrue, reason: '${list['error']}');
      expect((list['items'] as List), isNotEmpty);
      final nvkuTags = await nvku.handle({'op': 'tags'});
      expect(nvkuTags['ok'], isTrue, reason: '${nvkuTags['error']}');
      final detail = await nvku.handle({
        'op': 'detail',
        'vodId': '003t28-262',
      });
      expect(detail['ok'], isTrue, reason: '${detail['error']}');
    },
    timeout: const Timeout(Duration(minutes: 15)),
  );

  test(
    'C. 原完整库 .sql.gz 真导回归：计数全平',
    () async {
      final fullPath = path.join(_workRoot, '完整库验收.db');
      final stale = File(fullPath);
      if (stale.existsSync()) stale.deleteSync();
      try {
        final importer = ActressSqlImporter(
          executorFactory: (tempPath) async => _FfiImportExecutor(tempPath),
        );
        final result = await importer.importFile(
          sqlPath: _fullSqlGz,
          dbPath: fullPath,
          closeDatabase: () async {},
          onProgress: (_) {},
        );
        // ignore: avoid_print
        print(
          'C 结果 ok=${result.ok} error=${result.error} '
          'videos=${result.videos} playUrls=${result.playUrls} '
          'actresses=${result.actresses} skipped=${result.skipped} '
          'skippedStatements=${result.skippedStatements} '
          'sample=${result.skippedStatementSample} '
          'warnings=${result.warnings}',
        );
        expect(result.ok, isTrue, reason: result.error ?? '');
        expect(result.videos, 513768);
        expect(result.playUrls, 619930);
        expect(result.actresses, 32276);
        final probe = _Db(fullPath);
        try {
          expect(
            probe.scalarInt('SELECT COUNT(*) FROM video_actress'),
            609537,
          );
          expect(
            probe.scalarInt(
              "SELECT COUNT(DISTINCT vod_id) FROM video_play_urls "
              "WHERE play_url LIKE 'magnet:%'",
            ),
            94699,
          );
        } finally {
          probe.closeDb();
        }
        // ignore: avoid_print
        print('C 峰值 RSS VmHWM: ${(_vmHwmKb() / 1024).toStringAsFixed(0)} MB');
      } finally {
        if (stale.existsSync()) stale.deleteSync();
      }
    },
    timeout: const Timeout(Duration(minutes: 40)),
  );
}
