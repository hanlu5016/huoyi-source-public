// JavDB 名单合并（2026-11-28 用户令）回归；2026-11-29 合
// 并令后口径再变，本文件同步：
// 1. 源切换条整体已撤（2026-11-29 合并令：四站点合并后只
//    有一张脸，女优库/123AV/PH/JavDB 四段都不再单独显示）；
// 2. 未导入数据库：不再整页空挡——导入引导是名单上方一条
//    单行细条，名单直接出 JavDB 演员，JavDB 拉不到时给原
//    因 + 重试、细条仍在；
// 3. 已导入：名单 = 本地人物在前 + JavDB 独有演员在后，同
//    名只出本地那张（本地行代表她）；卡片不带来源角标与
//    来源字样（2026-11-29 合并后一张脸令，撤 2026-11-28
//    的角标分清口径），点 JavDB 卡进 JavDB 演员页；
// 4. 按本地维度筛选（男优）时 JavDB 段不冒充筛选结果。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_av_style.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/javdb_view.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

class _FakeJavdbClient extends JavdbApiClient {
  _FakeJavdbClient({this.pages = const {}, this.fail = false});

  final Map<int, List<JavdbActor>> pages;
  final bool fail;

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async {
    if (fail) throw Exception('timeout');
    return pages[page] ?? const [];
  }

  @override
  Future<List<JavdbMovie>> actorMovies(String actorId, {int page = 1}) async =>
      const [];
}

/// reloadIfChanged 报“还没有导入数据库”的测试库：模拟内部
/// 工作库还没建（用户卸载重装后未重新导入的状态）。
class _NoLibraryDb extends MemoryActressDatabase {
  @override
  Future<({bool reloaded, String? error})> reloadIfChanged({
    bool force = false,
  }) async {
    return (
      reloaded: false,
      error: '还没有导入数据库：请在设置里导入 .sql 数据库',
    );
  }
}

Future<ActressPerson> _seedPerson(
  MemoryActressDatabase db, {
  required String name,
  String sex = 'female',
  required List<String> codes,
}) async {
  final person = (await db.upsertRosterPerson(
    RosterPerson(
      source: ActressRosterSourceId.chaoliu,
      sourceId: 'seed-$name',
      name: name,
      sex: sex,
      aliases: const [],
    ),
  ))!;
  await db.upsertWorks(person.localId, [
    for (final code in codes) RosterFilm(code: code, date: '2024-01-01'),
  ]);
  return (await db.personById(person.localId))!;
}

/// 列表页 bootstrap 有真异步（MYTV 绑定 + 开库 + 名单查询 +
/// JavDB 取数），按树里既定模式：延时放 runAsync、刷帧放外面，
/// 有界轮询等到目标出现。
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

void main() {
  group('源切换条', () {
    setUp(() async {
      NvkuEntryCache.clearForTest();
      await ActressListDiskCache.instance.clearAll();
      await ActressMytvBind.instance.ensureBound();
      await WhosLocalLibrary.shared.ensureLoaded();
    });

    testWidgets('源切换条整体已撤：四段都不单独显示', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.byKey(const ValueKey('nvku-search')).evaluate().isNotEmpty,
      );
      // 合并后一张脸：顶部不再有按来源切换的段位（女优库/
      // 123AV/PH/JavDB 都不单独成段）。
      for (final key in const [
        'actress-source-nvku',
        'actress-source-av123',
        'actress-source-ph',
        'actress-source-javdb',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing, reason: key);
      }
      expect(find.widgetWithText(AvPill, 'JavDB'), findsNothing);
      expect(find.widgetWithText(AvPill, '123AV'), findsNothing);
      expect(find.widgetWithText(AvPill, 'PH'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('未导入数据库', () {
    testWidgets('细条在、整页引导不在，名单直接出 JavDB 演员', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final client = _FakeJavdbClient(
        pages: {
          1: const [
            JavdbActor(id: 'j1', name: '三上悠亚'),
            JavdbActor(id: 'j2', name: '桥本有菜'),
          ],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: _NoLibraryDb(),
            javdbClient: client,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('三上悠亚').evaluate().isNotEmpty,
      );
      // 导入引导是单行细条：整页空态引导不在，细条与两个
      // 入口在，主句一行说完。
      expect(
        find.byKey(const ValueKey('actress-list-no-db-strip')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('actress-list-no-db-guide')),
        findsNothing,
      );
      expect(find.text('还没有导入数据库，先显示 JavDB 名单'), findsOneWidget);
      expect(
        tester
            .getSize(find.byKey(const ValueKey('actress-list-no-db-strip')))
            .height,
        lessThanOrEqualTo(44),
      );
      expect(
        find.byKey(const ValueKey('actress-list-no-db-import')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('actress-list-no-db-manage')),
        findsOneWidget,
      );
      // 名单直接出 JavDB 演员，本地方为空不冒充本地数据；
      // 卡片不带来源角标与来源字样（合并后一张脸）。
      expect(find.text('三上悠亚'), findsOneWidget);
      expect(find.text('桥本有菜'), findsOneWidget);
      expect(find.byType(ActressSourceBadge), findsNothing);
      expect(find.text('JavDB 演员'), findsNothing);
      expect(find.text('本地库'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('JavDB 拉不到：原因 + 重试，细条仍在', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final client = _FakeJavdbClient(fail: true);
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: _NoLibraryDb(),
            javdbClient: client,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find
            .byKey(const ValueKey('actress-list-javdb-retry'))
            .evaluate()
            .isNotEmpty,
      );
      expect(find.textContaining('连不上'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('actress-list-javdb-retry')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('actress-list-no-db-strip')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('已导入：名单合并', () {
    testWidgets('同名只出本地卡、无来源角标、点 JavDB 卡进演员页', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await _seedPerson(db, name: '波多野結衣', codes: ['SAN-447']);
      await _seedPerson(db, name: '本地独有乙', codes: ['ABC-002']);
      final client = _FakeJavdbClient(
        pages: {
          1: const [
            // 与本地同名：不单独出卡，本地行代表她。
            JavdbActor(id: 'j1', name: '波多野結衣'),
            JavdbActor(id: 'j2', name: 'JavDB独有甲'),
          ],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: client,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('JavDB独有甲').evaluate().isNotEmpty,
      );
      // 同名合并：波多野結衣只出一张卡（本地那张）。
      expect(find.text('波多野結衣'), findsOneWidget);
      expect(find.text('本地独有乙'), findsOneWidget);
      expect(find.text('JavDB独有甲'), findsOneWidget);
      // 合并后一张脸：三张卡都不带来源角标/来源字样。
      expect(find.byType(ActressSourceBadge), findsNothing);
      expect(find.text('本地库'), findsNothing);
      expect(find.text('JavDB 演员'), findsNothing);
      // 点 JavDB 独有卡：落点是 JavDB 演员页。
      await tester.tap(find.text('JavDB独有甲'));
      await _settleUntil(
        tester,
        () => find.byType(JavdbActorPage).evaluate().isNotEmpty,
      );
      expect(find.byType(JavdbActorPage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('本地名单翻完后触底续拉 JavDB 下一页', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      // 本地库已导入但没人：名单整段由 JavDB 两页接续。
      final db = MemoryActressDatabase();
      final client = _FakeJavdbClient(
        pages: {
          1: [
            for (var i = 1; i <= 15; i++)
              JavdbActor(id: 'p1-$i', name: '第一页演员$i'),
          ],
          2: const [JavdbActor(id: 'p2-1', name: '第二页演员')],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: client,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('第一页演员1').evaluate().isNotEmpty,
      );
      expect(find.text('第二页演员'), findsNothing);
      // 触底：本地已无下一页（_hasMore 假），改走 JavDB 翻页。
      await tester.fling(
        find.byKey(const ValueKey('actress-person-list')),
        const Offset(0, -600),
        800,
      );
      await _settleUntil(
        tester,
        () => find.text('第二页演员').evaluate().isNotEmpty,
        rounds: 20,
      );
      expect(find.text('第二页演员'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('切男优筛选：JavDB 段清掉、不冒充筛选结果', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await _seedPerson(db, name: '本地女优甲', codes: ['SAN-447']);
      await _seedPerson(
        db,
        name: '本地男优甲',
        sex: 'male',
        codes: ['ABC-002'],
      );
      final client = _FakeJavdbClient(
        pages: {
          1: const [JavdbActor(id: 'j2', name: 'JavDB独有甲')],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressListPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: client,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('JavDB独有甲').evaluate().isNotEmpty,
      );
      expect(find.text('JavDB独有甲'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('actress-sex-male')));
      await _settleUntil(
        tester,
        () => find.text('本地男优甲').evaluate().isNotEmpty,
      );
      expect(find.text('本地男优甲'), findsOneWidget);
      expect(find.text('JavDB独有甲'), findsNothing);
      expect(find.byType(ActressSourceBadge), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
