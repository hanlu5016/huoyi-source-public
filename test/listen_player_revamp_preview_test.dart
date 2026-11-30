// 听读播放器改版「改版后」预览截图：只做测试内截图，不改业务代码。
// 图 1：新独立播放页（大封面、进度、上下集大钮、倍速/定时/章节/停止）。
// 图 2：播放中回分区翻别的书——底部迷你条常驻、《大国相》卡上带
//        “正在听”角标（改版前同场景见 listen_player_before_preview_test）。
// 图 3：详情页新播放卡（书名行 + 定时入口，点卡进播放页）。
// 一测一张：调过 toImage 的测试收尾会挂起，跑单测、超时杀掉只取 PNG。
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/app_theme_config.dart';
import 'package:moyi/audio_mini_bar.dart';
import 'package:moyi/audio_playback.dart';
import 'package:moyi/audio_player_page.dart';
import 'package:moyi/content_detail_screen.dart';
import 'package:moyi/content_models.dart';
import 'package:moyi/content_zone_binding.dart';
import 'package:moyi/content_zone_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _previewDir =
    '/home/hatch/workspace/huoyi_new/listen_player_revamp_20261129';

class _FakeEngine implements AudioPlayerEngine {
  final _position = StreamController<Duration>();
  final _duration = StreamController<Duration>();
  final _playing = StreamController<bool>();
  final _completed = StreamController<bool>();
  final _error = StreamController<String>();
  bool _playingValue = false;
  Duration _positionValue = Duration.zero;
  Duration _durationValue = Duration.zero;

  @override
  Stream<Duration> get positionStream => _position.stream;
  @override
  Stream<Duration> get durationStream => _duration.stream;
  @override
  Stream<bool> get playingStream => _playing.stream;
  @override
  Stream<bool> get completedStream => _completed.stream;
  @override
  Stream<String> get errorStream => _error.stream;
  @override
  bool get playing => _playingValue;
  @override
  Duration get position => _positionValue;
  @override
  Duration get duration => _durationValue;

  void emitPosition(Duration v) {
    _positionValue = v;
    _position.add(v);
  }

  void emitDuration(Duration v) {
    _durationValue = v;
    _duration.add(v);
  }

  @override
  Future<void> open(String url) async {}
  @override
  Future<void> play() async {
    _playingValue = true;
    _playing.add(true);
  }

  @override
  Future<void> pause() async {
    _playingValue = false;
    _playing.add(false);
  }

  @override
  Future<void> stop() async {
    _playingValue = false;
  }

  @override
  Future<void> seek(Duration position) async => emitPosition(position);
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<void> dispose() async {}
}

class _FakeSource extends ContentSource {
  static const books = [
    ContentBook(id: 'b1', title: '剑来', author: '烽火戏诸侯', remarks: '更新至第 812 集'),
    ContentBook(id: 'b2', title: '大国相', author: '余人', remarks: '更新至第 1350 集'),
    ContentBook(id: 'b3', title: '雪中悍刀行', author: '烽火戏诸侯', remarks: '已完结'),
    ContentBook(id: 'b4', title: '赘婿', author: '愤怒的香蕉', remarks: '更新至第 402 集'),
    ContentBook(id: 'b5', title: '庆余年', author: '猫腻', remarks: '已完结'),
    ContentBook(id: 'b6', title: '斗破苍穹', author: '天蚕土豆', remarks: '已完结'),
  ];
  static const chapters = [
    ContentChapter(id: 'c0', title: '第001集_寒门书生'),
    ContentChapter(id: 'c1', title: '第002集_青山下'),
    ContentChapter(id: 'c2', title: '第003集_贺寿'),
    ContentChapter(id: 'c3', title: '第004集_夜行'),
    ContentChapter(id: 'c4', title: '第005集_问剑'),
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
    ContentCategory(id: 'xuanhuan', name: '玄幻'),
    ContentCategory(id: 'lishi', name: '历史'),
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

ThemeData _previewTheme() {
  final base = AppThemeConfig.forTheme(AppThemeMode.purpleNeon).toThemeData();
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'PreviewCJK'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'PreviewCJK'),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    try {
      await tester.pump(const Duration(milliseconds: 100));
    } catch (_) {}
  }
  for (var i = 0; i < 10; i++) {
    try {
      if (tester.takeException() == null) break;
    } catch (_) {
      break;
    }
  }
}

_FakeEngine? _engine;
AudioPlaybackController? _controller;

Future<void> _startPlaying(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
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
  _engine = _FakeEngine();
  _controller = AudioPlaybackController(engine: _engine);
  AudioPlaybackController.installTestInstance(_controller!);
  final source = _FakeSource();
  final detail = await source.detail('b2');
  await _controller!.playChapter(source, detail, 1);
  _controller!.setSleepTimerMinutes(30);
  _engine!.emitDuration(const Duration(minutes: 24, seconds: 10));
  _engine!.emitPosition(const Duration(minutes: 9, seconds: 41));
  await _settle(tester);
}

Future<void> _capture(
  WidgetTester tester, {
  required String name,
  required String label,
  required Widget home,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _previewTheme(),
        home: DefaultTextStyle(
          style: const TextStyle(fontFamily: 'PreviewCJK'),
          child: Scaffold(
            body: Column(
              children: [
                Container(
                  width: double.infinity,
                  color: Colors.black87,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontFamily: 'PreviewCJK',
                    ),
                  ),
                ),
                Expanded(child: home),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 2.0);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  final bytes = data!.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  Directory(_previewDir).createSync(recursive: true);
  File('$_previewDir/$name.png').writeAsBytesSync(bytes);
}

void main() {
  setUpAll(() async {
    try {
      final bytes = File(
        '/home/hatch/workspace/huoyi_new/cjk_subset.ttf',
      ).readAsBytesSync();
      final loader = FontLoader('PreviewCJK')
        ..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    } catch (_) {}
  });

  tearDown(() {
    AudioPlaybackController.resetInstance();
    AudioPlayerPage.openPages.value = 0;
    _controller = null;
    _engine = null;
  });

  testWidgets('after player page', (tester) async {
    await _startPlaying(tester);
    await _capture(
      tester,
      name: 'after_player_page',
      label: '改版后 · 假数据 · 独立播放页（大封面/进度/上下集/倍速/定时/章节/停止）',
      home: AudioPlayerPage(source: _FakeSource(), book: _FakeSource.books[1]),
    );
  });

  testWidgets('after browse zone with mini bar', (tester) async {
    await _startPlaying(tester);
    await _capture(
      tester,
      name: 'after_browse_zone',
      label: '改版后 · 假数据 · 正在播《大国相》：左下悬浮胶囊、卡上带“正在听”角标',
      home: Stack(
        children: [
          ContentZoneScreen(
            section: ContentSection.audio,
            binding: ContentZoneBinding(
              sourcesProvider: (_) => [_FakeSource()],
            ),
          ),
          const Positioned.fill(child: AudioMiniBar()),
        ],
      ),
    );
  });

  testWidgets('after detail player card', (tester) async {
    await _startPlaying(tester);
    await _capture(
      tester,
      name: 'after_player_detail',
      label: '改版后 · 假数据 · 详情页（2026-12-01 起无内嵌播放卡，点集起播走胶囊）',
      home: ContentDetailScreen(
        source: _FakeSource(),
        book: _FakeSource.books[1],
      ),
    );
  });
}
