// MissAV 分类定版（2026-11-29 下午用户令一组）：
// 1. 分类行只出 MissAV 框架（蜘蛛原序、只带名不带计数），
//    库分类不单独成行；
// 2. 库分类名 → MissAV 分类的模糊匹配（精确/包含/数字后
//    缀/汉字相似度 + 马赛克护栏 + 拉丁名不走相似度），命
//    中与未命中都钉住；
// 3. 点分类列表必须变（旧框架点库分类列表不变的回归）：
//    本地映射作品是主体、MissAV 在线同类接后、番号去重；
// 4. 「标签」入口不存在、顶部「当前库：」行不显示；
// 5. 入口行缩小（整框高约 52dp）；女优框头像轮播（排行
//    榜前十有真头像者、「素人」除名、无数据回落图标）。
// 全程假仓库/假影视库服务/内存库，不碰真库真网。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_avatar.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/missav_categories.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// 假仓库：MissAV 站按分类回不同作品（钉「切换分类→列表
/// 变化」）；JavDB 站回空；nvku 在线目录回空（新框架主页
/// 不问它要作品）。
class _Repo extends FixtureRepository {
  final catalogPairs = <String>[];

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    catalogPairs.add('$source|$category');
    if (page > 1) return CatalogPage(const []);
    if (source == 'missav') {
      return CatalogPage([
        if (category == 'release')
          const Drama(
            id: 'missav:new-1',
            source: 'missav',
            sourceId: 'new-1',
            title: 'MissAV新作',
            tags: ['MISN-001'],
          ),
        if (category == 'gana')
          const Drama(
            id: 'missav:gana-1',
            source: 'missav',
            sourceId: 'gana-1',
            title: 'MissAV的GANA作',
            tags: ['MISG-001'],
          ),
        if (category == 'fc2')
          const Drama(
            id: 'missav:fc2-1',
            source: 'missav',
            sourceId: 'fc2-1',
            title: 'MissAV的FC2作',
            tags: ['MISF-001'],
          ),
      ]);
    }
    return CatalogPage(const []);
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];
}

/// 假 JavDB 客户端：最新作品回一部与本地同番号的（验尾段
/// 去重）+ 一部独有的；演员榜回空。
class _FakeJavdb extends JavdbApiClient {
  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async {
    if (page > 1) return const [];
    return const [
      JavdbMovie(id: 'm0', number: 'SSIS-001', title: 'JavDB重复作'),
      JavdbMovie(id: 'm1', number: 'JJJ-009', title: 'JavDB独有作'),
    ];
  }

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async => const [];
}

/// 假影视库服务（最小版）：open 给固定值。
class _FakeFilmService extends FilmLibraryService {
  _FakeFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return const FilmLibraryOpenResult(
      dbPath: '/fake/MYTV/db/女优库.db',
      displayPath: 'MYTV/db/女优库.db',
      strict: true,
      total: 3,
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

// 厂牌 facets 按既有口径只收 ≥2 部的厂牌（数据库模式同），
// 每个厂牌给两部，映射才建得起来。
WhosLocalLibrary _localLibrary() => WhosLocalLibrary.fromWorks(const [
  WhosLocalWork(
    id: 'w1',
    title: '本地GANA作',
    code: 'GANA-001',
    brand: 'gana',
    cover: 'https://img.example/gana.jpg',
  ),
  WhosLocalWork(
    id: 'w1b',
    title: '本地GANA作二',
    code: 'GANA-002',
    brand: 'gana',
    cover: 'https://img.example/gana2.jpg',
  ),
  WhosLocalWork(
    id: 'w2',
    title: '本地SSIS作',
    code: 'SSIS-001',
    brand: 'ssis',
    cover: 'https://img.example/ssis.jpg',
  ),
  WhosLocalWork(
    id: 'w2b',
    title: '本地SSIS作二',
    code: 'SSIS-002',
    brand: 'ssis',
    cover: 'https://img.example/ssis2.jpg',
  ),
  WhosLocalWork(
    id: 'w3',
    title: '本地FC2作',
    code: 'FC2-999',
    brand: 'fc2',
    cover: 'https://img.example/fc2.jpg',
  ),
  WhosLocalWork(
    id: 'w3b',
    title: '本地FC2作二',
    code: 'FC2-998',
    brand: 'fc2',
    cover: 'https://img.example/fc2b.jpg',
  ),
]);

Future<void> _seedRankingPerson(
  MemoryActressDatabase db, {
  required String name,
  required int works,
  required String avatarUrl,
}) async {
  final person = (await db.upsertRosterPerson(
    RosterPerson(
      source: ActressRosterSourceId.chaoliu,
      sourceId: 'seed-$name',
      name: name,
      sex: 'female',
      aliases: const [],
      avatarUrl: avatarUrl,
    ),
  ))!;
  await db.upsertWorks(person.localId, [
    for (var i = 0; i < works; i++)
      RosterFilm(code: 'SEED-$name-$i', date: '2024-01-01'),
  ]);
}

void main() {
  group('名称模糊匹配（missavTidForDbName）', () {
    test('精确命中：显示名与 slug', () {
      expect(missavTidForDbName('中文字幕'), 'chinese-subtitle');
      expect(missavTidForDbName('FC2'), 'fc2');
      expect(missavTidForDbName('gana'), 'gana');
      expect(missavTidForDbName('东京热'), 'tokyohot');
    });

    test('包含命中：无码→无码流出、VR视频区→VR、fc2ppv→fc2', () {
      expect(missavTidForDbName('无码'), 'uncensored-leak');
      expect(missavTidForDbName('VR视频区'), 'genres/VR');
      expect(missavTidForDbName('fc2ppv'), 'fc2');
    });

    test('素人别名：素人有码系列→SIRO（分类里保留素人）', () {
      expect(missavTidForDbName('素人有码系列'), 'siro');
      expect(missavTidForDbName('素人'), 'siro');
    });

    test('数字后缀命中：h4610/h0930/c0930', () {
      expect(missavTidForDbName('h4610'), 'naughty4610');
      expect(missavTidForDbName('h0930'), 'naughty0930');
      expect(missavTidForDbName('c0930'), 'naughty0930');
    });

    test('汉字相似度命中：高清中字字幕→中文字幕、熟女人妻→人妻斩', () {
      expect(missavTidForDbName('高清中字字幕'), 'chinese-subtitle');
      expect(missavTidForDbName('熟女人妻'), 'marriedslash');
    });

    test('马赛克护栏：带码的绝不配到无码流出', () {
      // 有码与无码流出只差一字、模糊分很高，护栏必须拦住。
      expect(missavTidForDbName('有码'), isNull);
      expect(missavTidForDbName('日本有码'), isNull);
      expect(missavTidForDbName('中文有码'), isNull);
      expect(missavTidForDbName('亚洲有码原创'), isNull);
    });

    test('拉丁名不走相似度：ssis/lsp/magnet 不乱配', () {
      expect(missavTidForDbName('ssis'), isNull);
      expect(missavTidForDbName('lsp'), isNull);
      expect(missavTidForDbName('magnet'), isNull);
      expect(missavTidForDbName('mium'), isNull);
    });

    test('未命中不硬塞：国产/4K/动漫/欧美无码/中文无码', () {
      for (final name in ['国产原创', '国产', '4K', '动漫', '三级', '欧美', '其他', '欧美无码', '亚洲无码原创', '中文无码']) {
        expect(missavTidForDbName(name), isNull, reason: name);
      }
    });
  });

  group('映射组装（buildMissavMapping）', () {
    test('主分类与厂牌分开归位、未命中清单分开记', () {
      final mapping = buildMissavMapping(
        mains: const [
          (name: '无码', count: 86936),
          (name: '国产原创', count: 57180),
          (name: '', count: 18676),
          (name: '高清中字字幕', count: 4539),
        ],
        brands: const [
          (brand: 'gana', count: 2125),
          (brand: 'ssis', count: 1920),
          (brand: 'h4610', count: 1837),
        ],
      );
      expect(mapping.mainsFor('uncensored-leak'), ['无码']);
      expect(mapping.mainsFor('chinese-subtitle'), ['高清中字字幕']);
      expect(mapping.brandsFor('gana'), ['gana']);
      expect(mapping.brandsFor('naughty4610'), ['h4610']);
      expect(mapping.unmatchedMains.map((r) => r.name), ['国产原创']);
      expect(mapping.unmatchedBrands.map((r) => r.brand), ['ssis']);
      expect(mapping.hasLocal('gana'), isTrue);
      expect(mapping.hasLocal('today-hot'), isFalse);
    });
  });

  group('分类行（missavCategoryRow）', () {
    test('就是 MissAV 框架原序、id 带 missav: 前缀、名字不带计数', () {
      final row = missavCategoryRow();
      expect(row.length, kMissavCategories.length);
      for (var i = 0; i < row.length; i++) {
        expect(row[i].id, 'missav:${kMissavCategories[i].tid}');
        expect(row[i].name, kMissavCategories[i].name);
        expect(row[i].name, isNot(contains('·')), reason: row[i].name);
      }
      // 库分类不单独成行：行里没有库分类名。
      final names = row.map((c) => c.name).toSet();
      expect(names, isNot(contains('国产原创')));
      expect(names, isNot(contains('有码')));
    });

    test('分类名去尾数（cleanNvkuCategoryName 旧口径保留）', () {
      expect(cleanNvkuCategoryName('有码 · 251867'), '有码');
      expect(cleanNvkuCategoryName('最新上架'), '最新上架');
      expect(cleanNvkuCategoryName('有码 · 特别版'), '有码 · 特别版');
    });
  });

  group('女优库主页（MissAV 框架）', () {
    setUp(() async {
      NvkuEntryCache.clearForTest();
      await ActressMytvBind.instance.ensureBound();
    });

    Future<void> pumpPage(
      WidgetTester tester, {
      required MemoryActressDatabase db,
      _Repo? repo,
      double width = 1280,
    }) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo ?? _Repo(),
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
        () => find.text('本地GANA作').evaluate().isNotEmpty,
      );
    }

    testWidgets('默认：本地库作品是主体、MissAV/JavDB 尾段去重接后、无标签无当前库行',
        (tester) async {
      final db = MemoryActressDatabase();
      final repo = _Repo();
      // 手机宽度：宽屏下网格 9 列一行摆完不可滚、翻页触发
      // 不了；420 宽是 3 列、内容超高可滚（与真机一致）。
      await pumpPage(tester, db: db, repo: repo, width: 420);
      // 本地主体三部全在（新作上市 = 库内总流）。
      expect(find.text('本地GANA作'), findsOneWidget);
      expect(find.text('本地SSIS作'), findsOneWidget);
      expect(find.text('本地FC2作'), findsOneWidget);
      // 尾段第一段：MissAV 新作接在本地主体之后。
      expect(find.text('MissAV新作'), findsOneWidget);
      // 本地在前：本地 GANA 作排在 MissAV 新作之前（先比位置，
      // 再滚动——滚远了懒加载会把首行卡片收掉）。
      final localPos = tester.getTopLeft(find.text('本地GANA作'));
      final missavPos = tester.getTopLeft(find.text('MissAV新作'));
      expect(
        localPos.dy < missavPos.dy ||
            (localPos.dy == missavPos.dy && localPos.dx < missavPos.dx),
        isTrue,
      );
      // 标签入口整维撤除；当前库行不显示。
      expect(find.byKey(const ValueKey('nvku-tag-open')), findsNothing);
      expect(find.textContaining('当前库'), findsNothing);
      // 分类胶囊只出框架、不带计数、库分类名不单独成胶囊：
      // 由 2800 宽屏的切换测钉住（窄屏下胶囊在横向行后段、
      // 测试里滚动定位不稳），这里只钉库分类名不出现在
      // 首屏任何文本里。
      expect(find.text('国产原创'), findsNothing);
      // 尾段第二段（JavDB 最新）要翻页才接上：拖到底触发
      // 加载更多后出现；同番号的 JavDB 重复作被去重。
      // （网格是 shrinkWrap 嵌在首页 ListView 里，拖拽目标
      // 必须是首页那个列表——女优页签也有自己的 ListView，
      // 按类型找第一个会拖错。）
      final homeList = find.ancestor(
        of: find.text('本地GANA作'),
        matching: find.byType(ListView),
      );
      for (
        var i = 0;
        i < 10 && find.text('JavDB独有作').evaluate().isEmpty;
        i++
      ) {
        await tester.fling(homeList, const Offset(0, -700), 1200);
        await _settleUntil(
          tester,
          () => find.text('JavDB独有作').evaluate().isNotEmpty,
          rounds: 6,
        );
      }
      expect(find.text('JavDB独有作'), findsOneWidget);
      expect(find.text('JavDB重复作'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('点分类列表必须变：GANA 只剩本地 GANA + MissAV GANA，换 FC2 再全换',
        (tester) async {
      final db = MemoryActressDatabase();
      final repo = _Repo();
      // 宽屏：GANA/FC2 胶囊在框架中段，窄屏下横向列表还没
      // 建到那儿；宽屏让它们直接建出（点按逻辑与真机一致）。
      await pumpPage(tester, db: db, repo: repo, width: 2800);
      expect(find.text('本地SSIS作'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nvku-chip-missav:gana')));
      await _settleUntil(
        tester,
        () => find.text('MissAV的GANA作').evaluate().isNotEmpty,
      );
      expect(find.text('本地GANA作'), findsOneWidget);
      expect(find.text('MissAV的GANA作'), findsOneWidget);
      // 列表真的换了：默认流里的另外两部不在了。
      expect(find.text('本地SSIS作'), findsNothing);
      expect(find.text('本地FC2作'), findsNothing);
      // MissAV 段按 gana 分类的 tid 取数（不是旧 who's 目录）。
      expect(repo.catalogPairs, contains('missav|gana'));
      await tester.tap(find.byKey(const ValueKey('nvku-chip-missav:fc2')));
      await _settleUntil(
        tester,
        () => find.text('MissAV的FC2作').evaluate().isNotEmpty,
      );
      expect(find.text('本地FC2作'), findsOneWidget);
      expect(find.text('MissAV的FC2作'), findsOneWidget);
      expect(find.text('本地GANA作'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('入口行缩小 + 女优框头像轮播（素人除名、无头像不进）',
        (tester) async {
      final db = MemoryActressDatabase();
      // 排行榜口径：素人作品最多但被除名；甲乙有真头像。
      await _seedRankingPerson(
        db,
        name: '素人',
        works: 5,
        avatarUrl: 'https://img.example/su.jpg',
      );
      await _seedRankingPerson(
        db,
        name: '女优甲',
        works: 3,
        avatarUrl: 'https://img.example/a1.jpg',
      );
      await _seedRankingPerson(
        db,
        name: '女优乙',
        works: 2,
        avatarUrl: 'https://img.example/a2.jpg',
      );
      await _seedRankingPerson(db, name: '无头像丙', works: 1, avatarUrl: '');
      await pumpPage(tester, db: db);
      await _settleUntil(
        tester,
        () =>
            find.byKey(const ValueKey('nvku-actress-carousel')).evaluate().isNotEmpty,
      );
      // 入口框缩小：整框高约 52dp（改前约 65dp）。
      final entranceSize = tester.getSize(
        find.byKey(const ValueKey('nvku-entrance-all')),
      );
      expect(entranceSize.height, lessThanOrEqualTo(56));
      expect(entranceSize.height, greaterThan(40));
      // 轮播出图：第一张是女优甲的头像；素人的图不许出现。
      // （断言口径 2026-11-29 对齐：轮播已改走 ActressAvatarImage
      // 字节加载、树里不再有 NetworkImage，旧断言按原意图改
      // 查轮播当前张的候选地址。）
      final carousel = find.byKey(const ValueKey('nvku-actress-carousel'));
      expect(carousel, findsOneWidget);
      expect(
        find.descendant(
          of: carousel,
          matching: find.byWidgetPredicate(
            (w) =>
                w is ActressAvatarImage &&
                w.candidates.length == 1 &&
                w.candidates.single == 'https://img.example/a1.jpg',
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is ActressAvatarImage &&
              w.candidates.contains('https://img.example/su.jpg'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('排行榜没数据：女优框回落人像图标、不出轮播', (tester) async {
      final db = MemoryActressDatabase();
      await pumpPage(tester, db: db);
      await _settleUntil(
        tester,
        () => find.text('本地GANA作').evaluate().isNotEmpty,
      );
      expect(
        find.byKey(const ValueKey('nvku-actress-carousel')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('nvku-entrance-actress')),
          matching: find.byIcon(Icons.face_retouching_natural_outlined),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
