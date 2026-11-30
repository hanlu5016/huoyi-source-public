// 分类恢复验收（2026-11-30 10:56 用户澄清口径）：
// 1. 可见分类集只缺「女优一览」「女优排行」两个，其余
//    （类型/发行商/VR/今日热门/中文字幕/无码流出等）都在；
// 2. 作品页点「类型」：本地库没有这类作品时，在线段下钻
//    MissAV 索引页条目补出作品列表（不许停在空态）；
// 3. 名单页三家合并：本地库＋JavDB＋MissAV 按名去重，
//    同名只出一张卡（本地优先），MissAV 独有女优真在
//    合并里出卡。
// 在线取数全用假件注入，不碰真网真库。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/actress_roster_sources.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/missav_categories.dart';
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

/// 假影视库服务（最小版，与 merge_home 同款）：open/tags
/// 给固定值，本地作品本体走注入的 WhosLocalLibrary。
class _FakeFilmService extends FilmLibraryService {
  _FakeFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return const FilmLibraryOpenResult(
      dbPath: '/fake/MYTV/db/女优库.db',
      displayPath: 'MYTV/db/女优库.db',
      strict: true,
      total: 0,
      schema: GenericDbSchema(tables: [], fingerprint: 'test'),
      domain: '',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }
}

/// 下钻假仓库：MissAV「类型」分类回一个文件夹条目（剧情），
/// 拿条目网址再问回一部带番号的作品；其余目录一律回空。
/// 下钻假仓库（2026-11-30 MJV 新源批后）：「类型」下钻走
/// MJV——'chaoliu' 的 'mjv_genres' 索引回类型子项文件夹，
/// 子路径回作品。
class _DrillRepo extends FixtureRepository {
  final pairs = <String>[];

  static const _genreSub = 'chinese_category/7/劇情';

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    pairs.add('$source|$category|$page');
    if (source != 'chaoliu') return CatalogPage(const []);
    if (category == 'mjv_genres' && page == 1) {
      return CatalogPage(const [
        Drama(
          id: 'chaoliu:$_genreSub',
          source: 'chaoliu',
          sourceId: _genreSub,
          title: '劇情',
          kind: 'folder',
          folderId: _genreSub,
        ),
      ]);
    }
    if (category == _genreSub && page == 1) {
      return CatalogPage(const [
        Drama(
          id: 'chaoliu:abc-123',
          source: 'chaoliu',
          sourceId: 'abc-123',
          title: '下钻作品甲',
          tags: ['ABC-123'],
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

/// 假 JavDB 客户端：演员榜第一页可编程，其余回空。
class _FakeJavdb extends JavdbApiClient {
  _FakeJavdb({this.actorPages = const {}});

  final Map<int, List<JavdbActor>> actorPages;

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async =>
      actorPages[page] ?? const [];

  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];
}

const _rosterHtml = '''
<html><body><div class="max-w-full"><ul>
<li><a href="https://missav.live/dm16/cn/actresses/zi-jia"><img src="https://img.example/zi.jpg"></a><h4>中字甲</h4></li>
<li><a href="https://missav.live/dm16/cn/actresses/zhan-wai-ding"><img src="https://img.example/ding.jpg"></a><h4>站外丁</h4></li>
<li><a href="https://missav.live/dm16/cn/actresses/missav-wu"><img src="https://img.example/wu.jpg"></a><h4>MissAV独有戊</h4></li>
</ul></div></body></html>
''';

/// 假 MissAV 取数：名册第一页回三人（与本地同名、与
/// JavDB 同名、MissAV 独有各一），其余页回空名单。
Future<ActressHttpResponse> _fakeMissavFetch(
  String url, {
  Map<String, String>? headers,
  Duration? timeout,
}) async {
  if (url.contains('page=1') || !url.contains('page=')) {
    return const ActressHttpResponse(statusCode: 200, body: _rosterHtml);
  }
  return const ActressHttpResponse(
    statusCode: 200,
    body: '<html><body><div class="max-w-full"><ul></ul></div></body></html>',
  );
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

void main() {
  setUp(() async {
    NvkuEntryCache.clearForTest();
    // 落盘列表缓存（2026-11-30 三修批新增）是应用级单例，
    // 同文件多用例共用一个应用目录时须一并清，免串扰。
    await ActressListDiskCache.instance.clearAll();
    await ActressMytvBind.instance.ensureBound();
  });

  group('可见分类集', () {
    test('只缺女优一览/女优排行，其余 32 项都在、原序保留', () {
      final tids = [for (final c in kMissavVisibleCategories) c.tid];
      expect(tids, hasLength(32));
      expect(tids, isNot(contains('actresses')));
      expect(tids, isNot(contains('actresses/ranking')));
      for (final tid in [
        'genres',
        'makers',
        'genres/VR',
        'today-hot',
        'weekly-hot',
        'monthly-hot',
        'chinese-subtitle',
        'uncensored-leak',
        'new',
        'release',
      ]) {
        expect(tids, contains(tid), reason: tid);
      }
      // 原序保留：中文字幕仍在首位、VR 仍紧跟发行商。
      expect(tids.first, 'chinese-subtitle');
      expect(tids.indexOf('genres/VR'), tids.indexOf('makers') + 1);
      // 行构建与集合一致。
      expect(missavVisibleCategoryRow(), hasLength(32));
      expect(
        missavVisibleCategoryRow().map((c) => c.id),
        containsAll([
          'missav:genres',
          'missav:makers',
          'missav:today-hot',
        ]),
      );
      expect(
        missavVisibleCategoryRow().map((c) => c.id),
        isNot(contains('missav:actresses')),
      );
    });
  });

  group('作品页', () {
    testWidgets('点「类型」：本地为空时在线下钻补出作品', (tester) async {
      tester.view.physicalSize = const Size(1600, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = await _makeStore();
      final db = MemoryActressDatabase();
      final repo = _DrillRepo();
      await tester.pumpWidget(
        MaterialApp(
          home: ActressNvkuPage(
            repository: repo,
            store: store,
            database: db,
            filmService: _FakeFilmService(database: db),
            javdbClient: _FakeJavdb(),
            // 本地库注入空集：任何分类本地段都为空。
            localLibrary: WhosLocalLibrary.fromWorks(const []),
          ),
        ),
      );
      await _settleUntil(
        tester,
        () =>
            find
                .byKey(const ValueKey('nvku-chip-missav:genres'))
                .evaluate()
                .isNotEmpty,
      );
      // 分类行只缺那两个。
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:actresses')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:actresses/ranking')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:genres/VR')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:today-hot')),
        findsOneWidget,
      );
      // 点「类型」：本地为空 → 在线索引页下钻 → 作品出卡。
      await tester.tap(find.byKey(const ValueKey('nvku-chip-missav:genres')));
      await _settleUntil(
        tester,
        () => find.text('下钻作品甲').evaluate().isNotEmpty,
      );
      expect(find.text('下钻作品甲'), findsOneWidget);
      // 下钻真发生了：先问 MJV 类型索引、再问子项子路径。
      expect(repo.pairs, contains('chaoliu|mjv_genres|1'));
      expect(repo.pairs, contains('chaoliu|${_DrillRepo._genreSub}|1'));
      // 不许再出误导空态文案。
      expect(find.textContaining('本地库里没有'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('名单页', () {
    testWidgets('三家合并去重：本地＋JavDB＋MissAV 同名只出一张卡', (
      tester,
    ) async {
      final db = MemoryActressDatabase();
      await _seedPerson(
        db,
        name: '中字甲',
        tags: ['高清中字字幕'],
        works: const [
          RosterFilm(code: 'GZZ-001', date: '2024-01-01', category: '高清中字字幕'),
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
      final javdb = _FakeJavdb(
        actorPages: {
          1: const [
            // 与本地同名：本地行代表她。
            JavdbActor(id: 'j1', name: '中字甲'),
            // 本地没有、MissAV 名册里也有同名：只出一张。
            JavdbActor(id: 'j2', name: '站外丁'),
          ],
        },
      );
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
            javdbClient: javdb,
            missavFetch: _fakeMissavFetch,
          ),
        ),
      );
      await _settleUntil(
        tester,
        () => find.text('MissAV独有戊').evaluate().isNotEmpty,
      );
      // 三家各就其位、同名只出一张。
      expect(find.text('中字甲'), findsOneWidget);
      expect(find.text('国产乙'), findsOneWidget);
      expect(find.text('站外丁'), findsOneWidget);
      expect(find.text('MissAV独有戊'), findsOneWidget);
      // MissAV 独有卡真在（key 带名册 sourceId）。
      expect(
        find.byKey(
          const ValueKey('actress-missav-person-/dm16/cn/actresses/missav-wu'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      // 头像加载的 600ms 重试定时器在假时钟里还挂着，冲
      // 掉再收尾（与 fallback_mapping 组同口径）。
      await tester.pump(const Duration(seconds: 2));
    });
  });
}
