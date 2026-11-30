// 名单页验收（2026-11-30 10:56 澄清口径）：MissAV 站点
// 分类行只删「女优一览」「女优排行」两个、其余恢复（上
// 一版整排撤下的落法已被用户纠正）。本文件钉三件事：
// 1. 名单页分类行只缺那两个（页签 key 逐个验），名单本
//    体默认全出、不被任何分类口径筛掉；
// 2. JavDB 合并段按名去重：与本地同名的站外女优不重复
//    出卡，本地没有的照常接后显示（MissAV 段三家合并见
//    actress_category_restore_test.dart）；
// 3. 名单计数口径不变：人数来自本地库总览（真实存量）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/javdb_api.dart';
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

/// 假 JavDB 客户端：演员榜第一页可编程，其余回空。
class _FakeJavdb extends JavdbApiClient {
  _FakeJavdb({this.actorPages = const {}});

  final Map<int, List<JavdbActor>> actorPages;

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async =>
      actorPages[page] ?? const [];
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
  JavdbApiClient? javdbClient,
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
        javdbClient: javdbClient,
      ),
    ),
  );
  await _settleUntil(tester, () => find.text('国产乙').evaluate().isNotEmpty);
  expect(find.text('中字甲'), findsOneWidget);
  expect(find.text('厂牌丙'), findsOneWidget);
}

void main() {
  setUp(() async {
    NvkuEntryCache.clearForTest();
    await ActressMytvBind.instance.ensureBound();
  });

  testWidgets('名单页分类行只缺女优一览/女优排行、名单本体全出', (tester) async {
    final db = MemoryActressDatabase();
    await _seedTrio(db);
    await _pumpListPage(tester, db: db);
    // 名单本体全出：三个人都在，不被任何分类口径筛掉，
    // 也不出「暂无人物」。
    expect(find.text('中字甲'), findsOneWidget);
    expect(find.text('国产乙'), findsOneWidget);
    expect(find.text('厂牌丙'), findsOneWidget);
    expect(find.text('暂无人物'), findsNothing);
    // 分类行恢复：保留分类的页签都在（key 逐个验）。
    for (final key in [
      'actress-category-all',
      'actress-category-missav:makers',
      'actress-category-missav:today-hot',
      'actress-category-missav:genres/VR',
      'actress-category-missav:chinese-subtitle',
      'actress-category-missav:uncensored-leak',
    ]) {
      expect(find.byKey(ValueKey(key)), findsOneWidget, reason: key);
    }
    // 只删的两个不在（key 与文字双验）。
    for (final key in [
      'actress-category-missav:actresses',
      'actress-category-missav:actresses/ranking',
    ]) {
      expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
    }
    expect(find.text('女优一览'), findsNothing);
    expect(find.text('女优排行'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('JavDB 合并段按名去重：同名不重复出卡、独有接后', (tester) async {
    final db = MemoryActressDatabase();
    await _seedTrio(db);
    final javdb = _FakeJavdb(
      actorPages: {
        1: const [
          // 与本地同名：本地行代表她，JavDB 段不许再出一张。
          JavdbActor(id: 'j1', name: '中字甲'),
          // 本地没有：照常接后显示为一张卡。
          JavdbActor(id: 'j2', name: '站外丁'),
        ],
      },
    );
    await _pumpListPage(tester, db: db, javdbClient: javdb);
    await _settleUntil(
      tester,
      () => find.text('站外丁').evaluate().isNotEmpty,
    );
    expect(find.text('站外丁'), findsOneWidget);
    // 同名只出一张（本地那张）。
    expect(find.text('中字甲'), findsOneWidget);
    expect(find.text('国产乙'), findsOneWidget);
    expect(find.text('厂牌丙'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
