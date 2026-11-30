// 作品列表翻页标志卡死回归测试（2026-11-25 立，原守护对
// 象是旧 who's 目录架构下的「翻页进行中切分类」；2026-11-29
// 架构改版（本地主体 + MissAV/JavDB 尾段合并）后旧测的取
// 数前提（仓库目录当主体、nvku-chip-recent 切分类）已不
// 存在，2026-11-30 按现行架构改写，守护对象不变）：
// - 尾段翻页进行中切走（提交搜索 = 现行的一种 reset）：旧
//   翻页回来时代际已顶掉直接 return，reset 又不清
//   _loadingMore → 新流滑到底被守卫挡掉，只出第一页、再
//   往下翻一页都出不来，只有重启能恢复。
// - 修法（与修仙版 3fcdfd89 同口径，现行代码仍在）：reset
//   开头清 _loadingMore；分页 _fetchPage 抛错也复位。
// 本测试验：尾段第 2 页请求被门控住，切去搜索、放行旧请
// 求，再滑到底——搜索流的第 2 页必须还能取到。修前本测
// 试失败（第 2 次翻页请求永远不发），修后通过。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/app_theme_config.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// 门控仓库：MissAV 尾段每页 30 部（满一页，尾段才有下一
/// 页）；尾段第 2 页第一次请求被门控住（等测试放行）。
/// 搜索（nvku 源）每页 30 部、立刻回。
class _GatedRepository extends FixtureRepository {
  final catalogCalls = <(String, int)>[];
  Completer<CatalogPage>? tailPage2Gate;
  var _tailPage2Held = false;

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [];

  List<Drama> _works(String source, String label, int page) => [
    for (var i = 1; i <= 30; i++)
      Drama(
        id: '$source-p$page-$i',
        source: source,
        title: '$label 第$page页第$i部',
        episodes: 1,
        category: '合成数据',
      ),
  ];

  CatalogPage missavPage(int page) =>
      CatalogPage(_works('missav', '尾段作品', page), page: page, hasMore: true);

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    catalogCalls.add((source, page));
    if (source == 'missav') {
      if (page == 2 && !_tailPage2Held) {
        _tailPage2Held = true;
        tailPage2Gate = Completer<CatalogPage>();
        return tailPage2Gate!.future;
      }
      return missavPage(page);
    }
    if (source == 'nvku') {
      return CatalogPage(
        _works('nvku', '搜索作品', page),
        page: page,
        hasMore: true,
      );
    }
    return CatalogPage(const []);
  }
}

/// 假 JavDB 客户端：最新与演员都回空（尾段第二段不出）。
class _EmptyJavdb extends JavdbApiClient {
  @override
  Future<List<JavdbMovie>> latestMovies({int page = 1}) async => const [];

  @override
  Future<List<JavdbActor>> actors({int page = 1}) async => const [];
}

/// 空影视库服务：开库成功但总数 0，作品列表走本地库/在线段。
class _EmptyFilmService extends FilmLibraryService {
  _EmptyFilmService({required super.database});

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

ThemeData _testTheme(AppThemeMode mode) {
  final base = AppThemeConfig.forTheme(mode).toThemeData();
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'PreviewCJK'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'PreviewCJK'),
  );
}

/// 真异步沉降：runAsync 里等真时间、再刷一帧；until 满足即停。
Future<void> _settleReal(
  WidgetTester tester, {
  bool Function()? until,
}) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (until != null && until()) return;
    if (until == null && i >= 1) return;
  }
}

void main() {
  late LocalStore store;
  late MemoryActressDatabase db;
  late _GatedRepository repository;
  late _EmptyFilmService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    NvkuEntryCache.clearForTest();
    store = LocalStore(await SharedPreferences.getInstance());
    db = MemoryActressDatabase();
    repository = _GatedRepository();
    service = _EmptyFilmService(database: db);
    await ActressMytvBind.instance.ensureBound();
    await WhosLocalLibrary.shared.ensureLoaded();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: _testTheme(AppThemeMode.purpleNeon),
        home: ActressNvkuPage(
          repository: repository,
          store: store,
          database: db,
          filmService: service,
          javdbClient: _EmptyJavdb(),
          // 本地库空：主体第一页即尽，列表由 MissAV 尾段接上。
          localLibrary: WhosLocalLibrary.fromWorks(const []),
        ),
      ),
    );
    await _settleReal(
      tester,
      until: () => find.text('尾段作品 第1页第1部').evaluate().isNotEmpty,
    );
    expect(find.text('尾段作品 第1页第1部'), findsOneWidget);
  }

  /// 滑到底触发一次翻页（_onScroll 在离底部 600 内调
  /// _loadWorks）。直接拖外层 ListView（首页那个在最前）。
  Future<void> scrollToBottom(WidgetTester tester) async {
    await tester.drag(find.byType(ListView).first, const Offset(0, -10000));
    await tester.pump();
  }

  testWidgets('尾段翻页进行中切去搜索，旧翻页回来后搜索流仍能翻页',
      (tester) async {
    await pumpPage(tester);
    // 尾段第 1 页 30 部全在，还有下一页。
    expect(find.text('尾段作品 第1页第30部'), findsOneWidget);

    // 滑到底：尾段第 2 页请求发出、被门控住，翻页标志置起。
    await scrollToBottom(tester);
    await _settleReal(
      tester,
      until: () =>
          repository.catalogCalls.any((c) => c.$1 == 'missav' && c.$2 == 2),
    );
    expect(
      repository.catalogCalls.where((c) => c.$1 == 'missav' && c.$2 == 2),
      hasLength(1),
      reason: '尾段第 2 页请求应已发出一次',
    );
    expect(repository.tailPage2Gate, isNotNull);

    // 切去搜索（reset 走新代际）：搜索第 1 页重取。
    await tester.enterText(
      find.byKey(const ValueKey('nvku-search')),
      '检',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _settleReal(
      tester,
      until: () =>
          repository.catalogCalls.any((c) => c.$1 == 'nvku' && c.$2 == 1),
    );
    expect(find.text('搜索作品 第1页第1部'), findsOneWidget);

    // 放行旧的尾段第 2 页请求：代际已顶掉，直接 return，
    // 不能把新流的翻页标志留在 true，旧行也不能混进来。
    repository.tailPage2Gate!.complete(repository.missavPage(2));
    await _settleReal(tester);
    expect(find.text('尾段作品 第2页第1部'), findsNothing);
    expect(find.text('搜索作品 第1页第1部'), findsOneWidget);

    // 再滑到底：搜索流的第 2 页必须还能取到（修前这里永
    // 远不发请求）。
    await scrollToBottom(tester);
    await _settleReal(
      tester,
      until: () =>
          repository.catalogCalls.any((c) => c.$1 == 'nvku' && c.$2 == 2),
    );
    expect(
      repository.catalogCalls.where((c) => c.$1 == 'nvku' && c.$2 == 2),
      hasLength(1),
      reason: '切走后翻页标志若卡住，搜索流第 2 页请求永远不发',
    );
    expect(find.text('搜索作品 第2页第1部'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(minutes: 3)));
}
