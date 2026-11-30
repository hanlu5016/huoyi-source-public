import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/actress_online_lines.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/actress/actress_py_lines.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

/// 本批（2026-11-29）慢源渐进接入夹具，钉住：
/// - 快源先回先接入开播，不等慢源（开播时机不许变慢）；
/// - 慢源（javmenu/memojav 形态，100+ 秒才回）回来后把线
///   路追加进已接入的线路组，同源去重；
/// - 快源全死时慢源回来能顶上接入开播；
/// - 页面退出后迟到的慢源结果安全丢弃、不回写；
/// - 在线播放区慢源行：结果回来前一直「搜索中」，真回空
///   转「未找到」、超时转「搜索失败」。

class _SlowAttachRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    if (drama.source == 'javdb') {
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

class _DelayedChain extends ActressPlayChain {
  _DelayedChain({
    required super.repository,
    required super.store,
    required super.avId,
    this.candidate,
    this.delay = Duration.zero,
  });

  final ActressPlayCandidate? candidate;
  final Duration delay;
  var nextCalls = 0;

  @override
  Future<ActressPlayCandidate?> nextPlayable({
    required int profileEpoch,
    bool Function()? shouldStop,
  }) async {
    nextCalls++;
    if (delay > Duration.zero) await Future.delayed(delay);
    return candidate;
  }
}

/// 快源候选：站方详情形态（多集、走 resolve 起播）。
ActressPlayCandidate _siteCandidate(String source, {int episodes = 2}) {
  return ActressPlayCandidate(
    detail: DramaDetail(
      Drama(
        id: '$source-hit-1',
        source: source,
        sourceId: '$source-hit-1',
        title: 'SNOS-444 站方标题',
      ),
      [
        for (var i = 1; i <= episodes; i++)
          Episode({'id': 'ep-$i', 'title': '正片'}, i),
      ],
    ),
    episodeIndex: 0,
  );
}

/// 慢源候选：py 探活命中形态（已解析的 direct 直链单集，
/// 与 actressPyLineDetail 的产物同形）。
ActressPlayCandidate _slowCandidate(String source) {
  return ActressPlayCandidate(
    detail: DramaDetail(
      Drama(
        id: 'SNOS-444',
        source: source,
        sourceId: 'SNOS-444',
        title: 'SNOS-444',
      ),
      [
        Episode({
          'id': 'https://media.test/$source.m3u8',
          'title': '正片',
          'direct': true,
          'headers': <String, String>{},
        }, 1),
      ],
    ),
    episodeIndex: 0,
  );
}

/// 慢源探活注入：按源给（延迟，候选）；表里没有的源立即回 null。
Future<ActressPlayCandidate?> Function(String, String) _slowProbe(
  Map<String, (Duration, ActressPlayCandidate?)> plan,
) {
  return (avId, sourceId) async {
    final entry = plan[sourceId];
    if (entry == null) return null;
    if (entry.$1 > Duration.zero) await Future.delayed(entry.$1);
    return entry.$2;
  };
}

/// 在线播放区慢源夹具仓库：searchProgress 按给定延迟回空
/// 或命中，其余腿照探活需要补齐。
class _SlowSectionRepository extends FixtureRepository {
  _SlowSectionRepository({required this.delay, required this.hit});

  final Duration delay;
  final bool hit;

  @override
  Future<CatalogPage> searchProgress(String source, String query) async {
    await Future.delayed(delay);
    if (!hit) return CatalogPage(const []);
    return CatalogPage([
      Drama(id: 'hit-1', source: source, title: 'SNOS-444 命中标题'),
    ]);
  }

  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(drama, [
    Episode({'id': 'ep-1', 'title': '正片'}, 1),
  ]);

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    bool adBlock = true,
    int quality = 0,
    int route = 0,
  }) async => const PlaybackPlan(url: 'https://media.test/line.m3u8');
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

  const drama = Drama(
    id: 'javdb:SNOS-444',
    source: 'javdb',
    sourceId: 'movie-1',
    title: 'SNOS-444 纯 JavDB 作品',
  );

  Future<void> pumpDetail(
    WidgetTester tester, {
    required AppRepository repository,
    required ActressPlayChain Function(String avId, LocalStore store)
    chainBuilder,
    required Future<ActressPlayCandidate?> Function(String, String) slowProbe,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final store = LocalStore(await SharedPreferences.getInstance());
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: DetailScreen(
          drama: drama,
          initialDetail: DramaDetail(drama, const []),
          repository: repository,
          store: store,
          codeLineChainBuilder: (avId) => chainBuilder(avId, store),
          codeLineOnlineProbe: (avId) async => null,
          codeLineSlowProbe: slowProbe,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
  }

  testWidgets('快源先接入开播，慢源回来逐条追加进线路组', (tester) async {
    final repository = _SlowAttachRepository();
    await pumpDetail(
      tester,
      repository: repository,
      chainBuilder: (avId, store) => _DelayedChain(
        repository: repository,
        store: store,
        avId: avId,
        candidate: _siteCandidate('avdb'),
        delay: const Duration(seconds: 1),
      ),
      slowProbe: _slowProbe({
        'javmenu': (const Duration(seconds: 120), _slowCandidate('javmenu')),
        'memojav': (const Duration(seconds: 130), _slowCandidate('memojav')),
      }),
    );
    // 快源 1 秒回：不等慢源，先接入、先开播。
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.text('选集 · 2 集'), findsOneWidget);
    // javmenu 在 120 秒回：追加一条，正在播的不受影响。
    await tester.pump(const Duration(seconds: 125));
    await tester.pump();
    expect(find.text('选集 · 3 集'), findsOneWidget);
    expect(find.byType(PlayerScreen), findsOneWidget);
    // memojav 在 130 秒回：再追加一条。
    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(find.text('选集 · 4 集'), findsOneWidget);
  });

  testWidgets('快源全死，慢源回来顶上接入开播', (tester) async {
    final repository = _SlowAttachRepository();
    await pumpDetail(
      tester,
      repository: repository,
      chainBuilder: (avId, store) => _DelayedChain(
        repository: repository,
        store: store,
        avId: avId,
      ),
      slowProbe: _slowProbe({
        'javmenu': (const Duration(seconds: 120), _slowCandidate('javmenu')),
        'memojav': (const Duration(seconds: 100), null),
      }),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsNothing);
    // 慢源回来前页面停在无线路态；回来后接入并开播。
    await tester.pump(const Duration(seconds: 125));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('页面退出后慢源迟到结果安全丢弃', (tester) async {
    final repository = _SlowAttachRepository();
    await pumpDetail(
      tester,
      repository: repository,
      chainBuilder: (avId, store) => _DelayedChain(
        repository: repository,
        store: store,
        avId: avId,
      ),
      slowProbe: _slowProbe({
        'javmenu': (const Duration(seconds: 120), _slowCandidate('javmenu')),
        'memojav': (const Duration(seconds: 120), _slowCandidate('memojav')),
      }),
    );
    await tester.pump(const Duration(seconds: 5));
    // 退出详情页：迟到结果回来时页面已销毁，不许回写、
    // 不许抛 setState after dispose。
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 150));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('同源去重：接入源本身不再追加，同批另一慢源照常追加', (tester) async {
    final repository = _SlowAttachRepository();
    await pumpDetail(
      tester,
      repository: repository,
      chainBuilder: (avId, store) => _DelayedChain(
        repository: repository,
        store: store,
        avId: avId,
        candidate: _siteCandidate('javmenu'),
        delay: const Duration(seconds: 1),
      ),
      slowProbe: _slowProbe({
        'javmenu': (const Duration(seconds: 60), _slowCandidate('javmenu')),
        'memojav': (const Duration(seconds: 60), _slowCandidate('memojav')),
      }),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.byType(PlayerScreen), findsOneWidget);
    expect(find.text('选集 · 2 集'), findsOneWidget);
    // 两家慢源同时回来：javmenu 与接入源同源被去重、只
    // 追加 memojav 一条。
    await tester.pump(const Duration(seconds: 65));
    await tester.pump();
    expect(find.text('选集 · 3 集'), findsOneWidget);
  });

  group('在线播放区慢源行状态', () {
    Future<void> pumpSection(
      WidgetTester tester,
      _SlowSectionRepository repository,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ActressOnlineLinesSection(
              code: 'SNOS-444',
              onPlay: (_) {},
              sources: const [],
              repository: repository,
              pySources: const [
                ActressPyLineSource(id: 'javmenu', label: 'JavMenu'),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('慢源回空：回来前一直搜索中，回空才转未找到', (tester) async {
      await pumpSection(
        tester,
        _SlowSectionRepository(
          delay: const Duration(seconds: 120),
          hit: false,
        ),
      );
      expect(find.text('搜索中…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(find.text('搜索中…'), findsOneWidget);
      expect(find.text('未找到'), findsNothing);
      await tester.pump(const Duration(seconds: 70));
      await tester.pump();
      expect(find.text('未找到'), findsOneWidget);
    });

    testWidgets('慢源命中：搜索中转已找到', (tester) async {
      await pumpSection(
        tester,
        _SlowSectionRepository(delay: const Duration(seconds: 120), hit: true),
      );
      expect(find.text('搜索中…'), findsOneWidget);
      await tester.pump(const Duration(seconds: 130));
      await tester.pump();
      expect(find.text('已找到 · 点播'), findsOneWidget);
    });

    testWidgets('慢源超时：150 秒未回转搜索失败，不冒充未找到', (tester) async {
      await pumpSection(
        tester,
        _SlowSectionRepository(
          delay: const Duration(seconds: 200),
          hit: false,
        ),
      );
      await tester.pump(const Duration(seconds: 160));
      await tester.pump();
      expect(find.text('搜索失败 · 点按重试'), findsOneWidget);
      expect(find.text('未找到'), findsNothing);
      // 把底层未完的探活泵完，避免残留计时器。
      await tester.pump(const Duration(seconds: 60));
      await tester.pump();
      expect(find.text('搜索失败 · 点按重试'), findsOneWidget);
    });
  });
}
