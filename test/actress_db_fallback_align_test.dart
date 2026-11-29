// 女优库只认导入版＋挂载库接住外置 .db（2026-11-29 晚定
// 版收口）验收：
// 1. 绑定阶梯只读路（挂载扫描复用）：写探针没过（未绑定）
//    时，probeDbDirForRead 仍能探到 MYTV/db；探不到且缺权
//    限时带 needsPermission。
// 2. 没导入＋MYTV/db 旁置合法 .db：女优库不开——重读报
//    「还没有导入数据库」、取数抛 ActressNoExternalDb-
//    Exception，绝不把旁置 .db 绑成女优库全功能直读。
// 3. 名单页未导入呈现：只有原单行细条，没有「被权限挡住」
//    的兜底被挡条（该呈现随兜底直读一并收口）。
// 4. 数据库管理页未导入空态：单态文案＋挂载库指路与挂载
//    区在位（外置 .db 改走挂载库简易浏览）。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_db_info.dart';
import 'package:moyi/actress/actress_db_manage_page.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';
import 'package:moyi/actress/actress_working_db.dart';
import 'package:moyi/actress/mounted_library.dart';
import 'package:moyi/local_store.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
// ignore: implementation_imports
import 'package:sqflite_common/src/mixin/factory.dart'
    show buildDatabaseFactory;

import 'fixtures.dart';

/// 假 sqflite 后端（与 database_closed 回归测同款）：结构探针
/// 问什么表都答视频库三件套，schema_meta 问 format 答合并库
/// 标记；真文件只作目录扫描的占位（大小 > 0 即可）。装它
/// 是为了让「万一又偷偷开旁置库」能开成功、被断言抓现行。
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

/// 名单页替身库：重读恒报「还没有导入数据库」。
class _NoDbFakeDatabase extends MemoryActressDatabase {
  @override
  Future<({bool reloaded, String? error})> reloadIfChanged({
    bool force = false,
  }) async => (
    reloaded: false,
    error: '还没有导入数据库：请在设置里导入 .sql 数据库',
  );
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
  TestWidgetsFlutterBinding.ensureInitialized();

  group('绑定只读探查（挂载扫描复用的阶梯只读路）', () {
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

  group('没导入时旁置 .db 不冒充女优库（定版收口）', () {
    late Directory temp;
    late Directory docs;
    late Directory ext;

    setUp(() async {
      temp = Directory.systemTemp.createTempSync();
      addTearDown(() => temp.deleteSync(recursive: true));
      docs = Directory('${temp.path}/docs')..createSync();
      ext = Directory('${temp.path}/ext')..createSync();
      // 工作库目录（documents）空着＝没导入；旁置合法 .db
      // 放在 MYTV/db 里（旧兜底正是挑它）。
      final dbDir = Directory('${ext.path}/MYTV/db')
        ..createSync(recursive: true);
      File('${dbDir.path}/女优库.db').writeAsStringSync('fake-db-bytes');
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, (call) async {
        switch (call.method) {
          case 'getApplicationDocumentsDirectory':
            return docs.path;
          case 'getExternalStorageDirectory':
            return '${ext.path}/Android/data/com.seku.huoyi/files';
          case 'getTemporaryDirectory':
            return docs.path;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProvider, null);
      });
      databaseFactory = buildDatabaseFactory(
        invokeMethod: _FakeBackend().invoke,
      );
      await SqfliteActressDatabase.instance.close();
    });

    tearDown(() async {
      await SqfliteActressDatabase.instance.close();
      databaseFactory = null;
    });

    test('工作库路径落在空目录（没导入）', () async {
      final working = await actressWorkingDbPath();
      expect(working, path.join(docs.path, actressWorkingDbFileName));
      expect(File(working).existsSync(), isFalse);
    });

    test('重读报「还没有导入数据库」、不绑旁置库', () async {
      final reload = await SqfliteActressDatabase.instance.reloadIfChanged(
        force: true,
      );
      expect(reload.error, isNotNull);
      expect(reload.error, contains('还没有导入数据库'));
    });

    test('取数不出数：分类口回空（旁置库的分类一条不漏进来）', () async {
      // mainCategoryFacets 是界面口：没库时回空列表是它的既有
      // 口径；收口前这里会经兜底回出旁置库的分类，回空即证明
      // 没绑。底层打开路径的抛错由上一条 reload 断言钉住。
      final facets = await SqfliteActressDatabase.instance
          .mainCategoryFacets();
      expect(facets, isEmpty);
    });
  });

  group('名单页未导入呈现', () {
    testWidgets('只有原单行细条、没有兜底被挡条', (tester) async {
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
    testWidgets('单态空态＋挂载库指路与挂载区', (tester) async {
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
            mountScanLoader: () async => const MountedScanResult(
              candidates: [],
              needsPermission: false,
              dirPath: '',
            ),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.textContaining('还没有导入数据库').evaluate().isNotEmpty,
      );
      expect(find.textContaining('还没有导入数据库'), findsOneWidget);
      expect(find.textContaining('「挂载库」里挂载'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('actress-db-manage-mount-section')),
        findsOneWidget,
      );
      expect(find.textContaining('自动只读使用它'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
