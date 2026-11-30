import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'audio_playback.dart';
import 'content_models.dart';

/// 听书播放页（独立整页）：版式对齐主流听书产品——
///
/// 大封面居中（封面模糊图作背景）、书名/作者/章节名分层、进度条带
/// 已播与总时长、上一集/播放暂停/下一集大钮居中、底部功能行放
/// 倍速/定时关闭/章节列表/停止。状态只读应用级单例
/// [AudioPlaybackController]，本页不自存任何播放状态；离开本页
/// 播放继续，迷你条接棒显示。
class AudioPlayerPage extends StatefulWidget {
  const AudioPlayerPage({super.key, required this.source, required this.book});

  final ContentSource source;
  final ContentBook book;

  /// 本页的路由名：推入时经 RouteSettings 带上，迷你胶囊的路由
  /// 观察者（AudioPlayerRouteObserver）据此认出「栈顶是播放页」。
  static const String routeName = 'audio-player-page';

  /// 当前打开着的播放页数量：迷你条据此让路（播放页在场时不重复显示）。
  static final ValueNotifier<int> openPages = ValueNotifier<int>(0);

  @override
  State<AudioPlayerPage> createState() => _AudioPlayerPageState();
}

String formatAudioClock(Duration value) {
  final total = value.inSeconds;
  if (total < 0) return '00:00';
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:$mm:$ss';
  return '$mm:$ss';
}

/// 定时关闭的人话标签：未设定时为空串。
String audioSleepTimerLabel(AudioPlaybackController audio) {
  if (audio.sleepAfterChapter) return '播完本集停';
  final left = audio.sleepTimerRemaining;
  if (left == null) return '';
  final minutes = left.inMinutes + (left.inSeconds % 60 > 0 ? 1 : 0);
  return '还剩 $minutes 分钟';
}

class _AudioPlayerPageState extends State<AudioPlayerPage> {
  AudioPlaybackController get _audio => AudioPlaybackController.instance;

  bool get _isCurrent => _audio.isCurrentBook(widget.source.id, widget.book.id);

  double? _dragValueMs;

  @override
  void initState() {
    super.initState();
    AudioPlayerPage.openPages.value++;
  }

  @override
  void dispose() {
    AudioPlayerPage.openPages.value--;
    super.dispose();
  }

  Widget _coverImage(ContentBook book, double size, {double radius = 18}) {
    final colors = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: book.cover.isNotEmpty
          ? Image.network(
              book.cover,
              width: size,
              height: size,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => _coverFallback(colors, size),
            )
          : _coverFallback(colors, size),
    );
  }

  Widget _coverFallback(ColorScheme colors, double size) {
    return Container(
      width: size,
      height: size,
      color: colors.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(
        Icons.headphones_rounded,
        size: size * 0.36,
        color: colors.onSurfaceVariant,
      ),
    );
  }

  Widget _backdrop(ContentBook book) {
    final colors = Theme.of(context).colorScheme;
    if (book.cover.isEmpty) {
      return ColoredBox(color: colors.surface);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.network(
          book.cover,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(color: colors.surface),
        ),
        BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 42, sigmaY: 42),
          child: ColoredBox(color: colors.surface.withValues(alpha: 0.78)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _audio,
      builder: (context, _) => _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final book = _audio.currentBook ?? widget.book;
    final detail = _audio.detail;
    final chapter = _audio.currentChapter;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          _backdrop(book),
          SafeArea(
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      key: const ValueKey('audio-player-close'),
                      tooltip: '收起播放页',
                      icon: const Icon(Icons.expand_more_rounded, size: 30),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const Expanded(
                      child: Text(
                        '正在播放',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(28, 8, 28, 0),
                    child: Column(
                      children: [
                        const SizedBox(height: 8),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final size = (constraints.maxWidth * 0.72).clamp(
                              180.0,
                              300.0,
                            );
                            return Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.35),
                                    blurRadius: 28,
                                    offset: const Offset(0, 14),
                                  ),
                                ],
                              ),
                              child: _coverImage(book, size),
                            );
                          },
                        ),
                        const SizedBox(height: 26),
                        Text(
                          book.title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          [
                            if (book.author.isNotEmpty) book.author,
                            widget.source.name,
                          ].join(' · '),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          chapter?.title ?? '尚未开始播放',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        if (_isCurrent && detail != null)
                          Text(
                            '第 ${_audio.playingIndex + 1} 集 / 共 ${detail.chapters.length} 集',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isCurrent && _audio.trackError.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _audio.trackError,
                                  style: TextStyle(color: colors.error),
                                ),
                              ),
                              FilledButton(
                                onPressed: () {
                                  final source = _audio.source;
                                  final d = _audio.detail;
                                  if (source != null && d != null) {
                                    unawaited(
                                      _audio.playChapter(
                                        source,
                                        d,
                                        _audio.playingIndex,
                                      ),
                                    );
                                  }
                                },
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        ),
                      _progressBar(context),
                      const SizedBox(height: 4),
                      _controlsRow(context),
                      const SizedBox(height: 2),
                      _functionRow(context),
                      const SizedBox(height: 10),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 快进/快退（照参考实现的 ±15 秒跳秒行）：钳制在 [0, 总时长]。
  void _skipBy(int seconds) {
    if (!_isCurrent) return;
    var target = _audio.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    final max = _audio.duration;
    if (max > Duration.zero && target > max) target = max;
    unawaited(_audio.seek(target));
  }

  Widget _progressBar(BuildContext context) {
    final duration = _isCurrent ? _audio.duration : Duration.zero;
    final position = _isCurrent ? _audio.position : Duration.zero;
    final maxMs = duration.inMilliseconds > 0
        ? duration.inMilliseconds.toDouble()
        : 1.0;
    final valueMs = (_dragValueMs ?? position.inMilliseconds.toDouble()).clamp(
      0.0,
      maxMs,
    );
    final shownPosition = _dragValueMs != null
        ? Duration(milliseconds: _dragValueMs!.toInt())
        : position;
    return Row(
      children: [
        SizedBox(
          width: 52,
          child: Text(
            formatAudioClock(shownPosition),
            style: const TextStyle(fontSize: 12),
          ),
        ),
        Expanded(
          child: Slider(
            key: const ValueKey('audio-player-seek'),
            value: valueMs,
            max: maxMs,
            onChanged: _isCurrent
                ? (value) => setState(() => _dragValueMs = value)
                : null,
            onChangeEnd: _isCurrent
                ? (value) {
                    setState(() => _dragValueMs = null);
                    unawaited(
                      _audio.seek(Duration(milliseconds: value.toInt())),
                    );
                  }
                : null,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            formatAudioClock(duration),
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }

  /// 主控制行：照参考实现 bin.xml 的五件排布——
  /// 目录 / 上一集 / 播放（大钮） / 下一集 / 定时。
  Widget _controlsRow(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canPrev = _isCurrent && _audio.playingIndex > 0;
    final canNext =
        _isCurrent &&
        _audio.detail != null &&
        _audio.playingIndex + 1 < _audio.detail!.chapters.length;
    final sleepLabel = audioSleepTimerLabel(_audio);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _functionButton(
          key: const ValueKey('audio-player-chapters'),
          icon: Icons.list_rounded,
          label: '目录',
          caption: _isCurrent ? '共 ${_audio.chapterCount} 集' : '',
          onPressed: _isCurrent
              ? () => showAudioChapterListSheet(context, _audio)
              : null,
        ),
        IconButton(
          key: const ValueKey('audio-player-prev'),
          tooltip: '上一集',
          iconSize: 36,
          icon: const Icon(Icons.skip_previous_rounded),
          onPressed: canPrev ? _audio.previous : null,
        ),
        _audio.trackLoading && _isCurrent
            ? Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  color: colors.primaryContainer,
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: SizedBox(
                    width: 30,
                    height: 30,
                    child: CircularProgressIndicator(strokeWidth: 3),
                  ),
                ),
              )
            : IconButton(
                key: const ValueKey('audio-player-toggle'),
                tooltip: _audio.playing ? '暂停' : '播放',
                onPressed: _isCurrent ? () => unawaited(_audio.toggle()) : null,
                icon: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    _isCurrent && _audio.playing
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 44,
                    color: colors.onPrimary,
                  ),
                ),
              ),
        IconButton(
          key: const ValueKey('audio-player-next'),
          tooltip: '下一集',
          iconSize: 36,
          icon: const Icon(Icons.skip_next_rounded),
          onPressed: canNext ? () => _audio.next() : null,
        ),
        _functionButton(
          key: const ValueKey('audio-player-sleep-row'),
          icon: Icons.bedtime_outlined,
          label: sleepLabel.isEmpty ? '定时' : sleepLabel,
          caption: '定时关闭',
          onPressed: _isCurrent
              ? () => showAudioSleepTimerSheet(context, _audio)
              : null,
        ),
      ],
    );
  }

  /// 次功能行：跳秒 −15s / 倍速 / 跳秒 +15s / 停止。
  Widget _functionRow(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _skipButton(
          key: const ValueKey('audio-player-back15'),
          label: '-15s',
          caption: '快退',
          onPressed: _isCurrent ? () => _skipBy(-15) : null,
        ),
        _functionButton(
          key: const ValueKey('audio-player-rate'),
          icon: Icons.speed_rounded,
          label: '${_audio.rate}x',
          caption: '倍速',
          onPressed: _isCurrent
              ? () => showAudioRateSheet(context, _audio)
              : null,
        ),
        _skipButton(
          key: const ValueKey('audio-player-fwd15'),
          label: '+15s',
          caption: '快进',
          onPressed: _isCurrent ? () => _skipBy(15) : null,
        ),
        _functionButton(
          key: const ValueKey('audio-player-stop'),
          icon: Icons.stop_circle_outlined,
          label: '停止',
          caption: '结束播放',
          onPressed: _isCurrent
              ? () async {
                  await _audio.stop();
                  if (context.mounted) Navigator.of(context).maybePop();
                }
              : null,
        ),
      ],
    );
  }

  /// 跳秒钮：照参考实现的文字标签形态（-15 s / +15 s）。
  Widget _skipButton({
    required Key key,
    required String label,
    required String caption,
    required VoidCallback? onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    final ink = onPressed == null
        ? colors.onSurfaceVariant.withValues(alpha: 0.4)
        : colors.onSurface;
    return InkWell(
      key: key,
      onTap: onPressed,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 24,
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(caption, style: TextStyle(fontSize: 12, color: ink)),
          ],
        ),
      ),
    );
  }

  Widget _functionButton({
    required Key key,
    required IconData icon,
    required String label,
    required String caption,
    required VoidCallback? onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      key: key,
      onTap: onPressed,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 24,
              color: onPressed == null
                  ? colors.onSurfaceVariant.withValues(alpha: 0.4)
                  : colors.onSurface,
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: onPressed == null
                    ? colors.onSurfaceVariant.withValues(alpha: 0.4)
                    : colors.onSurface,
              ),
            ),
            if (caption.isNotEmpty)
              Text(
                caption,
                style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

/// 倍速面板：点选即生效（档位对齐主流听书产品 0.5–3.0）。
Future<void> showAudioRateSheet(
  BuildContext context,
  AudioPlaybackController audio,
) {
  const rates = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0];
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('倍速')),
            for (final rate in rates)
              ListTile(
                key: ValueKey('audio-rate-$rate'),
                title: Text('${rate}x'),
                trailing: audio.rate == rate
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () {
                  unawaited(audio.setRate(rate));
                  Navigator.of(sheetContext).pop();
                },
              ),
          ],
        ),
      );
    },
  );
}

/// 定时关闭面板：按分钟定时，或“播完本集停”（借鉴懒人听书的
/// 定集关闭——倒计时结束不硬切章节中间）。状态只存控制器单例。
Future<void> showAudioSleepTimerSheet(
  BuildContext context,
  AudioPlaybackController audio,
) {
  const minuteOptions = [10, 15, 30, 45, 60, 90];
  final currentLabel = audioSleepTimerLabel(audio);
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('定时关闭'),
              subtitle: Text(
                currentLabel.isEmpty ? '当前未设定时' : '当前：$currentLabel',
              ),
            ),
            ListTile(
              key: const ValueKey('audio-sleep-off'),
              title: const Text('不定时'),
              trailing: !audio.hasSleepTimer
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () {
                audio.setSleepTimerMinutes(null);
                audio.setSleepAfterChapter(false);
                Navigator.of(sheetContext).pop();
              },
            ),
            for (final minutes in minuteOptions)
              ListTile(
                key: ValueKey('audio-sleep-$minutes'),
                title: Text('$minutes 分钟后停'),
                onTap: () {
                  audio.setSleepAfterChapter(false);
                  audio.setSleepTimerMinutes(minutes);
                  Navigator.of(sheetContext).pop();
                },
              ),
            ListTile(
              key: const ValueKey('audio-sleep-after-chapter'),
              title: const Text('播完本集停'),
              trailing: audio.sleepAfterChapter
                  ? const Icon(Icons.check_rounded)
                  : null,
              onTap: () {
                audio.setSleepTimerMinutes(null);
                audio.setSleepAfterChapter(true);
                Navigator.of(sheetContext).pop();
              },
            ),
          ],
        ),
      );
    },
  );
}

/// 章节列表面板：当前集高亮带声波图标，点任意一集即切过去播。
Future<void> showAudioChapterListSheet(
  BuildContext context,
  AudioPlaybackController audio,
) {
  final source = audio.source;
  final detail = audio.detail;
  if (source == null || detail == null) return Future<void>.value();
  final scrollController = ScrollController(
    initialScrollOffset: (audio.playingIndex * 56.0).clamp(
      0.0,
      double.infinity,
    ),
  );
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      final colors = Theme.of(sheetContext).colorScheme;
      return SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.62,
          child: Column(
            children: [
              ListTile(
                title: Text(detail.book.title),
                subtitle: Text('共 ${detail.chapters.length} 集'),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  controller: scrollController,
                  itemCount: detail.chapters.length,
                  itemBuilder: (itemContext, index) {
                    final current = index == audio.playingIndex;
                    return ListTile(
                      key: ValueKey('audio-chapter-$index'),
                      selected: current,
                      leading: current
                          ? Icon(
                              Icons.graphic_eq_rounded,
                              color: colors.primary,
                            )
                          : Text('${index + 1}'),
                      title: Text(
                        detail.chapters[index].title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: detail.chapters[index].meta.isNotEmpty
                          ? Text(detail.chapters[index].meta)
                          : null,
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        if (index == audio.playingIndex) {
                          unawaited(audio.toggle());
                        } else {
                          unawaited(audio.playChapter(source, detail, index));
                        }
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
