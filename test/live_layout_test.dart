import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:moyi/live_models.dart';
import 'package:moyi/live_playback.dart';
import 'package:moyi/live_player_screen.dart';
import 'package:moyi/live_repository.dart';
import 'package:moyi/live_screen.dart';
import 'package:moyi/live_sources.dart';
import 'package:moyi/live_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_fixtures.dart';

class _LayoutLiveRepository extends LiveRepository {
  @override
  Future<List<LivePlatform>> platforms(
    LiveSource source, {
    bool force = false,
  }) async => [
    const LivePlatform(id: 'g1', name: '测试分组', count: 2),
    const LivePlatform(id: 'g2', name: '第二分组', count: 1),
  ];

  @override
  Future<List<LiveChannel>> channels(
    LiveSource source,
    LivePlatform platform, {
    int page = 1,
    bool force = false,
  }) async {
    if (platform.id == 'g2') {
      return [
        LiveChannel(
          key: 'k3',
          name: '频道三',
          urls: const ['https://example.com/c.m3u8'],
          number: '003',
          group: '第二分组',
          source: source.id,
        ),
      ];
    }
    return [
      LiveChannel(
        key: 'k1',
        name: '频道一',
        urls: const [
          'https://example.com/a1.m3u8',
          'https://example.com/a2.m3u8',
        ],
        number: '001',
        group: '测试分组',
        source: source.id,
        subtitle: '主播小明',
      ),
      LiveChannel(
        key: 'k2',
        name: '频道二',
        urls: const ['https://example.com/b.m3u8'],
        number: '002',
        group: '测试分组',
        source: source.id,
      ),
    ];
  }

  @override
  Future<LivePlayback> playback(
    LiveSource source,
    LiveChannel channel,
  ) async => LivePlayback(url: channel.url);
}

/// 播放控制器替身：与 live_fullscreen_exit_test 的 _FakePlayback 同款，
/// 另记线路与解码模式，供默认行为断言。画面走 videoBuilder 替身。
class _LayoutFakePlayback extends LivePlaybackController {
  _LayoutFakePlayback({required super.repository})
    : _player = Player(platformPlayer: ScriptedPlayer());

  final Player _player;
  LiveSource? _source;
  List<LiveChannel> _channels = const [];
  int _index = 0;
  int _route = 0;
  LiveDecoderMode _decoderMode = LiveDecoderMode.auto;
  int playCalls = 0;

  @override
  Player get player => _player;

  @override
  VideoController? get controller => null;

  @override
  LiveSource? get source => _source;

  @override
  List<LiveChannel> get channels => _channels;

  @override
  LiveChannel? get channel => _channels.isEmpty
      ? null
      : _channels[_index.clamp(0, _channels.length - 1)];

  @override
  int get index => _index;

  @override
  int get count => _channels.length;

  @override
  bool get loading => false;

  @override
  bool get buffering => false;

  @override
  String? get error => null;

  @override
  bool get ready => true;

  @override
  double get aspectRatio => 16 / 9;

  @override
  int get route => _route;

  @override
  LiveDecoderMode get decoderMode => _decoderMode;

  @override
  Future<void> load(
    LiveSource source,
    List<LiveChannel> channels, {
    int index = 0,
    bool autoplay = true,
  }) async {
    _source = source;
    _channels = List.of(channels);
    _index = channels.isEmpty ? 0 : index.clamp(0, channels.length - 1);
    notifyListeners();
  }

  @override
  Future<void> play(int index, {bool reconnect = false}) async {
    playCalls++;
    if (_channels.isEmpty) return;
    _index = index.clamp(0, _channels.length - 1);
    notifyListeners();
  }

  @override
  Future<void> playRoute(int route) async {
    _route = route < 0 ? 0 : route;
    await play(_index);
  }

  @override
  Future<void> setDecoderMode(LiveDecoderMode mode) async {
    _decoderMode = mode;
    notifyListeners();
  }

  @override
  Future<bool> resetDefaults() async {
    final changed = _route != 0 || _decoderMode != LiveDecoderMode.auto;
    _route = 0;
    _decoderMode = LiveDecoderMode.auto;
    notifyListeners();
    return changed;
  }

  @override
  Future<void> retry() => play(_index, reconnect: true);

  @override
  void switchBy(int delta) {
    if (_channels.isEmpty) return;
    _index = (_index + delta).clamp(0, _channels.length - 1);
    notifyListeners();
  }

  @override
  void dispose() {
    _player.dispose();
    super.dispose();
  }
}

Future<_LayoutFakePlayback> _pumpLive(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final store = LiveStore(prefs, 'default')..load();
  addTearDown(store.dispose);
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final repository = _LayoutLiveRepository();
  final playback = _LayoutFakePlayback(repository: repository);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: LiveScreen(
          repository: repository,
          store: store,
          greenMode: false,
          playbackController: playback,
          videoBuilder: (_, _) => const SizedBox(),
        ),
      ),
    ),
  );
  for (
    var i = 0;
    i < 30 && find.byKey(const ValueKey('live-grid')).evaluate().isEmpty;
    i++
  ) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(find.byKey(const ValueKey('live-grid')), findsOneWidget);
  return playback;
}


Future<void> _waitForText(WidgetTester tester, String text) async {
  for (var i = 0; i < 30 && find.text(text).evaluate().isEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}



void main() {
  test('时钟格式：日期行与时间行', () {
    final time = DateTime(2026, 11, 14, 22, 13, 27);
    expect(liveClockDateLine(time), '11/14 周六');
    expect(liveClockTimeLine(time), '22:13:27');
    expect(liveClockDateLine(DateTime(2026, 11, 16, 9, 5, 3)), '11/16 周一');
    expect(liveClockTimeLine(DateTime(2026, 11, 16, 9, 5, 3)), '09:05:03');
  });

  test('解码模式：标签、mpv 取值、循环顺序', () {
    expect(LiveDecoderMode.auto.label, '自动');
    expect(LiveDecoderMode.hardware.label, '硬解');
    expect(LiveDecoderMode.software.label, '软解');
    expect(LiveDecoderMode.auto.mpvValue, 'auto-safe');
    expect(LiveDecoderMode.hardware.mpvValue, 'mediacodec-copy');
    expect(LiveDecoderMode.software.mpvValue, 'no');
    expect(LiveDecoderMode.auto.next, LiveDecoderMode.hardware);
    expect(LiveDecoderMode.hardware.next, LiveDecoderMode.software);
    expect(LiveDecoderMode.software.next, LiveDecoderMode.auto);
  });

  testWidgets('视频区顶栏：整个撤掉、无频道名、无信息钮、无设置齿轮、无分辨率、无网速', (tester) async {
    await _pumpLive(tester);
    // 顶栏已按用户 2026-11-26 令整个撤掉：频道名也不在视频区
    // 顶部显示（只在下方节目卡与频道格里出现）；信息钮与分辨
    // 率读数上一批已撤；设置齿轮更早已撤（解码/睡眠/恢复默认
    // 三项在软件设置页「直播设置」节）；网速无数据时不显示；
    // 时钟已随版式撤掉。
    expect(find.byKey(const ValueKey('live-video-title')), findsNothing);
    expect(find.text('频道一'), findsWidgets);
    expect(find.byKey(const ValueKey('live-video-info')), findsNothing);
    expect(find.byKey(const ValueKey('live-video-settings')), findsNothing);
    expect(
      find.byKey(const ValueKey('live-video-resolution')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('live-clock')), findsNothing);
    expect(
      find.byKey(const ValueKey('live-speed-badge')),
      findsNothing,
    );
    // 未播时中间不盖大播放三角（用户口径：改版前没有，已去掉）。
    expect(find.byKey(const ValueKey('live-video-play')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('信息行：左槽预览帧+节目卡，正在播放是真标题、即将播放是下一条', (tester) async {
    await _pumpLive(tester);
    // 左槽是预览帧（原数字卡已撤），频道号只作角标小字出现在帧
    // 上；右卡“正在播放”= 当前标题（subtitle 不同则拼在后面），
    // “即将播放”= 列表里下一条标题（用户口径）。
    expect(find.byKey(const ValueKey('live-number-card')), findsNothing);
    expect(find.byKey(const ValueKey('live-info-preview')), findsOneWidget);
    expect(find.text('001'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-epg-card')), findsOneWidget);
    expect(find.text('正在播放：频道一 · 主播小明'), findsOneWidget);
    expect(find.text('即将播放：频道二'), findsOneWidget);
    // subtitle 只在节目卡里出现一次，不再三处重复。
    expect(find.textContaining('主播小明'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('三列网格：点分组切换频道列、再点回原分组', (tester) async {
    await _pumpLive(tester);
    expect(find.text('频道一'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('live-group-g2')));
    await _waitForText(tester, '频道三');
    expect(find.text('频道三'), findsWidgets);
    expect(find.text('频道一'), findsNothing);
    expect(find.text('频道二'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('live-group-g1')));
    await _waitForText(tester, '频道一');
    expect(find.text('频道一'), findsWidgets);
    expect(find.text('频道三'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('换台：点频道格切换当前频道、号卡与节目卡跟过去', (tester) async {
    final playback = await _pumpLive(tester);
    expect(playback.channel?.name, '频道一');
    // 频道一有 2 条线路，线路列出现线路 1/2 胶囊格。
    expect(find.text('线路1'), findsOneWidget);
    expect(find.text('线路2'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('live-channel-k2')));
    await tester.pump(const Duration(milliseconds: 100));
    expect(playback.channel?.name, '频道二');
    expect(playback.playCalls, greaterThan(0));
    // 号卡跟到 002；节目卡“正在播放”跟到新频道标题，频道二是
    // 最后一条、没有下一条才写暂无节目信息。
    expect(find.text('002'), findsOneWidget);
    expect(find.text('正在播放：频道二'), findsOneWidget);
    expect(find.text('即将播放：暂无节目信息'), findsOneWidget);
    expect(find.text('主播小明'), findsNothing);
    // 频道二只有 1 条线路，线路 2 消失。
    expect(find.text('线路1'), findsOneWidget);
    expect(find.text('线路2'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('功能键排已删：四键与标签都不在、频道卡与列表仍在', (tester) async {
    final playback = await _pumpLive(tester);
    expect(find.byKey(const ValueKey('live-decoder-button')), findsNothing);
    expect(find.byKey(const ValueKey('live-route-button')), findsNothing);
    expect(find.byKey(const ValueKey('live-default-button')), findsNothing);
    expect(find.byKey(const ValueKey('live-speed-button')), findsNothing);
    expect(find.text('1.0倍速'), findsNothing);
    expect(find.text('线路 1/2'), findsNothing);
    // 底层仍走默认：首条线路、自动解码。
    expect(playback.route, 0);
    expect(playback.decoderMode, LiveDecoderMode.auto);
    // 收藏入口在网格左列首行，不再是面板行里的按钮；三列网格在。
    expect(find.byKey(const ValueKey('live-favourites-button')), findsNothing);
    expect(find.byKey(const ValueKey('live-grid')), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
    expect(find.byKey(const ValueKey('live-channel-k1')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('收藏控件（2026-11-29 用户令）', () {
    testWidgets('频道格星标：点星收藏进收藏分组、再点取消消失', (tester) async {
      await _pumpLive(tester);
      final screen = tester.widget<LiveScreen>(find.byType(LiveScreen));
      final store = screen.store;
      expect(store.isFavourite('k1'), isFalse);
      expect(
        find.byKey(const ValueKey('live-channel-fav-k1')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('live-channel-fav-k1')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.isFavourite('k1'), isTrue);
      // 左列「收藏」分组计数跟着变（只看收藏格里的计数，
      // 别的分组也有 1 个频道的格、不混）。
      final favCell = find.byKey(const ValueKey('live-group-__favourites'));
      expect(
        find.descendant(of: favCell, matching: find.text('1 个')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('live-channel-fav-k1')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(store.isFavourite('k1'), isFalse);
      expect(
        find.descendant(of: favCell, matching: find.text('1 个')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('点视频区：不进全屏、只切换控件条显/收', (tester) async {
      await _pumpLive(tester);
      // 控件条默认在：条上的睡眠定时钮可见（条在视频区底部）。
      expect(find.byKey(const ValueKey('live-sleep-timer')), findsOneWidget);
      // 点视频区中央：不许进全屏（没有全屏页被推上来），
      // 控件条收起。单击与双击（重试）共用手势区，单击要等
      // 双击判定超时才落，沉降给足 400ms。
      await tester.tap(find.byKey(const ValueKey('live-video-gesture')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(LivePlayerScreen), findsNothing);
      expect(find.byKey(const ValueKey('live-sleep-timer')), findsNothing);
      // 再点：控件条回来（含收藏星与全屏钮，全屏只走钮）。
      await tester.tap(find.byKey(const ValueKey('live-video-gesture')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('live-sleep-timer')), findsOneWidget);
      expect(find.byType(LivePlayerScreen), findsNothing);
      expect(tester.takeException(), isNull);
    });

    test('收藏落盘：重建 store 还在、取消后消失', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LiveStore(prefs, 'default')..load();
      const channel = LiveChannel(
        key: 'k1',
        name: '频道一',
        urls: ['https://example.com/a.m3u8'],
        number: '001',
        group: '测试分组',
        source: 'fake',
      );
      await store.toggleFavourite(channel);
      expect(store.isFavourite('k1'), isTrue);
      final store2 = LiveStore(prefs, 'default')..load();
      expect(store2.isFavourite('k1'), isTrue);
      expect(store2.favourites.single.name, '频道一');
      await store2.toggleFavourite(channel);
      final store3 = LiveStore(prefs, 'default')..load();
      expect(store3.isFavourite('k1'), isFalse);
    });
  });
}
