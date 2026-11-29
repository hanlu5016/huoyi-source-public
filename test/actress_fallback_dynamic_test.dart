// 本地 .db 兜底 + 分类动态显示（2026-11-29 用户令一组；
// 分类口径于当日下午被 MissAV 定版取代）：
// 1. 首页/名单分类行只出 MissAV 框架：库分类经名称模糊
//    映射归进框架、不单独成行（映射组装见
//    actress_missav_categories_test 的纯函数组）；
// 2. 名单分类筛选走映射：点 MissAV 分类按映射到的库主
//    分类名集合筛人；
// 3. mainCategoryFacets 按当前库现算（内存库口径）；
// 4. .sql 导入失败 → 控制器回调 onImportFailed（页面据此
//    重开数据库刷新状态；2026-11-29 定版后不再落外置兜底，
//    失败就停在未导入空态＋失败原因）；成功/取消不调。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/missav_categories.dart';
import 'package:moyi/actress/actress_sql_import.dart';
import 'package:moyi/actress/actress_sql_import_controller.dart';
import 'package:moyi/local_store.dart';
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
  String workCategory = '',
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
      RosterFilm(
        code: 'SEED-$name-$i',
        date: '2024-01-01',
        category: workCategory,
      ),
  ]);
}

void main() {
  group('名单映射（库主分类 → MissAV 框架）', () {
    test('无码归无码流出、高清中字字幕归中文字幕、国产不硬塞', () {
      final mapping = buildMissavMapping(
        mains: const [
          (name: '无码', count: 87625),
          (name: '国产原创', count: 57180),
          (name: '高清中字字幕', count: 4539),
        ],
      );
      expect(mapping.mainsFor('uncensored-leak'), ['无码']);
      expect(mapping.mainsFor('chinese-subtitle'), ['高清中字字幕']);
      expect(mapping.unmatchedMains.map((r) => r.name), ['国产原创']);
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

  group('名单分类行（MissAV 框架）', () {
    setUp(() async {
      await ActressMytvBind.instance.ensureBound();
      await WhosLocalLibrary.shared.ensureLoaded();
    });

    testWidgets('分类行只出 MissAV 框架：库分类（国产/4K）不单独成行', (tester) async {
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
        () => find.text('本地甲').evaluate().isNotEmpty,
      );
      expect(find.text('三册全部'), findsOneWidget);
      // 框架分类在（横向滚动行里全部子项都建得出）。
      expect(find.text('无码流出'), findsOneWidget);
      expect(find.text('中文字幕'), findsOneWidget);
      // 库自有分类不单独成行（2026-11-29 下午定版）。
      expect(find.text('国产'), findsNothing);
      expect(find.text('4K'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('点无码流出按映射筛人：只剩名下有无码作品的人', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await _seedPersonWithTags(
        db,
        name: '无码姐',
        tags: ['无码'],
        workCategory: '无码',
      );
      await _seedPersonWithTags(
        db,
        name: '国产姐',
        tags: ['国产'],
        workCategory: '国产',
      );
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
        () => find.text('国产姐').evaluate().isNotEmpty,
      );
      // 库主分类「无码」经模糊映射归进 MissAV「无码流出」：
      // 点它按映射集合筛人，国产姐（未映射到该类）消失。
      await tester.tap(find.text('无码流出'));
      await _settleUntil(
        tester,
        () => find.text('国产姐').evaluate().isEmpty,
      );
      expect(find.text('无码姐'), findsOneWidget);
      expect(find.text('国产姐'), findsNothing);
      await tester.tap(find.text('三册全部'));
      await _settleUntil(
        tester,
        () => find.text('国产姐').evaluate().isNotEmpty,
      );
      expect(find.text('无码姐'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('导入失败回调（控制器）', () {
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
