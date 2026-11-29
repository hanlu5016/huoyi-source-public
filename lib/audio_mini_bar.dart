import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app_page_route.dart';
import 'audio_playback.dart';
import 'audio_player_page.dart';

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
      builder: (_) => AudioPlayerPage(source: source, book: detail.book),
    ),
  );
}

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

/// 全局迷你播放胶囊的显隐门：有在播曲目、且播放页不在场时才出现。
///
/// 形态照凡人修仙版的悬浮胶囊（其实现
/// `widgets/audio/audio_floating_player.dart`）：162×50 悬浮药丸、
/// 左侧 42dp 圆形封面（在播时 10 秒/圈旋转）、中 32dp 播放钮带
/// 进度环、右 26dp 关闭钮；可拖动、松手吸左右边。配色不搬凡人
/// 的紫色，跟着本 App 当前主题走（主题色面＋投影）。
class AudioMiniBar extends StatelessWidget {
  const AudioMiniBar({super.key, this.navigatorKey, this.bottomInset = 64});

  /// 应用级导航键：胶囊挂在导航器之上，自己的 context 找不到
  /// Navigator，跳转走这个键；页面内直挂（测试/预览）时不传，
  /// 用 context 的 Navigator。
  final GlobalKey<NavigatorState>? navigatorKey;

  /// 底部要让开的高度（底部导航栏）：胶囊默认停在它上方 18dp。
  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final audio = AudioPlaybackController.instance;
    return ValueListenableBuilder<int>(
      valueListenable: AudioPlayerPage.openPages,
      builder: (context, openPages, _) {
        if (openPages > 0) return const SizedBox.shrink();
        return AnimatedBuilder(
          animation: audio,
          builder: (context, _) {
            if (!audio.hasOwnTrack) return const SizedBox.shrink();
            return _AudioFloatingCapsule(
              audio: audio,
              navigatorKey: navigatorKey,
              bottomInset: bottomInset,
            );
          },
        );
      },
    );
  }
}

class _AudioFloatingCapsule extends StatefulWidget {
  const _AudioFloatingCapsule({
    required this.audio,
    required this.navigatorKey,
    required this.bottomInset,
  });

  final AudioPlaybackController audio;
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

  @override
  void initState() {
    super.initState();
    widget.audio.addListener(_syncRotation);
    _syncRotation();
  }

  @override
  void dispose() {
    widget.audio.removeListener(_syncRotation);
    _rotation.dispose();
    super.dispose();
  }

  /// 封面旋转只在“在播且没在加载”时转（照参考实现 _syncRotation）。
  void _syncRotation() {
    if (!mounted) return;
    final spinning = widget.audio.playing && !widget.audio.trackLoading;
    if (spinning) {
      if (!_rotation.isAnimating) _rotation.repeat();
    } else {
      _rotation.stop();
    }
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
                child: _capsule(context),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _capsule(BuildContext context) {
    final audio = widget.audio;
    final colors = Theme.of(context).colorScheme;
    final book = audio.currentBook;
    if (book == null) return const SizedBox.shrink();
    final ink = colors.onSurface;
    final durationMs = audio.duration.inMilliseconds;
    final progress = durationMs > 0
        ? (audio.position.inMilliseconds / durationMs).clamp(0.0, 1.0)
        : 0.0;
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
          // 圆形封面：在播旋转；点它回播放页（参考实现同一分工）。
          Semantics(
            container: true,
            button: true,
            label: '打开听书：${book.title}',
            child: GestureDetector(
              key: const ValueKey('audio-mini-bar-open'),
              behavior: HitTestBehavior.opaque,
              onTap: () {
                final nav =
                    widget.navigatorKey?.currentState ?? Navigator.of(context);
                openCurrentAudioPlayer(nav);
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
                        child: book.cover.isNotEmpty
                            ? Image.network(
                                book.cover,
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
          // 播放/暂停：外圈是本集进度环，加载时换成转圈。
          Semantics(
            container: true,
            button: true,
            label: audio.trackLoading
                ? '正在加载'
                : audio.playing
                ? '暂停播放'
                : '继续播放',
            child: GestureDetector(
              key: const ValueKey('audio-mini-bar-toggle'),
              behavior: HitTestBehavior.opaque,
              onTap: audio.trackLoading
                  ? null
                  : () => unawaited(audio.toggle()),
              child: SizedBox(
                width: 32,
                height: _height,
                child: Center(
                  child: SizedBox.square(
                    dimension: 32,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (audio.trackLoading)
                          CircularProgressIndicator(strokeWidth: 2, color: ink)
                        else
                          CustomPaint(
                            size: const Size.square(32),
                            painter: _RingPainter(
                              progress: progress.toDouble(),
                              trackColor: colors.onSurfaceVariant.withValues(
                                alpha: 0.35,
                              ),
                              progressColor: ink,
                            ),
                          ),
                        Icon(
                          audio.playing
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
          // 关闭：停播，胶囊与角标随单例回到闲置态一并消失。
          Semantics(
            container: true,
            button: true,
            label: '关闭播放',
            child: GestureDetector(
              key: const ValueKey('audio-mini-bar-stop'),
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(audio.stop()),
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
