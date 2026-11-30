// 详情页磁力三腿接通（2026-11-29）：
// - 磁力作品（CWPBD-07 形态：番号栏位是磁力哈希、封面空、
//   站方 0 集）打开详情，本地磁力被捞出成「磁力」线路行，
//   选集区出指引而非「暂时没有可播放的集数」死胡同；
// - 点磁力行：引擎未装、115 未登录 → 中文引导登入，不默
//   默失败。
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/actress/actress_play.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/cloud_drive/cloud_115_offline.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

class _EmptyDetailRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(drama, const []);
}

class _LoggedOutGateway implements Pan115Gateway {
  @override
  Future<bool> isLoggedIn() async => false;

  @override
  Future<CloudDriveFile?> findFileByCode(String code) async => null;

  @override
  Future<CloudDirectLink?> directLink(CloudDriveFile file) async => null;

  @override
  Future<List<Pan115OfflineTask>> listOfflineTasks() async => const [];

  @override
  Future<bool> submitOffline(String url) async => false;

  @override
  Future<Set<String>> submittedHashes() async => const {};

  @override
  Future<void> recordSubmitted(String hash) async {}
}

const _magnetDrama = Drama(
  id: 'whoslocal:magnet-1663f760dd9aabbccddeeff0011223344556677',
  source: 'whos',
  sourceId: 'whoslocal:magnet-1663f760dd9aabbccddeeff0011223344556677',
  title: '[无码字幕]CWPBD-07 猫步毒药 水森翠',
  tags: ['magnet-1663f760dd9aabbccddeeff0011223344556677'],
);

const _magnetUrl =
    'magnet:?xt=urn:btih:1663f760dd9aabbccddeeff0011223344556677';

Future<List<String>> _fakeLocalMagnets(String code) async =>
    code == 'CWPBD-07' ? const [_magnetUrl] : const [];

Future<void> _pumpDetail(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = LocalStore(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: DetailScreen(
        drama: _magnetDrama,
        repository: _EmptyDetailRepository(),
        store: store,
        pan115Gateway: _LoggedOutGateway(),
        localMagnetLoader: _fakeLocalMagnets,
      ),
    ),
  );
  // 等磁力线路行出现（本地磁力装载是后台补充链）。
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (find
        .byKey(const ValueKey('actress-local-magnet-section'))
        .evaluate()
        .isNotEmpty) {
      break;
    }
  }
  await tester.pump(const Duration(milliseconds: 200));
}

/// 磁力区在懒加载滚动区中部，没进视口不会构建：滚到它
/// （页面里另有嵌套滚动区，须显式指定主滚动区）。
Future<void> _scrollToMagnetSection(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('actress-local-magnet-section')),
    240,
    maxScrolls: 40,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 帧提取通道 mock（与 detail_unify 组同款）：集数预览帧
  // 提取在测试里直接回空，不留 25 秒超时定时器挂账。
  const frameChannel = MethodChannel('moyi/frame_extractor');
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(frameChannel, (_) async => null);
  });

  testWidgets('磁力作品进详情：磁力线路行出现、无零集数死胡同', (tester) async {
    await _pumpDetail(tester);
    // 选集状态区：出磁力指引，不出死胡同面板。
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('magnet-line-hint')),
      240,
      maxScrolls: 40,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('magnet-line-hint')), findsOneWidget);
    expect(find.text('暂时没有可播放的集数'), findsNothing);
    expect(find.text('暂无可播线路'), findsNothing);
    await _scrollToMagnetSection(tester);
    expect(
      find.byKey(const ValueKey('actress-local-magnet-section')),
      findsOneWidget,
    );
  });

  testWidgets('点磁力行：115 未登录给中文引导，不默默失败', (tester) async {
    await _pumpDetail(tester);
    await _scrollToMagnetSection(tester);
    final tile = find.byKey(const ValueKey('actress-local-magnet-play'));
    expect(tile, findsOneWidget);
    // 直调 onTap（点按的墨水飞溅 shader 在本机测试环境缺
    // 失、会污染断言；要验的是点播处理路径本身）。
    tester.widget<ListTile>(tile).onTap!();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (find.textContaining('还没登入').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('还没登入'), findsWidgets);
  });

  testWidgets('同番号三路齐挂：本地集数＋在线备线＋磁力行同屏', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    final repository = _EmptyDetailRepository();
    const drama = Drama(
      id: 'whos:abc-123',
      source: 'whos',
      sourceId: 'abc-123',
      title: 'ABC-123 三路齐挂作品',
      tags: ['ABC-123'],
    );
    // 在线备线假链：被详情页调到就回一条在线候选（备线）。
    final chain = _FakeChain(
      repository: repository,
      store: store,
      avId: 'ABC-123',
      candidate: ActressPlayCandidate(
        detail: DramaDetail(
          const Drama(
            id: 'missav-hit',
            source: 'missav',
            sourceId: 'missav-hit',
            title: 'ABC-123 站方标题',
          ),
          [Episode({'id': 'ep-online', 'title': '在线正片'}, 1)],
        ),
        episodeIndex: 0,
      ),
    );
    var builderCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: DetailScreen(
          drama: drama,
          // 本地线路：详情自带两集（数据库/站方线路）。
          initialDetail: DramaDetail(drama, [
            Episode({'id': 'ep-local-1', 'title': '本地正片上'}, 1),
            Episode({'id': 'ep-local-2', 'title': '本地正片下'}, 2),
          ]),
          repository: repository,
          store: store,
          pan115Gateway: _LoggedOutGateway(),
          localMagnetLoader: (code) async =>
              code == 'ABC-123' ? const [_magnetUrl] : const [],
          codeLineChainBuilder: (avId) {
            builderCalls++;
            return chain;
          },
          codeLineOnlineProbe: (avId) async => null,
          codeLineSlowProbe: (avId, sourceId) async => null,
          playerFactory: () => Player(platformPlayer: ScriptedPlayer()),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (find
          .byKey(const ValueKey('actress-local-magnet-section'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    // 本地线路在：选集摘要出「选集 · 2 集」，展开后两集
    // 标题都在（集数标题在懒加载滚动区里，拖拽找）。
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.text('选集 · 2 集').evaluate().isNotEmpty) break;
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('选集 · 2 集'), findsOneWidget);
    await tester.tap(find.text('选集 · 2 集'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('本地正片上'), findsOneWidget);
    expect(find.text('本地正片下'), findsOneWidget);
    // 在线线路真跑了备线：搜线链被构造且被调到（候选作
    // 备选，不顶替本地线路）。
    expect(builderCalls, greaterThan(0));
    expect(chain.nextCalls, greaterThan(0));
    // 磁力路在：磁力播放行同屏。
    await _scrollToMagnetSection(tester);
    expect(
      find.byKey(const ValueKey('actress-local-magnet-section')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('actress-local-magnet-play')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('JavDB 独有磁力：本地没磁力时磁力行改挂 JavDB 那份、点按走播放', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    const drama = Drama(
      id: 'javdb:xyz-999',
      source: 'javdb',
      sourceId: 'mx1',
      title: 'XYZ-999 在线独有作',
      tags: ['XYZ-999'],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: DetailScreen(
          drama: drama,
          repository: _EmptyDetailRepository(),
          store: store,
          pan115Gateway: _LoggedOutGateway(),
          // 本地库没有这部的磁力。
          localMagnetLoader: (code) async => const [],
          javdbStillsClient: _fakeJavdbWithMagnet(),
        ),
      ),
    );
    // 等磁力播放行出现（补充链：搜索→磁力；磁力区在懒加
    // 载滚动区中部，先滚到磁力播放行、区才会构建出来）。
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (find
          .byKey(const ValueKey('actress-local-magnet-section'))
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }
    // 磁力播放行改挂 JavDB 磁力（本地优先口径下本地为空）。
    await _scrollToMagnetSection(tester);
    expect(
      find.byKey(const ValueKey('actress-local-magnet-play')),
      findsOneWidget,
    );
    // JavDB 磁力区同屏在（滚到同一带后已构建）。
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('javdb-magnets-section')),
      240,
      maxScrolls: 40,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.byKey(const ValueKey('javdb-magnets-section')),
      findsOneWidget,
    );
    await _scrollToMagnetSection(tester);
    // 点磁力行走播放链：未登入 115 给中文引导（不是复制）。
    final tile = find.byKey(const ValueKey('actress-local-magnet-play'));
    tester.widget<ListTile>(tile).onTap!();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (find.textContaining('还没登入').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('还没登入'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}

/// 在线备线假链：nextPlayable 回固定候选并计数。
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

String _envelope(Object? data) => jsonEncode({'success': true, 'data': data});

/// 假 JavDB：XYZ-999 搜索命中 mx1、mx1 有一条磁力。
JavdbApiClient _fakeJavdbWithMagnet() {
  return JavdbApiClient(
    fetch: (url) async {
      if (url.contains('api/v2/search')) {
        return _envelope({
          'movies': [
            {
              'id': 'mx1',
              'number': 'XYZ-999',
              'title': 'XYZ-999 在线独有作',
              'thumb_url': 'https://c0.jdbstatic.com/thumbs/mx1.jpg',
              'cover_url': 'https://c0.jdbstatic.com/covers/mx1.jpg',
            },
          ],
        });
      }
      if (url.contains('/magnets')) {
        return _envelope({
          'magnets': [
            {
              'hash': 'BBBB0123456789ABCDEF0123456789ABCDEF0123',
              'name': 'XYZ-999 HD',
              'size': 1024,
              'created_at': '2024-06-15T00:00:00.000Z',
              'hd': true,
            },
          ],
        });
      }
      if (url.contains('/reviews') || url.contains('/lists')) {
        final key = url.contains('/reviews') ? 'reviews' : 'lists';
        return _envelope({key: const []});
      }
      if (url.contains('api/v4/movies/')) {
        return _envelope({'movie': const <String, Object?>{}});
      }
      throw StateError('未预期的网址：$url');
    },
  );
}
