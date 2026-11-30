import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/actress_line_cache.dart';
import 'package:moyi/actress/actress_line_reservation.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

/// 本批（2026-11-30）「详情页预约切线」夹具，钉住：
/// - 预约存储：按番号归一键存一条预约（带前缀形与正番号
///   同键）、取消、读坏回 null、容量淘汰；预约键没有集
///   维度（换集不丢是结构性的）；
/// - 挑线助手：已验活线路里先出预约那条（女优页点卡链
///   nextLine 共用口径）；
/// - 详情页切线：主线路判死时预约线路第一顺位（备选列
///   顶上／详情内线路块直跳），没有预约时与改前逐字一致
///   （备选按速度序、追加块按下一块）；
/// - 预约行与设置弹层：只列已在详情里成块的线路，不出
///   搜索候选名单。
class _Repo extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    if (drama.source == 'javdb') {
      throw AppFailure('JavDB 是信息源，没有详情线路');
    }
    // 库内作品按单集（正片）给详情：备选顶上的挂载条件
    // 本就只认单集库线路（多集作品不走这条自动换线）。
    return DramaDetail(drama, [
      Episode({'id': 'db-ep', 'title': '正片'}, 1),
    ]);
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

/// 可编程竞速链替身（与 detail_hide_cross_lines_test 同款）。
class _QueueChain extends ActressPlayChain {
  _QueueChain({
    required super.repository,
    required super.store,
    required super.avId,
    required this.queue,
  });

  final List<ActressPlayCandidate?> queue;

  @override
  bool get probeAnswered => true;

  @override
  Future<ActressPlayCandidate?> nextPlayable({
    required int profileEpoch,
    bool Function()? shouldStop,
  }) async {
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

class _MemoryReservation {
  String? stored;
  var nowMs = 0;
  late final ActressLineReservation store = ActressLineReservation(
    read: () async => stored,
    write: (value) async => stored = value,
    clock: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
  );
}

class _MemoryCache {
  String? stored;
  late final ActressLineCache cache = ActressLineCache(
    read: () async => stored,
    write: (value) async => stored = value,
  );
}

const _javdbDrama = Drama(
  id: 'javdb:SNOS-444',
  source: 'javdb',
  sourceId: 'movie-1',
  title: 'SNOS-444 纯 JavDB 作品',
);

const _localDrama = Drama(
  id: 'local:SNOS-444',
  source: 'local',
  sourceId: 'SNOS-444',
  title: 'SNOS-444 库内片名',
);

DramaDetail _localDetail() => DramaDetail(_localDrama, [
  Episode({'id': 'db-ep', 'title': '正片'}, 1),
]);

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
    ActressLineCache? lineCache,
    ActressLineReservation? lineReservation,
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
          lineReservation: lineReservation,
          codeLineChainBuilder: chainBuilder,
          codeLineOnlineProbe: (avId) async => null,
          codeLineSlowProbe: (avId, sourceId) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
  }

  group('预约存储', () {
    test('存取按番号归一键：带序号前缀形与正番号互认', () async {
      final memory = _MemoryReservation();
      await memory.store.reserve(
        '001hmnf-071',
        sourceId: 'missav',
        sourceLabel: 'MissAV',
      );
      final byPlain = await memory.store.reservationFor('hmnf-071');
      expect(byPlain?.sourceId, 'missav');
      expect(byPlain?.sourceLabel, 'MissAV');
      final byPrefixed = await memory.store.reservationFor('001HMNF-071');
      expect(byPrefixed?.sourceId, 'missav');
      // 没记过的作品回 null。
      expect(await memory.store.reservationFor('SSIS-001'), isNull);
    });

    test('覆盖与取消：同作品后设覆盖先设，取消后回 null', () async {
      final memory = _MemoryReservation();
      await memory.store.reserve('SNOS-444', sourceId: 'a', sourceLabel: 'A');
      await memory.store.reserve('SNOS-444', sourceId: 'b', sourceLabel: 'B');
      expect((await memory.store.reservationFor('SNOS-444'))?.sourceId, 'b');
      await memory.store.clear('SNOS-444');
      expect(await memory.store.reservationFor('SNOS-444'), isNull);
      // 没记过取消是空操作，不抛错。
      await memory.store.clear('SNOS-444');
      expect(await memory.store.reservationFor('SNOS-444'), isNull);
    });

    test('读坏回 null 不抛错', () async {
      final memory = _MemoryReservation();
      memory.stored = '{坏掉的 json';
      expect(await memory.store.reservationFor('SNOS-444'), isNull);
      memory.stored = jsonEncode({'works': '不是字典'});
      expect(await memory.store.reservationFor('SNOS-444'), isNull);
    });

    test('容量封顶淘汰最旧的', () async {
      final memory = _MemoryReservation();
      for (var i = 0; i < ActressLineReservation.maxWorks + 5; i++) {
        memory.nowMs = i + 1;
        await memory.store.reserve(
          'CODE-$i',
          sourceId: 's$i',
          sourceLabel: 'S$i',
        );
      }
      // 最旧的 5 部被淘汰，最新的一部还在。
      expect(await memory.store.reservationFor('CODE-0'), isNull);
      expect(await memory.store.reservationFor('CODE-4'), isNull);
      expect(
        (await memory.store.reservationFor(
          'CODE-${ActressLineReservation.maxWorks + 4}',
        ))?.sourceId,
        's${ActressLineReservation.maxWorks + 4}',
      );
    });
  });

  group('挑线助手（点卡链共用口径）', () {
    DramaDetail lineOf(String source, String url) => DramaDetail(
      Drama(id: '$source-hit', source: source, title: 't'),
      [Episode({'id': url, 'title': '正片'}, 1)],
    );

    test('先出预约那条，哪怕它排在到达序后面', () {
      final lines = [lineOf('fast', 'u1'), lineOf('slow', 'u2')];
      final index = reservedVerifiedLineIndex(
        lines,
        reservedSource: 'slow',
        triedUrls: const {},
        urlOf: (line) => line.episodes.first.id,
      );
      expect(index, 1);
    });

    test('预约那条已试过/没预约/对不上都回 -1', () {
      final lines = [lineOf('fast', 'u1'), lineOf('slow', 'u2')];
      String urlOf(DramaDetail line) => line.episodes.first.id;
      expect(
        reservedVerifiedLineIndex(
          lines,
          reservedSource: 'slow',
          triedUrls: const {'u2'},
          urlOf: urlOf,
        ),
        -1,
      );
      expect(
        reservedVerifiedLineIndex(
          lines,
          reservedSource: '',
          triedUrls: const {},
          urlOf: urlOf,
        ),
        -1,
      );
      expect(
        reservedVerifiedLineIndex(
          lines,
          reservedSource: 'nope',
          triedUrls: const {},
          urlOf: urlOf,
        ),
        -1,
      );
    });
  });

  testWidgets('预约备选第一顺位：库线判死先切预约的慢线，不按速度序', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo();
    final store = await newStore();
    final reservation = _MemoryReservation();
    await reservation.store.reserve(
      'SNOS-444',
      sourceId: 'slowone',
      sourceLabel: 'slowone',
    );
    await pumpDetail(
      tester,
      drama: _localDrama,
      initialDetail: _localDetail(),
      repository: repository,
      store: store,
      lineCache: _MemoryCache().cache,
      lineReservation: reservation.store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('fastone', 100), _cand('slowone', 900)],
      ),
    );
    await settle(tester);
    // 点海报播库线路（备选已备好：fastone 快、slowone 慢
    // 且是预约）。
    await tester.tap(find.byKey(const ValueKey('detail-poster-play')));
    await settle(tester);
    var player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.detail.drama.source, 'local');
    // 库线判死 → 预约的 slowone 第一顺位顶上，不按速度序
    // 先切 fastone。
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.detail.drama.source, 'slowone');
    // 换集/换线后预约不丢：备选线路行仍显示预约。
    expect(find.text('备选线路'), findsOneWidget);
    expect(find.text('slowone'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无预约不变量：库线判死按速度序先切快线（与改前一致）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo();
    final store = await newStore();
    await pumpDetail(
      tester,
      drama: _localDrama,
      initialDetail: _localDetail(),
      repository: repository,
      store: store,
      lineCache: _MemoryCache().cache,
      lineReservation: _MemoryReservation().store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('fastone', 100), _cand('slowone', 900)],
      ),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('detail-poster-play')));
    await settle(tester);
    var player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.detail.drama.source, 'fastone');
    expect(tester.takeException(), isNull);
  });

  testWidgets('预约块直跳：接入主线判死跳预约的第三块，不走下一块', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo();
    final store = await newStore();
    final reservation = _MemoryReservation();
    await reservation.store.reserve(
      'SNOS-444',
      sourceId: 'cone',
      sourceLabel: 'cone',
    );
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      lineCache: _MemoryCache().cache,
      lineReservation: reservation.store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('aone', 100), _cand('bone', 200), _cand('cone', 300)],
      ),
    );
    await settle(tester);
    // 三块成形：aone 接入（0）、bone 追加（1）、cone 追加（2）。
    var player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.initialIndex, 0);
    // 主线判死 → 直跳预约的 cone（下标 2），不走顺延的
    // 下一块 bone（下标 1）。
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.initialIndex, 2);
    // 预约线路自身判死 → 正序/备选列无可切时回头扫被跳
    // 线越过的 bone（下标 1，未试过），不直接停播。
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.initialIndex, 1);
    // bone 也死 → 真全灭：切线收工、不崩、不循环回已死
    // 的线（内嵌播放器按既有耗尽口径关闭，见报告记账）。
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无预约不变量：接入主线判死切下一块（与改前一致）', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo();
    final store = await newStore();
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      lineCache: _MemoryCache().cache,
      lineReservation: _MemoryReservation().store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('aone', 100), _cand('bone', 200), _cand('cone', 300)],
      ),
    );
    await settle(tester);
    var player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.initialIndex, 0);
    player.onPlaybackExhausted!(tester.element(find.byType(PlayerScreen)));
    await settle(tester);
    player = tester.widget<PlayerScreen>(find.byType(PlayerScreen));
    expect(player.initialIndex, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('预约行与设置弹层：只列已成块线路，设置/清除当场生效', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final repository = _Repo();
    final store = await newStore();
    final reservation = _MemoryReservation();
    await pumpDetail(
      tester,
      drama: _javdbDrama,
      initialDetail: DramaDetail(_javdbDrama, const []),
      repository: repository,
      store: store,
      lineCache: _MemoryCache().cache,
      lineReservation: reservation.store,
      chainBuilder: (avId) => _QueueChain(
        repository: repository,
        store: store,
        avId: avId,
        queue: [_cand('aone', 100), _cand('bone', 200)],
      ),
    );
    await settle(tester);
    // 两块成形 → 备选线路行出现，初始未设置；不出任何搜
    // 索候选名单类文案。
    expect(find.text('备选线路'), findsOneWidget);
    expect(find.text('未设置'), findsOneWidget);
    expect(find.text('点击查询'), findsNothing);
    expect(find.text('跨站选线路'), findsNothing);
    // 打开设置弹层：只列已成块的两条线路。
    await tester.tap(find.text('设置'));
    await settle(tester);
    expect(find.text('设为备选线路'), findsOneWidget);
    expect(find.text('aone'), findsOneWidget);
    expect(find.text('bone'), findsOneWidget);
    // 点 bone 设为备选 → 存储落定、行上显示。
    await tester.tap(find.text('bone'));
    await settle(tester);
    expect(
      (await reservation.store.reservationFor('SNOS-444'))?.sourceId,
      'bone',
    );
    expect(find.text('更换'), findsOneWidget);
    expect(find.text('清除'), findsOneWidget);
    // 清除 → 存储与行上同时回到未设置。
    await tester.tap(find.text('清除'));
    await settle(tester);
    expect(await reservation.store.reservationFor('SNOS-444'), isNull);
    expect(find.text('未设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
