// 本地 .db 兜底 + 分类动态显示 + 首页分类行融合（2026-11-29
// 用户令一组）：
// 1. 首页分类行组装（nvkuMergedCategoryRow 纯函数）：库内
//    动态分类在前、同名（有码/无码）融合在库内位置、复合
//    名被融合项收走、厂牌随后、123AV 独有按 123 原序接后；
// 2. 名单分类行动态生成：库里有什么主分类就摆什么，换一
//    份分类不同的库、行跟着变（不再是写死的九项）；
// 3. mainCategoryFacets 按当前库现算（内存库口径）；
// 4. .sql 导入失败 → 控制器回调 onImportFailed（页面据此
//    重开数据库落本地兜底）；成功/取消不调。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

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

Future<LocalStore> _makeStore() async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore(await SharedPreferences.getInstance());
  addTearDown(store.dispose);
  return store;
}

/// 种人：带指定标签 + 若干作品（内存库模式下分类行按人
/// 标签聚合，与该模式的 tag 筛选同维）。
Future<void> _seedPersonWithTags(
  MemoryActressDatabase db, {
  required String name,
  required List<String> tags,
  int works = 2,
}) async {
  final person = (await db.upsertRosterPerson(
    RosterPerson(
      source: ActressRosterSourceId.chaoliu,
      sourceId: 'seed-$name',
      name: name,
      sex: 'female',
      aliases: const [],
      tags: tags,
    ),
  ))!;
  await db.upsertWorks(person.localId, [
    for (var i = 0; i < works; i++)
      RosterFilm(code: 'SEED-$name-$i', date: '2024-01-01'),
  ]);
}

void main() {
  group('首页分类行融合（nvkuMergedCategoryRow）', () {
    test('库内动态在前、同名融合在库内位置、123 独有接后', () {
      final row = nvkuMergedCategoryRow(
        mains: const [
          CatalogCategory('main:有码', '有码 · 253090'),
          CatalogCategory('main:无码', '无码 · 87625'),
          CatalogCategory('main:国产原创', '国产原创 · 57180'),
          CatalogCategory('main:日本有码', '日本有码 · 646'),
          CatalogCategory('main:4K', '4K · 24456'),
        ],
        locals: const [
          CatalogCategory('new', '最新作品'),
          CatalogCategory('brand:fc2', '厂牌 · FC2'),
        ],
      );
      expect(
        row.map((c) => c.id).toList(),
        [
          'censored', // 有码：同名融合，库内第一位
          'uncensored', // 无码：同名融合，库内第二位
          'main:国产原创', // 库独有
          'main:4K', // 库独有（日本有码已被融合项收走）
          'brand:fc2', // 厂牌（库内动态）
          'new',
          'recent',
          'rank',
          'all',
          'uncensored-leaked',
          'av123-jable',
          'av123-missav',
          'av123-supjav',
        ],
      );
      expect(row[0].name, '有码');
      expect(row[1].name, '无码');
    });

    test('库里没有有码/无码主分类：融合项仍摆在主分类后', () {
      final row = nvkuMergedCategoryRow(
        mains: const [CatalogCategory('main:国产', '国产 · 10')],
        locals: const [],
      );
      expect(
        row.map((c) => c.id).toList(),
        [
          'main:国产',
          'censored',
          'uncensored',
          'new',
          'recent',
          'rank',
          'all',
          'uncensored-leaked',
          'av123-jable',
          'av123-missav',
          'av123-supjav',
        ],
      );
    });
  });

  group('mainCategoryFacets（按当前库现算）', () {
    test('名册模式按人标签聚合、数量倒序', () async {
      final db = MemoryActressDatabase();
      await _seedPersonWithTags(db, name: '甲', tags: ['国产', '4K']);
      await _seedPersonWithTags(db, name: '乙', tags: ['国产']);
      await _seedPersonWithTags(db, name: '丙', tags: ['国产', '动漫']);
      await _seedPersonWithTags(db, name: '丁', tags: ['动漫']);
      final facets = await db.mainCategoryFacets();
      expect(facets.map((f) => (f.name, f.count)).toList(), [
        ('国产', 3),
        ('动漫', 2),
        ('4K', 1),
      ]);
    });
  });

  group('名单分类行动态生成', () {
    setUp(() async {
      await ActressMytvBind.instance.ensureBound();
      await WhosLocalLibrary.shared.ensureLoaded();
    });

    testWidgets('库里只有国产/4K：行里就只有这两项 + 全部', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await _seedPersonWithTags(db, name: '本地甲', tags: ['国产', '4K']);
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
        () => find.text('国产').evaluate().isNotEmpty,
      );
      expect(find.text('三册全部'), findsOneWidget);
      expect(find.text('国产'), findsOneWidget);
      expect(find.text('4K'), findsOneWidget);
      // 写死九项里的其它分类不在（库里没有就不摆）。
      expect(find.text('有码'), findsNothing);
      expect(find.text('欧美'), findsNothing);
      expect(find.text('动漫'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('换一份库（有码/动漫）：分类行随之变化', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await _seedPersonWithTags(db, name: '本地乙', tags: ['有码', '动漫']);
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
        () => find.text('动漫').evaluate().isNotEmpty,
      );
      expect(find.text('有码'), findsOneWidget);
      expect(find.text('动漫'), findsOneWidget);
      expect(find.text('国产'), findsNothing);
      expect(find.text('4K'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('导入失败落兜底（控制器回调）', () {
    test('导入失败调 onImportFailed、成功不调', () async {
      var failedCalls = 0;
      final controller = ActressDbTaskController();
      controller.importerFactory = () => _StubImporter();
      final failResult = await controller.startSqlImport(
        sqlPath: '/nonexistent/bad.sql',
        dbPath: '/nonexistent/work.db',
        closeDatabase: () async {},
        onImportFailed: () async {
          failedCalls++;
        },
      );
      expect(failResult?.ok, isFalse);
      expect(failedCalls, 1);

      _StubImporter.nextOk = true;
      final okResult = await controller.startSqlImport(
        sqlPath: '/nonexistent/good.sql',
        dbPath: '/nonexistent/work.db',
        closeDatabase: () async {},
        onImportFailed: () async {
          failedCalls++;
        },
      );
      expect(okResult?.ok, isTrue);
      expect(failedCalls, 1);
    });
  });
}

/// 导入器替身：按 nextOk 回成功/失败结果，不碰真文件。
class _StubImporter extends ActressSqlImporter {
  static var nextOk = false;

  @override
  Future<ActressSqlImportResult> importFile({
    required String sqlPath,
    required String dbPath,
    required Future<void> Function() closeDatabase,
    required void Function(ActressSqlImportProgress progress) onProgress,
    bool Function()? isCancelled,
  }) async {
    if (nextOk) {
      return const ActressSqlImportResult(
        ok: true,
        videos: 1,
        actresses: 1,
        playUrls: 1,
      );
    }
    return const ActressSqlImportResult(ok: false, error: '文件损坏');
  }
}
