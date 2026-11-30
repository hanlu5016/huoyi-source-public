import 'dart:async';

import 'package:flutter/foundation.dart';

import 'audio_playback.dart';
import 'content_models.dart';
import 'nonvideo_content.dart';
import 'novel_tts.dart';

/// 章节文本加载器：给会话在「阅读页已关、朗读还在继续」时自己
/// 取下一章文本用。取不到（非文字章/图集/源失败）返回 null。
typedef NovelChapterTextLoader =
    Future<String?> Function(
      ContentSource source,
      ContentBook book,
      ContentChapter chapter,
    );

/// 默认加载器：与阅读页现行取文路一字不差——audioTrack 取链、
/// parseNonVideoUrl 解析、只认文字小说（图集/视频章返回 null）。
Future<String?> defaultNovelChapterText(
  ContentSource source,
  ContentBook book,
  ContentChapter chapter,
) async {
  try {
    final track = await source.audioTrack(book.id, chapter);
    final parsed = parseNonVideoUrl(track.url, headers: track.headers);
    if (parsed == null || !parsed.isNovel) return null;
    return parsed.text;
  } catch (_) {
    return null;
  }
}

/// 应用级小说朗读（TTS）会话：全应用一份，独占朗读引擎与
/// 朗读状态（书/章节/分块/语速/播停），阅读页只借不拥有。
///
/// 2026-11-30 立（用户实报：退出播放的小说界面不显迷你播放器）。
/// 此前朗读是 NovelReaderPage 的页内 State：引擎每页新建、
/// dispose 直接 stop——退页朗读即停，迷你条只认听书控制器，
/// TTS 永远不上胶囊。本会话照凡人修仙版 AudioPlaybackScope 的
/// 系统 TTS 会话形态：会话活在应用级，退页不停播，迷你条据
/// 本会话出 TTS 态；与听书链互斥（照凡人口径：TTS 起播停
/// 听书自有曲目，听书起播停 TTS）。
class NovelTtsSession extends ChangeNotifier {
  NovelTtsSession({
    NovelTtsEngine? engine,
    NovelChapterTextLoader? textLoader,
  }) : _engine = engine ?? FlutterTtsNovelTtsEngine(),
       _textLoader = textLoader ?? defaultNovelChapterText;

  static final NovelTtsSession instance = NovelTtsSession();

  final NovelTtsEngine _engine;
  final NovelChapterTextLoader _textLoader;

  ContentSource? _source;
  ContentBook? _book;
  List<ContentChapter> _chapters = const [];
  int _chapterIndex = 0;
  List<String> _chunks = const [];
  int _chunkIndex = 0;
  bool _playing = false;
  bool _paused = false;
  double _rate = 1.0;

  /// null = 还没查出来；false = 明确没有中文语音。
  bool? _available;
  bool _initializing = false;

  /// 最近一次朗读失败（人话）；阅读页据此弹提示。每次新起播清空。
  String _error = '';
  int _errorStamp = 0;

  /// 异步回调代次：停播/换书/换章后，旧的 speak 完成回调作废。
  int _generation = 0;

  ContentSource? get source => _source;
  ContentBook? get book => _book;
  List<ContentChapter> get chapters => _chapters;
  int get chapterIndex => _chapterIndex;
  int get chunkIndex => _chunkIndex;
  int get chunkCount => _chunks.length;
  bool get playing => _playing;
  bool get paused => _paused;
  double get rate => _rate;
  bool? get available => _available;
  String get error => _error;
  int get errorStamp => _errorStamp;

  /// 会话是否活着（有书且在播或暂停中）：迷你条 TTS 态的门。
  bool get active => _source != null && (_playing || _paused);

  String get bookKey => '${_source?.id ?? ''}|${_book?.id ?? ''}';

  bool isBook(String sourceId, String bookId) =>
      _source?.id == sourceId && _book?.id == bookId;

  /// 当前章标题（迷你条/无障碍文案用）。
  String get chapterTitle =>
      _chapterIndex >= 0 && _chapterIndex < _chapters.length
      ? _chapters[_chapterIndex].title
      : '';

  /// 整本进度：(章序 + 章内分块比) / 总章数，与凡人闲置态
  /// 的整本进度同口径。
  double get bookProgress {
    if (_chapters.isEmpty) return 0;
    final within = _chunks.isEmpty
        ? 0.0
        : (_chunkIndex / _chunks.length).clamp(0.0, 1.0);
    return ((_chapterIndex + within) / _chapters.length).clamp(0.0, 1.0);
  }

  /// 引擎初始化（语言/语速/中文语音探活）：幂等，可反复调。
  Future<void> ensureInitialized() async {
    if (_available != null || _initializing) return;
    _initializing = true;
    try {
      await _engine.setLanguage('zh-CN');
      await _engine.setRate(_pluginRate);
      _available = await _engine.hasChineseVoice();
    } catch (_) {
      // 引擎本身起不来：记为不可用，起播时明说，不静默。
      _available = false;
    }
    _initializing = false;
    notifyListeners();
  }

  double get _pluginRate => _rate * 0.5;

  /// 起一个朗读会话（新书或同书重开）：带本章已加载好的文本，
  /// 不再重复取文。与听书互斥：起播先停听书自有曲目。
  Future<void> start({
    required ContentSource source,
    required ContentBook book,
    required List<ContentChapter> chapters,
    required int chapterIndex,
    required String text,
  }) async {
    _generation++;
    _source = source;
    _book = book;
    _chapters = chapters;
    _error = '';
    final audio = AudioPlaybackController.instance;
    if (audio.hasOwnTrack) unawaited(audio.stop());
    await ensureInitialized();
    _playChapterText(chapterIndex, text, restart: true);
  }

  /// 阅读页在本会话的书里手动换章（上一章/下一章/选章/滑到
  /// 章末）：在播则从新章头块开读，暂停则只换绑不发声。
  void syncChapter(int chapterIndex, String text) {
    if (_source == null) return;
    if (chapterIndex == _chapterIndex && _chunks.isNotEmpty) {
      // 同章重入（从迷你条点开阅读页、落回正在读的这一章）：
      // 不打断在播块序，从当前块继续。
      return;
    }
    _playChapterText(chapterIndex, text, restart: false);
  }

  void _playChapterText(int chapterIndex, String text, {required bool restart}) {
    _chapterIndex = chapterIndex;
    _chunks = splitTtsText(text);
    _chunkIndex = 0;
    if (_paused && !restart) {
      notifyListeners();
      return;
    }
    _playing = true;
    _paused = false;
    notifyListeners();
    _speakChunk();
  }

  /// 播放/暂停切换。暂停 = 停引擎保块序（恢复时重读本块，
  /// 与此前页内朗读的语义一致）。
  void toggle() {
    if (_source == null) return;
    if (_playing) {
      _generation++;
      _playing = false;
      _paused = true;
      notifyListeners();
      unawaited(_engine.stop().then((_) {}, onError: (_) {}));
    } else if (_paused) {
      _error = '';
      _playing = true;
      _paused = false;
      notifyListeners();
      _speakChunk();
    }
  }

  /// 全停并清会话：迷你条关闭钮、阅读页停止钮、听书接管都走
  /// 这里。清完 active 为假，迷你条按口径收起。
  Future<void> stop() async {
    if (_source == null && !_playing && !_paused) return;
    _generation++;
    _playing = false;
    _paused = false;
    _source = null;
    _book = null;
    _chapters = const [];
    _chunks = const [];
    _chunkIndex = 0;
    _chapterIndex = 0;
    notifyListeners();
    try {
      await _engine.stop();
    } catch (_) {}
  }

  /// 听书起播时的接管口：与 [stop] 同义，供 audio_playback 调用
  /// （互斥方向与 start 里停听书对称）。
  Future<void> stopForAudioTakeover() => stop();

  void setRate(double rate) {
    if (_rate == rate) return;
    _rate = rate;
    notifyListeners();
    unawaited(_engine.setRate(_pluginRate).then((_) {}, onError: (_) {}));
  }

  void _speakChunk() {
    if (!_playing) return;
    if (_chunkIndex >= _chunks.length) {
      unawaited(_onChapterComplete());
      return;
    }
    final generation = _generation;
    final chunk = _chunks[_chunkIndex];
    unawaited(() async {
      try {
        await _engine.setRate(_pluginRate);
        if (generation != _generation || !_playing) return;
        await _engine.speak(
          chunk,
          () {
            if (generation != _generation || !_playing) return;
            _chunkIndex++;
            notifyListeners();
            _speakChunk();
          },
          onError: () {
            if (generation != _generation || !_playing) return;
            _playing = false;
            _paused = true;
            _error = '朗读失败';
            _errorStamp++;
            notifyListeners();
          },
        );
      } catch (_) {
        if (generation != _generation || !_playing) return;
        _playing = false;
        _paused = true;
        _error = '朗读失败';
        _errorStamp++;
        notifyListeners();
      }
    }());
  }

  /// 本章读完：有下一章就自己取文续读（阅读页关着也续），
  /// 末章读完会话自清（迷你条随之收起）。
  Future<void> _onChapterComplete() async {
    final source = _source;
    final book = _book;
    if (source == null || book == null || !_playing) return;
    if (_chapterIndex + 1 >= _chapters.length) {
      await stop();
      return;
    }
    final next = _chapterIndex + 1;
    final generation = _generation;
    final text = await _textLoader(source, book, _chapters[next]);
    if (generation != _generation || !_playing) return;
    if (text == null || text.trim().isEmpty) {
      // 下一章取不到文字：停在这里，保留暂停态让用户接手。
      _playing = false;
      _paused = true;
      _error = '下一章没有可朗读的文字';
      _errorStamp++;
      notifyListeners();
      return;
    }
    _playChapterText(next, text, restart: true);
  }
}
