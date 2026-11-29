// 合并视图回归（2026-11-29 合并令一组）：
// 1. 首页作品流合并 JavDB：主流在前、JavDB 独有接后、同番
//    号只出主流那份；卡片不带来源角标、顶部没有源切换条。
// 2. 分类行只出 MissAV 框架（2026-11-29 下午定版取代
//    123AV 口径）：框架原序、只带名不带计数；点分类本地
//    先行、不去问在线 who's 目录（旧框架点库分类列表不
//    变的根因就是先问在线被静默回落最新）。
// 3. 排行榜合并：本地榜在前、JavDB 独有演员接后、同名只
//    留一份；JavDB 取不到时如实标注、本地榜照常显示。
// 4. 女优 tab 版式：演员库/人数 + 地球站点筛选挪进宿主搜
//    索行左侧；名单行小奖杯已删、内嵌工具栏整行撤下；设
//    置齿轮只剩宿主搜索行一个（性别行那个已按去重令删）。
// 全程假仓库/假影视库服务/假 JavDB 客户端，不碰真库真网。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_av_style.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/actress_ranking_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// 假仓库：目录第一页两部带番号的作品（短页，主流一页翻
/// 完）；分类回空（分类行只剩 123AV 固定六项 + 本地补充）。
class _Repo extends FixtureRepository {
  final catalogCategories = <String>[];
  final catalogSources = <String>[];
  final catalogPairs = <String>[];
  var catalogCalls = 0;

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    catalogCalls++;
    catalogSources.add(source);
    catalogCategories.add(category);
    catalogPairs.add('$source|$category');
    // JavDB 站目录（尾段链的 JavDB 目录段）：测试里回空，
    // 段链取空收尾。
    if (source == 'javdb') return CatalogPage(const []);
    // MissAV 站（尾段链第一段）：按分类回不同作品，钉
    // 「点分类 MissAV 段跟着换」。
    if (source == 'missav') {
      if (page > 1) return CatalogPage(const []);
      return CatalogPage([
        Drama(
          id: 'missav:$category',
          source: 'missav',
          sourceId: category,
          title: category == 'uncensored-leak' ? 'MissAV流出作' : 'MissAV新作戊',
          tags: ['MIS-005'],
        ),
      ]);
    }
    if (page > 1) return CatalogPage(const []);
    return CatalogPage(const [
      Drama(
        id: 'nvku:aaa-001',
        source: 'nvku',
        sourceId: 'aaa-001',
        title: '本地作品甲',
        tags: ['AAA-001'],
      ),
      Drama(
        id: 'nvku:bbb-002',
        source: 'nvku',
        sourceId: 'bbb-002',
        title: '本地作品乙',
        tags: ['BBB-002'],
      ),
    ]);
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];
}

/// 假 JavDB 客户端：最新作品与演员榜都可编程，可注入失败。
class _FakeJavdb extends JavdbApiClient {
  _FakeJavdb({
    this.latest = const {},
    this.actorPages = const {},
    this.failActors = false,
  });

  final Map<int, List<JavdbMovie>> latest;
  final Map<int, List<JavdbActor>> actorPages;
  final bool failActors;

  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async =>
      latest[page] ?? const [];

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async {
    if (failActors) throw Exception('timeout');
    return actorPages[page] ?? const [];
  }
}

/// 假影视库服务（与 actress_nvku_keepalive_test 同款最小版）：
/// open/tags 给固定值，其余路径本组测试用不到。
class _FakeFilmService extends FilmLibraryService {
  _FakeFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return const FilmLibraryOpenResult(
      dbPath: '/fake/MYTV/db/女优库.db',
      displayPath: 'MYTV/db/女优库.db',
      strict: true,
      total: 6,
      schema: GenericDbSchema(tables: [], fingerprint: 'test'),
      domain: '',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }
}

/// 本地主体（新框架下首页作品流的本体）：带番号作品。
/// 甲/乙是断言主角；填充四部只为让手机宽度下网格够高、
/// 可滚动（尾段第二批靠滚动触发），番号与各假源都不撞。
WhosLocalLibrary _localLibrary() => WhosLocalLibrary.fromWorks(const [
  WhosLocalWork(
    id: 'w1',
    title: '本地作品甲',
    code: 'AAA-001',
    brand: 'aaa',
    cover: 'https://img.example/a.jpg',
  ),
  WhosLocalWork(
    id: 'w2',
    title: '本地作品乙',
    code: 'BBB-002',
    brand: 'bbb',
    cover: 'https://img.example/b.jpg',
  ),
  WhosLocalWork(
    id: 'w3',
    title: '本地填充一',
    code: 'EEE-005',
    brand: 'eee',
    cover: 'https://img.example/e.jpg',
  ),
  WhosLocalWork(
    id: 'w4',
    title: '本地填充二',
    code: 'FFF-006',
    brand: 'fff',
    cover: 'https://img.example/f.jpg',
  ),
  WhosLocalWork(
    id: 'w5',
    title: '本地填充三',
    code: 'GGG-007',
    brand: 'ggg',
    cover: 'https://img.example/g.jpg',
  ),
  WhosLocalWork(
    id: 'w6',
    title: '本地填充四',
    code: 'HHH-008',
    brand: 'hhh',
    cover: 'https://img.example/h.jpg',
  ),
]);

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

Future<void> _seedPerson(
  MemoryActressDatabase db, {
  required String name,
  required List<String> codes,
}) async {
  final person = (await db.upsertRosterPerson(
    RosterPerson(
      source: ActressRosterSourceId.chaoliu,
      sourceId: 'seed-$name',
      name: name,
      sex: 'female',
      aliases: const [],
    ),
  ))!;
  await db.upsertWorks(person.localId, [
    for (final code in codes) RosterFilm(code: code, date: '2024-01-01'),
  ]);
}

void main() {
  setUp(() async {
    NvkuEntryCache.clearForTest();
    await ActressMytvBind.instance.ensureBound();
    await WhosLocalLibrary.shared.ensureLoaded();
  });

  group('首页作品流合并 JavDB', () {
    testWidgets('本地主体在前、MissAV/JavDB 独有接后、同番号只出本地那份、无角标无源条',
        (tester) async {
      // 手机宽度：宽屏下网格一行摆完不可滚、JavDB 尾段的
      // 第二批触发不了；420 宽 3 列可滚（与真机一致）。
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      final repo = _Repo();
      final javdb = _FakeJavdb(
        latest: {
          1: const [
            // 与主流同番号：必须被去重，不许再出一张。
            JavdbMovie(id: 'm0', number: 'BBB-002', title: 'JavDB重复乙'),
            JavdbMovie(id: 'm1', number: 'CCC-003', title: 'JavDB作品丙'),
            JavdbMovie(id: 'm2', number: 'DDD-004', title: 'JavDB作品丁'),
          ],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: javdb,
            localLibrary: _localLibrary(),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('MissAV新作戊').evaluate().isNotEmpty,
      );
      // JavDB 段是尾段链第二批：滚到底触发加载更多才接上。
      final homeList = find.ancestor(
        of: find.text('本地作品甲'),
        matching: find.byType(ListView),
      );
      for (
        var i = 0;
        i < 10 && find.text('JavDB作品丁').evaluate().isEmpty;
        i++
      ) {
        await tester.fling(homeList, const Offset(0, -700), 1200);
        await _settleUntil(
          tester,
          () => find.text('JavDB作品丁').evaluate().isNotEmpty,
          rounds: 6,
        );
      }
      expect(find.text('本地作品甲'), findsOneWidget);
      expect(find.text('本地作品乙'), findsOneWidget);
      // 本地主体之后是 MissAV 合并段（第三家合并源）。
      expect(find.text('MissAV新作戊'), findsOneWidget);
      expect(find.text('JavDB作品丙'), findsOneWidget);
      expect(find.text('JavDB作品丁'), findsOneWidget);
      expect(find.text('JavDB重复乙'), findsNothing);
      // 本地在前：本地甲排在 JavDB 丙之前（阅读序：先比行、
      // 同行比列）。
      final localPos = tester.getTopLeft(find.text('本地作品甲'));
      final javdbPos = tester.getTopLeft(find.text('JavDB作品丙'));
      expect(
        localPos.dy < javdbPos.dy ||
            (localPos.dy == javdbPos.dy && localPos.dx < javdbPos.dx),
        isTrue,
        reason: '本地作品甲应在 JavDB 作品丙之前',
      );
      // 合并后一张脸：没有来源角标、没有源切换条。
      expect(find.byType(ActressSourceBadge), findsNothing);
      expect(find.byKey(const ValueKey('actress-source-nvku')), findsNothing);
      expect(find.byKey(const ValueKey('actress-source-av123')), findsNothing);
      expect(find.byKey(const ValueKey('actress-source-ph')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('分类行只出 MissAV 框架：原序、只带名不带计数', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: _Repo(),
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            localLibrary: _localLibrary(),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find
            .byKey(const ValueKey('nvku-chip-missav:chinese-subtitle'))
            .evaluate()
            .isNotEmpty,
      );
      // 框架前八项按蜘蛛原序、键位与标签逐个对，横向位置
      // 严格递增（区段标题也会出现同名字样，不能只按文本找）。
      const chipIds = [
        'missav:chinese-subtitle',
        'missav:new',
        'missav:release',
        'missav:uncensored-leak',
        'missav:actresses',
        'missav:actresses/ranking',
        'missav:genres',
        'missav:makers',
      ];
      const labels = [
        '中文字幕',
        '最近更新',
        '新作上市',
        '无码流出',
        '女优一览',
        '女优排行',
        '类型',
        '发行商',
      ];
      var lastDx = -1.0;
      for (var i = 0; i < chipIds.length; i++) {
        final chip = find.byKey(ValueKey('nvku-chip-${chipIds[i]}'));
        expect(chip, findsOneWidget, reason: chipIds[i]);
        expect(
          find.descendant(of: chip, matching: find.text(labels[i])),
          findsOneWidget,
          reason: labels[i],
        );
        final dx = tester.getTopLeft(chip).dx;
        expect(dx, greaterThan(lastDx), reason: '${labels[i]} 应在前一个右边');
        lastDx = dx;
      }
      // 旧框架的胶囊全不在；胶囊文本不带「· 计数」。
      expect(
        find.byKey(const ValueKey('nvku-chip-censored')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-av123-supjav')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('点无码流出：本地先行、不问在线 who 目录，MissAV 段按 leak 取数',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      final repo = _Repo();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            localLibrary: _localLibrary(),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('本地作品甲').evaluate().isNotEmpty,
      );
      final nvkuCallsBefore =
          repo.catalogSources.where((s) => s == 'nvku').length;
      await tester.tap(
        find.byKey(const ValueKey('nvku-chip-missav:uncensored-leak')),
      );
      await _settleUntil(
        tester,
        () => find.text('MissAV流出作').evaluate().isNotEmpty,
      );
      // MissAV 合并段按无码流出的 tid 取数；在线 who's 目录
      // 一次没多问（旧框架先问在线、被蜘蛛静默回落最新，
      // 正是点分类列表不变的根因）。
      expect(repo.catalogPairs, contains('missav|uncensored-leak'));
      expect(
        repo.catalogSources.where((s) => s == 'nvku').length,
        nvkuCallsBefore,
      );
      // 本地测试库没有映射到无码流出的作品：默认流的本地
      // 作品不在了，列表只剩 MissAV 段（+JavDB 无码段回空）。
      expect(find.text('本地作品甲'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('排行榜合并', () {
    testWidgets('本地榜在前、JavDB 独有接后、同名只留一份', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await _seedPerson(db, name: '本地甲', codes: ['AAA-001', 'AAA-002']);
      await _seedPerson(db, name: '本地乙', codes: ['BBB-001']);
      final javdb = _FakeJavdb(
        actorPages: {
          1: const [
            JavdbActor(id: 'j1', name: '本地乙'),
            JavdbActor(id: 'j2', name: 'JavDB丙', videosCount: 12),
          ],
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ActressRankingPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: javdb,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('JavDB丙').evaluate().isNotEmpty,
      );
      expect(find.text('本地甲'), findsOneWidget);
      expect(find.text('本地乙'), findsOneWidget);
      expect(find.text('JavDB丙'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('本地甲')).dy,
        lessThan(tester.getTopLeft(find.text('本地乙')).dy),
      );
      expect(
        tester.getTopLeft(find.text('本地乙')).dy,
        lessThan(tester.getTopLeft(find.text('JavDB丙')).dy),
      );
      expect(find.textContaining('没取到'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('JavDB 取不到：如实标注、本地榜照常', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await _seedPerson(db, name: '本地甲', codes: ['AAA-001']);
      final javdb = _FakeJavdb(failActors: true);
      await tester.pumpWidget(
        MaterialApp(
          home: ActressRankingPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            javdbClient: javdb,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.textContaining('没取到').evaluate().isNotEmpty,
      );
      expect(find.text('本地甲'), findsOneWidget);
      expect(
        find.text('JavDB 榜单暂时没取到，本次只显示本地榜单'),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('actress-ranking-javdb-retry')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('女优 tab 版式（左上角挪位 + 奖杯删 + 工具栏撤行）', () {
    testWidgets('站点筛选在搜索行左侧、奖杯不在、设置齿轮只剩宿主一个', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: _Repo(),
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('本地作品甲').evaluate().isNotEmpty,
      );
      await tester.tap(find.byKey(const ValueKey('nvku-entrance-actress')));
      await _settleUntil(
        tester,
        () =>
            find.byKey(const ValueKey('actress-site-filter')).evaluate().isNotEmpty,
      );
      // 地球站点筛选到了宿主搜索行：与搜索框同高（dy 接近）。
      final filterPos = tester.getTopLeft(
        find.byKey(const ValueKey('actress-site-filter')),
      );
      final searchPos = tester.getTopLeft(
        find.byKey(const ValueKey('nvku-search')),
      );
      expect((filterPos.dy - searchPos.dy).abs(), lessThan(24));
      expect(filterPos.dx, lessThan(searchPos.dx));
      // 名单行小奖杯已删；内嵌工具栏整行撤下；性别行的设
      // 置齿轮已按去重令删（名单页自己的那个），只剩宿主
      // 搜索行那个齿轮（名单页设置并进它里面）。
      expect(find.byKey(const ValueKey('open-actress-ranking')), findsNothing);
      expect(
        find.byKey(const ValueKey('actress-embedded-toolbar')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('open-actress-settings')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('nvku-manage-open')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
