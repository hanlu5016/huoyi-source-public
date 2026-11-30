// 播放页番号补全（2026-11-29 站源形态播放页对齐批）：经站源线
// （115 等）点播落到 PlayerScreen 的带番号作品，站方详情只有
// 标题与直链时，简介/演员/剧照/评分应与统一详情页同一套补全
// 链补上（本地库反查 + 数据库演员 + JavDB 接口）；无番号普通
// 影视不触发补全；站方自带简介不被覆盖；补全不挡页面起播。
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/actress/code_meta_section.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_fixtures.dart';

/// 假 JavDB 客户端：ADN-644 精确命中，带评分/剧照/演员/海报；
/// gate 不开时搜索挂起（验补全不挡起播）。
class _FakeJavdbClient extends JavdbApiClient {
  int searchCalls = 0;
  int extraCalls = 0;
  Completer<void>? gate;

  @override
  Future<List<JavdbMovie>> searchMovies(String keyword, {int page = 1}) async {
    searchCalls++;
    final g = gate;
    if (g != null) await g.future;
    if (keyword != 'ADN-644') return const [];
    return const [
      JavdbMovie(id: 'mv-adn644', number: 'ADN-644', title: 'ADN-644'),
    ];
  }

  @override
  Future<JavdbMovieExtra> movieExtra(String movieId) async {
    extraCalls++;
    if (movieId != 'mv-adn644') return const JavdbMovieExtra();
    return const JavdbMovieExtra(
      score: '4.5',
      scoreCount: 123,
      poster: 'https://img.example/poster.jpg',
      stills: [
        'https://img.example/still-a.jpg',
        'https://img.example/still-b.jpg',
      ],
      actors: [JavdbActor(id: 'a1', name: '接口演员乙')],
    );
  }
}

int _dbEntryCalls = 0;
int _dbCastCalls = 0;

/// 模拟已导入女优库反查：ADN-644 的封面/简介/日期真值。
Future<DbCodeEntry?> _fakeDbEntry(String code) async {
  _dbEntryCalls++;
  if (code != 'ADN-644') return null;
  return (
    cover: 'https://img.example/db-cover.jpg',
    content: '本地库里的真简介文字。',
    pubdate: '2024-05-17',
    typeName: '有码',
  );
}

/// 模拟已导入女优库按番号查演员。
Future<DbCodeCast> _fakeDbCast(String code) async {
  _dbCastCalls++;
  if (code != 'ADN-644') return emptyDbCodeCast;
  return (
    female: <({String name, String avatarUrl})>[
      (name: '库内演员甲', avatarUrl: ''),
    ],
    male: <({String name, String avatarUrl})>[],
  );
}

/// 站源形态详情（照 DetailScreen._playPan115Line 的构造：新
/// Drama 只有标题/封面/标签，简介、演员、剧照全空）。
DramaDetail _siteFormDetail() {
  return DramaDetail(
    const Drama(
      id: 'pan115:file-1',
      source: 'pan115',
      sourceId: 'file-1',
      title: 'ADN-644 你，原谅我…。心灵的空隙',
    ),
    [
      Episode(
        {'id': 'https://cdn.example/adn644.mp4', 'title': '正片', 'direct': true},
        1,
      ),
    ],
  );
}

void main() {
  Future<void> settle(WidgetTester tester, [int times = 12]) async {
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> unmount(WidgetTester tester) async {
    // 播放器有周期定时器：先把假时钟推过去再拆树（与既有播放
    // 页测试同一收尾写法）。
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    debugDefaultTargetPlatformOverride = null;
  }

  Future<void> mount(
    WidgetTester tester, {
    required DramaDetail detail,
    _FakeJavdbClient? client,
    Future<DbCodeEntry?> Function(String code)? dbEntryLoader,
    Future<DbCodeCast> Function(String code)? dbCastLoader,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });
    SharedPreferences.setMockInitialValues({
      'playback': '{"orientationMode":"landscape"}',
    });
    final store = LocalStore(await SharedPreferences.getInstance());
    final platform = ScriptedPlayer();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: PlayerScreen(
          detail: detail,
          initialIndex: 0,
          repository: RouteRepository(),
          store: store,
          playerFactory: () => Player(platformPlayer: platform),
          videoBuilder: (controls) => controls,
          javdbStillsClient: client,
          dbEntryLoader: dbEntryLoader,
          dbCastLoader: dbCastLoader,
        ),
      ),
    );
    await settle(tester);
  }

  /// 等补全链（真实异步：420 码资源加载 + 注入查询）落地。
  Future<void> waitFor(WidgetTester tester, Finder finder) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 150)),
      );
      await settle(tester, 4);
      if (finder.evaluate().isNotEmpty) return;
    }
  }

  setUp(() {
    _dbEntryCalls = 0;
    _dbCastCalls = 0;
  });

  testWidgets('站源形态带番号：简介/演员/剧照/评分补全，站源元素仍在', (
    tester,
  ) async {
    final client = _FakeJavdbClient();
    await mount(
      tester,
      detail: _siteFormDetail(),
      client: client,
      dbEntryLoader: _fakeDbEntry,
      dbCastLoader: _fakeDbCast,
    );
    // 本地库反查是微任务级返回，挂载收尾时可能已补上，故不
    // 断言补全前的「暂无简介」瞬间态（该态由无番号用例覆盖）。
    await waitFor(tester, find.text('本地库里的真简介文字。'));
    // 简介被本地库真值补上，旧占位消失。
    expect(find.text('本地库里的真简介文字。'), findsOneWidget);
    expect(find.text('暂无简介'), findsNothing);
    // 演员区出现（数据库演员与接口演员至少一路落地）。
    expect(find.byKey(const ValueKey('player-cast-section')), findsOneWidget);
    expect(
      find.text('库内演员甲').evaluate().isNotEmpty ||
          find.text('接口演员乙').evaluate().isNotEmpty,
      isTrue,
    );
    // 剧照区出现。
    expect(find.byKey(const ValueKey('player-stills-section')), findsOneWidget);
    // 评分进行信息头（照详情页格式：原值 + 人数）。
    expect(find.textContaining('评分 4.5（共 123 人评分）'), findsOneWidget);
    // 站源形态自有元素仍在：选集、追剧、站源行。
    expect(find.byKey(const ValueKey('episode-chip-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-follow-status')), findsOneWidget);
    expect(find.textContaining('站源：'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('补全在后台跑：搜索未回时页面与选集已可操作', (tester) async {
    final client = _FakeJavdbClient()..gate = Completer<void>();
    await mount(
      tester,
      detail: _siteFormDetail(),
      client: client,
      dbEntryLoader: _fakeDbEntry,
      dbCastLoader: _fakeDbCast,
    );
    await settle(tester);
    // JavDB 搜索还挂着，页面骨架（信息区、选集、追剧）已渲染。
    expect(find.byKey(const ValueKey('player-info-scroll')), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-chip-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-follow-status')), findsOneWidget);
    expect(client.searchCalls, greaterThan(0));
    // 放行后补全跟上。
    client.gate!.complete();
    await waitFor(tester, find.textContaining('评分 4.5'));
    expect(find.textContaining('评分 4.5（共 123 人评分）'), findsOneWidget);
    await unmount(tester);
  });

  testWidgets('无番号普通影视：不触发任何补全，站内数据照旧', (tester) async {
    final client = _FakeJavdbClient();
    await mount(
      tester,
      detail: DramaDetail(
        const Drama(
          id: 'site-1',
          source: 'hongguo',
          title: '普通短剧一',
          description: '站方自带简介。',
          episodes: 1,
        ),
        [Episode({'id': '1', 'title': '第1集', 'currentEpisode': 1}, 1)],
      ),
      client: client,
      dbEntryLoader: _fakeDbEntry,
      dbCastLoader: _fakeDbCast,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 600)),
    );
    await settle(tester);
    expect(client.searchCalls, 0);
    expect(_dbEntryCalls, 0);
    expect(_dbCastCalls, 0);
    expect(find.text('站方自带简介。'), findsOneWidget);
    expect(find.byKey(const ValueKey('player-cast-section')), findsNothing);
    expect(find.byKey(const ValueKey('player-stills-section')), findsNothing);
    await unmount(tester);
  });

  testWidgets('带番号但站方自带简介：补全不覆盖站方简介', (tester) async {
    final client = _FakeJavdbClient();
    await mount(
      tester,
      detail: DramaDetail(
        const Drama(
          id: 'pan115:file-2',
          source: 'pan115',
          sourceId: 'file-2',
          title: 'ADN-644 你，原谅我…。心灵的空隙',
          description: '站方自己的简介。',
        ),
        [
          Episode(
            {
              'id': 'https://cdn.example/adn644.mp4',
              'title': '正片',
              'direct': true,
            },
            1,
          ),
        ],
      ),
      client: client,
      dbEntryLoader: _fakeDbEntry,
      dbCastLoader: _fakeDbCast,
    );
    await waitFor(tester, find.textContaining('评分 4.5'));
    // 评分补上了，简介仍是站方自己的、没被本地库那段替换。
    expect(find.text('站方自己的简介。'), findsOneWidget);
    expect(find.text('本地库里的真简介文字。'), findsNothing);
    await unmount(tester);
  });
}
