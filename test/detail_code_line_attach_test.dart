import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

/// 本批（2026-11-28）详情页无线路作品的跨站搜线自动接入
/// 夹具，钉住用户三条定版：
/// - 数据库有就播放数据库：详情已有线路时搜线链根本不起
///   跑，线路不被顶替、也不自动改播；
/// - 库里没有 → 搜出的第一条可用线路接入主线路并自动在
///   内嵌播放器开播；
/// - 全探死 → 停在无线路态，不冒充有线路。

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

  testWidgets('库里有线路：搜线只在后台备选、不顶替、不自动改播', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _AttachRepository(javdbDetailFails: false);
    final store = await newStore();
    var builderCalls = 0;
    const drama = Drama(
      id: 'local:SNOS-444',
      source: 'local',
      sourceId: 'SNOS-444',
      title: 'SNOS-444 库内片名',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: DetailScreen(
          drama: drama,
          repository: repository,
          store: store,
          codeLineChainBuilder: (avId) {
            builderCalls++;
            return _FakeChain(
              repository: repository,
              store: store,
              avId: avId,
              candidate: ActressPlayCandidate(
                detail: DramaDetail(
                  const Drama(id: 'x', source: 'avdb', title: '不该出现的线路'),
                  [Episode({'id': 'e', 'title': '正片'}, 1)],
                ),
                episodeIndex: 0,
              ),
            );
          },
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settle(tester);
    // 数据库线路第一优先：详情里已有库线路（夹具 detail 回
    // 2 集），库线路不被顶替、不自动改播；搜线链按
    // 2026-11-29 新令（进页就后台搜线备好）只在后台备选，
    // 构造一次属正常，界面与默认播都不受影响。
    expect(builderCalls, 1);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(find.text('选集 · 2 集'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('库里没有线路：搜出的第一条接入主线路并自动开播', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _AttachRepository(javdbDetailFails: true);
    final store = await newStore();
    _FakeChain? chain;
    const drama = Drama(
      id: 'javdb:SNOS-444',
      source: 'javdb',
      sourceId: 'movie-1',
      title: 'SNOS-444 纯 JavDB 作品',
    );
    final candidateDetail = DramaDetail(
      const Drama(
        id: 'avdb-hit-1',
        source: 'avdb',
        sourceId: 'avdb-hit-1',
        title: 'SNOS-444 站方标题',
      ),
      [Episode({'id': 'ep-1', 'title': '正片'}, 1)],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: DetailScreen(
          drama: drama,
          initialDetail: DramaDetail(drama, const []),
          repository: repository,
          store: store,
          codeLineChainBuilder: (avId) {
            chain = _FakeChain(
              repository: repository,
              store: store,
              avId: avId,
              candidate: ActressPlayCandidate(
                detail: candidateDetail,
                episodeIndex: 0,
              ),
            );
            return chain!;
          },
          codeLineOnlineProbe: (avId) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settle(tester);
    // 首取一条验活候选后，测速收集再续取一轮（本夹具的链
    // 每轮回同一条，同源去重即停）——2026-11-29 测速口径。
    expect(chain?.nextCalls, 2);
    // 接入后自动在内嵌播放器开播。
    expect(find.byType(PlayerScreen), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('库里没有且全探死：停在无线路态，不冒充', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _AttachRepository(javdbDetailFails: true);
    final store = await newStore();
    const drama = Drama(
      id: 'javdb:SNOS-444',
      source: 'javdb',
      sourceId: 'movie-1',
      title: 'SNOS-444 纯 JavDB 作品',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: DetailScreen(
          drama: drama,
          initialDetail: DramaDetail(drama, const []),
          repository: repository,
          store: store,
          codeLineChainBuilder: (avId) => _FakeChain(
            repository: repository,
            store: store,
            avId: avId,
          ),
          codeLineOnlineProbe: (avId) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settle(tester);
    expect(find.byType(PlayerScreen), findsNothing);
    expect(tester.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });
}
