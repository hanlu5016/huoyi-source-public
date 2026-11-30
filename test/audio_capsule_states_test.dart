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
/// - 没在播但有收听历史 → 冷启闲置胶囊；关闭只消隐本次运行，
///   同一条记录不再冒头。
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

  testWidgets('冷启闲置：有收听历史出闲置胶囊，关闭后同一条不再冒头', (
    tester,
  ) async {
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
    final session = NovelTtsSession(
      engine: FakeTtsEngine(),
      textLoader: (source, book, chapter) async => null,
    );
    await tester.pumpWidget(_host(session));
    // 闲置记录异步加载，泵几轮等它落位。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('audio-mini-bar-stop')));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.byKey(const ValueKey('audio-mini-bar')), findsNothing);
  });
}
