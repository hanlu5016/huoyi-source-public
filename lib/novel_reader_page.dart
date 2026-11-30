import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'content_models.dart';
import 'nonvideo_content.dart';
import 'novel_tts.dart';
import 'novel_tts_session.dart';
import 'reading_bookshelf.dart';

class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.source,
    required this.book,
    this.ttsEngine,
    this.initialChapterIndex,
  });

  final ContentSource source;
  final ContentBook book;
  final NovelTtsEngine? ttsEngine;
  final int? initialChapterIndex;

  /// 在场登记（本书键集合＋变更计数）：迷你条据此判断「同书
  /// 阅读页正开着」——开着时悬浮胶囊让路（页内自有朗读控件），
  /// 关页后胶囊接管朗读会话。
  static final Set<String> openReaderKeys = <String>{};
  static final ValueNotifier<int> openReadersRevision = ValueNotifier<int>(0);
  static String keyFor(String sourceId, String bookId) => '$sourceId|$bookId';

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  List<ContentChapter> _chapters = const [];
  int _index = 0;
  int _initialPage = 0;
  int _currentPage = 0;
  int _historyChapterIndex = -1;
  bool _shelved = false;
  NonVideoContent? _content;
  bool _loading = true;
  String _error = '';
  bool _overlayVisible = false;

  /// 朗读归应用级会话（NovelTtsSession）：本页只借不拥有，
  /// 退页不停播、迷你条接管。测试注入引擎时用独立会话实例，
  /// 不污染全局单例。
  late final NovelTtsSession _session = widget.ttsEngine != null
      ? NovelTtsSession(engine: widget.ttsEngine!)
      : NovelTtsSession.instance;
  int _shownErrorStamp = 0;

  String get _bookKey =>
      NovelReaderPage.keyFor(widget.source.id, widget.book.id);
  bool get _sessionIsMine =>
      _session.isBook(widget.source.id, widget.book.id);
  bool get _ttsPlaying => _sessionIsMine && _session.playing;
  bool get _ttsPaused => _sessionIsMine && _session.paused;
  double get _ttsRate => _sessionIsMine ? _session.rate : 1.0;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    NovelReaderPage.openReaderKeys.add(_bookKey);
    NovelReaderPage.openReadersRevision.value++;
    _session.addListener(_onSessionChanged);
    unawaited(_session.ensureInitialized());
    unawaited(_loadShelved());
    _loadDetail();
  }

  Future<void> _loadShelved() async {
    try {
      final shelved = await isShelved(widget.source.id, widget.book.id);
      if (mounted) setState(() => _shelved = shelved);
    } catch (_) {}
  }

  Future<void> _toggleShelf() async {
    try {
      if (_shelved) {
        await removeShelfEntry(widget.source.id, widget.book.id);
        if (mounted) setState(() => _shelved = false);
      } else {
        await addShelfEntry(
          ReadingShelfEntry(
            sourceId: widget.source.id,
            sourceName: widget.source.name,
            bookId: widget.book.id,
            title: widget.book.title,
            cover: widget.book.cover,
            author: widget.book.author,
            lastChapterIndex: _chapters.isEmpty ? 0 : _index,
            lastChapterTitle: _chapters.isEmpty ? '' : _chapters[_index].title,
            chapterTotal: _chapters.length,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        if (mounted) setState(() => _shelved = true);
      }
    } catch (_) {}
  }

  Future<void> _savePosition() async {
    if (_chapters.isEmpty) return;
    try {
      await saveBookmark(
        sourceId: widget.source.id,
        bookId: widget.book.id,
        chapterIndex: _index,
        pageIndex: _currentPage,
        chapterTitle: _chapters[_index].title,
        chapterTotal: _chapters.length,
      );
    } catch (_) {}
    if (_index != _historyChapterIndex) {
      unawaited(_recordHistory());
    }
  }

  Future<void> _recordHistory() async {
    if (_chapters.isEmpty) return;
    try {
      await recordReadingHistory(
        ReadingShelfEntry(
          sourceId: widget.source.id,
          sourceName: widget.source.name,
          bookId: widget.book.id,
          title: widget.book.title,
          cover: widget.book.cover,
          author: widget.book.author,
          lastChapterIndex: _index,
          lastChapterTitle: _chapters[_index].title,
          chapterTotal: _chapters.length,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      _historyChapterIndex = _index;
    } catch (_) {}
  }

  void _onReaderPageChanged(int page) {
    _currentPage = page;
    unawaited(_savePosition());
  }

  /// 会话变化跟随：会话自己往后读（章完自动进下一章）时页面
  /// 跟着换章显示；会话报错且是本书的，弹中文提示。
  void _onSessionChanged() {
    if (!mounted) return;
    if (_sessionIsMine &&
        _session.playing &&
        _session.chapterIndex != _index &&
        _session.chapterIndex >= 0 &&
        _session.chapterIndex < _chapters.length &&
        !_loading) {
      unawaited(_loadChapter(_session.chapterIndex, fromSession: true));
    }
    if (_sessionIsMine &&
        _session.error.isNotEmpty &&
        _session.errorStamp != _shownErrorStamp) {
      _shownErrorStamp = _session.errorStamp;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_session.error)));
    }
    setState(() {});
  }

  @override
  void dispose() {
    NovelReaderPage.openReaderKeys.remove(_bookKey);
    NovelReaderPage.openReadersRevision.value++;
    _session.removeListener(_onSessionChanged);
    unawaited(_savePosition());
    // 退页不停播：朗读归会话管，迷你条接管（2026-11-30 定版）。
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Future<void> _loadDetail() async {
    try {
      final detail = await widget.source.detail(widget.book.id);
      if (!mounted) return;
      if (detail.chapters.isEmpty) {
        setState(() {
          _loading = false;
          _error = '该书暂无章节';
        });
        return;
      }
      _chapters = detail.chapters;
      ReadingBookmark? bookmark;
      try {
        bookmark = await loadBookmark(widget.source.id, widget.book.id);
      } catch (_) {}
      final startIndex =
          (widget.initialChapterIndex ??
                  (bookmark == null ? 0 : bookmark.chapterIndex))
              .clamp(0, _chapters.length - 1);
      _initialPage = widget.initialChapterIndex != null
          ? 0
          : bookmark?.pageIndex ?? 0;
      await _loadChapter(startIndex, resume: true);
      unawaited(_recordHistory());
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '加载章节失败';
        });
      }
    }
  }

  Future<void> _loadChapter(
    int index, {
    bool resume = false,
    bool fromSession = false,
  }) async {
    if (index < 0 || index >= _chapters.length) return;
    setState(() {
      _loading = true;
      _error = '';
      _index = index;
      if (!resume) _initialPage = 0;
    });
    try {
      final track = await widget.source.audioTrack(
        widget.book.id,
        _chapters[index],
      );
      final parsed = parseNonVideoUrl(track.url, headers: track.headers);
      if (!mounted) return;
      if (parsed == null || (!parsed.isNovel && !parsed.isPics)) {
        final url = track.url.toLowerCase();
        final isVideo =
            (url.startsWith('http://') || url.startsWith('https://')) &&
            (url.contains('.m3u8') ||
                RegExp(r'\.(mp4|mkv|mov|webm|avi|flv)(\?|$)').hasMatch(url));
        setState(() {
          _loading = false;
          _error = isVideo ? '该章是视频，阅读器打不开' : '该章不是小说文本';
        });
        // 本页主动换章读不出：本书会话停（旧页内语义等价迁移）。
        if (!fromSession && _sessionIsMine) unawaited(_session.stop());
        return;
      }
      setState(() {
        _loading = false;
        _content = parsed;
        _currentPage = _initialPage;
      });
      unawaited(_savePosition());
      if (!fromSession && _sessionIsMine) {
        // 用户在本页换章：会话跟随——文字章在播从新章开读、
        // 暂停只换绑；图集章朗读没法跟，停会话。
        if (parsed.isNovel) {
          _session.syncChapter(index, parsed.text);
        } else {
          unawaited(_session.stop());
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '加载章节失败';
        });
        if (!fromSession && _sessionIsMine) unawaited(_session.stop());
      }
    }
  }

  /// 本章翻完继续往后：直接进下一章（读到底不用退出去点章节列表）。
  void _goNextChapter() {
    if (_loading) return;
    if (_index + 1 >= _chapters.length) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已经是最后一章了')));
      return;
    }
    _loadChapter(_index + 1);
  }

  void _goPrevChapter() {
    if (_loading) return;
    if (_index <= 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已经是第一章了')));
      return;
    }
    _loadChapter(_index - 1);
  }

  void _toggleTts() {
    if (_error.isNotEmpty) return;
    final content = _content;
    if (content == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('本章还没加载完，稍等一下再点朗读')));
      return;
    }
    if (content.isPics) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这一章是图片，朗读只支持文字章节')),
      );
      return;
    }
    if (content.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('这一章没有文字内容，可能源站返回空了，换一章试试')),
      );
      return;
    }
    if (_sessionIsMine) {
      _session.toggle();
      return;
    }
    if (_session.available == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('手机里没有中文语音，朗读不可用，请安装语音引擎后重试')),
      );
      return;
    }
    unawaited(
      _session.start(
        source: widget.source,
        book: widget.book,
        chapters: _chapters,
        chapterIndex: _index,
        text: content.text,
      ),
    );
  }

  void _stopTts() {
    if (!_sessionIsMine) return;
    unawaited(_session.stop());
  }

  void _setTtsRate(double rate) {
    _session.setRate(rate);
  }

  Future<void> _pickChapter() async {
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择章节'),
        content: SizedBox(
          width: double.maxFinite,
          height: 400,
          child: ListView.builder(
            itemCount: _chapters.length,
            itemBuilder: (context, i) => ListTile(
              title: Text(_chapters[i].title),
              selected: i == _index,
              onTap: () => Navigator.of(context).pop(i),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (picked != null && picked != _index) _loadChapter(picked);
  }

  @override
  Widget build(BuildContext context) {
    final chapterTitle = _chapters.isEmpty ? '' : _chapters[_index].title;
    final showTop = _overlayVisible || _loading || _error.isNotEmpty;
    final showBottom = _overlayVisible && _content != null && _error.isEmpty;
    return PopScope(
      canPop: !_overlayVisible,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _overlayVisible) {
          setState(() => _overlayVisible = false);
        }
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: Stack(
          children: [
            _loading
                ? const Center(child: CircularProgressIndicator())
                : _error.isNotEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () => _index < _chapters.length
                              ? _loadChapter(_index)
                              : _loadDetail(),
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  )
                : _content == null
                ? const Center(child: Text('暂无内容'))
                : _content!.isPics
                ? PicsViewerView(
                    content: _content!,
                    title: chapterTitle,
                    initialIndex: _initialPage,
                    onIndexChanged: _onReaderPageChanged,
                    verticalScroll: true,
                    onEndReached: _goNextChapter,
                  )
                : NovelReaderView(
                    content: _content!,
                    title: chapterTitle,
                    onCenterTap: () =>
                        setState(() => _overlayVisible = !_overlayVisible),
                    initialPage: _initialPage,
                    onPageChanged: _onReaderPageChanged,
                    onEndReached: _goNextChapter,
                    onStartReached: _goPrevChapter,
                  ),
            if (showTop)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                // 顶栏从状态栏/挖孔下方开始，返回钮不许被状态栏盖住。
                child: SafeArea(
                  bottom: false,
                  child: Container(
                    color: Colors.black54,
                    child: Row(
                      children: [
                        IconButton(
                          key: const ValueKey('novel-back'),
                          tooltip: '返回',
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(
                            Icons.arrow_back,
                            color: Colors.white,
                          ),
                        ),
                        Expanded(
                          child: Text(
                            widget.book.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('novel-bookshelf-toggle'),
                          tooltip: _shelved ? '移出书架' : '加入书架',
                          onPressed: _toggleShelf,
                          icon: Icon(
                            _shelved ? Icons.bookmark : Icons.bookmark_border,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('novel-chapter-list'),
                          tooltip: '章节列表',
                          onPressed: _chapters.isEmpty ? null : _pickChapter,
                          icon: const Icon(
                            Icons.list_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            // 常驻朗读钮：覆盖层没打开时一眼能找到（原来朗读只
            // 藏在点中央呼出的覆盖层里，用户找不到）；覆盖层打开
            // 时隐藏，底部栏里已有同一套控件。图集内容不朗读。
            if (_content != null &&
                !_content!.isPics &&
                _error.isEmpty &&
                !_loading &&
                !_overlayVisible)
              Positioned(
                right: 16,
                bottom: 24,
                child: FloatingActionButton.extended(
                  key: const ValueKey('novel-tts-fab'),
                  heroTag: 'novel-tts-fab',
                  onPressed: _toggleTts,
                  icon: Icon(_ttsPlaying ? Icons.pause : Icons.volume_up),
                  label: Text(_ttsPlaying ? '暂停' : '朗读'),
                ),
              ),
            if (showBottom)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                // 底栏落在手势条上方，不被系统手势条压住。
                child: SafeArea(
                  top: false,
                  child: Container(
                    color: Colors.black54,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          key: const ValueKey('novel-prev-chapter'),
                          tooltip: '上一章',
                          onPressed: _index > 0
                              ? () => _loadChapter(_index - 1)
                              : null,
                          icon: const Icon(
                            Icons.chevron_left,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('novel-tts-play-pause'),
                          tooltip: _ttsPlaying ? '暂停朗读' : '开始朗读',
                          onPressed: _toggleTts,
                          icon: Icon(
                            _ttsPlaying ? Icons.pause : Icons.play_arrow,
                            color: Colors.white,
                          ),
                        ),
                        IconButton(
                          key: const ValueKey('novel-tts-stop'),
                          tooltip: '停止朗读',
                          onPressed: _ttsPlaying || _ttsPaused
                              ? _stopTts
                              : null,
                          icon: const Icon(Icons.stop, color: Colors.white),
                        ),
                        PopupMenuButton<double>(
                          key: const ValueKey('novel-tts-rate'),
                          tooltip: '朗读语速',
                          initialValue: _ttsRate,
                          onSelected: _setTtsRate,
                          icon: const Icon(Icons.speed, color: Colors.white),
                          itemBuilder: (context) => const [
                            PopupMenuItem(value: 0.5, child: Text('0.5倍')),
                            PopupMenuItem(value: 1.0, child: Text('1倍')),
                            PopupMenuItem(value: 1.5, child: Text('1.5倍')),
                            PopupMenuItem(value: 2.0, child: Text('2倍')),
                          ],
                        ),
                        IconButton(
                          key: const ValueKey('novel-next-chapter'),
                          tooltip: '下一章',
                          onPressed: _index + 1 < _chapters.length
                              ? () => _loadChapter(_index + 1)
                              : null,
                          icon: const Icon(
                            Icons.chevron_right,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
