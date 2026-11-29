import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/actress_line_cache.dart';
import 'package:moyi/actress/actress_online_lines.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/crosssite_probe_section.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

/// 本批（2026-11-29）「跨站线路隐藏 + 进页搜线测速 + 秒
/// 播 + 播中自动换线」夹具，钉住用户三条令：
/// - 逐家线路名单、点击查询、跨站选线路条整体不上界面，
///   播放器区域原样保留；
/// - 带番号作品一进详情页就后台搜线+测速备好（库线路在
///   场也备、只作备选不顶替），点播放零额外搜线；
/// - 无线路作品按测速取最快接入开播，其余按序备选，播
///   中耗尽自动切下一条；全灭只出一句人话（真没找到与
///   搜索全失败分开一句）。

class _Repo extends FixtureRepository {
  _Repo({required this.javdbDetailFails});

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

/// 可编程竞速链替身：按队列逐个回候选（回完回 null），
/// 可指定探活有没有应答、每轮延迟。
class _QueueChain extends ActressPlayChain {
  _QueueChain({
    required super.repository,
    required super.store,
    required super.avId,
    required this.queue,
    this.answered = true,
    this.delay = Duration.zero,
  });

  final List<ActressPlayCandidate?> queue;
  final bool answered;
  final Duration delay;
  var nextCalls = 0;

  @override
  bool get probeAnswered => answered;

  @override
  Future<ActressPlayCandidate?> nextPlayable({
    required int profileEpoch,
    bool Function()? shouldStop,
  }) async {
    nextCalls++;
    if (delay > Duration.zero) await Future.delayed(delay);
    if (queue.isEmpty) return null;
    return queue.removeAt(0);
  }
}

ActressPlayCandidate _cand(String source, int probeMs) {
  return ActressPlayCandidate(
    detail: DramaDetail(
      Drama(
        id: '$source-hit',
        source: source,
        sourceId: '$source-hit',
        title: 'SNOS-444 站方标题',
      ),
      [Episode({'id': '$source-ep', 'title': '$source 正片'}, 1)],
    ),
    episodeIndex: 0,
    probeMs: probeMs,
  );
}

class _MemoryCache {
  String? stored;
  var nowMs = 0;
  late final ActressLineCache cache = ActressLineCache(
    read: () async => stored,
    write: (value) async => stored = value,
    clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
  );
}

CachedActressLine _storedLine(String sourceId, int probeMs) {
  return CachedActressLine(
    sourceId: sourceId,
    sourceLabel: sourceId,
    dramaId: '$sourceId:SNOS-444',
    episodes: [
      CachedLineEpisode(
        title: '正片',
        url: 'ep-$sourceId',
        raw: {'id': 'ep-$sourceId', 'title': '正片'},
      ),
    ],
    savedAtMs: 0,
    lastSuccessAtMs: 0,
    probeMs: probeMs,
  );
}

const _javdbDrama = Drama(
  id: 'javdb:SNOS-444',
  source: 'javdb',
  sourceId: 'movie-1',
  title: 'SNOS-444 纯 JavDB 作品',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const frameChannel = MethodChannel('moyi/frame_extractor');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(frameChannel, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(frameChannel, null);
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<LocalStore> newStore() async =>
      LocalStore(await SharedPreferences.getInstance());

  Future<void> pumpDetail(
    WidgetTester tester, {
    required Drama drama,
    DramaDetail? initialDetail,
    required AppRepository repository,
    required LocalStore store,
    ActressPlayChain Function(String avId)? chainBuilder,
    Future<ActressPlayCandidate?> Function(String avId)? onlineProbe,
    Future<ActressPlayCandidate?> Function(String avId, String sourceId)?
    slowProbe,
    ActressLineCache? lineCache,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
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
          codeLineOnlineProbe: onlineProbe ?? (avId) async => null,
          codeLineSlowProbe: slowProbe ?? (avId, sourceId) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
  }

  testWidgets('名单整体隐藏：没有跨站条/在线播放页签/逐家状态，播放器照常在', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo(javdbDetailFails: true);
    final store = await newStore();
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('avdb', 100)],
        // 候选晚到：先验未开播时海报播放区原样在，再验接
        // 入开播后播放器出现。定版布局里内嵌播放器开播即
        // 顶替海报区（播放器固定头区、海报只在未开播时作
        // 滚动首项），两者不同时在树上——旧断言要求并存，
        // 与定版布局矛盾，2026-11-30 定性后改两段断言。
        delay: const Duration(seconds: 10),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    // 隐藏的：跨站选线路条、在线线路名单组件、在线播放页
    // 签、逐家状态文案、手动查询入口，一件都不许在。
    expect(find.byType(CrossSiteProbeSection), findsNothing);
    expect(find.byType(ActressOnlineLinesSection), findsNothing);
    expect(find.text('跨站选线路'), findsNothing);
    expect(find.text('在线播放'), findsNothing);
    expect(find.text('点击查询'), findsNothing);
    expect(find.text('已找到 · 点播'), findsNothing);
    expect(find.text('在线线路'), findsNothing);
    // 不隐藏的：未开播时海报播放区原样在，播放器还没出现。
    expect(find.byKey(const ValueKey('detail-poster-play')), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
    // 候选回来自动接入开播：播放器出现，隐藏项仍不在。
    await tester.pump(const Duration(seconds: 25));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byType(CrossSiteProbeSection), findsNothing);
    expect(find.text('点击查询'), findsNothing);
  });

  testWidgets('测速取最快：慢的先回不接入，最快的当主线、其余追加，成功落缓存带测速', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo(javdbDetailFails: true);
    final store = await newStore();
    final memory = _MemoryCache();
    _QueueChain? chain;
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      lineCache: memory.cache,
      chainBuilder: (avId) {
        chain = _QueueChain(
          repository: repository,
          store: store,
          avId: avId,
          // 慢的先回（900ms）、快的后回（200ms）：接入的必
          // 须是快的，不是先到的。
          queue: [_cand('slowone', 900), _cand('fastone', 200)],
        );
        return chain!;
      },
    );
    await settle(tester);
    // 收集轮次：两条候选 + 一轮回 null 收尾。
    expect(chain?.nextCalls, 3);
    expect(find.byType(PlayerScreen), findsOneWidget);
    // 主线 1 集 + 追加 1 集。
    expect(find.text('选集 · 2 集'), findsOneWidget);
    // 模拟起播成功：落缓存的必须是主线（最快那家），且带
    // 着它的测速值。
    final player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    player.onPlaybackStarted!(
      tester.element(find.byType(PlayerScreen)),
      const PlaybackPlan(url: 'http://127.0.0.1/stream.m3u8'),
      0,
    );
    await settle(tester);
    final lines = await memory.cache.linesFor('SNOS-444');
    expect(lines.map((line) => line.sourceId), ['fastone']);
    expect(lines.single.probeMs, 200);
  });

  testWidgets('进页即搜备好：库线路在场搜线只备选进缓存，点海报秒播零额外搜线', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo(javdbDetailFails: false);
    final store = await newStore();
    final memory = _MemoryCache();
    _QueueChain? chain;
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
        chain = _QueueChain(
          repository: repository,
          store: store,
          avId: avId,
          queue: [_cand('missav', 150)],
        );
        return chain!;
      },
    );
    await settle(tester);
    // 没点播放，搜线已经被进页触发备好：链构造过、备选
    // 进了缓存（带测速、没冒充播成功）；库线路不被顶替、
    // 不自动改播。
    expect(builderCalls, 1);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text('选集 · 2 集'), findsOneWidget);
    final prepared = await memory.cache.linesFor('SNOS-444');
    expect(prepared.map((line) => line.sourceId), ['missav']);
    expect(prepared.single.probeMs, 150);
    expect(prepared.single.lastSuccessAtMs, 0);
    final callsBeforeTap = chain?.nextCalls;
    // 点海报播库线路：直接起播，不再触发任何搜线。
    await tester.tap(find.byKey(const ValueKey('detail-poster-play')));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(chain?.nextCalls, callsBeforeTap);
  });

  testWidgets('播中自动换线：主线耗尽按序切下一条备选，不弹名单', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo(javdbDetailFails: true);
    final store = await newStore();
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('fastone', 100), _cand('slowone', 300)],
      ),
    );
    await settle(tester);
    var player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.initialIndex, 0);
    // 主线（最快那条）播死 → 自动切到追加的第二条（下一
    // 集位就是备选块），不经任何点选。
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.initialIndex, 1);
    // 第二条也死 → 没有更多备选，停在播放器原错误界面，
    // 不崩、不弹名单。
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.text('点击查询'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('找线中：状态区只有一句正在找最快的线路', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo(javdbDetailFails: true);
    final store = await newStore();
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('avdb', 100)],
        delay: const Duration(seconds: 10),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(find.byKey(const ValueKey('code-line-searching')), findsOneWidget);
    expect(find.text('正在找最快的线路…'), findsOneWidget);
    expect(find.byType(PlayerScreen), findsNothing);
    // 候选回来（首取 + 收集一轮）后接入开播，状态消失。
    await tester.pump(const Duration(seconds: 25));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('code-line-searching')), findsNothing);
  });

  testWidgets('全灭·真没找到：只出一句暂无可播线路（没找到版）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo(javdbDetailFails: true);
    final store = await newStore();
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [null],
        answered: true,
      ),
    );
    await settle(tester);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byKey(const ValueKey('code-line-none')), findsOneWidget);
    expect(find.text('暂无可播线路'), findsOneWidget);
    expect(find.text('各个在线来源都没有找到这部片的播放地址。'), findsOneWidget);
    expect(find.text('在线查找失败，请检查网络后重试。'), findsNothing);
    expect(find.text('点击查询'), findsNothing);
  });

  testWidgets('全灭·搜索全失败：只出一句暂无可播线路（失败版）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo(javdbDetailFails: true);
    final store = await newStore();
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [null],
        answered: false,
      ),
      onlineProbe: (avId) async => throw Exception('网络不通'),
      slowProbe: (avId, sourceId) async => throw Exception('网络不通'),
    );
    await settle(tester);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.byKey(const ValueKey('code-line-none')), findsOneWidget);
    expect(find.text('暂无可播线路'), findsOneWidget);
    expect(find.text('在线查找失败，请检查网络后重试。'), findsOneWidget);
    expect(find.text('各个在线来源都没有找到这部片的播放地址。'), findsNothing);
  });

  group('线路缓存速度序', () {
    test('读取按测速升序：最近成功的慢线排在快线后面', () async {
      final memory = _MemoryCache();
      final cache = memory.cache;
      memory.nowMs = 1000;
      await cache.recordSuccess('SNOS-444', _storedLine('fast', 120));
      memory.nowMs = 9000;
      await cache.recordSuccess('SNOS-444', _storedLine('slow', 1500));
      final lines = await cache.linesFor('SNOS-444');
      expect(lines.map((line) => line.sourceId), ['fast', 'slow']);
      expect(lines.first.probeMs, 120);
    });

    test('备选登记不冒充成功，播成功转正保留测速', () async {
      final memory = _MemoryCache();
      final cache = memory.cache;
      await cache.recordPrepared('SNOS-444', _storedLine('prep', 300));
      var lines = await cache.linesFor('SNOS-444');
      expect(lines.single.lastSuccessAtMs, 0);
      expect(lines.single.probeMs, 300);
      memory.nowMs = 5000;
      await cache.recordSuccess('SNOS-444', _storedLine('prep', 0));
      lines = await cache.linesFor('SNOS-444');
      expect(lines.single.lastSuccessAtMs, 5000);
      expect(lines.single.probeMs, 300);
    });
  });
}
