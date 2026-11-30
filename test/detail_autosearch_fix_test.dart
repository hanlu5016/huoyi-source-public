import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/crosssite_probe.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

/// 详情页没有自动查找线路修复（2026-11-30 真机实报）：
/// 003T28-276 这类「单字母+数字」混合厂牌（T28 系）此前
/// extractAvId 提不出番号，_attachCodeLines 在提取处就
/// return——跨站查找根本没触发，页面停在兜底空态
/// 「暂时没有可播放的集数」。本组钉住：提取认 T28 形、
/// 在线独有作品进页自动按正番号查找出线路开播、真没有
/// 与搜索失败两态文案分开且不再冒充「没有集数」。

class _JavdbRepository extends FixtureRepository {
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

class _FakeChain extends ActressPlayChain {
  _FakeChain({
    required super.repository,
    required super.store,
    required super.avId,
    this.candidate,
    this.answered = false,
  });

  final ActressPlayCandidate? candidate;
  final bool answered;
  var nextCalls = 0;

  @override
  bool get probeAnswered => answered;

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

  group('extractAvId 混合厂牌形（T28 系）', () {
    test('带序号前缀的真机原例：003T28-276 剥序号出正番号', () {
      expect(
        extractAvId(title: '003T28-276 可愛いメイドあなたのお宅に派遣します。つぼみ'),
        'T28-276',
      );
      expect(extractAvId(title: '', id: '003T28-276'), 'T28-276');
    });

    test('正番号形本身也能提：T28-276 / T28-512', () {
      expect(extractAvId(title: 'T28-276'), 'T28-276');
      expect(extractAvId(title: '[中文字幕] T28-512'), 'T28-512');
    });

    test('提出来的形与原形的规范键一致（缓存/搜索键接得上）', () {
      final found = extractAvId(title: '003T28-276 标题');
      expect(found, isNotNull);
      expect(canonicalAvCodeKey(found!), canonicalAvCodeKey('003T28-276'));
      expect(avCodeKeysOverlap(found, '003T28-276'), isTrue);
    });

    test('无分隔的压扁形不猜：003T28276 提不出', () {
      expect(extractAvId(title: '003T28276'), isNull);
    });

    test('既有护栏不翻转：非番号文本仍提不出', () {
      expect(extractAvId(title: '1080P高清修复版'), isNull);
      expect(extractAvId(title: 'EP12 花絮'), isNull);
      expect(extractAvId(title: '2026年新片'), isNull);
      expect(extractAvId(title: '未知标题', id: 'video/abc123.html'), isNull);
    });

    test('既有各形结果不变', () {
      expect(extractAvId(title: '001HMNF-071'), '001HMNF-071');
      expect(extractAvId(title: '016DHT-0282'), '016DHT-0282');
      expect(extractAvId(title: 'SSIS-123'), 'SSIS-123');
      expect(extractAvId(title: 'CWPBD-07'), 'CWPBD-07');
      expect(extractAvId(title: '259LUXU-1234'), '259LUXU-1234');
    });
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<LocalStore> newStore() async =>
      LocalStore(await SharedPreferences.getInstance());

  const javdbDrama = Drama(
    id: '003T28-276',
    source: 'javdb',
    sourceId: 'movie-t28',
    title: '003T28-276 可愛いメイドあなたのお宅に派遣します。つぼみ',
  );

  Future<void> pumpDetail(
    WidgetTester tester, {
    required ActressPlayChain Function(String avId, _JavdbRepository, LocalStore)
    chainBuilder,
    required Future<ActressPlayCandidate?> Function(String avId) onlineProbe,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = _JavdbRepository();
    final store = await newStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: DetailScreen(
          drama: javdbDrama,
          initialDetail: DramaDetail(javdbDrama, const []),
          repository: repository,
          store: store,
          codeLineChainBuilder: (avId) => chainBuilder(avId, repository, store),
          codeLineOnlineProbe: onlineProbe,
          codeLineSlowProbe: (avId, sourceId) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('在线独有 T28 作品：进页自动按正番号查找、接入并开播', (tester) async {
    String? builtForAvId;
    _FakeChain? chain;
    final candidateDetail = DramaDetail(
      const Drama(
        id: 'avdb-hit-t28',
        source: 'avdb',
        sourceId: 'avdb-hit-t28',
        title: 'T28-276 站方标题',
      ),
      [Episode({'id': 'ep-1', 'title': '正片'}, 1)],
    );
    await pumpDetail(
      tester,
      chainBuilder: (avId, repository, store) {
        builtForAvId = avId;
        return chain = _FakeChain(
          repository: repository,
          store: store,
          avId: avId,
          candidate: ActressPlayCandidate(
            detail: candidateDetail,
            episodeIndex: 0,
          ),
        );
      },
      onlineProbe: (avId) async => null,
    );
    // 修复前：提取为 null，链根本不会被构造。
    expect(builtForAvId, 'T28-276');
    expect(chain?.nextCalls, greaterThan(0));
    expect(find.byType(PlayerScreen), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('搜遍真没有：出「暂无可播线路」真无文案，不冒充没有集数', (tester) async {
    await pumpDetail(
      tester,
      chainBuilder: (avId, repository, store) => _FakeChain(
        repository: repository,
        store: store,
        avId: avId,
        answered: true,
      ),
      onlineProbe: (avId) async => null,
    );
    expect(find.text('暂无可播线路'), findsOneWidget);
    expect(find.text('各个在线来源都没有找到这部片的播放地址。'), findsOneWidget);
    expect(find.text('暂时没有可播放的集数'), findsNothing);
    expect(find.byType(PlayerScreen), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('搜索全失败：出失败文案，与真没有分开', (tester) async {
    await pumpDetail(
      tester,
      chainBuilder: (avId, repository, store) => _FakeChain(
        repository: repository,
        store: store,
        avId: avId,
      ),
      onlineProbe: (avId) async => throw StateError('network down'),
    );
    expect(find.text('暂无可播线路'), findsOneWidget);
    expect(find.text('在线查找失败，请检查网络后重试。'), findsOneWidget);
    expect(find.text('暂时没有可播放的集数'), findsNothing);
    expect(find.byType(PlayerScreen), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
