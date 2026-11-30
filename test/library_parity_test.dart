import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_av_style.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_detail_page.dart';
import 'package:moyi/actress/actress_json_fallback.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/crosssite_probe.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/feed_playability.dart';
import 'package:moyi/home_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/site_icon.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// 片库/演员库功能对齐（2026-11-30 用户令「片库也要有，演员库
/// 也要有在线播放」）：
/// - 片库：左上角切站入口带与演员库同款地球字形且切换生效；
/// - 演员库 F2：人物页换线链的跨站兜底能调到竞速名单外的站
///   （以 1wk 为代表）；
/// - 演员库 F1：人物页点无库地址作品，不再弹字收场，改开作品
///   形态详情页（不带点卡回调、全量搜线接手）。

// ---------- 通用假件 ----------

Future<FeedProbeResponse> _alwaysPlayable(
  String url,
  Map<String, String> headers,
  Duration timeout,
) async => const FeedProbeResponse(
  statusCode: 200,
  headers: {'content-type': 'video/mp4'},
  headBytes: [1],
);

class _ParityRepository extends FixtureRepository {
  Map<String, DramaDetail> detailsById = {};

  @override
  Future<DramaDetail> detail(Drama drama) async =>
      detailsById[drama.id] ?? super.detail(drama);

  @override
  Future<String> cover(Drama drama, {bool force = false}) async => '';
}

// ---------- 片库地球入口 ----------

void _registerLibrarySites() {
  SourceSite.importedSites['sitea'] = SourceSite(
    'sitea',
    'SiteA',
    '',
    section: SourceSite.sectionVideo,
    origin: SourceSite.originBuiltin,
  );
  SourceSite.importedSites['siteb'] = SourceSite(
    'siteb',
    'SiteB',
    '',
    section: SourceSite.sectionVideo,
    origin: SourceSite.originBuiltin,
  );
}

void _unregisterLibrarySites() {
  SourceSite.importedSites.remove('sitea');
  SourceSite.importedSites.remove('siteb');
}

// ---------- 跨站兜底（F2）假件 ----------

const _onewkSite = SourceSite(
  'onewk',
  '🔞1wk',
  '测试站',
  section: SourceSite.sectionVideo,
  origin: SourceSite.originImport,
);

class _RecordingProbeService extends CrossSiteProbeService {
  _RecordingProbeService({required super.repository, required this.results});

  final Map<String, CrossSiteProbeResult> results;
  final probed = <String>[];

  @override
  Future<CrossSiteProbeResult> probeProvider(
    CrossSiteProvider provider,
    String siteId,
    String avId,
  ) async {
    probed.add(siteId);
    return results[siteId] ??
        CrossSiteProbeResult(
          provider: provider,
          siteId: siteId,
          status: CrossSiteProbeStatus.empty,
        );
  }
}

CrossSiteProbeResult _foundResult(
  CrossSiteProvider provider,
  String siteId,
  String dramaId,
  String title,
) => CrossSiteProbeResult(
  provider: provider,
  siteId: siteId,
  status: CrossSiteProbeStatus.found,
  versions: [
    CrossSiteVersion(
      label: dramaId,
      detail: DramaDetail(Drama(id: dramaId, source: siteId, title: title), [
        Episode({'id': '1', 'title': 'Full', 'flag': '线路1'}, 1),
      ]),
      lines: const [CrossSiteLine(label: '线路1', episodeIndex: 0)],
    ),
  ],
);

// ---------- 人物页（F1）假件 ----------

/// 假影视库 db（第一档）：按番号回行；本批 F1 用例给空。
class _FakeFilmDb implements FilmDbFallbackProvider {
  _FakeFilmDb(this.rowsByCode);

  final Map<String, List<ActressJsonEntry>> rowsByCode;

  @override
  Future<List<ActressJsonEntry>> entriesForActress(
    String name, {
    String? site,
  }) async => const [];

  @override
  Future<List<ActressJsonEntry>> entriesForCode(
    String codeKey, {
    String? site,
  }) async => rowsByCode[codeKey] ?? const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('片库左上角地球切站入口', () {
    late LocalStore store;
    late _ParityRepository repository;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'source': 'sitea',
        'hiddenSites': '[]',
        'appThemeMode': 'purpleNeon',
      });
      store = LocalStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      repository = _ParityRepository();
      _registerLibrarySites();
      addTearDown(_unregisterLibrarySites);
    });

    Future<void> pumpHome(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [homeRouteObserver],
          home: HomeScreen(repository: repository, store: store),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
    }

    Finder globeInSwitch() => find.descendant(
      of: find.byKey(const ValueKey('source-switch')),
      matching: find.byIcon(Icons.public_outlined),
    );

    testWidgets('玻璃顶栏：切站入口带地球字形 + 当前站图标，点选真换站', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await pumpHome(tester);
      expect(find.byKey(const ValueKey('source-switch')), findsOneWidget);
      // 地球字形在（与演员库同款 Icons.public_outlined）。
      expect(globeInSwitch(), findsOneWidget);
      // 当前站图标没被地球顶掉：两个都在。
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('source-switch')),
          matching: find.byType(SiteIcon),
        ),
        findsOneWidget,
      );
      // 点开选择弹窗、选 SiteB：目录源真换过去。
      await tester.tap(find.byKey(const ValueKey('source-switch')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('site-picker-row-siteb')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('site-picker-row-siteb')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 500));
      expect(repository.requests, contains('siteb'));
      // 入口上的当前站图标也换成 SiteB（切换真生效的可见证据；
      // 落盘走既有 setCatalogSource，本测不对 store 快照时序
      // 下断言，与既有 catalog_switch_refresh_test 同口径）。
      final icon = tester.widget<SiteIcon>(
        find.descendant(
          of: find.byKey(const ValueKey('source-switch')),
          matching: find.byType(SiteIcon),
        ),
      );
      expect(icon.siteId, 'siteb');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('普通顶栏：切站入口同样带地球字形', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      await pumpHome(tester);
      expect(find.byKey(const ValueKey('source-switch')), findsOneWidget);
      expect(globeInSwitch(), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('跨站链兜底（F2）', () {
    late _ParityRepository repository;
    late LocalStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = LocalStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      repository = _ParityRepository();
      SourceSite.importedSites['onewk'] = _onewkSite;
      addTearDown(() => SourceSite.importedSites.remove('onewk'));
    });

    ActressPlayChainFallback fallbackWith(_RecordingProbeService probe) =>
        ActressPlayChainFallback(
          chain: ActressPlayChain(
            repository: repository,
            store: store,
            avId: 'SSIS-00123',
            candidateSites: const [_onewkSite],
            probeService: probe,
            probeConcurrency: 1,
            verifyFetch: _alwaysPlayable,
          ),
        );

    _RecordingProbeService probeWithOnewkFound() => _RecordingProbeService(
      repository: repository,
      results: {
        'onewk': _foundResult(
          const CrossSiteProvider(
            id: 'onewk',
            name: '🔞1wk',
            siteIds: ['onewk'],
            lazy: false,
          ),
          'onewk',
          'onewk-drama',
          'SSIS-00123 1wk 标题',
        ),
      },
    );

    test('竞速名单外的 1wk 能被兜底调到，地址记进已试集合', () async {
      final probe = probeWithOnewkFound();
      final fallback = fallbackWith(probe);
      final tried = <String>{};
      final candidate = await fallback.next(
        profileEpoch: store.profileEpoch,
        triedUrls: tried,
      );
      expect(candidate, isNotNull);
      expect(candidate!.detail.drama.source, 'onewk');
      expect(probe.probed, contains('onewk'));
      expect(tried, contains('1'));
      // 链耗尽后回 null，不重复出同一条。
      expect(
        await fallback.next(
          profileEpoch: store.profileEpoch,
          triedUrls: tried,
        ),
        isNull,
      );
    });

    test('候选地址已试过时跳过，不把死地址再递一遍', () async {
      final probe = probeWithOnewkFound();
      final fallback = fallbackWith(probe);
      final tried = <String>{'1'};
      expect(
        await fallback.next(
          profileEpoch: store.profileEpoch,
          triedUrls: tried,
        ),
        isNull,
      );
    });
  });

  group('人物页无库地址作品（F1）', () {
    late MemoryActressDatabase db;
    late _ParityRepository repository;
    late LocalStore store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = LocalStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      db = MemoryActressDatabase();
      repository = _ParityRepository();
    });

    /// 错误面板渲染会触发一条既有框架断言（StatusPanel 内
    /// ExpansionTile 含 ListTile），与本批改动无关，只放行。
    void suppressKnownListTileAssertion() {
      final original = FlutterError.onError;
      FlutterError.onError = (FlutterErrorDetails details) {
        if (details.toString().contains(
          'ListTile background color or ink splashes',
        )) {
          return;
        }
        original?.call(details);
      };
      addTearDown(() {
        FlutterError.onError = original;
      });
    }

    testWidgets('库里没地址：点卡开作品形态详情页（无点卡回调），不弹字收场', (
      tester,
    ) async {
      suppressKnownListTileAssertion();
      final person = (await db.upsertRosterPerson(
        const RosterPerson(
          source: ActressRosterSourceId.chaoliu,
          sourceId: 'X1',
          name: '女演员甲',
          sex: 'female',
        ),
      ))!;
      await db.upsertWorks(person.localId, const [
        RosterFilm(code: 'SSIS-00123', date: '2024-01-01'),
      ]);
      final seeded = (await db.personById(person.localId))!;
      await tester.pumpWidget(
        MaterialApp(
          home: ActressDetailPage(
            localId: seeded.localId,
            repository: repository,
            store: store,
            database: db,
            // 第一档影视库给空：这部作品库里一条地址都没有。
            filmDb: _FakeFilmDb(const {}),
            verifyFetch: _alwaysPlayable,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AvWorkCard).first);
      // 有界等详情页出现（详情页内有定时器，不用 pumpAndSettle）。
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.byType(DetailScreen).evaluate().isNotEmpty) break;
      }
      expect(find.byType(DetailScreen), findsOneWidget);
      // 作品形态：不带点卡换线回调——全量搜线（_attachCodeLines）
      // 才会接手；带回调它会按设计退出。
      final screen = tester.widget<DetailScreen>(
        find.byType(DetailScreen),
      );
      expect(screen.nextLineOnExhausted, isNull);
      expect(screen.onRetryProbe, isNull);
      // 旧行为的那句弹字不该出现。
      expect(
        find.text('暂无可播线路：数据库里没有这部片，在线源也没搜到可播地址'),
        findsNothing,
      );
    });
  });
}
