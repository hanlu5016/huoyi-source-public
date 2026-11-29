import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_magnet_library.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_working_db.dart';
import 'package:moyi/actress/code_meta_section.dart';
import 'package:sqflite/sqflite.dart';
// buildDatabaseFactory 是 sqflite_common 给单测预留的构建点（官方
// 注释即“enable running without flutter plugins (unit test)”）：
// 用它能拿到 sqflite 真实的注册表/单例语义与真实 Database 对象，
// 只需自备一个后端 invokeMethod。本机没有 ffi 真库时，这是唯一
// 能让“同路径默认打开拿到共享对象、关它即关共享连接”这条机制
// 在测试里成立的办法。
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

// database_closed 回归（2026-11-28 真机 +2）：演员页切有码/无码、
// 女优库名单刷新时弹「DatabaseException(database_closed 10)」。
//
// 根因类：工作库路径上几处“瞬时打开者”用 sqflite 默认
// singleInstance 打开——同路径已开着时拿到的就是单例共享的同一
// 个 Database 对象，用完在 finally 里 close() 等于把共享主连接
// 关了；页面在途查询撞上已关句柄、后续刷新再撞，就报
// database_closed。后端按原生口径复刻：开着的 id 才能查，关掉
// 的 id 再查直接抛 database_closed。

class _FakeBackend {
  final Set<int> _openIds = {};
  int _nextId = 0;

  /// 后端事件序列：open@<id> / close@<id>，按发生顺序。
  final List<String> events = [];

  List<Map<String, Object?>> _respond(String sql) {
    final upper = sql.trim().toUpperCase();
    if (upper.startsWith('PRAGMA TABLE_INFO')) {
      return [
        {'name': 'cate_id'},
        {'name': 'name'},
        {'name': 'avatar'},
        {'name': 'sex'},
      ];
    }
    if (upper.startsWith('SELECT COUNT')) {
      return [
        {'c': 0, 'COUNT(*)': 0},
      ];
    }
    if (upper.contains('SQLITE_MASTER')) {
      return [
        {'name': 'actresses'},
        {'name': 'videos'},
        {'name': 'video_actress'},
        {'name': 'video_category'},
      ];
    }
    return const [];
  }

  void _ensureOpen(Object? id) {
    if (id is! int || !_openIds.contains(id)) {
      throw StateError('database_closed $id');
    }
  }

  Future<dynamic> invoke(String method, [Object? arguments]) async {
    final args = (arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (method) {
      case 'openDatabase':
        final id = ++_nextId;
        _openIds.add(id);
        events.add('open@$id');
        return id;
      case 'closeDatabase':
        final id = args['id'];
        if (id is int) {
          _openIds.remove(id);
          events.add('close@$id');
        }
        return null;
      case 'query':
        _ensureOpen(args['id']);
        return _respond((args['sql'] as String?) ?? '');
      case 'execute':
        _ensureOpen(args['id']);
        return null;
      case 'insert':
        _ensureOpen(args['id']);
        return 1;
      case 'update':
      case 'delete':
        _ensureOpen(args['id']);
        return 0;
      case 'getDatabasesPath':
        return Directory.systemTemp.path;
      case 'databaseExists':
        return true;
      case 'deleteDatabase':
        return null;
      case 'batch':
        return const [];
      default:
        return null;
    }
  }
}

void main() {
  late _FakeBackend backend;
  late String workingPath;
  late File workingFile;

  setUp(() async {
    backend = _FakeBackend();
    databaseFactory = buildDatabaseFactory(invokeMethod: backend.invoke);
    workingPath = await actressWorkingDbPath();
    workingFile = File(workingPath);
    workingFile.writeAsStringSync('fake-working-db');
  });

  tearDown(() async {
    await SqfliteActressDatabase.instance.close();
    databaseFactory = null;
    if (workingFile.existsSync()) workingFile.deleteSync();
  });

  test('磁力补登记的瞬时开库关库不许关掉共享主连接', () async {
    // 主连接：与单例同款的默认打开（页面查询都走它）。
    final shared = await openDatabase(workingPath, readOnly: true);
    // 补登记/并库那条路：openPath 拿一个 store、用完 close。
    final store = await SqfliteMagnetLibraryStore.openPath(workingPath);
    await store.close();
    expect(
      shared.isOpen,
      isTrue,
      reason: '瞬时打开者 close 后共享主连接被关，就是 database_closed 的根',
    );
    // 关后查询必须还能走通（真机上这里抛 database_closed）。
    await shared.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
  });

  test('按番号查库（演员/作品反查）不许关掉共享主连接', () async {
    final shared = await openDatabase(workingPath, readOnly: true);
    await dbCastForCode('SSIS-001');
    expect(shared.isOpen, isTrue, reason: 'dbCastForCode 关掉了共享主连接');
    await dbEntryForCode('SSIS-001');
    expect(shared.isOpen, isTrue, reason: 'dbEntryForCode 关掉了共享主连接');
    await shared.rawQuery("SELECT name FROM sqlite_master WHERE type='table'");
  });

  test('单例开库探针与强制重载不许提前关在用连接，重载后切分类连环查', () async {
    final db = SqfliteActressDatabase.instance;
    await db.close();
    backend.events.clear();

    // 进页首查：触发开库（探针 + 主连接）。
    final total = await db.countPersons(sex: ActressSexFilter.all, query: '');
    expect(total, 0);
    // 此刻后端还开着的最后一个 id 就是单例的在用连接。
    final liveId = backend.events
        .lastWhere((e) => e.startsWith('open@'))
        .substring('open@'.length);

    // 强制重载（名单页手动重读同路）：探针不许把在用连接提前关
    // 掉——在用连接只能由换库收尾在候选连接打开之后关。
    final reload = await db.reloadIfChanged(force: true);
    expect(reload.error, isNull);
    expect(reload.reloaded, isTrue);
    final candidateOpenAt = backend.events.lastIndexWhere(
      (e) => e.startsWith('open@'),
    );
    final liveCloseAt = backend.events.indexOf('close@$liveId');
    expect(liveCloseAt, isNonNegative, reason: '换库收尾应当关掉旧连接');
    expect(
      liveCloseAt,
      greaterThan(candidateOpenAt),
      reason: '在用连接在候选连接打开之前就被关了（探针误关共享句柄）',
    );

    // 切页签连环查（全部/有码/无码/标签等价路径）必须全通。
    await db.countPersons(sex: ActressSexFilter.female, query: '');
    await db.countPersons(sex: ActressSexFilter.male, query: '');
    expect(await db.countWorks(1, category: '有码'), 0);
    expect(await db.countWorks(1, category: '无码'), 0);
    expect(await db.countWorks(1, videoTag: '某标签'), 0);
    await db.worksForPerson(1, offset: 0, limit: 20, category: '有码');
    await db.worksForPerson(1, offset: 0, limit: 20, category: '无码');
    await db.listPersons(
      sex: ActressSexFilter.all,
      sort: ActressSort.worksDesc,
      query: '',
      offset: 0,
      limit: 20,
    );
  });

  test('导入换库的所有者关库后，下次查询自愈重开', () async {
    final db = SqfliteActressDatabase.instance;
    await db.close();
    await db.countPersons(sex: ActressSexFilter.all, query: '');
    // 模拟导入流程：所有者先关主库（换文件），页面随后查询。
    await db.close();
    final total = await db.countPersons(sex: ActressSexFilter.all, query: '');
    expect(total, 0);
    await db.worksForPerson(1, offset: 0, limit: 20);
  });
}
