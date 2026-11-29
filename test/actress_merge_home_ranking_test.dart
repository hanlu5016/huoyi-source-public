// 合并视图回归（2026-11-29 合并令一组）：
// 1. 首页作品流合并 JavDB：主流在前、JavDB 独有接后、同番
//    号只出主流那份；卡片不带来源角标、顶部没有源切换条。
// 2. 分类行按 123AV 的分类集与顺序：最新更新/热门推荐/
//    全部片库/有码/无码/无码流出打头；有码走本地关联筛，
//    不去问在线目录（在线站没有这套分类）。
// 3. 排行榜合并：本地榜在前、JavDB 独有演员接后、同名只
//    留一份；JavDB 取不到时如实标注、本地榜照常显示。
// 4. 女优 tab 版式：演员库/人数 + 地球站点筛选挪进宿主搜
//    索行左侧；名单行小奖杯已删、内嵌工具栏整行撤下、设
//    置齿轮在性别行右端。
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
    // JavDB 站目录（有码/无码尾段链的 JavDB 段）：测试里回
    // 空，段链取空收尾。
    if (source == 'javdb') return CatalogPage(const []);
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
    testWidgets('主流在前、JavDB 独有接后、同番号只出主流那份、无角标无源条',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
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
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('JavDB作品丁').evaluate().isNotEmpty,
      );
      expect(find.text('本地作品甲'), findsOneWidget);
      expect(find.text('本地作品乙'), findsOneWidget);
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

    testWidgets('分类行融合：库内动态在前（测试库无主分类时融合项打头）、123 独有按序接后',
        (tester) async {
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
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find
            .byKey(const ValueKey('nvku-chip-av123-supjav'))
            .evaluate()
            .isNotEmpty,
      );
      // 按胶囊键位逐个验：键在、标签对、横向位置严格递增
      // （区段标题也会出现同名字样，不能只按文本找）。测试
      // 库没有主分类：融合项（有码/无码）打头，其后是 123
      // 独有段（123AV 原序）。
      const chipIds = [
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
      ];
      const labels = [
        '有码',
        '无码',
        '最新更新',
        '最近添加',
        '热门推荐',
        '全部片库',
        '无码流出',
        'Jable',
        'MissAV',
        'SupJAV',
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
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('点有码：只走本地关联筛，不问在线目录', (tester) async {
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
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('本地作品甲').evaluate().isNotEmpty,
      );
      final nvkuCallsBefore = repo.catalogSources
          .where((s) => s == 'nvku')
          .length;
      await tester.tap(find.byKey(const ValueKey('nvku-chip-censored')));
      await _settleUntil(
        tester,
        () => find.text('暂时取不到作品').evaluate().isNotEmpty,
        rounds: 10,
      );
      // 有码主流没有走在线目录（nvku 源一次没多调；本地测试
      // 库为空、如实空态）。123AV/JavDB 对应类走尾段链是另
      // 一回事（本测试的假 123AV 取卡未注入时真取数失败、
      // JavDB 目录回空，段链取空收尾、列表仍为空）。
      expect(
        repo.catalogSources.where((s) => s == 'nvku').length,
        nvkuCallsBefore,
      );
      // nvku 源从没按 censored 被调过（JavDB 段按 censored
      // 调 javdb 源是段链设计内的事，不算主流问在线）。
      expect(repo.catalogPairs, isNot(contains('nvku|censored')));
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
    testWidgets('站点筛选在搜索行左侧、奖杯不在、齿轮在性别行', (tester) async {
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
      // 名单行小奖杯已删；内嵌工具栏整行撤下；设置齿轮在。
      expect(find.byKey(const ValueKey('open-actress-ranking')), findsNothing);
      expect(
        find.byKey(const ValueKey('actress-embedded-toolbar')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('open-actress-settings')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
