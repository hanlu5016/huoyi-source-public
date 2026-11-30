// 演员库合并显示口径验收（2026-11-30 用户真机实报后）：
// 1. 没导入数据库时，演员库首页出导入引导（空态引导＋
//    作品上方细条），不许再出「本地库里没有某分类作品」
//    那种误导空态；
// 2. 已导入、在线全灭时，本地作品先行出卡，不被在线失
//    败拖成全空；
// 3. 没导入但在线有作品时，在线作品照常显示，导入细条
//    同时在场（与名单页未导入细条同口径）。
// 全程假仓库/假影视库服务/假 JavDB 客户端，不碰真库真网。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_list_disk_cache.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/core_bridge.dart';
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

/// 在线全灭的仓库：目录取数抛错、分类回空。
class _DeadRepo extends FixtureRepository {
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async => throw Exception('offline');

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];
}

/// MissAV 尾段有一部在线独有作品的仓库（其余全灭）。
class _MissavRepo extends FixtureRepository {
  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    if (source == 'missav' && page == 1) {
      return CatalogPage(const [
        Drama(
          id: 'missav:onl-001',
          source: 'missav',
          sourceId: 'release',
          title: '在线独有作品',
          tags: ['ONL-001'],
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

/// 假 JavDB 客户端：全部回空（在线段取不到）。
class _EmptyJavdb extends JavdbApiClient {
  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async => const [];
}

/// 开库报「还没有导入数据库」的假影视库服务。
class _NoDbFilmService extends FilmLibraryService {
  _NoDbFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return const FilmLibraryOpenResult(
      dbPath: '',
      displayPath: '',
      strict: false,
      total: 0,
      schema: GenericDbSchema(tables: [], fingerprint: 'test'),
      domain: '',
      error: '还没有导入数据库：请在设置里导入 .sql 数据库',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }
}

/// 开库成功的假影视库服务。
class _OkFilmService extends FilmLibraryService {
  _OkFilmService({required super.database});

  @override
  Future<FilmLibraryOpenResult> open() async {
    return const FilmLibraryOpenResult(
      dbPath: '/fake/MYTV/db/女优库.db',
      displayPath: 'MYTV/db/女优库.db',
      strict: true,
      total: 2,
      schema: GenericDbSchema(tables: [], fingerprint: 'test'),
      domain: '',
    );
  }

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required AppRepository repository,
  required FilmLibraryService filmService,
  required WhosLocalLibrary localLibrary,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = await _makeStore();
  final db = MemoryActressDatabase();
  await tester.pumpWidget(
    MaterialApp(
      home: ActressNvkuPage(
        repository: repository,
        store: store,
        database: db,
        filmService: filmService,
        javdbClient: _EmptyJavdb(),
        localLibrary: localLibrary,
      ),
    ),
  );
}

void main() {
  setUp(() async {
    NvkuEntryCache.clearForTest();
    // 落盘列表缓存（2026-11-30 三修批新增）是应用级单例，
    // 同文件多用例共用一个应用目录时须一并清，免串扰。
    await ActressListDiskCache.instance.clearAll();
  });

  testWidgets('没导入数据库：首页出导入引导，不出误导空态', (tester) async {
    final db = MemoryActressDatabase();
    await _pumpPage(
      tester,
      repository: _DeadRepo(),
      filmService: _NoDbFilmService(database: db),
      localLibrary: WhosLocalLibrary.fromWorks(const []),
    );
    await _settleUntil(
      tester,
      () => find
          .byKey(const ValueKey('nvku-import-guide'))
          .evaluate()
          .isNotEmpty,
    );
    // 导入引导在场：标题＋去导入按钮＋重试都在。
    expect(find.byKey(const ValueKey('nvku-import-guide')), findsOneWidget);
    expect(find.text('还没有导入数据库'), findsOneWidget);
    expect(find.byKey(const ValueKey('nvku-import-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('nvku-empty-retry')), findsOneWidget);
    // 误导空态文案不许出现。
    expect(find.textContaining('本地库里没有'), findsNothing);
    expect(find.textContaining('在线也暂时没取到'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('已导入、在线全灭：本地作品先行出卡、不被拖空', (tester) async {
    final db = MemoryActressDatabase();
    await _pumpPage(
      tester,
      repository: _DeadRepo(),
      filmService: _OkFilmService(database: db),
      localLibrary: WhosLocalLibrary.fromWorks(const [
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
      ]),
    );
    await _settleUntil(
      tester,
      () => find.text('本地作品甲').evaluate().isNotEmpty,
    );
    expect(find.text('本地作品甲'), findsOneWidget);
    expect(find.text('本地作品乙'), findsOneWidget);
    // 已导入态：导入引导/细条都不在。
    expect(find.byKey(const ValueKey('nvku-import-guide')), findsNothing);
    expect(find.byKey(const ValueKey('nvku-import-strip')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('没导入但在线有作品：在线作品照常显示、导入细条同时在场',
      (tester) async {
    final db = MemoryActressDatabase();
    await _pumpPage(
      tester,
      repository: _MissavRepo(),
      filmService: _NoDbFilmService(database: db),
      localLibrary: WhosLocalLibrary.fromWorks(const []),
    );
    await _settleUntil(
      tester,
      () =>
          find.text('在线独有作品').evaluate().isNotEmpty &&
          find
              .byKey(const ValueKey('nvku-import-strip'))
              .evaluate()
              .isNotEmpty,
    );
    // 在线独有作品出卡（本地没有的番号线上照常显示）。
    expect(find.text('在线独有作品'), findsOneWidget);
    // 导入细条在作品上方同时在场；空态引导不在（有作品）。
    expect(find.byKey(const ValueKey('nvku-import-strip')), findsOneWidget);
    expect(find.byKey(const ValueKey('nvku-import-guide')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });
}
