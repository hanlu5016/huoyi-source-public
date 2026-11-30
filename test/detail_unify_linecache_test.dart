// 2026-11-29 两条用户令的夹具：
// 一、演员库详情页统一新版：演员库各入口（首页网格/女优页签
//     站点作品/历史）点作品改走作品形态（openActressWorkDrama
//     → openLocalActressWork → 统一 DetailScreen），不再以
//     「女优库在线」站源形态打开旧版详情；无番号条目照旧。
// 二、搜线线路播放成功自动保存：跨站搜线找到的线路真播起
//     来后存进独立线路缓存（ActressLineCache，不写合并库本
//     体）；下次打开同作品缓存第二优先（数据库线路第一）、
//     命中直接摆出不再搜；缓存线路点播耗尽判死线、删缓存
//     回落重搜、新线播成功覆盖。同批追加：演员库页底部导
//     航（首页/女优/收藏）删除，页签切换走页面级顶部入口行。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_film_library.dart';
import 'package:moyi/actress/actress_generic_db.dart';
import 'package:moyi/actress/actress_line_cache.dart';
import 'package:moyi/actress/actress_list_page.dart';
import 'package:moyi/actress/actress_mytv_bind.dart';
import 'package:moyi/actress/actress_nvku_cache.dart';
import 'package:moyi/actress/actress_nvku_page.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/actress/javdb_view.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:moyi/whos_local_library.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

class _AttachRepository extends FixtureRepository {
  _AttachRepository({required this.javdbDetailFails});

  final bool javdbDetailFails;

  @override
  Future<DramaDetail> detail(Drama drama) async {
    if (drama.source == 'javdb' && javdbDetailFails) {
      throw AppFailure('JavDB 是信息源，没有详情线路');
    }
    return super.detail(drama);
  }

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    bool adBlock = true,
    int quality = 0,
    int route = 0,
  }) async => const PlaybackPlan(url: 'http://127.0.0.1/stream.m3u8');
}

class _FakeChain extends ActressPlayChain {
  _FakeChain({
    required super.repository,
    required super.store,
    required super.avId,
    this.candidate,
  });

  final ActressPlayCandidate? candidate;
  var nextCalls = 0;

  @override
  Future<ActressPlayCandidate?> nextPlayable({
    required int profileEpoch,
    bool Function()? shouldStop,
  }) async {
    nextCalls++;
    return candidate;
  }
}

/// 分类取数人为卡住的仓库：categories 的 Future 由测试
/// 手动放行，模拟真机上蜘蛛取分类慢/卡的那段时间。
class _BlockingCategoriesRepository extends _NvkuRepository {
  final categoriesGate = Completer<List<CatalogCategory>>();
  var categoriesCalls = 0;

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) {
    categoriesCalls++;
    return categoriesGate.future;
  }
}

/// 首页网格专用仓库：nvku 目录只回一部带番号的作品。
class _NvkuRepository extends _AttachRepository {
  _NvkuRepository() : super(javdbDetailFails: false);

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    if (source == 'nvku') {
      return CatalogPage([
        const Drama(
          id: 'nvku:JUQ-558',
          source: 'nvku',
          sourceId: 'JUQ-558',
          title: 'JUQ-558 网格作品',
          tags: ['JUQ-558'],
        ),
      ], page: page, hasMore: false);
    }
    return super.catalog(
      source,
      page: page,
      query: query,
      category: category,
      force: force,
      filters: filters,
    );
  }
}

/// 空影视库服务（与入口恢复测试同款）：作品只走仓库那路。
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
  Future<List<(String, int)>> typeFolders({
    String videoTag = '',
    String category = '',
    String genericTagKey = '',
  }) async => const [];

  @override
  Future<Map<String, String>> typeFolderCovers({
    required List<String> typeNames,
    String videoTag = '',
    String category = '',
    String genericTagKey = '',
  }) async => const {};

  @override
  Future<({String key, List<(String, int)> values})> tags() async {
    return (key: 'video_tag.tag_name', values: const <(String, int)>[]);
  }

  @override
  Future<List<FilmLibraryEntry>> listFilms({
    String category = '',
    String site = '',
    String actress = '',
    String query = '',
    String typeName = '',
    String videoTag = '',
    String genericTagKey = '',
    required int offset,
    required int limit,
  }) async => const [];

  @override
  Future<int> countFilms({
    String category = '',
    String site = '',
    String actress = '',
    String query = '',
    String typeName = '',
    String videoTag = '',
    String genericTagKey = '',
  }) async => 0;
}

/// 内存后端线路缓存 + 可控假时钟。
class _MemoryCache {
  String? stored;
  var nowMs = 0;

  late final ActressLineCache cache = ActressLineCache(
    read: () async => stored,
    write: (value) async => stored = value,
    clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
  );
}

CachedActressLine storedLine(String sourceId, String label, String epUrl) {
  return CachedActressLine(
    sourceId: sourceId,
    sourceLabel: label,
    dramaId: '$sourceId:SNOS-444',
    episodes: [
      CachedLineEpisode(
        title: '正片',
        url: epUrl,
        raw: {'id': epUrl, 'title': '正片'},
      ),
    ],
    savedAtMs: 0,
    lastSuccessAtMs: 0,
  );
}

DramaDetail candidateDetail(String source, String epId) {
  return DramaDetail(
    Drama(
      id: '$source-hit',
      source: source,
      sourceId: '$source-hit',
      title: 'SNOS-444 站方标题',
    ),
    [Episode({'id': epId, 'title': '正片'}, 1)],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const frameChannel = MethodChannel('moyi/frame_extractor');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    messenger.setMockMethodCallHandler(frameChannel, (_) async => null);
    // 这两件含真文件 IO：必须在 setUp（真异步区）里等完，
    // 放进 testWidgets 假区里会永远等不到（与入口恢复测试
    // 同款打法）。openLocalActressWork 内部的取库 IO 同理，
    // 相关断言靠 settleReal 的 runAsync 段放行。
    await ActressMytvBind.instance.ensureBound();
    await WhosLocalLibrary.shared.ensureLoaded();
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(frameChannel, null);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// 真异步沉降：runAsync 里等真时间放行真 IO，再刷一帧；
  /// until 满足即停（不带条件时两轮就走，避免固定长等把
  /// 单条测试的真时限耗光）。
  Future<void> settleReal(
    WidgetTester tester, {
    bool Function()? until,
    int rounds = 40,
  }) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (until != null && until()) return;
      if (until == null && i >= 1) return;
    }
  }

  Future<LocalStore> newStore() async =>
      LocalStore(await SharedPreferences.getInstance());

  group('线路缓存本体（存/读/覆盖/排序/封顶/删线）', () {
    test('多源各存一份、最近成功排首、同源覆盖、删线', () async {
      final memory = _MemoryCache();
      final cache = memory.cache;
      expect(await cache.linesFor('SNOS-444'), isEmpty);

      memory.nowMs = 1000;
      await cache.recordSuccess(
        'SNOS-444',
        storedLine('avdb', 'AVDB', 'ep-avdb-1'),
      );
      memory.nowMs = 2000;
      await cache.recordSuccess(
        'SNOS-444',
        storedLine('missav', 'MissAV', 'ep-missav-1'),
      );
      var lines = await cache.linesFor('SNOS-444');
      expect(lines.map((line) => line.sourceId), ['missav', 'avdb']);

      // 同源再成功：覆盖旧地址、排位提到最前，总数不涨。
      memory.nowMs = 3000;
      await cache.recordSuccess(
        'SNOS-444',
        storedLine('avdb', 'AVDB', 'ep-avdb-2'),
      );
      lines = await cache.linesFor('SNOS-444');
      expect(lines.map((line) => line.sourceId), ['avdb', 'missav']);
      expect(lines.first.episodes.single.url, 'ep-avdb-2');

      await cache.removeLine('SNOS-444', 'avdb');
      lines = await cache.linesFor('SNOS-444');
      expect(lines.map((line) => line.sourceId), ['missav']);
      await cache.removeLine('SNOS-444', 'missav');
      expect(await cache.linesFor('SNOS-444'), isEmpty);
    });

    test('每作品线路数封顶：只留最近成功的四家', () async {
      final memory = _MemoryCache();
      final cache = memory.cache;
      for (var i = 1; i <= 5; i++) {
        memory.nowMs = i * 1000;
        await cache.recordSuccess(
          'SNOS-444',
          storedLine('src$i', '源$i', 'ep-$i'),
        );
      }
      final lines = await cache.linesFor('SNOS-444');
      expect(lines, hasLength(4));
      expect(lines.map((line) => line.sourceId), [
        'src5',
        'src4',
        'src3',
        'src2',
      ]);
    });

    test('候选详情组装/重建：直链与请求头原样带回', () async {
      final detail = DramaDetail(
        const Drama(id: 'avdb-hit', source: 'avdb', title: 't'),
        [
          Episode({
            'id': 'u1',
            'title': '正片',
            'direct': true,
            'headers': {'Referer': 'https://example.test/'},
          }, 1),
        ],
      );
      final line = cachedLineFromDetail(
        detail: detail,
        sourceId: 'avdb',
        sourceLabel: 'AVDB',
        nowMs: 42,
      );
      final rebuilt = line.toDramaDetail(code: 'SNOS-444');
      expect(rebuilt.episodes.single.id, 'u1');
      expect(rebuilt.episodes.single.raw['direct'], isTrue);
      expect(
        (rebuilt.episodes.single.raw['headers'] as Map)['Referer'],
        'https://example.test/',
      );
    });
  });

  group('详情页线路缓存衔接', () {
    const javdbDrama = Drama(
      id: 'javdb:SNOS-444',
      source: 'javdb',
      sourceId: 'movie-1',
      title: 'SNOS-444 纯 JavDB 作品',
    );

    Future<void> pumpDetail(
      WidgetTester tester, {
      required Drama drama,
      required _AttachRepository repository,
      required LocalStore store,
      DramaDetail? initialDetail,
      ActressLineCache? lineCache,
      ActressPlayChain Function(String avId)? chainBuilder,
    }) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: DetailScreen(
            drama: drama,
            initialDetail: initialDetail,
            repository: repository,
            store: store,
            lineCache: lineCache,
            codeLineChainBuilder: chainBuilder,
            codeLineOnlineProbe: (avId) async => null,
            codeLineSlowProbe: (avId, sourceId) async => null,
            playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
            videoBuilder: (controls) => controls,
          ),
        ),
      );
      await settle(tester);
    }

    testWidgets('缓存命中：直接摆线路开播，搜线链不起跑', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repository = _AttachRepository(javdbDetailFails: true);
      final store = await newStore();
      final memory = _MemoryCache();
      memory.nowMs = 1000;
      await memory.cache.recordSuccess(
        'SNOS-444',
        storedLine('avdb', 'AVDB', 'ep-avdb'),
      );
      var builderCalls = 0;
      await pumpDetail(
        tester,
        drama: javdbDrama,
        initialDetail: DramaDetail(javdbDrama, const []),
        repository: repository,
        store: store,
        lineCache: memory.cache,
        chainBuilder: (avId) {
          builderCalls++;
          return _FakeChain(
            repository: repository,
            store: store,
            avId: avId,
            candidate: ActressPlayCandidate(
              detail: candidateDetail('missav', 'ep-missav'),
              episodeIndex: 0,
            ),
          );
        },
      );
      // 缓存第二优先：命中就摆出来自动开播，不许先跑一遍搜索。
      // （单集作品按 2026-11-24 令不画选集区，没有集数标题可断言。）
      expect(builderCalls, 0);
      expect(find.byType(PlayerScreen), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('搜到没播成功：不落缓存', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repository = _AttachRepository(javdbDetailFails: true);
      final store = await newStore();
      final memory = _MemoryCache();
      await pumpDetail(
        tester,
        drama: javdbDrama,
        initialDetail: DramaDetail(javdbDrama, const []),
        repository: repository,
        store: store,
        lineCache: memory.cache,
        chainBuilder: (avId) => _FakeChain(
          repository: repository,
          store: store,
          avId: avId,
          candidate: ActressPlayCandidate(
            detail: candidateDetail('avdb', 'ep-avdb'),
            episodeIndex: 0,
          ),
        ),
      );
      // 线路已接入并自动开播，但假播放器进度恒为零、起播
      // 成功信号从未触发——只是搜到不许存，防把死线存进去。
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(await memory.cache.linesFor('SNOS-444'), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('播放成功：整份线路落缓存', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repository = _AttachRepository(javdbDetailFails: true);
      final store = await newStore();
      final memory = _MemoryCache();
      await pumpDetail(
        tester,
        drama: javdbDrama,
        initialDetail: DramaDetail(javdbDrama, const []),
        repository: repository,
        store: store,
        lineCache: memory.cache,
        chainBuilder: (avId) => _FakeChain(
          repository: repository,
          store: store,
          avId: avId,
          candidate: ActressPlayCandidate(
            detail: candidateDetail('avdb', 'ep-avdb'),
            episodeIndex: 0,
          ),
        ),
      );
      expect(find.byType(PlayerScreen), findsOneWidget);
      final player = tester.widget<PlayerScreen>(
        find.byType(PlayerScreen),
      );
      expect(player.onPlaybackStarted, isNotNull);
      player.onPlaybackStarted!(
        tester.element(find.byType(PlayerScreen)),
        const PlaybackPlan(url: 'http://127.0.0.1/stream.m3u8'),
        0,
      );
      await settle(tester);
      final lines = await memory.cache.linesFor('SNOS-444');
      expect(lines, hasLength(1));
      expect(lines.single.sourceId, 'avdb');
      expect(lines.single.episodes.single.url, 'ep-avdb');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('缓存死线耗尽：删缓存回落重搜，新线播成功覆盖', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repository = _AttachRepository(javdbDetailFails: true);
      final store = await newStore();
      final memory = _MemoryCache();
      memory.nowMs = 1000;
      await memory.cache.recordSuccess(
        'SNOS-444',
        storedLine('avdb', 'AVDB', 'dead-ep'),
      );
      var builderCalls = 0;
      await pumpDetail(
        tester,
        drama: javdbDrama,
        initialDetail: DramaDetail(javdbDrama, const []),
        repository: repository,
        store: store,
        lineCache: memory.cache,
        chainBuilder: (avId) {
          builderCalls++;
          return _FakeChain(
            repository: repository,
            store: store,
            avId: avId,
            candidate: ActressPlayCandidate(
              detail: candidateDetail('missav', 'ep-missav'),
              episodeIndex: 0,
            ),
          );
        },
      );
      // 先摆的是缓存死线，搜线链还没起跑。
      expect(builderCalls, 0);
      var player = tester.widget<PlayerScreen>(
        find.byType(PlayerScreen),
      );
      expect(player.onPlaybackExhausted, isNotNull);
      // 耗尽回调是 void 签名（异步回落在内部跑），调完靠
      // settle 把微任务链泵完。
      player.onPlaybackExhausted!(
        tester.element(find.byType(PlayerScreen)),
      );
      await settle(tester);
      // 死线缓存已删、回落真搜线、新线接入开播。
      expect(builderCalls, 1);
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(await memory.cache.linesFor('SNOS-444'), isEmpty);
      // 新线播成功 → 覆盖成新缓存（只剩 missav 一家）。
      player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
      player.onPlaybackStarted!(
        tester.element(find.byType(PlayerScreen)),
        const PlaybackPlan(url: 'http://127.0.0.1/stream.m3u8'),
        0,
      );
      await settle(tester);
      final lines = await memory.cache.linesFor('SNOS-444');
      expect(lines.map((line) => line.sourceId), ['missav']);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('数据库线路在场：缓存不抢先、搜线链不起跑', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repository = _AttachRepository(javdbDetailFails: false);
      final store = await newStore();
      final memory = _MemoryCache();
      memory.nowMs = 1000;
      await memory.cache.recordSuccess(
        'SNOS-444',
        storedLine('avdb', 'AVDB', 'ep-avdb'),
      );
      var builderCalls = 0;
      await pumpDetail(
        tester,
        drama: const Drama(
          id: 'local:SNOS-444',
          source: 'local',
          sourceId: 'SNOS-444',
          title: 'SNOS-444 库内片名',
        ),
        repository: repository,
        store: store,
        lineCache: memory.cache,
        chainBuilder: (avId) {
          builderCalls++;
          return _FakeChain(
            repository: repository,
            store: store,
            avId: avId,
          );
        },
      );
      // 数据库第一优先：库里 2 集照旧，缓存原样不动。
      expect(builderCalls, 0);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(find.text('选集 · 2 集'), findsOneWidget);
      final lines = await memory.cache.linesFor('SNOS-444');
      expect(lines.map((line) => line.sourceId), ['avdb']);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('多源缓存：最近成功的那家当主线，其余追加', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final repository = _AttachRepository(javdbDetailFails: true);
      final store = await newStore();
      final memory = _MemoryCache();
      memory.nowMs = 1000;
      await memory.cache.recordSuccess(
        'SNOS-444',
        storedLine('avdb', 'AVDB', 'ep-avdb'),
      );
      memory.nowMs = 2000;
      await memory.cache.recordSuccess(
        'SNOS-444',
        storedLine('missav', 'MissAV', 'ep-missav'),
      );
      await pumpDetail(
        tester,
        drama: javdbDrama,
        initialDetail: DramaDetail(javdbDrama, const []),
        repository: repository,
        store: store,
        lineCache: memory.cache,
        chainBuilder: null,
      );
      // missav 最近成功 → 主线（集标题原样）；avdb 追加
      // （集标题带来源名前缀）。两家合起来 2 集。选集区
      // 默认折叠，展开后才看得到集标题。
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(find.text('选集 · 2 集'), findsOneWidget);
      await tester.tap(find.text('选集 · 2 集'));
      await settle(tester);
      expect(find.text('正片'), findsOneWidget);
      expect(find.text('AVDB 正片'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('入口路由统一作品形态', () {
    testWidgets('openActressWorkDrama：有番号进统一详情页', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await newStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(body: Center(child: Text('入口'))),
        ),
      );
      final context = tester.element(find.text('入口'));
      // 注意两件：打开函数内部等的是推页面的 Future（关页
      // 才回），不能直接 await；它内部的取库路含真文件 IO，
      // 假区里等不到，要靠 settleReal 的 runAsync 段放行。
      bool? opened;
      unawaited(
        openActressWorkDrama(
          context,
          drama: const Drama(
            id: 'nvku:JUQ-558',
            source: 'nvku',
            sourceId: 'JUQ-558',
            title: 'JUQ-558 某作品',
            tags: ['JUQ-558'],
          ),
          database: MemoryActressDatabase(),
          repository: FixtureRepository(),
          store: store,
        ).then((value) => opened = value),
      );
      await settleReal(
        tester,
        until: () => find.byType(DetailScreen).evaluate().isNotEmpty,
      );
      expect(find.byType(DetailScreen), findsOneWidget);
      await tester.pageBack();
      await settleReal(tester, until: () => opened != null);
      expect(opened, isTrue);
    });

    testWidgets('openActressWorkDrama：无番号回 false 不开页', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await newStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(body: Center(child: Text('入口'))),
        ),
      );
      final context = tester.element(find.text('入口'));
      const plain = Drama(
        id: 'nvku:1001',
        source: 'nvku',
        sourceId: '1001',
        title: '普通条目没有番号',
      );
      expect(isActressWorkDrama(plain), isFalse);
      final opened = await openActressWorkDrama(
        context,
        drama: plain,
        database: MemoryActressDatabase(),
        repository: FixtureRepository(),
        store: store,
      );
      expect(opened, isFalse);
      await settle(tester);
      expect(find.byType(DetailScreen), findsNothing);
    });

    testWidgets('演员库首页网格点卡：进统一详情页（不是站源旧详情）',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      NvkuEntryCache.clearForTest();
      final store = await newStore();
      final db = MemoryActressDatabase();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ActressNvkuPage(
            repository: _NvkuRepository(),
            store: store,
            database: db,
            filmService: _EmptyFilmService(database: db),
            // 2026-11-29 新框架：首页作品主体是本地库，
            // 网格作品从本地夹具出（旧口径走 nvku 在线目录）。
            localLibrary: WhosLocalLibrary.fromWorks(const [
              WhosLocalWork(
                id: 'w-juq558',
                title: 'JUQ-558 网格作品',
                code: 'JUQ-558',
                brand: 'juq',
                cover: 'https://img.example/juq558.jpg',
              ),
            ]),
          ),
        ),
      );
      await settleReal(
        tester,
        until: () => find.text('JUQ-558 网格作品').evaluate().isNotEmpty,
      );
      expect(find.text('JUQ-558 网格作品'), findsOneWidget);
      await tester.tap(find.text('JUQ-558 网格作品'));
      await settleReal(
        tester,
        until: () => find.byType(DetailScreen).evaluate().isNotEmpty,
      );
      // 作品形态：统一 DetailScreen 开页（旧站源形态是直进
      // 播放器、根本没有详情页）。
      expect(find.byType(DetailScreen), findsOneWidget);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('演员库底部导航删除（2026-11-29 追加令）', () {
    testWidgets('无底部导航；顶部入口行点按到达女优与收藏', (tester) async {
      SharedPreferences.setMockInitialValues({});
      NvkuEntryCache.clearForTest();
      final store = await newStore();
      final db = MemoryActressDatabase();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ActressNvkuPage(
            repository: FixtureRepository(),
            store: store,
            database: db,
            filmService: _EmptyFilmService(database: db),
          ),
        ),
      );
      await settleReal(
        tester,
        until: () => find
            .byKey(const ValueKey('nvku-entrance-actress'))
            .evaluate()
            .isNotEmpty,
      );
      // 底部三键整条不存在；页面级入口行四键常驻。
      expect(find.byKey(const ValueKey('nvku-tab-0')), findsNothing);
      expect(find.byKey(const ValueKey('nvku-tab-1')), findsNothing);
      expect(find.byKey(const ValueKey('nvku-tab-2')), findsNothing);
      expect(
        find.byKey(const ValueKey('nvku-entrance-all')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('nvku-entrance-actress')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('nvku-entrance-fav')),
        findsOneWidget,
      );
      // 顶部「女优」→ 演员名单页。
      await tester.tap(find.byKey(const ValueKey('nvku-entrance-actress')));
      await settleReal(
        tester,
        until: () => find.byType(ActressListPage).evaluate().isNotEmpty,
      );
      expect(find.byType(ActressListPage), findsOneWidget);
      // 顶部「收藏」→ 收藏页（空态文案）。
      await tester.tap(find.byKey(const ValueKey('nvku-entrance-fav')));
      await settleReal(
        tester,
        until: () =>
            find.text('还没有收藏，点卡片右上角的星').evaluate().isNotEmpty,
      );
      expect(find.text('还没有收藏，点卡片右上角的星'), findsOneWidget);
      expect(find.byType(ActressListPage), findsNothing);
      // 顶部「全部」→ 回首页流。
      await tester.tap(find.byKey(const ValueKey('nvku-entrance-all')));
      await settleReal(
        tester,
        until: () =>
            find.text('还没有收藏，点卡片右上角的星').evaluate().isEmpty,
      );
      expect(find.text('还没有收藏，点卡片右上角的星'), findsNothing);
      expect(
        find.byKey(const ValueKey('nvku-entrance-all')),
        findsOneWidget,
      );
    }, timeout: const Timeout(Duration(minutes: 3)));
  });

  group('最新上架自动加载（2026-11-29 追加令）', () {
    testWidgets('分类取数卡住时首屏不等它：未点按即出列表', (tester) async {
      SharedPreferences.setMockInitialValues({});
      NvkuEntryCache.clearForTest();
      final store = await newStore();
      final db = MemoryActressDatabase();
      final repository = _BlockingCategoriesRepository();
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: ActressNvkuPage(
            repository: repository,
            store: store,
            database: db,
            filmService: _EmptyFilmService(database: db),
            // 新框架：首屏作品主体是本地库（本地夹具出），
            // 在线目录只剩分类那一路会被 gate 卡住。
            localLibrary: WhosLocalLibrary.fromWorks(const [
              WhosLocalWork(
                id: 'w-juq558',
                title: 'JUQ-558 网格作品',
                code: 'JUQ-558',
                brand: 'juq',
                cover: 'https://img.example/juq558.jpg',
              ),
            ]),
          ),
        ),
      );
      // 全程没点按任何东西：最新上架首屏自己加载出来。
      // 旧串行口径下作品请求排在分类取数之后，分类不回来
      // 这一步永远等不到、会耗尽 settleReal 的轮次。
      await settleReal(
        tester,
        until: () => find.text('JUQ-558 网格作品').evaluate().isNotEmpty,
      );
      expect(find.text('JUQ-558 网格作品'), findsOneWidget);
      // 启动链随后推进到分类那步、且它还卡着——列表是在
      // 分类回来之前就出的，不是等分类顺带出的。
      await settleReal(
        tester,
        until: () => repository.categoriesCalls >= 1,
      );
      expect(repository.categoriesCalls, 1);
      expect(repository.categoriesGate.isCompleted, isFalse);
      expect(find.text('JUQ-558 网格作品'), findsOneWidget);
      // 分类放行后列表不受影响。分类胶囊行是静态框架先行
      // （2026-11-30 10:56 口径：只删女优一览/女优排行，
      // 其余恢复）——胶囊不等映射、放行前后都在，映射只
      // 决定点开分类时本地段取哪些作品。
      repository.categoriesGate.complete(const [
        CatalogCategory('c0', '有码 · 100'),
      ]);
      await settleReal(tester, until: () => false, rounds: 8);
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:release')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('nvku-chip-missav:actresses')),
        findsNothing,
      );
      expect(find.text('JUQ-558 网格作品'), findsOneWidget);
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
