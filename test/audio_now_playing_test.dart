// 听读播放器改版验收：在播可见（迷你条 + “正在听”角标）+ 播放页
// 功能（进度/倍速/定时/章节）+ 控制器定时关闭口径。
//
// 钉住的用户场景：播一本 → 去别的页面迷你条在且书名对 → 列表里
// 那本有标记 → 点迷你条回播放页且进度不丢 → 停播后标记消失。
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/audio_history_screen.dart';
import 'package:moyi/audio_mini_bar.dart';
import 'package:moyi/audio_playback.dart';
import 'package:moyi/audio_player_page.dart';
import 'package:moyi/content_detail_screen.dart';
import 'package:moyi/content_models.dart';
import 'package:moyi/content_zone_binding.dart';
import 'package:moyi/content_zone_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeAudioEngine implements AudioPlayerEngine {
  final _positionController = StreamController<Duration>();
  final _durationController = StreamController<Duration>();
  final _playingController = StreamController<bool>();
  final _completedController = StreamController<bool>();
  final _errorController = StreamController<String>();

  final opens = <String>[];
  int plays = 0;
  int pauses = 0;
  int stops = 0;
  final seeks = <Duration>[];
  final rates = <double>[];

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

  void emitPosition(Duration value) {
    positionValue = value;
    _positionController.add(value);
  }

  void emitDuration(Duration value) {
    durationValue = value;
    _durationController.add(value);
  }

  void emitPlaying(bool value) {
    playingValue = value;
    _playingController.add(value);
  }

  void emitCompleted() => _completedController.add(true);

  @override
  Future<void> open(String url) async {
    opens.add(url);
    positionValue = Duration.zero;
    durationValue = Duration.zero;
  }

  @override
  Future<void> play() async {
    plays++;
    emitPlaying(true);
  }

  @override
  Future<void> pause() async {
    pauses++;
    emitPlaying(false);
  }

  @override
  Future<void> stop() async {
    stops++;
    playingValue = false;
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
    emitPosition(position);
  }

  @override
  Future<void> setRate(double rate) async {
    rates.add(rate);
  }

  @override
  Future<void> dispose() async {}
}

class FakeListenSource extends ContentSource {
  static const books = [
    ContentBook(id: 'b1', title: '剑来', author: '烽火戏诸侯', remarks: '更新至第 812 集'),
    ContentBook(id: 'b2', title: '大国相', author: '余人', remarks: '更新至第 1350 集'),
    ContentBook(id: 'b3', title: '雪中悍刀行', author: '烽火戏诸侯', remarks: '已完结'),
  ];
  static const chapters = [
    ContentChapter(id: 'c0', title: '第001集_寒门书生'),
    ContentChapter(id: 'c1', title: '第002集_青山下'),
    ContentChapter(id: 'c2', title: '第003集_贺寿'),
  ];

  @override
  String get id => 'fake_listen';
  @override
  String get name => '假听书源';
  @override
  ContentSection get section => ContentSection.audio;

  @override
  Future<List<ContentCategory>> categories() async => const [
    ContentCategory(id: 'all', name: '全部'),
  ];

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

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    for (final name in ['moyi/audio_media', 'moyi/audio_capsule']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'isPermissionGranted') return true;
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

  group('控制器：定时关闭', () {
    test('按分钟定时：到点暂停、标记清除；中途取消不触发', () {
      fakeAsync((async) {
        final e = FakeAudioEngine();
        final c = AudioPlaybackController(engine: e);
        c.playChapter(FakeListenSource(), fakeDetail(), 0);
        async.flushMicrotasks();
        expect(c.playing, isTrue);

        c.setSleepTimerMinutes(15);
        expect(c.hasSleepTimer, isTrue);
        expect(c.sleepTimerRemaining, isNotNull);
        async.elapse(const Duration(minutes: 14));
        expect(c.playing, isTrue);
        async.elapse(const Duration(minutes: 1, seconds: 15));
        async.flushMicrotasks();
        expect(e.pauses, greaterThan(0));
        expect(c.playing, isFalse);
        expect(c.hasSleepTimer, isFalse);
        // 暂停不清空曲目：迷你条仍可显示“暂停待续”。
        expect(c.hasOwnTrack, isTrue);

        c.setSleepTimerMinutes(10);
        c.setSleepTimerMinutes(null);
        expect(c.hasSleepTimer, isFalse);
        c.dispose();
      });
    });

    test('播完本集停：本集结束不连播、标记用掉即清', () async {
      final c = makeController();
      await c.playChapter(FakeListenSource(), fakeDetail(), 0);
      await flush();
      c.setSleepAfterChapter(true);
      engine!.emitCompleted();
      await flush();
      expect(engine!.opens, hasLength(1));
      expect(c.playingIndex, 0);
      expect(c.sleepAfterChapter, isFalse);
    });

    test('最后一集播完：回到闲置态（迷你条/角标据此消失）', () async {
      final c = makeController();
      await c.playChapter(FakeListenSource(), fakeDetail(), 2);
      await flush();
      expect(c.hasOwnTrack, isTrue);
      engine!.emitCompleted();
      await flush();
      expect(c.hasOwnTrack, isFalse);
      expect(c.playingIndex, -1);
    });

    test('停播清定时', () async {
      final c = makeController();
      await c.playChapter(FakeListenSource(), fakeDetail(), 0);
      await flush();
      c.setSleepTimerMinutes(30);
      c.setSleepAfterChapter(true);
      await c.stop();
      await flush();
      expect(c.hasSleepTimer, isFalse);
      expect(c.sleepAfterChapter, isFalse);
    });
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    while (tester.takeException() != null) {}
  }

  testWidgets('在播可见：悬浮胶囊在、列表角标在、点胶囊回播放页进度不丢、停播全消失', (tester) async {
    final c = makeController();
    final source = FakeListenSource();
    await tester.runAsync(() async {
      await c.playChapter(source, fakeDetail(), 1);
      await flush();
    });
    engine!.emitDuration(const Duration(minutes: 24, seconds: 10));
    engine!.emitPosition(const Duration(minutes: 9, seconds: 41));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              ContentZoneScreen(
                section: ContentSection.audio,
                binding: ContentZoneBinding(
                  sourcesProvider: (_) => [FakeListenSource()],
                ),
              ),
              const Positioned.fill(child: AudioMiniBar()),
            ],
          ),
        ),
      ),
    );
    await settle(tester);

    // 悬浮胶囊在（凡人口径形态：圆封面 + 播放钮 + 关闭钮）。
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);
    // 列表里只有在播那本有角标。
    expect(find.byKey(const ValueKey('now-playing-badge')), findsOneWidget);

    // 胶囊上的播放钮真管用：点一下暂停、再点恢复。
    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-toggle')));
    await settle(tester);
    expect(c.playing, isFalse);
    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-toggle')));
    await settle(tester);
    expect(c.playing, isTrue);

    // 点胶囊封面 → 回播放页，是那本书且进度还在（09:41 / 24:10）。
    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-open')));
    await settle(tester);
    expect(find.text('大国相'), findsWidgets);
    expect(find.byKey(const ValueKey('audio-player-toggle')), findsOneWidget);
    expect(find.text('09:41'), findsOneWidget);
    expect(find.text('24:10'), findsOneWidget);
    // 播放页在场时迷你条让路。
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);

    // 播放页里暂停：状态回写单例。
    await tester.tap(find.byKey(const ValueKey('audio-player-toggle')));
    await settle(tester);
    expect(c.playing, isFalse);

    // 收起播放页 → 迷你条回来（暂停待续仍显示）。
    await tester.tap(find.byKey(const ValueKey('audio-player-close')));
    await settle(tester);
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('now-playing-badge')), findsOneWidget);

    // 停播 → 迷你条与角标一并消失。
    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-stop')));
    await settle(tester);
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);
    expect(find.byKey(const ValueKey('now-playing-badge')), findsNothing);
    expect(c.hasOwnTrack, isFalse);
  });

  testWidgets('播放页：倍速、定时、章节列表都真生效', (tester) async {
    final c = makeController();
    final source = FakeListenSource();
    await tester.runAsync(() async {
      await c.playChapter(source, fakeDetail(), 0);
      await flush();
    });
    engine!.emitDuration(const Duration(minutes: 24, seconds: 10));
    engine!.emitPosition(const Duration(minutes: 3, seconds: 5));

    await tester.pumpWidget(
      MaterialApp(
        home: AudioPlayerPage(source: source, book: FakeListenSource.books[1]),
      ),
    );
    await settle(tester);
    expect(find.text('大国相'), findsWidgets);
    expect(find.text('03:05'), findsOneWidget);

    // 倍速：开面板选 1.5x。
    await tester.tap(find.byKey(const ValueKey('audio-player-rate')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('audio-rate-1.5')));
    await settle(tester);
    expect(engine!.rates, contains(1.5));
    expect(c.rate, 1.5);

    // 定时：开面板选 30 分钟。
    await tester.tap(find.byKey(const ValueKey('audio-player-sleep-row')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('audio-sleep-30')));
    await settle(tester);
    expect(c.hasSleepTimer, isTrue);
    expect(c.sleepTimerRemaining, isNotNull);

    // 章节列表：开面板点第 3 集 → 切过去播。
    await tester.tap(find.byKey(const ValueKey('audio-player-chapters')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('audio-chapter-2')));
    await settle(tester);
    expect(c.playingIndex, 2);
    expect(engine!.opens.last, 'https://example.com/c2.mp3');

    // 拖进度：直接走 Slider 的回调，断言 seek 落到引擎。
    final slider = tester.widget<Slider>(
      find.byKey(const ValueKey('audio-player-seek')),
    );
    slider.onChangeEnd?.call(600000);
    await settle(tester);
    expect(engine!.seeks, contains(const Duration(minutes: 10)));

    // 收尾取消定时：不许留挂起的周期计时器给测试框架。
    c.setSleepTimerMinutes(null);
    await settle(tester);
  });

  testWidgets('详情页无内嵌播放卡（2026-12-01 改版）：点集切播，控制走胶囊与全屏页', (
    tester,
  ) async {
    final c = makeController();
    final source = FakeListenSource();
    await tester.runAsync(() async {
      await c.playChapter(source, fakeDetail(), 1);
      await flush();
    });
    engine!.emitDuration(const Duration(minutes: 24, seconds: 10));
    engine!.emitPosition(const Duration(minutes: 9, seconds: 41));

    await tester.pumpWidget(
      MaterialApp(
        home: ContentDetailScreen(
          source: source,
          book: FakeListenSource.books[1],
        ),
      ),
    );
    await settle(tester);
    // 内嵌卡已删：卡头入口与卡上定时钮都不许再出现。
    expect(find.byKey(const ValueKey('detail-player-open-page')), findsNothing);
    expect(find.byKey(const ValueKey('detail-audio-sleep')), findsNothing);
    expect(find.byType(Slider), findsNothing);
    // 点其他集仍能切过去播。
    await tester.tap(find.text('第003集_贺寿'));
    await settle(tester);
    expect(c.playingIndex, 2);
    expect(engine!.opens.last, 'https://example.com/c2.mp3');
  });

  testWidgets('收听记录里在播那本带角标', (tester) async {
    final c = makeController();
    final source = FakeListenSource();
    await tester.runAsync(() async {
      await c.playChapter(source, fakeDetail(), 0);
      await flush();
    });
    await tester.pumpWidget(
      MaterialApp(home: AudioHistoryScreen(sources: [source])),
    );
    await settle(tester);
    expect(find.text('大国相'), findsWidgets);
    expect(find.byKey(const ValueKey('now-playing-badge')), findsOneWidget);
  });
}
