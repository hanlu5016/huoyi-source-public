import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/drive_media_wall.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/multimedia_screen.dart';
import 'package:moyi/resume_playback.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const _pan115 = SourceSite('cloud:pan115', '115网盘', '');
const _quark = SourceSite('cloud:quark', '夸克网盘', '');

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.root);

  final String root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

ScrapeRecord _record({
  required String key,
  required ScrapeKind kind,
  required int updatedAtMs,
  String status = 'scraped',
  ScrapedMeta? meta,
  String fingerprint = '',
  String? fileName,
}) => ScrapeRecord(
  key: key,
  fileName: fileName ?? key,
  kind: kind,
  code: '',
  status: status,
  updatedAtMs: updatedAtMs,
  meta: meta,
  fingerprint: fingerprint,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('墙面数据投影（纯逻辑）', () {
    final now = DateTime.now().millisecondsSinceEpoch;
    final records = [
      _record(
        key: 'pan115:m1',
        kind: ScrapeKind.normal,
        updatedAtMs: now - 1000,
        fingerprint: 'pan115|m1|电影A.mp4',
        meta: const ScrapedMeta(
          title: '电影甲',
          coverUrl: 'https://img.example/m1.jpg',
          fanartUrl: 'https://img.example/m1f.jpg',
          rating: 8.5,
          year: '2024',
          mediaType: 'movie',
          genres: ['动作', '冒险'],
        ),
      ),
      _record(
        key: 'pan115:e1',
        kind: ScrapeKind.coded,
        updatedAtMs: now - 2000,
        fingerprint: 'pan115|e1|ABC-123.mp4',
        meta: const ScrapedMeta(
          title: '有码作品一',
          coverUrl: 'https://img.example/e1.jpg',
          releaseDate: '2023-05-01',
          code: 'ABC-123',
        ),
      ),
      _record(
        key: 'quark:d1',
        kind: ScrapeKind.guochan,
        updatedAtMs: now - 3000,
        fingerprint: 'quark|d1|国产片.mp4',
        meta: const ScrapedMeta(
          title: '国产片一',
          coverUrl: 'https://img.example/d1.jpg',
          rating: 7.0,
        ),
      ),
      // 没刮成：不上墙。
      _record(
        key: 'pan115:z9',
        kind: ScrapeKind.unknown,
        updatedAtMs: now - 500,
        status: 'failed',
      ),
      // 刮成但元数据不齐（缺封面）：不上墙。
      _record(
        key: 'pan115:z8',
        kind: ScrapeKind.normal,
        updatedAtMs: now - 400,
        fingerprint: 'pan115|z8|x.mp4',
        meta: const ScrapedMeta(title: '只有标题'),
      ),
    ];

    test('只收刮成且元数据齐的，按更新倒序', () {
      final entries = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: const {},
      );
      expect(entries.map((e) => e.record.key), [
        'pan115:m1',
        'pan115:e1',
        'quark:d1',
      ]);
    });

    test('隐藏集合（虚拟集中广告）不上墙', () {
      final entries = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: {'pan115:e1'},
      );
      expect(entries.map((e) => e.record.key), ['pan115:m1', 'quark:d1']);
    });

    test('选中单家网盘时只出那家；未在册网盘不出', () {
      final only = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: const {},
        onlyProvider: 'quark',
      );
      expect(only.map((e) => e.record.key), ['quark:d1']);
      final loggedOut = buildWallEntries(
        records,
        providers: {'pan115'},
        hiddenKeys: const {},
      );
      expect(loggedOut.map((e) => e.record.key), ['pan115:m1', 'pan115:e1']);
    });

    test('分组按分型优先序，组名走现行分型中文名', () {
      final entries = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: const {},
      );
      final groups = groupWallEntries(entries);
      // 国产（guochan）优先序在有码/影视之前。
      expect(groups.map((g) => g.$1), [
        ScrapeKind.guochan,
        ScrapeKind.coded,
        ScrapeKind.normal,
      ]);
    });

    test('大图选条：评分降序优先，有 fanart 用 fanart 否则封面', () {
      final entries = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: const {},
      );
      final heroes = heroWallEntries(entries);
      expect(heroes.first.record.key, 'pan115:m1');
      expect(heroes.first.backdrop, 'https://img.example/m1f.jpg');
      final e1 = heroes.firstWhere((e) => e.record.key == 'pan115:e1');
      expect(e1.backdrop, 'https://img.example/e1.jpg');
      expect(e1.rating, 0);
    });

    test('条目字段：年份回落发行日期、类型词、年份类型行', () {
      final entries = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: const {},
      );
      final m1 = entries.firstWhere((e) => e.record.key == 'pan115:m1');
      expect(m1.providerId, 'pan115');
      expect(m1.year, '2024');
      expect(m1.typeLabel, '电影');
      expect(m1.heroLine, '2024 · 电影 · 动作 · 冒险');
      final e1 = entries.firstWhere((e) => e.record.key == 'pan115:e1');
      expect(e1.year, '2023');
      expect(e1.typeLabel, '有码');
      expect(e1.heroLine, '2023 · 有码');
    });

    test('广告计数按在册网盘与选中家过滤', () {
      expect(
        countWallAds(
          {'pan115:a1', 'quark:a2', 'baidu:a3'},
          providers: {'pan115', 'quark'},
        ),
        2,
      );
      expect(
        countWallAds(
          {'pan115:a1', 'quark:a2'},
          providers: {'pan115', 'quark'},
          onlyProvider: 'quark',
        ),
        1,
      );
    });

    ResumePointSnapshot point({
      required String source,
      required String workId,
      int episode = 1,
      double position = 300,
      double duration = 600,
      int updatedAtMs = 1000,
    }) => ResumePointSnapshot(
      scopeId: '$source|$workId',
      source: source,
      workId: workId,
      episodeNumber: episode,
      position: position,
      duration: duration,
      updatedAtMs: updatedAtMs,
    );

    test('继续观看：只认网盘断点且对得上墙面条目，同作品取最晚一条', () {
      final entries = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: const {},
      );
      final continues = buildContinueEntries(entries, [
        point(source: 'cloud:pan115', workId: 'pan115:m1', updatedAtMs: 100),
        point(
          source: 'cloud:pan115',
          workId: 'pan115:m1',
          episode: 3,
          updatedAtMs: 300,
        ),
        point(source: 'cloud:pan115', workId: 'pan115:e1', updatedAtMs: 200),
        // 非网盘来源的断点不进网盘墙。
        point(source: 'hongguo', workId: 'pan115:e1', updatedAtMs: 999),
        // 对不上墙面条目（没刮削封面）的断点不呈现。
        point(source: 'cloud:pan115', workId: 'pan115:nope', updatedAtMs: 888),
      ]);
      expect(continues.map((c) => c.entry.record.key), [
        'pan115:m1',
        'pan115:e1',
      ]);
      expect(continues.first.point.episodeNumber, 3);
      expect(continues.first.progress, 0.5);
      expect(continues.first.label, '第3集 · 已看 50%');
    });

    test('按库分组：组序按网盘顺序表，组内保持更新倒序', () {
      final entries = buildWallEntries(
        records,
        providers: {'pan115', 'quark'},
        hiddenKeys: const {},
      );
      final drives = groupWallEntriesByDrive(entries, ['quark', 'pan115']);
      expect(drives.map((d) => d.$1), ['quark', 'pan115']);
      expect(drives.last.$2.map((e) => e.record.key), [
        'pan115:m1',
        'pan115:e1',
      ]);
    });
  });

  group('海报墙部件', () {
    WallEntry entry(String key, ScrapeKind kind, double rating, int at) =>
        WallEntry(
          _record(
            key: key,
            kind: kind,
            updatedAtMs: at,
            fingerprint: '${key.split(':').first}|x|f',
            meta: ScrapedMeta(
              title: '片名$key',
              coverUrl: 'https://img.example/$key.jpg',
              rating: rating,
              year: '2024',
              mediaType: 'movie',
            ),
          ),
        );

    Future<void> pumpWall(
      WidgetTester tester, {
      required List<WallEntry> entries,
      int adCount = 0,
      List<WallContinueEntry> continueEntries = const [],
      Map<String, String> driveNames = const {},
      List<String> driveOrder = const [],
      ValueChanged<WallEntry>? onOpenEntry,
      void Function(String, List<WallEntry>)? onOpenList,
      VoidCallback? onOpenAds,
    }) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DriveMediaWall(
              entries: entries,
              repository: FixtureRepository(),
              onOpenEntry: onOpenEntry ?? (_) {},
              onOpenList: onOpenList ?? (_, _) {},
              continueEntries: continueEntries,
              driveNames: driveNames,
              driveOrder: driveOrder,
              adCount: adCount,
              onOpenAds: onOpenAds,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('有真评分才显角标：8.5 显、0 不显', (tester) async {
      await pumpWall(
        tester,
        entries: [entry('pan115:a', ScrapeKind.normal, 8.5, 2000)],
      );
      expect(find.text('★ 8.5'), findsOneWidget);
      await pumpWall(
        tester,
        entries: [entry('pan115:b', ScrapeKind.normal, 0, 2000)],
      );
      expect(find.textContaining('★'), findsNothing);
    });

    testWidgets('分组卡显分型名与条数，点卡回组', (tester) async {
      String? openedTitle;
      await pumpWall(
        tester,
        entries: [
          entry('pan115:a', ScrapeKind.coded, 0, 2000),
          entry('pan115:b', ScrapeKind.coded, 0, 1000),
        ],
        onOpenList: (title, _) => openedTitle = title,
      );
      expect(find.text('有码'), findsWidgets);
      expect(find.text('2 部'), findsWidgets);
      await tester.drag(
        find.byKey(const ValueKey('drive-media-wall')),
        const Offset(0, -300),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wall-group-coded')));
      expect(openedTitle, '有码');
    });

    testWidgets('继续观看段：有真断点才显，带进度与集数，点卡回条目', (
      tester,
    ) async {
      final e = entry('pan115:a', ScrapeKind.normal, 0, 2000);
      WallEntry? opened;
      await pumpWall(
        tester,
        entries: [e],
        onOpenEntry: (entry) => opened = entry,
      );
      expect(find.text('继续观看'), findsNothing);
      await pumpWall(
        tester,
        entries: [e],
        continueEntries: [
          WallContinueEntry(
            entry: e,
            point: const ResumePointSnapshot(
              scopeId: 'cloud:pan115|pan115:a',
              source: 'cloud:pan115',
              workId: 'pan115:a',
              episodeNumber: 2,
              position: 300,
              duration: 600,
              updatedAtMs: 5000,
            ),
          ),
        ],
        onOpenEntry: (entry) => opened = entry,
      );
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.text('第2集 · 已看 50%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wall-continue-pan115:a')));
      expect(opened?.record.key, 'pan115:a');
    });

    testWidgets('按库分组：各网盘成段，点头行回该库整页', (tester) async {
      String? openedTitle;
      await pumpWall(
        tester,
        entries: [
          entry('pan115:a', ScrapeKind.normal, 0, 2000),
          entry('quark:b', ScrapeKind.normal, 0, 1000),
        ],
        driveNames: const {'pan115': '115网盘', 'quark': '夸克网盘'},
        driveOrder: const ['pan115', 'quark'],
        onOpenList: (title, _) => openedTitle = title,
      );
      await tester.drag(
        find.byKey(const ValueKey('drive-media-wall')),
        const Offset(0, -500),
      );
      await tester.pump();
      expect(find.text('媒体库'), findsOneWidget);
      expect(find.text('115网盘'), findsOneWidget);
      expect(find.text('夸克网盘'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wall-drive-pan115')));
      expect(openedTitle, '115网盘');
    });

    testWidgets('广告入口：有条数才出现，点它回宿主', (tester) async {
      var adsTapped = false;
      await pumpWall(
        tester,
        entries: [entry('pan115:a', ScrapeKind.normal, 0, 1000)],
        adCount: 3,
        onOpenAds: () => adsTapped = true,
      );
      expect(find.byKey(const ValueKey('wall-group-ads')), findsOneWidget);
      expect(find.text('3 条'), findsOneWidget);
      await tester.drag(
        find.byKey(const ValueKey('drive-media-wall')),
        const Offset(0, -300),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wall-group-ads')));
      expect(adsTapped, isTrue);
      await pumpWall(
        tester,
        entries: [entry('pan115:a', ScrapeKind.normal, 0, 1000)],
      );
      expect(find.byKey(const ValueKey('wall-group-ads')), findsNothing);
    });

    testWidgets('最近更新点海报回条目', (tester) async {
      WallEntry? opened;
      await pumpWall(
        tester,
        entries: [entry('pan115:a', ScrapeKind.normal, 0, 1000)],
        onOpenEntry: (e) => opened = e,
      );
      await tester.drag(
        find.byKey(const ValueKey('drive-media-wall')),
        const Offset(0, -300),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wall-recent-pan115:a')));
      expect(opened?.record.key, 'pan115:a');
    });
  });

  group('网盘屏海报墙', () {
    late Directory docsDir;

    setUp(() async {
      docsDir = await Directory.systemTemp.createTemp('wall_docs_');
      PathProviderPlatform.instance = _FakePathProvider(docsDir.path);
      // 后台自动队列单例用的是文档目录里那份落盘库：预写成
      // 「全部页内条目已刮成且新鲜」（指纹与队列计算口径逐字
      // 对齐），队列投喂时全被新鲜度跳过——测试里不让它真跑
      // 链、更不许它排重试唤醒钟残留到用例结束。
      final runnerStore = ScrapeStore.atPath(
        '${docsDir.path}/cloud_scrape_store.json',
      );
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final (key, fingerprint) in [
        ('pan115:f1', '|pan115:f1|剧集'),
        ('pan115:e1', '|pan115:e1|仙剑 第1集.mp4'),
        ('pan115:e2', '|pan115:e2|仙剑 第2集.mp4'),
        ('pan115:m1', '|pan115:m1|电影A.mp4'),
        ('pan115:s1', '|pan115:s1|仙剑外传.mp4'),
        ('quark:d1', '|quark:d1|纪录片.mp4'),
      ]) {
        await runnerStore.put(
          _record(
            key: key,
            kind: ScrapeKind.unknown,
            updatedAtMs: now,
            fingerprint: fingerprint,
          ),
        );
      }
    });

    tearDown(() async {
      if (await docsDir.exists()) await docsDir.delete(recursive: true);
    });

    Future<LocalStore> makeStore() async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
      return store;
    }

    /// 种子库：记录都用「刚刚」的更新时间——屏内刮削服务按
    /// 新鲜度跳过已刮成的，不会把种子覆盖掉。
    Future<ScrapeStore> seededStore({bool withRecords = true}) async {
      final store = ScrapeStore.inMemory();
      if (!withRecords) return store;
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.put(
        _record(
          key: 'pan115:m1',
          kind: ScrapeKind.normal,
          updatedAtMs: now,
          fingerprint: 'pan115|pan115:m1|电影A.mp4',
          meta: const ScrapedMeta(
            title: '电影甲',
            coverUrl: 'https://img.example/m1.jpg',
            fanartUrl: 'https://img.example/m1f.jpg',
            rating: 8.5,
            year: '2024',
            mediaType: 'movie',
          ),
        ),
      );
      await store.put(
        _record(
          key: 'pan115:e1',
          kind: ScrapeKind.coded,
          updatedAtMs: now - 1000,
          fingerprint: 'pan115|pan115:e1|仙剑 第1集.mp4',
          meta: const ScrapedMeta(
            title: '有码作品一',
            coverUrl: 'https://img.example/e1.jpg',
            releaseDate: '2023-05-01',
          ),
        ),
      );
      await store.put(
        _record(
          key: 'pan115:x9',
          kind: ScrapeKind.coded,
          updatedAtMs: now - 2000,
          fingerprint: 'pan115|pan115:x9|冷开片.mp4',
          fileName: '冷开片.mp4',
          meta: const ScrapedMeta(
            title: '冷开作品',
            coverUrl: 'https://img.example/x9.jpg',
          ),
        ),
      );
      await store.put(
        _record(
          key: 'quark:d1',
          kind: ScrapeKind.normal,
          updatedAtMs: now - 3000,
          fingerprint: 'quark|quark:d1|纪录片.mp4',
          meta: const ScrapedMeta(
            title: '纪录真名',
            coverUrl: 'https://img.example/d1.jpg',
            rating: 7.0,
            year: '2022',
            mediaType: 'movie',
          ),
        ),
      );
      await store.put(
        _record(
          key: 'pan115:z9',
          kind: ScrapeKind.unknown,
          updatedAtMs: now,
          status: 'failed',
        ),
      );
      return store;
    }

    Future<void> pumpScreen(
      WidgetTester tester, {
      required _WallFakeRepository repository,
      required ScrapeStore store,
      LocalStore? localStore,
      List<SourceSite> driveSites = const [_pan115, _quark],
      void Function(Drama)? onOpenDrama,
    }) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MultimediaScreen(
              repository: repository,
              store: localStore ?? await makeStore(),
              driveSites: driveSites,
              onOpenDrama: onOpenDrama ?? (_) {},
              metadataFetcher:
                  ({required String title, String? year, String? typeHint}) async =>
                      null,
              coverFetcher: (_) async => '',
              scrapeStoreLoader: () async => store,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('有刮削记录时默认进墙面：大图带真评分、分组与最近更新齐', (
      tester,
    ) async {
      await pumpScreen(
        tester,
        repository: _WallFakeRepository(),
        store: await seededStore(),
      );
      expect(find.byKey(const ValueKey('drive-media-wall')), findsOneWidget);
      // 大图第一张＝评分最高的电影甲，角标是真评分。
      expect(find.byKey(const ValueKey('wall-hero-pan115:m1')), findsOneWidget);
      expect(find.text('★ 8.5'), findsOneWidget);
      expect(find.text('2024 · 电影'), findsWidgets);
      // 没刮成的记录不上墙（z9 是 failed 记录）。
      expect(
        find.byKey(const ValueKey('wall-recent-pan115:z9')),
        findsNothing,
      );
      // 最近更新紧跟大图下面；媒体库（按库）与分型在其后。
      // 小步拖拽逐步探查：探到目标即停（拖拽带惯性，一次滑
      // 太远会把上方区块滑出 ListView 的构建缓存区）。
      final wallList = find.byKey(const ValueKey('drive-media-wall'));
      Future<void> scrollWallUntil(Finder target) async {
        for (var i = 0; i < 15 && target.evaluate().isEmpty; i++) {
          await tester.drag(wallList, const Offset(0, -300));
          await tester.pump();
        }
      }

      await scrollWallUntil(find.text('最近更新'));
      expect(find.text('最近更新'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('wall-recent-pan115:m1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('wall-recent-pan115:e1')),
        findsOneWidget,
      );
      await scrollWallUntil(find.text('媒体库'));
      expect(find.text('媒体库'), findsOneWidget);
      expect(find.text('115网盘'), findsWidgets);
      await scrollWallUntil(
        find.byKey(const ValueKey('wall-group-coded')),
      );
      expect(find.text('有码'), findsWidgets);
      expect(find.text('影视'), findsWidgets);
    });

    testWidgets('点大图走与文件夹点卡同一分发（当前页命中）', (tester) async {
      Drama? opened;
      await pumpScreen(
        tester,
        repository: _WallFakeRepository(),
        store: await seededStore(),
        onOpenDrama: (drama) => opened = drama,
      );
      await tester.tap(find.byKey(const ValueKey('wall-hero-pan115:m1')));
      expect(opened, isNotNull);
      expect(opened!.id, 'pan115:m1');
    });

    testWidgets('继续观看：真断点条目进墙面段，点卡同路分发', (tester) async {
      final localStore = await makeStore();
      await localStore.saveResumePoint(
        source: 'cloud:pan115',
        workId: 'pan115:m1',
        episodeNumber: 1,
        position: 300,
        duration: 600,
      );
      Drama? opened;
      await pumpScreen(
        tester,
        repository: _WallFakeRepository(),
        store: await seededStore(),
        localStore: localStore,
        onOpenDrama: (drama) => opened = drama,
      );
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.text('第1集 · 已看 50%'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('wall-continue-pan115:m1')));
      expect(opened, isNotNull);
      expect(opened!.id, 'pan115:m1');
    });

    testWidgets('没断点时继续观看整段不显', (tester) async {
      await pumpScreen(
        tester,
        repository: _WallFakeRepository(),
        store: await seededStore(),
      );
      expect(find.text('继续观看'), findsNothing);
    });

    testWidgets('单库为空：钉住墙面选中空库，给该库专属空态', (tester) async {
      // 种子库里只有 115 的记录，夸克一条没有。
      final store = ScrapeStore.inMemory();
      final now = DateTime.now().millisecondsSinceEpoch;
      await store.put(
        _record(
          key: 'pan115:m1',
          kind: ScrapeKind.normal,
          updatedAtMs: now,
          fingerprint: 'pan115|pan115:m1|电影A.mp4',
          meta: const ScrapedMeta(
            title: '电影甲',
            coverUrl: 'https://img.example/m1.jpg',
            rating: 8.5,
            year: '2024',
            mediaType: 'movie',
          ),
        ),
      );
      await store.put(
        _record(
          key: 'pan115:e1',
          kind: ScrapeKind.coded,
          updatedAtMs: now,
          fingerprint: 'pan115|pan115:e1|仙剑 第1集.mp4',
          meta: const ScrapedMeta(
            title: '有码作品一',
            coverUrl: 'https://img.example/e1.jpg',
          ),
        ),
      );
      // 夸克的条目给一条新鲜的失败记录：屏内服务按新鲜负缓存
      // 跳过、不真跑链（测试环境跑链会残留超时定时器）。
      await store.put(
        _record(
          key: 'quark:d1',
          kind: ScrapeKind.normal,
          updatedAtMs: now,
          status: 'failed',
          fingerprint: 'quark|quark:d1|纪录片.mp4',
        ),
      );
      await pumpScreen(
        tester,
        repository: _WallFakeRepository(),
        store: store,
      );
      expect(find.byKey(const ValueKey('drive-media-wall')), findsOneWidget);
      // 钉住墙面模式（auto→文件夹→墙面），再切到空的夸克库。
      await tester.tap(find.byKey(const ValueKey('multimedia-view-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('multimedia-view-toggle')));
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey('multimedia-drive-chip-cloud:quark')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey('multimedia-wall-empty')),
        findsOneWidget,
      );
      expect(find.text('夸克网盘 还没有刮削好的内容'), findsOneWidget);
    });

    testWidgets('未登录空态：明确文案不留白屏', (tester) async {
      await pumpScreen(
        tester,
        repository: _WallFakeRepository(),
        store: await seededStore(),
        driveSites: const [],
      );
      expect(find.text('还没有登录任何网盘'), findsOneWidget);
      expect(find.byKey(const ValueKey('drive-media-wall')), findsNothing);
    });

    testWidgets('冷开：凭记录标识直达分发，不拉聚合目录', (tester) async {
      final repository = _WallFakeRepository();
      Drama? opened;
      await pumpScreen(
        tester,
        repository: repository,
        store: await seededStore(),
        onOpenDrama: (drama) => opened = drama,
      );
      await tester.drag(
        find.byKey(const ValueKey('drive-media-wall')),
        const Offset(0, -1200),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wall-group-coded')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('冷开作品'), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey('wall-group-item-pan115:x9')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        repository.primeCalls,
        ['pan115|x9|冷开片.mp4'],
        reason: '点卡应凭记录自带标识预置引擎缓存',
      );
      expect(
        repository.calls.any((c) => c.contains('__all__')),
        isFalse,
        reason: '点卡直达不许再拉整盘聚合目录（请求量最大、正撞限流）',
      );
      expect(opened, isNotNull);
      expect(opened!.id, 'pan115:x9');
    });

    testWidgets('冷开：列表接口限流时仍凭记录直达', (tester) async {
      final repository = _WallFakeRepository()
        ..aggregateError = Exception(
          '115 文件列表获取失败：请求太频繁，请稍后再试',
        );
      Drama? opened;
      await pumpScreen(
        tester,
        repository: repository,
        store: await seededStore(),
        onOpenDrama: (drama) => opened = drama,
      );
      await tester.drag(
        find.byKey(const ValueKey('drive-media-wall')),
        const Offset(0, -1200),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wall-group-coded')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.byKey(const ValueKey('wall-group-item-pan115:x9')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(opened, isNotNull);
      expect(opened!.id, 'pan115:x9');
      expect(
        find.byKey(
          const ValueKey('drive-media-wall'),
          skipOffstage: false,
        ),
        findsOneWidget,
        reason: '直达成功不许跳文件夹视图',
      );
    });

    testWidgets('冷开：记录定位不了时留在墙面给中文原因', (tester) async {
      final repository = _WallFakeRepository()..primeResult = false;
      Drama? opened;
      await pumpScreen(
        tester,
        repository: repository,
        store: await seededStore(),
        onOpenDrama: (drama) => opened = drama,
      );
      await tester.drag(
        find.byKey(const ValueKey('drive-media-wall')),
        const Offset(0, -1200),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wall-group-coded')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(
        find.byKey(const ValueKey('wall-group-item-pan115:x9')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(opened, isNull);
      expect(find.text('这条内容的信息不全，暂时打不开'), findsOneWidget);
      expect(
        find.byKey(
          const ValueKey('drive-media-wall'),
          skipOffstage: false,
        ),
        findsOneWidget,
        reason: '回落只许留在墙面给原因，不许跳文件夹视图',
      );
    });

    testWidgets('切换到文件夹视图：文件夹功能原样（下钻/返回）', (tester) async {
      final repository = _WallFakeRepository();
      await pumpScreen(
        tester,
        repository: repository,
        store: await seededStore(),
      );
      await tester.tap(find.byKey(const ValueKey('multimedia-view-toggle')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('drive-media-wall')), findsNothing);
      expect(find.text('剧集'), findsOneWidget);
      await tester.tap(find.text('剧集'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.calls, contains('cloud:pan115|f1|'));
      expect(find.text('仙剑 第2集.mp4'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('multimedia-back')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('剧集'), findsOneWidget);
    });

    testWidgets('无刮削记录：默认文件夹视图，钉住墙面出空态引导', (tester) async {
      await pumpScreen(
        tester,
        repository: _WallFakeRepository(),
        store: await seededStore(withRecords: false),
      );
      expect(find.byKey(const ValueKey('drive-media-wall')), findsNothing);
      expect(find.text('电影A.mp4'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('multimedia-view-toggle')));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('multimedia-wall-empty')),
        findsOneWidget,
      );
      expect(find.text('还没有刮削好的内容'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('multimedia-wall-to-folders')),
      );
      await tester.pump();
      expect(find.text('电影A.mp4'), findsOneWidget);
      // 空库时屏内服务会对页内条目真跑刮削链（测试网全 400、
      // 个别站连接挂起靠 12 秒超时落败）：结尾推进假时间把
      // 在途链的超时定时器烧完，免得残留到用例收尾检查。
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(seconds: 15));
      }
    });

    testWidgets('墙面搜索走现行网盘搜索并回文件夹视图出结果', (tester) async {
      final repository = _WallFakeRepository();
      await pumpScreen(
        tester,
        repository: repository,
        store: await seededStore(),
      );
      expect(find.byKey(const ValueKey('drive-media-wall')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('multimedia-search')),
        '仙剑',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.calls.any((c) => c.endsWith('|仙剑')), isTrue);
      expect(find.byKey(const ValueKey('drive-media-wall')), findsNothing);
      expect(find.text('仙剑外传.mp4'), findsOneWidget);
    });
  });
}

Drama _video(String id, String source, String title) =>
    Drama(id: id, source: source, title: title, kind: 'video');

Drama _folder(String id, String source, String title, String folderId) => Drama(
  id: id,
  source: source,
  title: title,
  kind: 'folder',
  folderId: folderId,
);

class _WallFakeRepository extends FixtureRepository {
  final calls = <String>[];

  /// 点卡直达的预置调用记录（网盘|文件id|文件名）。
  final primeCalls = <String>[];

  /// 预置结果开关（false 模拟记录定位不了）。
  var primeResult = true;

  /// 聚合目录拉取时抛的错（模拟列表接口限流）：新点卡链
  /// 根本不该再调聚合目录，抛了也不影响直达。
  Object? aggregateError;

  @override
  Future<bool> primeCloudFileEntry({
    required String providerId,
    required String fileId,
    required String fileName,
  }) async {
    primeCalls.add('$providerId|$fileId|$fileName');
    return primeResult;
  }

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
    Map<String, String> filters = const {},
  }) async {
    calls.add('$source|$category|$query');
    if (category == '__all__' && aggregateError != null) {
      throw aggregateError!;
    }
    if (query.isNotEmpty) {
      if (source == 'cloud:pan115' && query == '仙剑') {
        return CatalogPage([_video('pan115:s1', source, '仙剑外传.mp4')]);
      }
      return CatalogPage([]);
    }
    if (category == '__all__') {
      return CatalogPage([
        _video('pan115:e1', source, '仙剑 第1集.mp4'),
        _video('pan115:m1', source, '电影A.mp4'),
        _video('pan115:x9', source, '冷开片.mp4'),
      ]);
    }
    if (category == 'f1') {
      return CatalogPage([
        _video('pan115:e1', source, '仙剑 第1集.mp4'),
        _video('pan115:e2', source, '仙剑 第2集.mp4'),
      ]);
    }
    if (source == 'cloud:pan115') {
      return CatalogPage([
        _folder('pan115:f1', source, '剧集', 'f1'),
        _video('pan115:e1', source, '仙剑 第1集.mp4'),
        _video('pan115:m1', source, '电影A.mp4'),
      ]);
    }
    if (source == 'cloud:quark') {
      return CatalogPage([_video('quark:d1', source, '纪录片.mp4')]);
    }
    return CatalogPage([]);
  }
}
