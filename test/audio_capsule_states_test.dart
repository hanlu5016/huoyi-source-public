import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/audio_mini_bar.dart';
import 'package:moyi/content_models.dart';
import 'package:moyi/novel_reader_page.dart';
import 'package:moyi/novel_tts.dart';
import 'package:moyi/novel_tts_session.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 迷你胶囊三态（2026-11-30 对凡人口径补齐）：
/// - 小说朗读（TTS）会话活着 → 朗读胶囊出现（退阅读页的接管
///   落点）；同书阅读页在场时让路；关闭走收缩后停会话。
/// - 闲置态只限本次会话起播过之后（停播/听完的落点）：
///   冷启动哪怕有收听历史也不出胶囊（用户实报每次启动
///   胶囊自现、关掉下次还来，2026-11-30 定版改口径）；
///   关闭只消隐本次运行，同一条记录不再冒头。
class FakeTtsEngine implements NovelTtsEngine {
  final List<String> spoken = [];
  int stopCalls = 0;

  @override
  Future<void> setLanguage(String language) async {}
  @override
  Future<void> setRate(double rate) async {}
  @override
  Future<bool> hasChineseVoice() async => true;
  @override
  Future<void> speak(
    String text,
    void Function() onComplete, {
    void Function()? onError,
  }) async {
    spoken.add(text);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class FakeSource extends ContentSource {
  @override
  String get id => 'src-tts';
  @override
  String get name => '测试源';
  @override
  ContentSection get section => ContentSection.novel;

  @override
  Future<List<ContentCategory>> categories() async => const [];
  @override
  Future<ContentPage> catalog(String categoryId, int page) =>
      throw UnimplementedError();
  @override
  Future<ContentPage> search(String keyword, int page) =>
      throw UnimplementedError();
  @override
  Future<ContentBookDetail> detail(String bookId) =>
      throw UnimplementedError();
}

const _book = ContentBook(id: 'book-1', title: '测试小说', cover: '');
const _chapters = [
  ContentChapter(id: 'c1', title: '第一章'),
  ContentChapter(id: 'c2', title: '第二章'),
];

Widget _host(NovelTtsSession session) {
  return MaterialApp(
    home: Scaffold(
      body: Stack(
        children: [
          const Positioned.fill(child: SizedBox.expand()),
          Positioned.fill(child: AudioMiniBar(ttsSession: session)),
        ],
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    NovelReaderPage.openReaderKeys.clear();
  });

  testWidgets('朗读会话活着时胶囊出现，播放钮暂停/续读', (tester) async {
    final engine = FakeTtsEngine();
    final session = NovelTtsSession(
      engine: engine,
      textLoader: (source, book, chapter) async => null,
    );
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 0,
      text: '第一章正文。',
    );
    await tester.pumpWidget(_host(session));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);
    expect(session.playing, isTrue);

    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-toggle')));
    await tester.pump();
    expect(session.paused, isTrue);
    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-toggle')));
    await tester.pump();
    expect(session.playing, isTrue);
    await session.stop();
  });

  testWidgets('同书阅读页在场时胶囊让路，关页后接管', (tester) async {
    final engine = FakeTtsEngine();
    final session = NovelTtsSession(
      engine: engine,
      textLoader: (source, book, chapter) async => null,
    );
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 0,
      text: '第一章正文。',
    );
    NovelReaderPage.openReaderKeys.add(session.bookKey);
    NovelReaderPage.openReadersRevision.value++;
    await tester.pumpWidget(_host(session));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);

    NovelReaderPage.openReaderKeys.remove(session.bookKey);
    NovelReaderPage.openReadersRevision.value++;
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);
    await session.stop();
  });

  testWidgets('关闭胶囊：收缩动画到点才停会话并消失', (tester) async {
    final engine = FakeTtsEngine();
    final session = NovelTtsSession(
      engine: engine,
      textLoader: (source, book, chapter) async => null,
    );
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 0,
      text: '第一章正文。',
    );
    await tester.pumpWidget(_host(session));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-stop')));
    await tester.pump();
    // 收缩动画（300ms）未到点：会话还没停。
    expect(session.active, isTrue);
    await tester.pump(const Duration(milliseconds: 350));
    expect(session.active, isFalse);
    expect(engine.stopCalls, greaterThan(0));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);
  });

  testWidgets('冷启动：有收听历史也不出胶囊（本次会话未起播）', (
    tester,
  ) async {
    _seedHistory();
    final session = NovelTtsSession(
      engine: FakeTtsEngine(),
      textLoader: (source, book, chapter) async => null,
    );
    await tester.pumpWidget(_host(session));
    // 闲置记录异步加载，泵几轮等它落位——落位也不许点亮胶囊。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);
  });

  testWidgets('本次会话起播后闲置态才可用：关闭后不复活，重启不再现', (
    tester,
  ) async {
    _seedHistory();
    final engine = FakeTtsEngine();
    final session = NovelTtsSession(
      engine: engine,
      textLoader: (source, book, chapter) async => null,
    );
    await tester.pumpWidget(_host(session));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // 冷启动阶段：历史在，胶囊不出。
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);

    // 本次会话真正起播（朗读）→ 胶囊出现（朗动态）。
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 0,
      text: '第一章正文。',
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);

    // 停播 → 闲置态落点（最近历史）照常接管。
    await session.stop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);

    // 点关闭 → 收缩到点消隐，之后不再自己冒头。
    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-stop')));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);

    // 卸掉重挂（模拟重启）：新 State、历史还在，胶囊仍不出。
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_host(session));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);
  });
}

void _seedHistory() {
  SharedPreferences.setMockInitialValues({
    'audioHistory': jsonEncode([
      {
        'sourceId': 'src-audio',
        'sourceName': '听书源',
        'bookId': 'audio-1',
        'title': '闲置听书',
        'cover': '',
        'author': '',
        'chapterIndex': 2,
        'chapterTitle': '第三章',
        'positionMs': 30000,
        'durationMs': 60000,
        'chapterCount': 10,
        'updatedAtMs': 123456,
      },
    ]),
  });
}
