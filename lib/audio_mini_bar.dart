import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_page_route.dart';
import 'audio_history.dart';
import 'audio_playback.dart';
import 'audio_player_page.dart';
import 'content_detail_screen.dart';
import 'content_models.dart';
import 'content_registry.dart';
import 'novel_reader_page.dart';
import 'novel_tts_session.dart';

/// 打开“正在听的那本书”的播放页：迷你胶囊与各处在播入口共用。
///
/// 数据只从单例控制器取（source/detail 都是它当前持有的那一份），
/// 没有在播曲目时什么都不做。
void openCurrentAudioPlayer(NavigatorState navigator) {
  final audio = AudioPlaybackController.instance;
  final source = audio.source;
  final detail = audio.detail;
  if (source == null || detail == null || !audio.hasOwnTrack) return;
  navigator.push(
    appPageRoute(
      settings: const RouteSettings(name: AudioPlayerPage.routeName),
      builder: (_) => AudioPlayerPage(source: source, book: detail.book),
    ),
  );
}

/// 播放页路由观察者（页面感知让路，2026-12-01）：跟踪根导航器
/// 的页面路由栈，栈顶页面是听书播放页时 [playerPageOnTop] 置真。
///
/// 为什么不只靠 AudioPlayerPage.openPages 计数：计数在真机上出过
/// 失效实证（+3 真机图二：播放页已打开、胶囊仍悬浮压在页面上），
/// 而页内挂载的组件测试里计数又是对的——根因未能在树里复现。
/// 路由栈是导航器自己的账，推/弹/替换都由框架记，不依赖页面
/// initState/dispose 的配平；两路信号任一说「播放页在场」胶囊
/// 就让路，计数失灵也兜得住。弹窗类路由（章节面板/定时面板等
/// PopupRoute）不是 PageRoute、不入栈——播放页上开面板时栈顶
/// 仍是播放页，胶囊不会趁面板弹出时冒头。
class AudioPlayerRouteObserver extends RouteObserver<PageRoute<dynamic>> {
  /// 栈顶页面是否为听书播放页。
  final ValueNotifier<bool> playerPageOnTop = ValueNotifier<bool>(false);

  final List<Route<dynamic>> _pageStack = <Route<dynamic>>[];

  void _sync() {
    final top = _pageStack.isEmpty ? null : _pageStack.last;
    playerPageOnTop.value = top?.settings.name == AudioPlayerPage.routeName;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (route is PageRoute) {
      _pageStack.add(route);
      _sync();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    if (route is PageRoute) {
      _pageStack.remove(route);
      _sync();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    if (route is PageRoute) {
      _pageStack.remove(route);
      _sync();
    }
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute is PageRoute) _pageStack.remove(oldRoute);
    if (newRoute is PageRoute) _pageStack.add(newRoute);
    if (oldRoute is PageRoute || newRoute is PageRoute) _sync();
  }
}

/// 全局单例：main.dart 把它注册进根导航器的 navigatorObservers，
/// AudioMiniBar 默认读它的信号（测试可注入独立实例）。
final AudioPlayerRouteObserver audioPlayerRouteObserver =
    AudioPlayerRouteObserver();

/// “正在听”角标：贴在书卡/列表行上，一眼看出哪本在播。
///
/// 只读单例控制器的 isCurrentBook：不是在播的书整件不渲染；
/// 暂停时图标换成暂停态、文案仍是“正在听”（书还在播放器里）。
class NowPlayingBadge extends StatelessWidget {
  const NowPlayingBadge({
    super.key,
    required this.sourceId,
    required this.bookId,
  });

  final String sourceId;
  final String bookId;

  @override
  Widget build(BuildContext context) {
    final audio = AudioPlaybackController.instance;
    return AnimatedBuilder(
      animation: audio,
      builder: (context, _) {
        if (!audio.isCurrentBook(sourceId, bookId)) {
          return const SizedBox.shrink();
        }
        final colors = Theme.of(context).colorScheme;
        return Container(
          key: const ValueKey('now-playing-badge'),
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                audio.playing ? Icons.graphic_eq_rounded : Icons.pause_rounded,
                size: 13,
                color: colors.onPrimary,
              ),
              const SizedBox(width: 3),
              Text(
                '正在听',
                style: TextStyle(
                  fontSize: 11,
                  height: 1,
                  fontWeight: FontWeight.w600,
                  color: colors.onPrimary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 胶囊的一帧数据：三态（听书在播 / 小说朗读 / 冷启闲置）
/// 各自组装一份，胶囊本体只认这份模型渲染——换态时父级以
/// [identity] 为 key 换掉胶囊 State，拖动态随之复位（学凡人
/// 以 session 为 ObjectKey 的做法）。
class _CapsuleModel {
  const _CapsuleModel({
    required this.identity,
    required this.cover,
    required this.title,
    required this.progress,
    required this.playing,
    required this.loading,
    required this.onOpen,
    required this.onToggle,
    required this.onClose,
    required this.openLabel,
    required this.toggleLabel,
  });

  final String identity;
  final String cover;
  final String title;

  /// 进度环的进度（0–1）：听书态是本集进度，朗动态与闲置态
  /// 是整本进度。
  final double progress;
  final bool playing;
  final bool loading;
  final void Function(NavigatorState navigator) onOpen;
  final VoidCallback onToggle;
  final VoidCallback onClose;
  final String openLabel;
  final String toggleLabel;
}

/// 全局迷你播放胶囊的显隐门与三态分派（2026-11-30 对凡人
/// AudioPlaybackScope 的三态口径）：
///
/// 1. 听书在播：听书播放页不在场且控制器有自有曲目 → 在播胶囊
///    （原有形态不变）。
/// 2. 小说朗读：TTS 会话活着且同书阅读页不在场 → 朗读胶囊
///    （退阅读页不停播，胶囊接管：点封面回阅读页当前章、
///    播放钮暂停/续读、关闭全停清会话）。此前朗读是阅读页
///    页内状态，退页即停、永远不上胶囊——本批的主根因。
/// 3. 闲置：没在播但有收听历史 → 闲置胶囊（最近一本，
///    整本进度；点封面进详情页自动续播、点播放后台续播、
///    点关闭只消隐本次运行）。**只限本次会话起播过之后**
///    （停播/听完后的落点）：冷启动一律不出——用户实报
///    每次启动胶囊都挂在界面上（什么都没播、关掉下次还
///    来），2026-11-30 定版：启动后、本次会话真正起播过
///    任何听读内容之前，胶囊不许靠历史记录复活。
///
/// 听书播放页在场时全收（页内自有全套控件）：在场判定走双信号
/// ——openPages 计数＋路由观察者的栈顶感知，任一在场即收
/// （2026-12-01，真机计数失效实证后加的路由兜底）。
class AudioMiniBar extends StatefulWidget {
  const AudioMiniBar({
    super.key,
    this.navigatorKey,
    this.bottomInset = 64,
    this.ttsSession,
    this.routeObserver,
  });

  /// 应用级导航键：胶囊挂在导航器之上，自己的 context 找不到
  /// Navigator，跳转走这个键；页面内直挂（测试/预览）时不传，
  /// 用 context 的 Navigator。
  final GlobalKey<NavigatorState>? navigatorKey;

  /// 底部要让开的高度（底部导航栏）：胶囊默认停在它上方 18dp。
  final double bottomInset;

  /// 朗读会话（默认全局单例；测试注入假会话用）。
  final NovelTtsSession? ttsSession;

  /// 播放页路由观察者（默认全局单例；测试注入独立实例用）。
  final AudioPlayerRouteObserver? routeObserver;

  @override
  State<AudioMiniBar> createState() => _AudioMiniBarState();
}

class _AudioMiniBarState extends State<AudioMiniBar> {
  final AudioPlaybackController _audio = AudioPlaybackController.instance;
  late final NovelTtsSession _tts =
      widget.ttsSession ?? NovelTtsSession.instance;

  AudioListenRecord? _idleRecord;

  /// 本次会话起播过听读内容的门闩：闲置态只认它。
  /// 冷启动为假，历史记录再新也不点亮胶囊；本次会话里
  /// 听书/朗读真正起播过（控制器有自有曲目或 TTS 会话
  /// 活过）才置真，之后停播/听完的闲置落点照常。
  /// 纯内存、不落盘：进程重启即复位，这正是「重启无胶囊」。
  bool _sessionHadPlayback = false;

  /// 闲置消隐登记（书键＋消隐时刻）：用户点关闭（闲置胶囊的
  /// 关闭、或在播胶囊的停播）就是明确让它走——同一本书在
  /// 消隐时刻前后写下的历史记录都不再冒头（停播存档会写新
  /// 时间戳，给 5 秒宽限盖住它）；之后重新听（新时间戳）或
  /// 换一本书，闲置态照常出现。
  String? _idleDismissedBookKey;
  int _idleDismissedAtMs = 0;
  bool _idleBusy = false;

  void _dismissIdleFor(String sourceId, String bookId) {
    _idleDismissedBookKey = '$sourceId|$bookId';
    _idleDismissedAtMs = DateTime.now().millisecondsSinceEpoch;
  }

  bool _idleDismissed(AudioListenRecord record) =>
      _idleDismissedBookKey == '${record.sourceId}|${record.bookId}' &&
      record.updatedAtMs <= _idleDismissedAtMs + 5000;

  @override
  void initState() {
    super.initState();
    _audio.addListener(_onSourceChanged);
    _tts.addListener(_onSourceChanged);
    // 挂载时已在播（会话先于胶囊建立）：门闩直接置真，
    // 闲置落点不受冷启动口径误伤。
    if (_audio.hasOwnTrack || _tts.active) _sessionHadPlayback = true;
    unawaited(_reloadIdle());
  }

  @override
  void dispose() {
    _audio.removeListener(_onSourceChanged);
    _tts.removeListener(_onSourceChanged);
    super.dispose();
  }

  /// 在播源一停（听书停播/朗读结束），闲置候选可能已变，刷新。
  void _onSourceChanged() {
    if (_audio.hasOwnTrack || _tts.active) _sessionHadPlayback = true;
    if (!_audio.hasOwnTrack && !_tts.active) unawaited(_reloadIdle());
  }

  Future<void> _reloadIdle() async {
    try {
      final history = await loadAudioHistory();
      if (!mounted) return;
      final latest = history.isEmpty ? null : history.first;
      if (latest?.updatedAtMs != _idleRecord?.updatedAtMs ||
          latest?.bookId != _idleRecord?.bookId) {
        setState(() => _idleRecord = latest);
      }
    } catch (_) {
      // 历史读不到：闲置态不出，不报错（胶囊是静默件）。
    }
  }

  ContentSource? _sourceFor(AudioListenRecord record) {
    for (final section in [ContentSection.audio, ContentSection.music]) {
      for (final source in ContentRegistry.sourcesFor(section)) {
        if (source.id == record.sourceId) return source;
      }
    }
    return null;
  }

  ContentBook _bookOf(AudioListenRecord record) => ContentBook(
    id: record.bookId,
    title: record.title,
    cover: record.cover,
    author: record.author,
  );

  void _openIdle(NavigatorState navigator, AudioListenRecord record) {
    final source = _sourceFor(record);
    if (source == null) return;
    navigator.push(
      appPageRoute(
        builder: (_) => ContentDetailScreen(
          source: source,
          book: _bookOf(record),
          autoPlay: true,
          initialChapterIndex: record.chapterIndex,
          initialPositionMs: record.positionMs,
        ),
      ),
    );
  }

  /// 闲置态点播放：后台续播（不跳页）；源/详情取不到时回落
  /// 打开详情页，让错误在页里明说。
  Future<void> _playIdle(AudioListenRecord record) async {
    if (_idleBusy) return;
    setState(() => _idleBusy = true);
    try {
      final source = _sourceFor(record);
      if (source == null) throw StateError('source gone');
      final detail = await source.detail(record.bookId);
      await _audio.playChapter(
        source,
        detail,
        record.chapterIndex,
        seekMs: record.positionMs,
      );
    } catch (_) {
      final navigator = widget.navigatorKey?.currentState;
      if (navigator != null) _openIdle(navigator, record);
    } finally {
      if (mounted) setState(() => _idleBusy = false);
    }
  }

  _CapsuleModel? _model(BuildContext context) {
    if (_audio.hasOwnTrack) {
      final book = _audio.currentBook;
      if (book == null) return null;
      final durationMs = _audio.duration.inMilliseconds;
      final progress = durationMs > 0
          ? (_audio.position.inMilliseconds / durationMs).clamp(0.0, 1.0)
          : 0.0;
      return _CapsuleModel(
        identity: 'audio|${_audio.source?.id ?? ''}|${book.id}',
        cover: book.cover,
        title: book.title,
        progress: progress.toDouble(),
        playing: _audio.playing,
        loading: _audio.trackLoading,
        onOpen: (navigator) => openCurrentAudioPlayer(navigator),
        onToggle: () => unawaited(_audio.toggle()),
        onClose: () {
          // 停播后这本书就是最近历史：不登记消隐，闲置胶囊会
          // 顶着同一个位置冒出来，用户点的「关」等于没关。
          final sourceId = _audio.source?.id;
          if (sourceId != null) _dismissIdleFor(sourceId, book.id);
          unawaited(_audio.stop());
        },
        openLabel: '打开听书：${book.title}',
        toggleLabel: _audio.trackLoading
            ? '正在加载'
            : _audio.playing
            ? '暂停播放'
            : '继续播放',
      );
    }
    if (_tts.active) {
      // 同书阅读页正开着：页内自有朗读控件，胶囊让路。
      if (NovelReaderPage.openReaderKeys.contains(_tts.bookKey)) {
        return null;
      }
      final book = _tts.book!;
      return _CapsuleModel(
        identity: 'tts|${_tts.bookKey}',
        cover: book.cover,
        title: book.title,
        progress: _tts.bookProgress,
        playing: _tts.playing,
        loading: false,
        onOpen: (navigator) {
          final source = _tts.source;
          if (source == null) return;
          navigator.push(
            appPageRoute(
              builder: (_) => NovelReaderPage(
                source: source,
                book: book,
                initialChapterIndex: _tts.chapterIndex,
              ),
            ),
          );
        },
        onToggle: _tts.toggle,
        onClose: () => unawaited(_tts.stop()),
        openLabel: '打开小说：${book.title}',
        toggleLabel: _tts.playing ? '暂停朗读' : '继续朗读',
      );
    }
    final record = _idleRecord;
    if (record != null && _sessionHadPlayback && !_idleDismissed(record)) {
      final within = record.durationMs > 0
          ? (record.positionMs / record.durationMs).clamp(0.0, 1.0)
          : 0.0;
      final progress = record.chapterCount > 0
          ? ((record.chapterIndex + within) / record.chapterCount).clamp(
              0.0,
              1.0,
            )
          : within;
      return _CapsuleModel(
        identity:
            'idle|${record.sourceId}|${record.bookId}|${record.updatedAtMs}',
        cover: record.cover,
        title: record.title,
        progress: progress.toDouble(),
        playing: false,
        loading: _idleBusy,
        onOpen: (navigator) => _openIdle(navigator, record),
        onToggle: () => unawaited(_playIdle(record)),
        onClose: () => setState(
          () => _dismissIdleFor(record.sourceId, record.bookId),
        ),
        openLabel: '打开听书：${record.title}',
        toggleLabel: _idleBusy ? '正在加载' : '继续播放',
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // 让路双信号：播放页计数（openPages）与路由栈顶感知
    // （AudioPlayerRouteObserver）任一说在场，胶囊就收起——
    // 退出播放页后两路都落下，胶囊恢复显示、播放不中断。
    final observer = widget.routeObserver ?? audioPlayerRouteObserver;
    return ValueListenableBuilder<int>(
      valueListenable: AudioPlayerPage.openPages,
      builder: (context, openPages, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: observer.playerPageOnTop,
          builder: (context, playerOnTop, _) {
            if (openPages > 0 || playerOnTop) {
              return const SizedBox.shrink();
            }
            return AnimatedBuilder(
              animation: Listenable.merge([
                _audio,
                _tts,
                NovelReaderPage.openReadersRevision,
              ]),
              builder: (context, _) {
                final model = _model(context);
                if (model == null) return const SizedBox.shrink();
                return _AudioFloatingCapsule(
                  key: ValueKey(model.identity),
                  model: model,
                  navigatorKey: widget.navigatorKey,
                  bottomInset: widget.bottomInset,
                );
              },
            );
          },
        );
      },
    );
  }
}

class _AudioFloatingCapsule extends StatefulWidget {
  const _AudioFloatingCapsule({
    super.key,
    required this.model,
    required this.navigatorKey,
    required this.bottomInset,
  });

  final _CapsuleModel model;
  final GlobalKey<NavigatorState>? navigatorKey;
  final double bottomInset;

  @override
  State<_AudioFloatingCapsule> createState() => _AudioFloatingCapsuleState();
}

class _AudioFloatingCapsuleState extends State<_AudioFloatingCapsule>
    with SingleTickerProviderStateMixin {
  static const _width = 162.0;
  static const _height = 50.0;
  static const _margin = 12.0;

  late final AnimationController _rotation = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 10),
  );

  /// 水平停靠侧：false 左、true 右（默认左下，与参考截图一致）。
  bool _right = false;

  /// 纵向位置比例：0 在可动区顶部、1 在底部（默认 1＝底部）。
  double _vertical = 1;

  Offset? _drag;

  /// 关闭收缩中（照凡人：点关闭先用 300ms 把胶囊从 162 收到
  /// 74 并淡出，动画到点才真正停播/消隐；中途被卸载也要把
  /// 停播执行完，见 dispose）。
  bool _closing = false;
  bool _closeFired = false;
  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    _syncRotation();
  }

  @override
  void didUpdateWidget(_AudioFloatingCapsule oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model.playing != widget.model.playing ||
        oldWidget.model.loading != widget.model.loading) {
      _syncRotation();
    }
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    // 收缩中途被卸载：停播不能丢（照凡人 dispose 必完成停播）。
    if (_closing && !_closeFired) {
      _closeFired = true;
      widget.model.onClose();
    }
    _rotation.dispose();
    super.dispose();
  }

  /// 封面旋转只在“在播且没在加载”时转（照参考实现 _syncRotation）。
  void _syncRotation() {
    if (!mounted) return;
    final spinning = widget.model.playing && !widget.model.loading;
    if (spinning) {
      if (!_rotation.isAnimating) _rotation.repeat();
    } else {
      _rotation.stop();
    }
  }

  void _handleClose() {
    if (_closing) return;
    if (MediaQuery.of(context).disableAnimations) {
      _closeFired = true;
      widget.model.onClose();
      return;
    }
    setState(() => _closing = true);
    _closeTimer = Timer(const Duration(milliseconds: 300), () {
      if (_closeFired) return;
      _closeFired = true;
      widget.model.onClose();
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final media = MediaQuery.of(context);
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final left = _margin + media.viewPadding.left;
        final right = width - _margin - media.viewPadding.right - _width;
        final top = 120.0 + media.viewPadding.top;
        final bottom = math.max(
          top,
          height -
              _height -
              18 -
              math.max(
                media.viewPadding.bottom + widget.bottomInset,
                media.viewInsets.bottom,
              ),
        );
        if (right < left) return const SizedBox.shrink();
        final rest = Offset(
          _right ? right : left,
          top + (bottom - top) * _vertical,
        );
        Offset bounded(Offset value) => Offset(
          value.dx.clamp(-12.0, math.max(-12.0, width + 12 - _width)),
          value.dy.clamp(0.0, math.max(0.0, height - _height)),
        );
        final position = _drag == null ? rest : bounded(_drag!);
        void snap() {
          final released = _drag ?? position;
          setState(() {
            _right = released.dx + _width / 2 >= width / 2;
            _vertical = bottom == top
                ? 1
                : ((released.dy - top) / (bottom - top)).clamp(0.0, 1.0);
            _drag = null;
          });
        }

        return Stack(
          children: [
            AnimatedPositioned(
              duration: _drag != null
                  ? Duration.zero
                  : const Duration(milliseconds: 200),
              curve: const Cubic(0.445, 0.05, 0.55, 0.95),
              left: position.dx,
              top: position.dy,
              width: _width,
              height: _height,
              child: GestureDetector(
                onPanStart: (_) => setState(() => _drag = position),
                onPanUpdate: (details) => setState(() {
                  _drag = bounded((_drag ?? position) + details.delta);
                }),
                onPanEnd: (_) => snap(),
                onPanCancel: snap,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  width: _closing ? 74 : _width,
                  height: _height,
                  alignment: Alignment.centerLeft,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      minWidth: _width,
                      maxWidth: _width,
                      child: AnimatedOpacity(
                        opacity: _closing ? 0 : 1,
                        duration: const Duration(milliseconds: 300),
                        child: _capsule(context),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _capsule(BuildContext context) {
    final model = widget.model;
    final colors = Theme.of(context).colorScheme;
    final ink = colors.onSurface;
    return DecoratedBox(
      key: const ValueKey('audio-mini-bar'),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(25),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 4),
          // 圆形封面：在播旋转；点它回播放页/阅读页（参考实现同一分工）。
          Semantics(
            container: true,
            button: true,
            label: model.openLabel,
            child: GestureDetector(
              key: const ValueKey('audio-mini-bar-open'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                final nav =
                    widget.navigatorKey?.currentState ?? Navigator.of(context);
                model.onOpen(nav);
              },
              child: SizedBox(
                width: 42,
                height: _height,
                child: Center(
                  child: ClipOval(
                    child: SizedBox.square(
                      dimension: 42,
                      child: RotationTransition(
                        turns: _rotation,
                        child: model.cover.isNotEmpty
                            ? Image.network(
                                model.cover,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) =>
                                    _coverFallback(colors),
                              )
                            : _coverFallback(colors),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          // 播放/暂停：外圈是进度环，加载时换成转圈。
          Semantics(
            container: true,
            button: true,
            label: model.toggleLabel,
            child: GestureDetector(
              key: const ValueKey('audio-mini-bar-toggle'),
              behavior: HitTestBehavior.opaque,
              onTap: model.loading ? null : model.onToggle,
              child: SizedBox(
                width: 32,
                height: _height,
                child: Center(
                  child: SizedBox.square(
                    dimension: 32,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (model.loading)
                          CircularProgressIndicator(strokeWidth: 2, color: ink)
                        else
                          CustomPaint(
                            size: const Size.square(32),
                            painter: _RingPainter(
                              progress: model.progress,
                              trackColor: colors.onSurfaceVariant.withValues(
                                alpha: 0.35,
                              ),
                              progressColor: ink,
                            ),
                          ),
                        Icon(
                          model.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 16,
                          color: ink,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          // 关闭：先收缩淡出，动画到点才真正停播/消隐。
          Semantics(
            container: true,
            button: true,
            label: '关闭播放',
            child: GestureDetector(
              key: const ValueKey('audio-mini-bar-stop'),
              behavior: HitTestBehavior.opaque,
              onTap: _handleClose,
              child: SizedBox(
                width: 26,
                height: _height,
                child: Center(
                  child: Icon(Icons.close_rounded, size: 16, color: ink),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
        ],
      ),
    );
  }

  Widget _coverFallback(ColorScheme colors) {
    return Container(
      color: colors.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.headphones_rounded, color: colors.onSurfaceVariant),
    );
  }
}

/// 本集进度环：底圈淡色、进度弧实色（照参考实现的 RingPainter）。
class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - 3) / 2;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = trackColor;
    canvas.drawCircle(center, radius, track);
    if (progress > 0) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..color = progressColor;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * progress.clamp(0.0, 1.0),
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.progressColor != progressColor;
}

/// 迷你胶囊在应用根部的挂载位：整层浮在导航器之上。
///
/// 放在 MaterialApp.builder 里：任何页面（含推入的详情/搜索/
/// 历史页）都在它下面，胶囊永远压在最上层、随处可见。
class AudioMiniBarOverlay extends StatelessWidget {
  const AudioMiniBarOverlay({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  final Widget child;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        Positioned.fill(child: AudioMiniBar(navigatorKey: navigatorKey)),
      ],
    );
  }
}
