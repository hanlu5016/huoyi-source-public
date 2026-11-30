import 'package:flutter/material.dart';

/// 播放器控件层统一主色：应用现行浅色主题的主色蓝
/// （app_theme_config 的 lightClean / xpWindows 主题
/// primaryColor 均为 0xFF2196F3）。视频面被宿主强制套暗色
/// 主题（AppTheme.dark 的种子色是紫），控件层凡是要用主色
/// 的地方一律走这个常量，不许再让紫色漏进进度条/选中态。
const kPlayerAccentColor = Color(0xFF2196F3);

/// 进度条显示值（纯函数，player_controls 与本文件共用）：
/// 拖动中显示拖动值；松手落点后的一小段时间显示落点而不是
/// 实时进度——seek 发出后引擎进度要等下一拍位置回声才追上
/// 来（EXO 原生侧 500ms 一拍），立刻交还实时进度会被旧进度
/// 「拽回」一下（2026-11-30 用户实报同症，凡人侧旧修复同
/// 款）。引擎追到落点 [tolerance] 以内、或落点保持超过
/// [holdFor]，才交还实时进度。[live]/[dragValue]/
/// [settledValue] 同单位即可（秒或毫秒）。
double progressDisplayValue({
  required double live,
  required double? dragValue,
  required double? settledValue,
  required DateTime? settledAt,
  required DateTime now,
  double tolerance = 1.5,
  Duration holdFor = const Duration(seconds: 3),
}) {
  if (dragValue != null) return dragValue;
  if (settledValue != null && settledAt != null) {
    final caughtUp = (live - settledValue).abs() <= tolerance;
    final expired = now.difference(settledAt) > holdFor;
    if (!caughtUp && !expired) return settledValue;
  }
  return live;
}

/// 控件直接落在画面上时用的阴影：保证亮画面上也看得清
/// （与 player_controls 的 _chromeIconShadows 同值）。
const _paneIconShadows = [
  Shadow(color: Color(0x99000000), blurRadius: 6, offset: Offset(0, 1)),
];

/// 原生面板（EXO）共用的底部控制条：返回、播放/暂停、
/// 已播时间、进度条、总时长、倍速、全屏，浮在一条自下而上
/// 的黑色渐变蒙版上。此前 tvbox_video_pane 自带一份代码（裸 Material Slider 吃主题紫、
/// 图标尺寸不一、衬底只是一层 black54 硬渐变），2026-11-29
/// 播放器界面改版起抽成这一份共用并按视觉规格改版：蒙版
/// 改三段平滑渐变、进度条细轨＋应用蓝滑块、图标统一 22
/// （播放键 27）带阴影、时间 12sp 等宽数字。两边只许传参
/// 不许再各画一份。
class NativePaneControlBar extends StatefulWidget {
  const NativePaneControlBar({
    super.key,
    required this.position,
    required this.duration,
    required this.playing,
    required this.speed,
    required this.onPlayPause,
    required this.onSeek,
    required this.onSpeedSelected,
    this.speeds = const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0],
    this.onBack,
    this.onFullscreen,
    this.isFullscreen = false,
    this.backKey,
    this.fullscreenKey,
    this.onDragStateChanged,
    this.onSeekSettled,
  });

  final Duration position;
  final Duration duration;
  final bool playing;
  final double speed;
  final List<double> speeds;
  final VoidCallback onPlayPause;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<double> onSpeedSelected;
  final VoidCallback? onBack;
  final VoidCallback? onFullscreen;
  final bool isFullscreen;
  final Key? backKey;
  final Key? fullscreenKey;

  /// 拖动进度条状态外报：宿主面板靠它在拖动期间压住位置
  /// 流的整面重建（与抽取前各面板 _dragging 守卫同义）。
  final ValueChanged<bool>? onDragStateChanged;

  /// seek 落点后的附带动作（如实时字幕时间轴重新锚定）。
  final ValueChanged<Duration>? onSeekSettled;

  @override
  State<NativePaneControlBar> createState() => _NativePaneControlBarState();
}

class _NativePaneControlBarState extends State<NativePaneControlBar> {
  bool _dragging = false;
  double _dragValue = 0;

  /// 拖动落点保持：松手 seek 后引擎进度追上来之前，滑块继续
  /// 停在落点（见 progressDisplayValue 的说明）。
  double? _settledValue;
  DateTime? _settledAt;

  String _formatTime(Duration value) {
    final total = value.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  Widget _timeText(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(
        text,
        style: TextStyle(
          color: Colors.white.withValues(alpha: .95),
          fontSize: 12,
          fontFeatures: const [FontFeature.tabularFigures()],
          shadows: _paneIconShadows,
        ),
      ),
    );
  }

  Widget _barIconButton({
    Key? key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    double iconSize = 22,
  }) {
    return IconButton(
      key: key,
      tooltip: tooltip,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: iconSize,
        color: Colors.white,
        shadows: _paneIconShadows,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maxMs = widget.duration.inMilliseconds.toDouble();
    final sliderValue = maxMs > 0
        ? progressDisplayValue(
            live: widget.position.inMilliseconds
                .toDouble()
                .clamp(0, maxMs)
                .toDouble(),
            dragValue: _dragging ? _dragValue : null,
            settledValue: _settledValue,
            settledAt: _settledAt,
            now: DateTime.now(),
            tolerance: 1500,
          ).clamp(0, maxMs).toDouble()
        : 0.0;
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0x59000000), Color(0xC2000000)],
          stops: [0, .45, 1],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(4, 30, 4, 4),
      child: Row(
        children: [
          if (widget.onBack != null)
            _barIconButton(
              key: widget.backKey,
              tooltip: '返回',
              icon: Icons.arrow_back_rounded,
              onPressed: widget.onBack,
            ),
          _barIconButton(
            tooltip: widget.playing ? '暂停' : '播放',
            icon: widget.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            onPressed: widget.onPlayPause,
            iconSize: 27,
          ),
          _timeText(_formatTime(widget.position)),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                trackShape: const RoundedRectSliderTrackShape(),
                activeTrackColor: kPlayerAccentColor,
                inactiveTrackColor: Colors.white.withValues(alpha: .28),
                thumbColor: kPlayerAccentColor,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 6,
                  disabledThumbRadius: 6,
                ),
                overlayColor: kPlayerAccentColor.withValues(alpha: .18),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: sliderValue,
                max: maxMs > 0 ? maxMs : 1,
                onChangeStart: (_) {
                  setState(() {
                    _dragging = true;
                    _settledValue = null;
                    _settledAt = null;
                    _dragValue = widget.position.inMilliseconds.toDouble();
                  });
                  widget.onDragStateChanged?.call(true);
                },
                onChanged: (value) => setState(() => _dragValue = value),
                onChangeEnd: (value) {
                  setState(() {
                    _dragging = false;
                    _settledValue = value;
                    _settledAt = DateTime.now();
                  });
                  widget.onDragStateChanged?.call(false);
                  final target = Duration(milliseconds: value.round());
                  widget.onSeek(target);
                  widget.onSeekSettled?.call(target);
                },
              ),
            ),
          ),
          _timeText(_formatTime(widget.duration)),
          PopupMenuButton<double>(
            tooltip: '倍速',
            icon: Text(
              '${widget.speed}x',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                shadows: _paneIconShadows,
              ),
            ),
            onSelected: widget.onSpeedSelected,
            itemBuilder: (context) => widget.speeds
                .map(
                  (speed) => PopupMenuItem<double>(
                    value: speed,
                    child: Text('${speed}x'),
                  ),
                )
                .toList(),
          ),
          if (widget.onFullscreen != null)
            _barIconButton(
              key: widget.fullscreenKey,
              tooltip: widget.isFullscreen ? '退出全屏' : '全屏',
              icon: widget.isFullscreen
                  ? Icons.fullscreen_exit_rounded
                  : Icons.fullscreen_rounded,
              onPressed: widget.onFullscreen,
            ),
        ],
      ),
    );
  }
}
