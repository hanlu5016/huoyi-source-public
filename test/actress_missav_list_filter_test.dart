// 名单页 MissAV 分类筛选语义验收（2026-11-29 真机实报）：
// 同一条 MissAV 分类行在名单页曾经三种坏法——中文字幕筛
// 空（映射没就绪被当没作品、且不自愈）、女优一览/女优排
// 行/今日热门筛空（索引/榜单类被硬套作品分类筛人）、无
// 码流出看上去没筛（成员口径没钉住）。本文件逐个钉：
// 1. 普通分类＝有该映射分类作品的女优（主分类与厂牌两
//    组都走女优-作品关联现算），成员精确；
// 2. 女优一览＝名单本体、女优排行/今日热门＝榜单序、
//    最近更新＝最近序，都不许筛空；
// 3. 分类清单没就绪时点分类：先出「还在准备中」＋重试，
//    清单就绪后自动按映射出人（真机导入忙时清单迟到的
//    等价复现）。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/local_store.dart';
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

/// 分类清单带闸门的内存库：闸门关着时 mainCategoryFacets
/// 挂住不回（真机上导入忙/连接抖时清单迟到的等价夹具），
/// 开闸后照常回——验名单页在没就绪时的表现与就绪自愈。
class _GatedFacetsDb extends MemoryActressDatabase {
  Completer<void>? gate;

  @override
  Future<List<({String name, int count})>> mainCategoryFacets() async {
    final g = gate;
    if (g != null) await g.future;
    return super.mainCategoryFacets();
  }
}

Future<void> _seedPerson(
  MemoryActressDatabase db, {
  required String name,
  required List<String> tags,
  required List<RosterFilm> works,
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
  await db.upsertWorks(person.localId, works);
}

/// 三人种子：中字甲（高清中字字幕＋无码作品）、国产乙
/// （国产原创作品）、厂牌丙（GANA 番号、有码作品）。
Future<void> _seedTrio(MemoryActressDatabase db) async {
  await _seedPerson(
    db,
    name: '中字甲',
    tags: ['高清中字字幕', '无码'],
    works: const [
      RosterFilm(code: 'GZZ-001', date: '2024-01-01', category: '高清中字字幕'),
      RosterFilm(code: 'WMD-001', date: '2024-01-02', category: '无码'),
    ],
  );
  await _seedPerson(
    db,
    name: '国产乙',
    tags: ['国产'],
    works: const [
      RosterFilm(code: 'GCY-001', date: '2024-01-01', category: '国产原创'),
    ],
  );
  await _seedPerson(
    db,
    name: '厂牌丙',
    tags: ['有码'],
    works: const [
      RosterFilm(code: 'GANA-101', date: '2024-01-01', category: '有码'),
    ],
  );
}

Future<void> _pumpListPage(
  WidgetTester tester, {
  required MemoryActressDatabase db,
}) async {
  tester.view.physicalSize = const Size(1600, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = await _makeStore();
  await tester.pumpWidget(
    MaterialApp(
      home: ActressListPage(
        repository: FixtureRepository(),
        store: store,
        database: db,
      ),
    ),
  );
  await _settleUntil(tester, () => find.text('国产乙').evaluate().isNotEmpty);
  expect(find.text('中字甲'), findsOneWidget);
  expect(find.text('厂牌丙'), findsOneWidget);
}

Future<void> _tapCategory(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(finder);
}

void main() {
  setUp(() async {
    NvkuEntryCache.clearForTest();
    await ActressMytvBind.instance.ensureBound();
  });

  testWidgets('中文字幕：只剩名下有中文字幕作品的人', (tester) async {
    final db = MemoryActressDatabase();
    await _seedTrio(db);
    await _pumpListPage(tester, db: db);
    await _tapCategory(tester, '中文字幕');
    await _settleUntil(tester, () => find.text('国产乙').evaluate().isEmpty);
    expect(find.text('中字甲'), findsOneWidget);
    expect(find.text('国产乙'), findsNothing);
    expect(find.text('厂牌丙'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('无码流出：成员真被筛（有无码作品才留）', (tester) async {
    final db = MemoryActressDatabase();
    await _seedTrio(db);
    await _pumpListPage(tester, db: db);
    await _tapCategory(tester, '无码流出');
    await _settleUntil(tester, () => find.text('国产乙').evaluate().isEmpty);
    expect(find.text('中字甲'), findsOneWidget);
    expect(find.text('国产乙'), findsNothing);
    expect(find.text('厂牌丙'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('GANA：厂牌映射筛人（番号前缀关联）', (tester) async {
    final db = MemoryActressDatabase();
    await _seedTrio(db);
    await _pumpListPage(tester, db: db);
    await _tapCategory(tester, 'GANA');
    await _settleUntil(tester, () => find.text('中字甲').evaluate().isEmpty);
    expect(find.text('厂牌丙'), findsOneWidget);
    expect(find.text('中字甲'), findsNothing);
    expect(find.text('国产乙'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('女优一览/女优排行/今日热门/最近更新：都不是作品分类、不许筛空', (
    tester,
  ) async {
    final db = MemoryActressDatabase();
    await _seedTrio(db);
    await _pumpListPage(tester, db: db);
    for (final label in ['女优一览', '女优排行', '今日热门', '最近更新']) {
      await _tapCategory(tester, label);
      await _settleUntil(
        tester,
        () => find.text('中字甲').evaluate().isNotEmpty,
      );
      expect(find.text('中字甲'), findsOneWidget, reason: label);
      expect(find.text('国产乙'), findsOneWidget, reason: label);
      expect(find.text('厂牌丙'), findsOneWidget, reason: label);
      expect(find.text('暂无人物'), findsNothing, reason: label);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('分类清单没就绪时点中文字幕：先说清在准备、就绪后自愈出人', (
    tester,
  ) async {
    final db = _GatedFacetsDb();
    await _seedTrio(db);
    db.gate = Completer<void>();
    await _pumpListPage(tester, db: db);
    await _tapCategory(tester, '中文字幕');
    // 闸门还关着：名单按空出，但必须说清是「还在准备中」
    // （带重试），不许冒充「暂无人物」的结论。
    await _settleUntil(
      tester,
      () => find.text('这个分类的名单还在准备中').evaluate().isNotEmpty,
    );
    expect(find.text('这个分类的名单还在准备中'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('actress-list-facets-retry')),
      findsOneWidget,
    );
    expect(find.text('中字甲'), findsNothing);
    // 开闸：清单就绪、映射现算到位后，名单自愈——不用
    // 用户再点一次分类。
    db.gate!.complete();
    db.gate = null;
    await _settleUntil(tester, () => find.text('中字甲').evaluate().isNotEmpty);
    expect(find.text('中字甲'), findsOneWidget);
    expect(find.text('国产乙'), findsNothing);
    expect(find.text('厂牌丙'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
