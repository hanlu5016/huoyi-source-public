// 本地 .db 挂载兜底对齐凡人（2026-11-29 用户令「本地数据库
// db 挂载兜底也没有，看看凡人修仙那边怎么做的」）验收：
// 1. 绑定阶梯只读路：写探针没过（未绑定）时，probeDbDirForRead
//    仍能探到 MYTV/db；探不到且缺权限时带 needsPermission。
// 2. 兜底扫描不再被「未绑定」一票否决：未绑定＋只读可达＋有
//    合格 .db → 挑出候选；未绑定＋探不到＋缺权限 → 回 null 且
//    openFallbackBlockedNote 给出中文引导；非权限原因回 null
//    时引导为空（不许乱报缺权限）。
// 3. 已绑定原路不坏：绑定成功照样挑出候选。
// 4. 名单页：被权限挡住时出「被挡条」（引导＋去授权＋重新
//    检测），普通未导入仍是原单行细条。
// 5. 数据库管理页：未导入空态补 .db 外置路指路（MYTV/db），
//    不再只字不提 .db。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_db_info.dart';
import 'package:moyi/actress/actress_db_manage_page.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';
import 'package:moyi/local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

import 'fixtures.dart';

/// 假 sqflite 后端（与 database_closed 回归测同款）：结构探针
/// 问什么表都答视频库三件套，schema_meta 问 format 答合并库
/// 标记；真文件只作目录扫描的占位（大小 > 0 即可）。
class _FakeBackend {
  final Set<int> _openIds = {};
  var _nextId = 0;

  List<Map<String, Object?>> _respond(String sql) {
    final upper = sql.trim().toUpperCase();
    if (upper.contains('SQLITE_MASTER')) {
      return [
        {'name': 'actresses'},
        {'name': 'videos'},
        {'name': 'video_actress'},
        {'name': 'video_category'},
        {'name': 'schema_meta'},
      ];
    }
    if (upper.contains('SCHEMA_META')) {
      return [
        {'value': 'actress_library'},
      ];
    }
    if (upper.startsWith('PRAGMA')) {
      return [
        {'name': 'cate_id'},
      ];
    }
    return const [];
  }

  Future<dynamic> invoke(String method, [Object? arguments]) async {
    final args = (arguments as Map?)?.cast<String, Object?>() ?? const {};
    switch (method) {
      case 'openDatabase':
        final id = ++_nextId;
        _openIds.add(id);
        return id;
      case 'closeDatabase':
        final id = args['id'];
        if (id is int) _openIds.remove(id);
        return null;
      case 'query':
        return _respond((args['sql'] as String?) ?? '');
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

/// 写探针恒失败的绑定：模拟「写不进去」——权限给了没有由
/// [granted] 决定（false = 没给所有文件访问权限）。
ActressMytvBind _unboundBind({
  required Directory ext,
  required Directory docs,
  required bool granted,
}) {
  return ActressMytvBind(
    externalRoot: () async => ext,
    hasAllFilesAccess: () async => granted,
    documentsDir: () async => docs,
    writeProbe: (_, _) async => false,
  );
}

/// 名单页替身库：重读恒报「还没有导入数据库」，被挡引导可调。
class _NoDbFakeDatabase extends MemoryActressDatabase {
  String? blockedNote;

  @override
  Future<({bool reloaded, String? error})> reloadIfChanged({
    bool force = false,
  }) async => (
    reloaded: false,
    error: '还没有导入数据库：请在设置里导入 .sql 数据库',
  );

  @override
  String? get openFallbackBlockedNote => blockedNote;
}

Future<LocalStore> _makeStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

Future<void> _settleUntil(
  WidgetTester tester,
  bool Function() until, {
  int rounds = 40,
}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 50));
    if (until()) return;
  }
}

void main() {
  group('绑定只读探查（阶梯只读路）', () {
    late Directory temp;
    late Directory docs;
    late Directory ext;

    setUp(() {
      temp = Directory.systemTemp.createTempSync();
      addTearDown(() => temp.deleteSync(recursive: true));
      docs = Directory('${temp.path}/docs')..createSync();
      ext = Directory('${temp.path}/ext')..createSync();
    });

    test('写不进去但 MYTV/db 在：探得到目录、带缺权限标记', () async {
      Directory('${ext.path}/MYTV/db').createSync(recursive: true);
      final bind = _unboundBind(ext: ext, docs: docs, granted: false);
      final result = await bind.ensureBound();
      expect(result.bound, isFalse);
      expect(result.needsPermission, isTrue);
      final probe = await bind.probeDbDirForRead();
      expect(probe.dbDir?.path, '${ext.path}/MYTV/db');
      expect(probe.needsPermission, isTrue);
    });

    test('写不进去且 MYTV/db 不在：目录为空、仍带缺权限标记', () async {
      final bind = _unboundBind(ext: ext, docs: docs, granted: false);
      final probe = await bind.probeDbDirForRead();
      expect(probe.dbDir, isNull);
      expect(probe.needsPermission, isTrue);
    });

    test('绑定成功：探查直接回绑定目录、不带缺权限', () async {
      final bind = ActressMytvBind(
        externalRoot: () async => ext,
        hasAllFilesAccess: () async => true,
        documentsDir: () async => docs,
      );
      final probe = await bind.probeDbDirForRead();
      expect(probe.dbDir?.path, '${ext.path}/MYTV/db');
      expect(probe.needsPermission, isFalse);
    });
  });

  group('兜底扫描（未绑定不再一票否决）', () {
    late Directory temp;
    late Directory docs;
    late Directory ext;
    late _FakeBackend backend;

    setUp(() {
      temp = Directory.systemTemp.createTempSync();
      addTearDown(() => temp.deleteSync(recursive: true));
      docs = Directory('${temp.path}/docs')..createSync();
      ext = Directory('${temp.path}/ext')..createSync();
      backend = _FakeBackend();
      databaseFactory = buildDatabaseFactory(invokeMethod: backend.invoke);
    });

    tearDown(() async {
      SqfliteActressDatabase.instance.mytvBindProvider =
          () => ActressMytvBind.instance;
      await SqfliteActressDatabase.instance.close();
      databaseFactory = null;
    });

    test('未绑定＋只读可达＋有合格 .db：挑出候选、不报被挡', () async {
      final dbDir = Directory('${ext.path}/MYTV/db')
        ..createSync(recursive: true);
      File('${dbDir.path}/女优库.db').writeAsStringSync('fake-db-bytes');
      SqfliteActressDatabase.instance.mytvBindProvider = () =>
          _unboundBind(ext: ext, docs: docs, granted: false);
      final picked = await SqfliteActressDatabase.instance
          .localFallbackDbPath();
      expect(picked, '${dbDir.path}/女优库.db');
      expect(
        SqfliteActressDatabase.instance.openFallbackBlockedNote,
        isNull,
      );
    });

    test('未绑定＋探不到目录＋缺权限：回空且给出中文引导', () async {
      SqfliteActressDatabase.instance.mytvBindProvider = () =>
          _unboundBind(ext: ext, docs: docs, granted: false);
      final picked = await SqfliteActressDatabase.instance
          .localFallbackDbPath();
      expect(picked, isNull);
      final note = SqfliteActressDatabase.instance.openFallbackBlockedNote;
      expect(note, isNotNull);
      expect(note, contains('所有文件访问权限'));
      expect(note, contains('重新检测'));
    });

    test('未绑定＋探不到目录＋非权限原因：回空、不乱报缺权限', () async {
      SqfliteActressDatabase.instance.mytvBindProvider = () =>
          _unboundBind(ext: ext, docs: docs, granted: true);
      final picked = await SqfliteActressDatabase.instance
          .localFallbackDbPath();
      expect(picked, isNull);
      expect(
        SqfliteActressDatabase.instance.openFallbackBlockedNote,
        isNull,
      );
    });

    test('已绑定＋有合格 .db：原路照样挑出候选', () async {
      final bind = ActressMytvBind(
        externalRoot: () async => ext,
        hasAllFilesAccess: () async => true,
        documentsDir: () async => docs,
      );
      await bind.ensureBound();
      File('${ext.path}/MYTV/db/女优库.db').writeAsStringSync('fake-db');
      SqfliteActressDatabase.instance.mytvBindProvider = () => bind;
      final picked = await SqfliteActressDatabase.instance
          .localFallbackDbPath();
      expect(picked, '${ext.path}/MYTV/db/女优库.db');
    });
  });

  group('名单页未导入呈现（状态矩阵）', () {
    testWidgets('被权限挡住：出被挡条（引导＋去授权＋重新检测）', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = _NoDbFakeDatabase()
        ..blockedNote = 'MYTV/db 里的 .db 数据库要先给「所有文件访问权限」才能读到（测试）';
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find
            .byKey(const ValueKey('actress-list-fallback-blocked-strip'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('actress-list-fallback-blocked-strip')),
        findsOneWidget,
      );
      expect(find.textContaining('所有文件访问权限'), findsWidgets);
      expect(
        find.byKey(const ValueKey('actress-list-fallback-grant')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('actress-list-fallback-recheck')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('actress-list-no-db-strip')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('普通未导入（没被挡）：仍是原单行细条', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = _NoDbFakeDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find
            .byKey(const ValueKey('actress-list-no-db-strip'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('actress-list-no-db-strip')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('actress-list-fallback-blocked-strip')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('数据库管理页未导入呈现', () {
    testWidgets('空态补 .db 外置路指路（MYTV/db）', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = ActressDbTaskController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ActressDbManagePage(
            dbPath: '/nonexistent/work.db',
            closeDatabase: () async {},
            reloadDatabase: () async {},
            controller: controller,
            infoLoader: (_) async => const ActressDbInfo(exists: false),
            metaLoader: () async => null,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.textContaining('MYTV/db 文件夹').evaluate().isNotEmpty,
      );
      expect(find.textContaining('还没有导入数据库'), findsOneWidget);
      expect(find.textContaining('MYTV/db 文件夹'), findsOneWidget);
      expect(find.textContaining('自动只读使用它'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
