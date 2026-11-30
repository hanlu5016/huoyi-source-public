// 听读播放器界面改版验收（2026-12-01 用户令）：
//
// - 详情页不要内嵌播放卡：点集起播，控制只走迷你胶囊＋全屏页。
// - 全屏播放页打开期间胶囊不悬浮、退出恢复：让路走双信号
//   （openPages 计数＋路由栈顶感知），计数被打乱时路由信号兜底
//   （真机实证计数失效、胶囊压在播放页上）。
// - 飞卢听书书名不许再变网址：jar 听书源 detail 不再拿 bookId
//   （听书页网址）当标题占位压掉详情真名。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/audio_mini_bar.dart';
import 'package:moyi/audio_playback.dart';
import 'package:moyi/audio_player_page.dart';
import 'package:moyi/content_detail_screen.dart';
import 'package:moyi/content_jar_audio.dart';
import 'package:moyi/content_models.dart';
import 'package:moyi/jar_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAudioEngine implements AudioPlayerEngine {
  final _positionController = StreamController<Duration>();
  final _durationController = StreamController<Duration>();
  final _playingController = StreamController<bool>();
  final _completedController = StreamController<bool>();
  final _errorController = StreamController<String>();

  final opens = <String>[];
  bool playingValue = false;
  Duration positionValue = Duration.zero;
  Duration durationValue = Duration.zero;

  @override
  Stream<Duration> get positionStream => _positionController.stream;
  @override
  Stream<Duration> get durationStream => _durationController.stream;
  @override
  Stream<bool> get playingStream => _playingController.stream;
  @override
  Stream<bool> get completedStream => _completedController.stream;
  @override
  Stream<String> get errorStream => _errorController.stream;
  @override
  bool get playing => playingValue;
  @override
  Duration get position => positionValue;
  @override
  Duration get duration => durationValue;

  void emitPlaying(bool value) {
    playingValue = value;
    _playingController.add(value);
  }

  @override
  Future<void> open(String url) async {
    opens.add(url);
    positionValue = Duration.zero;
    durationValue = Duration.zero;
  }

  @override
  Future<void> play() async => emitPlaying(true);

  @override
  Future<void> pause() async => emitPlaying(false);

  @override
  Future<void> stop() async {
    playingValue = false;
  }

  @override
  Future<void> seek(Duration position) async {
    positionValue = position;
    _positionController.add(position);
  }

  @override
  Future<void> setRate(double rate) async {}

  @override
  Future<void> dispose() async {}
}

class FakeListenSource extends ContentSource {
  static const books = [
    ContentBook(id: 'b1', title: '剑来', author: '烽火戏诸侯'),
    ContentBook(id: 'b2', title: '大国相', author: '余人'),
  ];
  static const chapters = [
    ContentChapter(id: 'c0', title: '第001集_寒门书生'),
    ContentChapter(id: 'c1', title: '第002集_青山下'),
    ContentChapter(id: 'c2', title: '第003集_贺寿'),
  ];

  @override
  String get id => 'fake_listen_rework';
  @override
  String get name => '假听书源';
  @override
  ContentSection get section => ContentSection.audio;

  @override
  Future<List<ContentCategory>> categories() async =>
      const [ContentCategory(id: 'all', name: '全部')];

  @override
  Future<ContentPage> catalog(String categoryId, int page) async =>
      const ContentPage(items: books);

  @override
  Future<ContentPage> search(String keyword, int page) async =>
      const ContentPage(items: books);

  @override
  Future<ContentBookDetail> detail(String bookId) async {
    final book = books.firstWhere(
      (b) => b.id == bookId,
      orElse: () => books[1],
    );
    return ContentBookDetail(book: book, chapters: chapters);
  }

  @override
  Future<ContentAudioTrack> audioTrack(
    String bookId,
    ContentChapter chapter,
  ) async => ContentAudioTrack(url: 'https://example.com/${chapter.id}.mp3');
}

ContentBookDetail fakeDetail() => ContentBookDetail(
  book: FakeListenSource.books[1],
  chapters: FakeListenSource.chapters,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  FakeAudioEngine? engine;
  AudioPlaybackController? controller;

  Future<void> flush() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    while (tester.takeException() != null) {}
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    for (final name in ['moyi/audio_media', 'moyi/audio_capsule']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        return true;
      });
    }
    messenger.setMockMethodCallHandler(
      const MethodChannel('moyi/floating_window'),
      (call) async => null,
    );
  });

  tearDown(() {
    controller = null;
    engine = null;
    AudioPlaybackController.resetInstance();
    AudioPlayerPage.openPages.value = 0;
  });

  AudioPlaybackController makeController() {
    engine = FakeAudioEngine();
    controller = AudioPlaybackController(engine: engine);
    AudioPlaybackController.installTestInstance(controller!);
    return controller!;
  }

  testWidgets('全屏页打开期间胶囊不悬浮：计数被打乱也有路由信号兜底，退出恢复且播放不断', (
    tester,
  ) async {
    final c = makeController();
    final source = FakeListenSource();
    await tester.runAsync(() async {
      await c.playChapter(source, fakeDetail(), 1);
      await flush();
    });

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        navigatorObservers: [audioPlayerRouteObserver],
        builder: (context, child) =>
            AudioMiniBarOverlay(navigatorKey: navKey, child: child!),
        home: const Scaffold(body: Center(child: Text('首页占位'))),
      ),
    );
    await settle(tester);
    // 在播：胶囊在。
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);

    // 点胶囊进全屏页（走与生产同一入口）。
    openCurrentAudioPlayer(navKey.currentState!);
    await settle(tester);
    expect(find.byKey(const ValueKey('audio-player-toggle')), findsOneWidget);
    expect(audioPlayerRouteObserver.playerPageOnTop.value, isTrue);
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);

    // 模拟计数失灵（真机实证形态）：计数归零，胶囊仍须靠路由
    // 信号让路，不许压回播放页。
    AudioPlayerPage.openPages.value = 0;
    await tester.pump();
    await settle(tester);
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);

    // 退出播放页：胶囊恢复，播放不中断。
    await tester.tap(find.byKey(const ValueKey('audio-player-close')));
    await settle(tester);
    expect(audioPlayerRouteObserver.playerPageOnTop.value, isFalse);
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);
    expect(c.hasOwnTrack, isTrue);
    expect(c.playing, isTrue);
  });

  testWidgets('详情页无内嵌播放卡：点集起播，页面只剩胶囊一个播放面', (tester) async {
    final c = makeController();
    final source = FakeListenSource();

    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navKey,
        navigatorObservers: [audioPlayerRouteObserver],
        builder: (context, child) =>
            AudioMiniBarOverlay(navigatorKey: navKey, child: child!),
        home: ContentDetailScreen(
          source: source,
          book: FakeListenSource.books[1],
        ),
      ),
    );
    await settle(tester);

    // 未起播：没有播放卡、没有进度条，集数列表在。
    expect(find.byKey(const ValueKey('detail-player-open-page')), findsNothing);
    expect(find.byKey(const ValueKey('detail-audio-sleep')), findsNothing);
    expect(find.byType(Slider), findsNothing);
    expect(find.text('集数'), findsOneWidget);

    // 点第 3 集起播。
    await tester.tap(find.text('第003集_贺寿'));
    await settle(tester);
    expect(c.playingIndex, 2);
    expect(c.playing, isTrue);

    // 起播后详情页仍无内嵌卡，控制面只有全局胶囊。
    expect(find.byKey(const ValueKey('detail-player-open-page')), findsNothing);
    expect(find.byType(Slider), findsNothing);
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);
  });

  group('飞卢听书书名', () {
    const channel = MethodChannel('moyi/jarbridge');
    const url = 'https://ts.faloo.com/listen/1515.html';
    const spec = JarSiteSpec(
      siteId: 'jar:zakatv:go_tingshu',
      configId: 'zakatv',
      name: '飞卢听书',
      className: 'com.github.catvod.spider.TingShu',
      jarUrl: '',
      jarMd5: '',
      ext: '{}',
    );

    setUp(() {
      JarBridge.setTestJarPath('zakatv', '/tmp/zakatv-test.jar');
      JarBridge.register(spec);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'call') return null;
        final args = Map<String, dynamic>.from(call.arguments as Map);
        if (args['method'] == 'detailContent') {
          return {
            'text': jsonEncode({
              'list': [
                {
                  'vod_id': url,
                  'vod_name': '我李大本事真有本事',
                  'vod_pic': 'https://example.com/cover.jpg',
                  'vod_blurb': '抗战番号',
                  'vod_play_from': '飞卢听书',
                  'vod_play_url':
                      '1\$https://example.com/1.mp3#2\$https://example.com/2.mp3',
                },
              ],
            }),
          };
        }
        return {'text': '{}'};
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      JarBridge.unregister(spec.siteId);
      JarBridge.clearTestJarPaths();
    });

    test('detail 返回真书名，不被 bookId 网址压掉', () async {
      final detail = await JarAudioContentSource().detail(url);
      expect(detail.book.title, '我李大本事真有本事');
      expect(detail.book.title, isNot(url));
      expect(detail.chapters, hasLength(2));
      expect(detail.chapters.first.title, '1');
    });
  });
}
