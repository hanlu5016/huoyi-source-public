import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/content_models.dart';
import 'package:moyi/novel_tts.dart';
import 'package:moyi/novel_tts_session.dart';

/// 小说朗读会话（2026-11-30）：退阅读页不显迷你条的根因修复——
/// 朗读从页内 State 升为应用级会话。本组钉会话语义：起播读块、
/// 暂停保块序、章完自动续读下一章、末章读完自清、整本进度、
/// 同章重入不打断。
class FakeTtsEngine implements NovelTtsEngine {
  final List<String> spoken = [];
  void Function()? _onComplete;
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
    _onComplete = onComplete;
  }

  void completeCurrent() {
    final callback = _onComplete;
    _onComplete = null;
    callback?.call();
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _onComplete = null;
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

Future<void> _flush() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  NovelTtsSession buildSession(FakeTtsEngine engine) => NovelTtsSession(
    engine: engine,
    textLoader: (source, book, chapter) async =>
        chapter.id == 'c2' ? '第二章正文。' : null,
  );

  test('起播后逐块读，章完自动取下一章续读', () async {
    final engine = FakeTtsEngine();
    final session = buildSession(engine);
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 0,
      text: '第一章正文。',
    );
    await _flush();
    expect(session.active, isTrue);
    expect(session.playing, isTrue);
    expect(engine.spoken, ['第一章正文。']);

    engine.completeCurrent();
    await _flush();
    // 第一章读完 → 加载器取第二章文本 → 自动续读。
    expect(session.chapterIndex, 1);
    expect(engine.spoken, ['第一章正文。', '第二章正文。']);
    expect(session.playing, isTrue);
  });

  test('末章读完会话自清（迷你条随之收起）', () async {
    final engine = FakeTtsEngine();
    final session = buildSession(engine);
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 1,
      text: '第二章正文。',
    );
    await _flush();
    engine.completeCurrent();
    await _flush();
    expect(session.active, isFalse);
    expect(session.source, isNull);
  });

  test('暂停保块序、恢复重读本块；全停清会话', () async {
    final engine = FakeTtsEngine();
    final session = buildSession(engine);
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 0,
      text: '第一章正文。',
    );
    await _flush();
    session.toggle();
    await _flush();
    expect(session.playing, isFalse);
    expect(session.paused, isTrue);
    expect(engine.stopCalls, 1);
    session.toggle();
    await _flush();
    expect(session.playing, isTrue);
    // 恢复时重读当前块（与旧页内朗读语义一致）。
    expect(engine.spoken.last, '第一章正文。');
    await session.stop();
    expect(session.active, isFalse);
    expect(session.bookKey, '|');
  });

  test('整本进度与同章重入不打断', () async {
    final engine = FakeTtsEngine();
    final session = buildSession(engine);
    await session.start(
      source: FakeSource(),
      book: _book,
      chapters: _chapters,
      chapterIndex: 1,
      text: '第二章正文。',
    );
    await _flush();
    // 第 2 章（共 2 章）刚开读：进度 = 1/2。
    expect(session.bookProgress, 0.5);
    final spokenBefore = engine.spoken.length;
    // 同章 syncChapter（从胶囊点开阅读页落回本章）不许重读。
    session.syncChapter(1, '第二章正文。');
    await _flush();
    expect(engine.spoken.length, spokenBefore);
    // 异章 syncChapter 才换绑。
    session.syncChapter(0, '第一章正文。');
    await _flush();
    expect(session.chapterIndex, 0);
    expect(engine.spoken.last, '第一章正文。');
  });

  test('下一章取不到文字时停在暂停态并留人话', () async {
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
    await _flush();
    engine.completeCurrent();
    await _flush();
    expect(session.playing, isFalse);
    expect(session.paused, isTrue);
    expect(session.error, contains('没有可朗读的文字'));
  });
}
