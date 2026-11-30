import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'native_pane_chrome.dart';
import 'network_speed.dart';
import 'playback_preferences.dart';
import 'player_core.dart';
import 'player_interactions.dart';
import 'player_overlay_settings.dart';
import 'widgets.dart';
import 'video_enhancement.dart';

/// 控制层隐藏时「始终展示」常驻进度条的显示条件（纯函数）：
/// 屏显设置要求常驻（showProgress＋progressVisibility=always）
/// 且控制层当前隐藏、控件可用时才画；**全屏时不常驻**——横屏
/// 全屏下其他控件都退场了，进度条与时间必须随控制层一同淡
/// 出、触摸唤出再显示（2026-11-30 用户实报「横屏进度条没有
/// 隐藏」）；非全屏（详情内嵌面等）维持设置本意的常显。
bool residentProgressRowVisible({
  required bool controlsVisible,
  required bool enabled,
  required bool fullscreen,
  required OverlayDisplaySettings settings,
}) {
  return !controlsVisible &&
      enabled &&
      !fullscreen &&
      settings.showProgress &&
      settings.progressVisibility == ProgressVisibility.always;
}

/// 播放状态源：控件层只认这张接口，不认具体播放核。
///
/// MPV 走 [MediaKitPlayerStateFeed]（media_kit Player 的 1:1 适配）；
/// EXO/VLC/IJK 是原生平台视图、没有 media_kit Player，由各
/// 自播放句柄实现同一接口（TvboxPlayerStateFeed /
/// VlcPlayerStateFeed / IjkPlayerStateFeed），于是同一套控件
/// 层（构成/布局/配色/自动隐藏行为）能原样叠在四个核的画
/// 面上——2026-11-30 用户令「EXO 播放界面要与 MPV 一致」
/// 的落点，全换后 VLC/IJK 同规格接入。
abstract class PlayerStateFeed {
  bool get playing;
  bool get buffering;

  /// 音量（0–100，与 media_kit 同量纲）。原生核没有独立的播放器
  /// 音量通道时给名义值，setVolume 为空操作（手势音量走系统通道）。
  double get volume;

  /// 视频宽高，未知为 0。
  int get videoWidth;
  int get videoHeight;

  Duration get position;
  Duration get duration;

  /// 已缓冲位置（不是缓冲量），与 media_kit state.buffer 同义。
  Duration get buffer;

  Stream<bool> get playingStream;
  Stream<bool> get bufferingStream;
  Stream<double> get volumeStream;

  /// 视频参数变化通知（只作重建触发，不带数据）。
  Stream<void> get videoParamsStream;

  Stream<Duration> get positionStream;
  Stream<Duration> get durationStream;
  Stream<Duration> get bufferStream;

  Future<void> seek(Duration position);
  Future<void> setVolume(double volume);
}

/// media_kit Player → [PlayerStateFeed] 的 1:1 适配，行为与控件层
/// 此前直读 Player 完全一致。
class MediaKitPlayerStateFeed implements PlayerStateFeed {
  MediaKitPlayerStateFeed(this.player);

  final Player player;

  @override
  bool get playing => player.state.playing;
  @override
  bool get buffering => player.state.buffering;
  @override
  double get volume => player.state.volume;
  @override
  int get videoWidth => player.state.width ?? 0;
  @override
  int get videoHeight => player.state.height ?? 0;
  @override
  Duration get position => player.state.position;
  @override
  Duration get duration => player.state.duration;
  @override
  Duration get buffer => player.state.buffer;

  @override
  Stream<bool> get playingStream => player.stream.playing;
  @override
  Stream<bool> get bufferingStream => player.stream.buffering;
  @override
  Stream<double> get volumeStream => player.stream.volume;
  @override
  Stream<void> get videoParamsStream => player.stream.videoParams;
  @override
  Stream<Duration> get positionStream => player.stream.position;
  @override
  Stream<Duration> get durationStream => player.stream.duration;
  @override
  Stream<Duration> get bufferStream => player.stream.buffer;

  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> setVolume(double volume) => player.setVolume(volume);
}

class PlayerControls extends StatefulWidget {
  const PlayerControls({
    super.key,
    required this.player,
    required this.interactions,
    required this.enabled,
    required this.fullscreen,
    required this.showOnPlaybackReady,
    required this.onFullscreen,
    required this.onBack,
    required this.onPrevious,
    required this.onNext,
    required this.title,
    required this.onTogglePlayback,
    required this.onEpisodes,
    required this.onSpeed,
    required this.onQuality,
    required this.speed,
    required this.qualityLabel,
    required this.onFocusSurface,
    this.showDanmaku = false,
    this.danmakuEnabled = false,
    this.danmakuStatus = '',
    this.swipeEnabled = false,
    this.panelOpen = false,
    this.pageFullscreen = false,
    this.windowFullscreen = false,
    this.onPageFullscreen,
    this.onExitFullscreen,
    this.onSeek,
    this.onDanmaku,
    this.onRetryDanmaku,
    this.onPictureInPicture,
    this.onSettings,
    this.routeLabel = '',
    this.routeCount = 1,
    this.onRoute,
    this.enhancement,
    this.orientationMode,
    this.onOrientationMode,
    this.networkSpeed,
    this.core,
    this.onCoreTap,
    this.showTopBarBackButton = true,
    this.onControlsVisibilityChanged,
    this.coreOptions,
    this.onCoreSelected,
    this.onCast,
    this.overlaySettings = const OverlayDisplaySettings(),
    this.compactChrome = false,
  });

  final PlayerStateFeed player;
  final PlayerInteractions interactions;
  final bool enabled;
  final bool fullscreen;
  final bool pageFullscreen;
  final bool windowFullscreen;
  final bool showOnPlaybackReady;
  final VoidCallback onFullscreen;
  final VoidCallback? onPageFullscreen;
  final VoidCallback? onExitFullscreen;
  final VoidCallback onBack;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final String title;
  final VoidCallback onTogglePlayback;
  final Future<void> Function() onEpisodes;
  final Future<void> Function() onSpeed;
  final Future<void> Function() onQuality;
  final double speed;
  final String qualityLabel;
  final VoidCallback onFocusSurface;
  final bool showDanmaku;
  final bool danmakuEnabled;
  final String danmakuStatus;
  final bool swipeEnabled;

  /// 内嵌紧凑形态（详情页内嵌未全屏时为真）：按钮按参考视频
  /// 的相对尺寸收小（顶栏钮 28、中央钮 46、底部工具条视觉高
  /// 30、触控 44x36），且一律去圆形/胶囊深色底板、图标带阴影
  /// 直接落在画面上（批次六，2026-11-28 用户实报）；顶栏不画
  /// 投屏与方向菜单，「更多」从底栏移到顶栏右端。全屏态恒为
  /// 假，全屏页尺寸与底板不变。
  final bool compactChrome;
  final bool panelOpen;
  final Future<void> Function(Duration)? onSeek;
  final Future<void> Function()? onDanmaku;
  final Future<void> Function()? onRetryDanmaku;
  final Future<void> Function()? onPictureInPicture;
  final Future<void> Function()? onSettings;
  final String routeLabel;
  final int routeCount;
  final VoidCallback? onRoute;
  final VideoEnhancementController? enhancement;
  final PlaybackOrientationMode? orientationMode;
  final ValueChanged<PlaybackOrientationMode>? onOrientationMode;
  final ValueListenable<String?>? networkSpeed;
  final PlayerCore? core;
  final VoidCallback? onCoreTap;

  /// 顶栏内核下拉（T5）：给了选项与回调时，徽章变下拉浮层
  /// （选中项打勾），不再走 onCoreTap 的居中弹窗。
  final List<PlayerCoreOption>? coreOptions;
  final ValueChanged<PlayerCore>? onCoreSelected;

  /// 投屏入口（T7）：为空时顶栏不显示投屏钮。
  final VoidCallback? onCast;

  /// 屏显设置（M10/M11）：标题/网速/时钟显隐、屏显字号、
  /// 底部进度条常驻策略。
  final OverlayDisplaySettings overlaySettings;

  /// 顶栏是否画返回箭头。宿主在同一角落另有常驻返回时传 false，
  /// 顶栏只留同尺寸占位，避免两个箭头重叠（两者行为相同）。
  final bool showTopBarBackButton;

  /// 控制层显隐变化时通知宿主（字幕抬升用）。值取 _controlsVisible
  /// （面板打开时也算可见），回调走帧后回调，不在构建中触发。
  final ValueChanged<bool>? onControlsVisibilityChanged;

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

/// 去底板后图标/文字直接落在画面上时用的阴影：保证亮画面上
/// 也看得清（批次六）。渐变衬底仍由控制层整体提供。
const _chromeIconShadows = [
  Shadow(color: Color(0x99000000), blurRadius: 6, offset: Offset(0, 1)),
];

class _PlayerControlsState extends State<PlayerControls> {
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _hideTimer;
  String _clockText = '';
  bool _progressDragging = false;
  bool _visible = true;
  bool _suppressAutoPlaybackStart = false;
  bool _lastPlaying = false;
  bool _pausedBeforeResume = false;
  bool? _lastNotifiedVisible;
  bool _visibilityNotifyPending = false;

  bool get _controlsVisible => _visible || widget.panelOpen;

  /// 把当前显隐值在帧后通知宿主。didUpdateWidget 里直接改 _visible 时
  /// 正处在父构建中，同步回调会触发别的 widget setState，必须帧后发；
  /// 值没变时不重复通知。
  void _scheduleVisibilityNotify() {
    if (widget.onControlsVisibilityChanged == null ||
        _visibilityNotifyPending) {
      return;
    }
    _visibilityNotifyPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityNotifyPending = false;
      if (!mounted) return;
      final visible = _controlsVisible;
      if (_lastNotifiedVisible == visible) return;
      _lastNotifiedVisible = visible;
      widget.onControlsVisibilityChanged!(visible);
    });
  }

  @override
  void initState() {
    super.initState();
    _visible = widget.showOnPlaybackReady;
    _suppressAutoPlaybackStart = !widget.showOnPlaybackReady;
    _lastPlaying = widget.player.playing;
    _subscriptions.add(
      widget.player.volumeStream.listen((_) {
        if (!mounted) return;
        setState(() {});
      }),
    );
    // 分辨率上屏（T4）：视频参数变化时重建顶栏信息行。
    _subscriptions.add(
      widget.player.videoParamsStream.listen((_) {
        if (!mounted) return;
        setState(() {});
      }),
    );
    // 时钟不挂周期定时器（会让测试的 pumpAndSettle 永不静止，
    // 真机上也白耗电）：挂载时取一次，其后随播放/缓冲状态变化
    // 与父级重建时顺带刷新，分钟级精度足够。
    _updateClock();
    _subscriptions.add(
      widget.player.bufferingStream.distinct().listen((_) {
        if (!mounted) return;
        _clockText = _clockNowText();
        setState(() {});
        _scheduleHide();
      }),
    );
    _subscriptions.add(
      widget.player.playingStream.distinct().listen((playing) {
        final wasPlaying = _lastPlaying;
        _lastPlaying = playing;
        if (!mounted || !widget.enabled) return;
        setState(() {});
        if (!playing) {
          if (wasPlaying && !widget.player.buffering) {
            _pausedBeforeResume = true;
            _show();
          }
        } else if (!wasPlaying) {
          if (_pausedBeforeResume) {
            _pausedBeforeResume = false;
            _hide();
          } else if (_suppressAutoPlaybackStart) {
            _suppressAutoPlaybackStart = false;
            _scheduleHide();
          } else {
            _show();
          }
        }
      }),
    );
    widget.interactions.addListener(_interactionChanged);
    _scheduleHide();
    _scheduleVisibilityNotify();
  }

  @override
  void didUpdateWidget(PlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 父级重建时顺带刷新时钟文本（不另起 setState，本次 build
    // 就会带上新值）。
    _clockText = _clockNowText();
    if (widget.enabled != oldWidget.enabled ||
        widget.panelOpen != oldWidget.panelOpen ||
        widget.fullscreen != oldWidget.fullscreen ||
        widget.pageFullscreen != oldWidget.pageFullscreen ||
        widget.windowFullscreen != oldWidget.windowFullscreen ||
        widget.showOnPlaybackReady != oldWidget.showOnPlaybackReady) {
      if (widget.showOnPlaybackReady) {
        _suppressAutoPlaybackStart = false;
      } else if (widget.enabled && !oldWidget.enabled) {
        _suppressAutoPlaybackStart = !widget.player.playing;
      } else if (!widget.enabled && oldWidget.enabled) {
        _suppressAutoPlaybackStart = true;
        _pausedBeforeResume = false;
        _visible = false;
      }
      if (widget.enabled && !oldWidget.enabled) {
        if (widget.showOnPlaybackReady || !widget.player.playing) {
          _visible = true;
        } else {
          _visible = false;
        }
      } else if (widget.panelOpen != oldWidget.panelOpen ||
          widget.fullscreen != oldWidget.fullscreen ||
          widget.pageFullscreen != oldWidget.pageFullscreen ||
          widget.windowFullscreen != oldWidget.windowFullscreen) {
        _visible = true;
      }
      _scheduleHide();
      _scheduleVisibilityNotify();
    }
  }

  String _clockNowText() {
    final now = DateTime.now();
    return '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
  }

  void _updateClock() {
    final text = _clockNowText();
    if (text != _clockText) setState(() => _clockText = text);
  }

  void _interactionChanged() {
    if (!mounted) return;
    if (widget.interactions.boosting) {
      _hideTimer?.cancel();
      setState(() => _visible = false);
      _scheduleVisibilityNotify();
    } else if (widget.interactions.feedback.isNotEmpty &&
        widget.interactions.feedbackRevealsControls) {
      _show();
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_visible ||
        !widget.enabled ||
        widget.panelOpen ||
        !widget.player.playing ||
        _progressDragging) {
      return;
    }
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted &&
          widget.enabled &&
          !widget.panelOpen &&
          widget.player.playing &&
          !widget.player.buffering &&
          !widget.interactions.boosting &&
          !_progressDragging) {
        setState(() => _visible = false);
        _scheduleVisibilityNotify();
      }
    });
  }

  void _show() {
    if (!mounted) return;
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
    _scheduleVisibilityNotify();
  }

  void _hide() {
    _hideTimer?.cancel();
    if (_visible) setState(() => _visible = false);
    _scheduleVisibilityNotify();
  }

  void _tap() {
    if (widget.interactions.suppressTap) return;
    widget.onFocusSurface();
    setState(() => _visible = !_visible);
    _scheduleHide();
    _scheduleVisibilityNotify();
  }

  void _doubleTap() {
    if (!widget.enabled || widget.interactions.suppressTap) return;
    widget.onFocusSurface();
    widget.onTogglePlayback();
  }

  Future<void> _panel(Future<void> Function() open) async {
    _hideTimer?.cancel();
    widget.interactions.cancel();
    await open();
    _show();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hideTimer?.cancel();
    widget.interactions.removeListener(_interactionChanged);
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.player;
    final visible = _controlsVisible;
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            key: const ValueKey('player-gesture-surface'),
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              widget.onFocusSurface();
              widget.interactions.pointerDown(
                event,
                swipeEnabled: widget.swipeEnabled,
                height: constraints.maxHeight,
                width: constraints.maxWidth,
              );
            },
            onPointerMove: widget.interactions.pointerMove,
            onPointerUp: widget.interactions.pointerUp,
            onPointerCancel: widget.interactions.pointerCancel,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _tap,
              onDoubleTap: widget.swipeEnabled ? _doubleTap : null,
            ),
          ),
          if (!widget.swipeEnabled) _bottomRevealRegion(),
          if (state.buffering && widget.enabled)
            const IgnorePointer(
              child: Center(child: CircularProgressIndicator()),
            ),
          IgnorePointer(
            ignoring: !visible,
            child: ExcludeFocus(
              excluding: !visible,
              child: AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: const Duration(milliseconds: 180),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            // 蒙版只压画面上下两端（顶栏/底栏
                            // 浮层区），中段完全放行给画面——旧
                            // 三段渐变在下半屏整片压着 0xE6 黑，
                            // 控件像一条生硬色带（2026-11-29
                            // 播放器界面改版）。
                            colors: [
                              Color(0x99000000),
                              Colors.transparent,
                              Colors.transparent,
                              Color(0xD9000000),
                            ],
                            stops: [0, .30, .62, 1],
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        8,
                        _topChromeInset(),
                        8,
                        _bottomChromeInset(),
                      ),
                      child: Stack(
                        children: [
                          if (widget.fullscreen || widget.swipeEnabled)
                            _topBar(),
                          if (!state.buffering &&
                              widget.enabled &&
                              constraints.maxHeight >=
                                  (widget.swipeEnabled ? 168 : 220))
                            _centerPlayback(state.playing, showSkip: true),
                          _sideDanmakuControl(),
                          _bottomControls(
                            constraints: constraints,
                            volume: state.volume,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // M11「始终展示」：控制层隐藏时底部进度条单独常驻
          // （可拖动），不随控制层淡出；全屏除外（横屏全屏须
          // 随控制层一同隐藏，见 residentProgressRowVisible）。
          if (residentProgressRowVisible(
            controlsVisible: _controlsVisible,
            enabled: widget.enabled,
            fullscreen: widget.fullscreen,
            settings: widget.overlaySettings,
          ))
            Positioned(
              left: 0,
              right: 0,
              bottom: _bottomChromeInset(),
              child: _ProgressRow(
                player: widget.player,
                enabled: widget.enabled,
                active: true,
                onSeek: widget.onSeek ?? widget.player.seek,
                onDragStart: () {
                  _progressDragging = true;
                  widget.interactions.cancel();
                  _hideTimer?.cancel();
                },
                onDragEnd: () {
                  _progressDragging = false;
                  _show();
                },
              ),
            ),
          _gestureFeedback(),
          _boostBadge(),
        ],
      ),
    );
  }

  Widget _bottomRevealRegion() => Positioned(
    left: 0,
    right: 0,
    bottom: 0,
    height: 72,
    child: MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onHover: (_) => _show(),
      child: const SizedBox.expand(),
    ),
  );

  Widget _topBar() {
    final compact = widget.swipeEnabled && !widget.fullscreen;
    final overlay = widget.overlaySettings;
    return Align(
      alignment: Alignment.topCenter,
      child: Padding(
        // 内嵌未全屏：顶栏贴着画面顶边排布，不再下沉（批次六）。
        padding: EdgeInsets.only(
          top: widget.compactChrome ? 0 : (compact ? 8 : 0),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) =>
              _topBarRow(compact, overlay, constraints.maxWidth),
        ),
      ),
    );
  }

  Widget _topBarRow(bool compact, OverlayDisplaySettings overlay, double barWidth) {
    // 窄屏（竖屏手机）顶栏塞不下时钟：<430 时藏时钟，保标题与
    // 内核下拉不被挤溢出（曾溢出 8px 打挂布局断言）。
    final showClock = overlay.showClock && barWidth >= 430;
    return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.showTopBarBackButton)
              _overlayIconButton(
                tooltip: widget.fullscreen ? '退出全屏' : '返回',
                onPressed: widget.fullscreen
                    ? (widget.onExitFullscreen ?? widget.onFullscreen)
                    : widget.onBack,
                icon: widget.fullscreen
                    ? Icons.arrow_back_rounded
                    : Icons.arrow_back_ios_new_rounded,
              )
            else
              // 与 _overlayIconButton 同尺寸占位：标题与右侧图标不左移，
              // 不会压到宿主常驻返回按钮上。
              const SizedBox(width: 46, height: 42),
            if (!compact)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (overlay.showTitle)
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                        ),
                      ),
                    _infoLine(compact: false),
                  ],
                ),
              )
            else
              const Spacer(),
            if (widget.core != null &&
                widget.onCoreSelected != null &&
                widget.coreOptions != null)
              _coreDropdown()
            else if (widget.core != null && widget.onCoreTap != null)
              PlayerCoreBadge(core: widget.core!, onTap: widget.onCoreTap!),
            if (compact && widget.networkSpeed != null && overlay.showSpeed)
              networkSpeedLabel(widget.networkSpeed!),
            if (showClock)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 3,
                  vertical: 10,
                ),
                child: Text(
                  _clockText,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: overlay.fontSize.toDouble(),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            // 内嵌未全屏不画投屏钮（批次六：用户令删）。
            if (widget.onCast != null && !widget.compactChrome)
              _overlayIconButton(
                tooltip: '投屏',
                onPressed: widget.onCast,
                icon: Icons.cast_rounded,
              ),
            // 内嵌未全屏不画方向菜单：它与旁边「旋转与全屏」图标
            // 撞脸、被用户点名为多余的一个；方向三档到全屏顶栏里
            // 照旧可调（批次六）。
            if (widget.onOrientationMode != null && !widget.compactChrome)
              _orientationMenu(),
            if (compact)
              _overlayIconButton(
                tooltip: '旋转与全屏',
                onPressed: widget.onFullscreen,
                icon: Icons.screen_rotation_alt_rounded,
              ),
            // 内嵌未全屏：「更多」从底栏移到顶栏右上角（批次六）。
            if (widget.compactChrome && widget.onSettings != null)
              _overlayIconButton(
                key: const ValueKey('player-settings'),
                tooltip: '更多',
                onPressed: widget.enabled
                    ? () => _panel(widget.onSettings!)
                    : null,
                icon: Icons.more_vert_rounded,
              ),
          ],
    );
  }

  /// T4 信息行：分辨率（WxH）＋实时网速，13sp，标题正下方。
  /// 分辨率取不到（未出画/非 MPV 路径无尺寸）时只显示网速，
  /// 两样都没有时整行不占位。
  Widget _infoLine({required bool compact}) {
    final state = widget.player;
    final resolution =
        state.videoWidth > 0 && state.videoHeight > 0
        ? '${state.videoWidth}x${state.videoHeight}'
        : '';
    final showSpeed = widget.overlaySettings.showSpeed &&
        widget.networkSpeed != null;
    if (resolution.isEmpty && !showSpeed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (resolution.isNotEmpty)
            Text(
              resolution,
              style: const TextStyle(color: Colors.white70, fontSize: 13),
            ),
          if (resolution.isNotEmpty && showSpeed) const SizedBox(width: 10),
          if (showSpeed)
            ValueListenableBuilder<String?>(
              valueListenable: widget.networkSpeed!,
              builder: (_, value, _) => Text(
                value ?? '',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }

  /// T5 内核下拉：胶囊徽章点开浮层，当前核绿色＋✓（对齐参考
  /// 形态），不可用核置灰带原因。内嵌未全屏时去胶囊底板、触控
  /// 再缩一档（批次六）。
  Widget _coreDropdown() {
    final core = widget.core!;
    final compact = widget.compactChrome;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: compact
              ? Colors.transparent
              : Colors.black.withValues(alpha: .36),
          borderRadius: BorderRadius.circular(16),
          border: compact
              ? null
              : Border.all(color: Colors.white.withValues(alpha: .14)),
        ),
        child: PopupMenuButton<PlayerCore>(
          key: const ValueKey('player-core-dropdown'),
          tooltip: '切换播放器内核',
          padding: compact ? EdgeInsets.zero : const EdgeInsets.all(8),
          enabled: widget.enabled,
          onSelected: widget.onCoreSelected,
          itemBuilder: (_) => [
            for (final option in widget.coreOptions!)
              PopupMenuItem<PlayerCore>(
                value: option.core,
                enabled: option.enabled,
                height: 44,
                child: Row(
                  children: [
                    Icon(
                      Icons.play_arrow_rounded,
                      size: 16,
                      color: option.core == core
                          ? const Color(0xFF55B16C)
                          : Colors.white54,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        option.enabled
                            ? option.core.label
                            : '${option.core.label}（${option.disabledNote ?? '不可用'}）',
                        style: TextStyle(
                          fontSize: 14,
                          color: option.core == core
                              ? const Color(0xFF55B16C)
                              : null,
                        ),
                      ),
                    ),
                    if (option.core == core)
                      const Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: Color(0xFF55B16C),
                      ),
                  ],
                ),
              ),
          ],
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 10,
              vertical: compact ? 2 : 4,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.play_arrow_rounded,
                  size: compact ? 12 : 14,
                  color: Colors.white,
                  shadows: compact ? _chromeIconShadows : null,
                ),
                const SizedBox(width: 2),
                Text(
                  core.label,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 11 : 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  size: compact ? 14 : 16,
                  color: Colors.white70,
                  shadows: compact ? _chromeIconShadows : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _orientationMenu() {
    final mode = widget.orientationMode ?? PlaybackOrientationMode.auto;
    final icon = switch (mode) {
      PlaybackOrientationMode.portrait => Icons.stay_primary_portrait_rounded,
      PlaybackOrientationMode.landscape => Icons.stay_primary_landscape_rounded,
      PlaybackOrientationMode.auto => Icons.screen_rotation_alt_rounded,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .36),
          borderRadius: BorderRadius.circular(22),
        ),
        child: PopupMenuButton<PlaybackOrientationMode>(
          tooltip: '方向控制',
          initialValue: mode,
          enabled: widget.enabled,
          onSelected: widget.onOrientationMode,
          itemBuilder: (_) => [
            for (final value in PlaybackOrientationMode.values)
              CheckedPopupMenuItem(
                value: value,
                checked: value == mode,
                child: Text(value.label),
              ),
          ],
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, size: 20, color: Colors.white),
          ),
        ),
      ),
    );
  }

  Widget _overlayIconButton({
    Key? key,
    required String tooltip,
    required VoidCallback? onPressed,
    required IconData icon,
  }) {
    final compact = widget.compactChrome;
    // 内嵌未全屏再缩一档（34→28，图标 20→18）且去掉圆形底板，
    // 图标带阴影直接落在画面上（批次六）；全屏照旧 42 带圆底。
    final size = compact ? 28.0 : 42.0;
    final button = IconButton(
      key: key,
      tooltip: tooltip,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      style: compact
          ? IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            )
          : null,
      padding: EdgeInsets.zero,
      onPressed: onPressed,
      icon: Icon(
        icon,
        size: compact ? 18 : null,
        shadows: compact ? _chromeIconShadows : null,
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 3 : 6),
      child: compact
          ? button
          : DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: .36),
                borderRadius: BorderRadius.circular(size / 2),
              ),
              child: button,
            ),
    );
  }

  Widget _centerPlayButton(bool playing) {
    final compact = widget.compactChrome;
    final icon = Icon(
      playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      // 内嵌去 filledTonal 圆底后图标直接落画面，显式给白＋阴影。
      color: compact ? Colors.white : null,
      shadows: compact ? _chromeIconShadows : null,
    );
    if (compact) {
      return IconButton(
        tooltip: playing ? '暂停播放' : '开始播放',
        iconSize: 30,
        style: IconButton.styleFrom(
          fixedSize: const Size(46, 46),
          minimumSize: const Size(46, 46),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        onPressed: () {
          widget.onTogglePlayback();
          _show();
        },
        icon: icon,
      );
    }
    return IconButton.filledTonal(
      tooltip: playing ? '暂停播放' : '开始播放',
      iconSize: 38,
      // 中央钮不用主题 tonal 底（视频面暗主题下是紫灰），
      // 改半透明黑圆底＋白图标，与主流播放器中央钮一致
      // （2026-11-29 播放器界面改版）。
      style: IconButton.styleFrom(
        backgroundColor: Colors.black.withValues(alpha: .45),
        foregroundColor: Colors.white,
      ),
      onPressed: () {
        widget.onTogglePlayback();
        _show();
      },
      icon: icon,
    );
  }

  Widget _centerPlayback(bool playing, {required bool showSkip}) => Center(
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showSkip) ...[
          IconButton(
            tooltip: '上一集',
            onPressed: widget.onPrevious,
            icon: const Icon(Icons.skip_previous_rounded),
          ),
          const SizedBox(width: 12),
        ],
        _centerPlayButton(playing),
        if (showSkip) ...[
          const SizedBox(width: 12),
          IconButton(
            tooltip: '下一集',
            onPressed: widget.onNext,
            icon: const Icon(Icons.skip_next_rounded),
          ),
        ],
      ],
    ),
  );

  Widget _sideDanmakuControl() {
    if (!widget.showDanmaku) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: EdgeInsets.only(right: widget.swipeEnabled ? 0 : 4),
        child: _danmakuTool(),
      ),
    );
  }

  Widget _bottomControls({
    required BoxConstraints constraints,
    required double volume,
  }) {
    final width = constraints.maxWidth;
    final fullscreen = widget.fullscreen;
    final mobile = widget.swipeEnabled;
    final showEpisodes = !mobile;
    final showSpeedQuality =
        mobile || fullscreen && width >= 720 || !fullscreen && width >= 560;
    final showCompare = fullscreen && width >= 820;
    final showVolume = !widget.swipeEnabled && width >= 360;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (mobile)
            _mobileControlRow(fullscreen: fullscreen)
          else
            _desktopControlRow(
              fullscreen: fullscreen,
              showEpisodes: showEpisodes,
              showSpeedQuality: showSpeedQuality,
              showCompare: showCompare,
              showVolume: showVolume,
              volume: volume,
            ),
          if (widget.overlaySettings.showProgress)
            _ProgressRow(
              player: widget.player,
              enabled: widget.enabled,
              active: _controlsVisible,
              onSeek: widget.onSeek ?? widget.player.seek,
              onDragStart: () {
                _progressDragging = true;
                widget.interactions.cancel();
                _hideTimer?.cancel();
              },
              onDragEnd: () {
                _progressDragging = false;
                _show();
              },
            ),
        ],
      ),
    );
  }

  double _topChromeInset() {
    if (widget.fullscreen) {
      final top = MediaQuery.paddingOf(context).top;
      if (top <= 0) return 16;
      return (top + 16).clamp(40.0, 80.0);
    }
    // 内嵌未全屏：顶栏贴画面最上边，不留悬空间距（批次六）。
    if (widget.compactChrome) {
      return 0;
    }
    if (widget.swipeEnabled) {
      return 10;
    }
    return 0;
  }

  double _bottomChromeInset() {
    if (widget.fullscreen) {
      return (MediaQuery.viewPaddingOf(context).bottom + 24).clamp(64.0, 104.0);
    }
    return 0;
  }

  Widget _toolIcon({
    required Key key,
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    bool selected = false,
  }) => _toolButton(
    key: key,
    tooltip: tooltip,
    onPressed: onPressed,
    selected: selected,
    child: Icon(
      icon,
      size: widget.compactChrome ? 20 : 22,
      shadows: widget.compactChrome ? _chromeIconShadows : null,
    ),
  );

  Widget _toolText({
    required Key key,
    required String tooltip,
    required String label,
    required VoidCallback? onPressed,
    double width = 52,
    double fontSize = 12,
  }) => _toolButton(
    key: key,
    tooltip: tooltip,
    onPressed: onPressed,
    visualWidth: width,
    fontSize: fontSize,
    child: Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
    ),
  );

  Widget _toolButton({
    required Key key,
    required String tooltip,
    required Widget child,
    required VoidCallback? onPressed,
    bool selected = false,
    double visualWidth = 36,
    double fontSize = 12,
  }) {
    final enabled = onPressed != null;
    final compact = widget.compactChrome;
    // 选中态走播放器统一主色（应用蓝）：视频面暗主题的
    // colorScheme.primary 是紫种子，选中态吃它会漏紫
    // （2026-11-29 播放器界面改版）。
    final foreground = selected
        ? kPlayerAccentColor
        : Colors.white.withValues(alpha: enabled ? .92 : .36);
    // 内嵌未全屏去掉胶囊底板与描边（选中态保留主色淡底作状态
    // 提示），图标/文字带阴影直接落在渐变衬底上（批次六）。
    final background = selected
        ? kPlayerAccentColor.withValues(alpha: .20)
        : compact
        ? Colors.transparent
        : Colors.black.withValues(alpha: .22);
    final border = selected
        ? kPlayerAccentColor.withValues(alpha: .62)
        : compact
        ? Colors.transparent
        : Colors.white.withValues(alpha: .08);
    // 内嵌触控再缩一档：小键 48→44 宽、42→36 高（批次六，
    // 画中画键也在此列）。
    final targetWidth = compact
        ? (visualWidth < 40 ? 44.0 : visualWidth + 4)
        : (visualWidth < 40 ? 48.0 : visualWidth + 8);
    final visualHeight = compact ? 30.0 : 36.0;
    final effectiveFontSize = compact && fontSize > 12 ? 12.0 : fontSize;
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox(
            width: targetWidth,
            height: compact ? 36 : 48,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: visualWidth,
                height: visualHeight,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: background,
                  borderRadius: BorderRadius.circular(visualHeight / 2),
                  border: Border.all(color: border),
                ),
                child: IconTheme.merge(
                  data: IconThemeData(
                    color: foreground,
                    size: compact ? 20 : 22,
                  ),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(
                      color: foreground,
                      fontSize: effectiveFontSize,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      shadows: compact ? _chromeIconShadows : null,
                    ),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolGroup(List<Widget> children) =>
      Row(mainAxisSize: MainAxisSize.min, children: children);

  Widget _clusteredToolRow(List<Widget> tools) {
    if (tools.isEmpty) return const SizedBox.shrink();
    if (tools.length <= 5) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [_toolGroup(tools)],
      );
    }
    final leftCount = tools.length ~/ 2;
    return Row(
      children: [
        _toolGroup(tools.take(leftCount).toList()),
        const Spacer(),
        _toolGroup(tools.skip(leftCount).toList()),
      ],
    );
  }

  Widget _danmakuTool() => _toolButton(
    key: const ValueKey('player-danmaku-toggle'),
    tooltip: widget.danmakuStatus.isEmpty
        ? (widget.danmakuEnabled ? '关闭弹幕' : '打开弹幕')
        : widget.danmakuStatus,
    visualWidth: 36,
    selected: widget.danmakuEnabled,
    onPressed: widget.enabled
        ? () => _panel(widget.onRetryDanmaku ?? widget.onDanmaku!)
        : null,
    child: widget.onRetryDanmaku != null
        ? const Icon(Icons.refresh_rounded, size: 21)
        : Text(
            '弹',
            style: TextStyle(
              fontSize: 12,
              height: 1,
              fontWeight: FontWeight.w800,
              color: widget.danmakuEnabled
                  ? kPlayerAccentColor
                  : Colors.white.withValues(alpha: .86),
            ),
          ),
  );

  Widget? _routeTool() {
    if (widget.onRoute == null || widget.routeCount <= 1) return null;
    return _toolText(
      key: const ValueKey('player-route'),
      tooltip: '播放线路',
      label: widget.routeLabel,
      onPressed: widget.enabled ? widget.onRoute : null,
      width: 64,
    );
  }

  Widget _desktopControlRow({
    required bool fullscreen,
    required bool showEpisodes,
    required bool showSpeedQuality,
    required bool showCompare,
    required bool showVolume,
    required double volume,
  }) {
    final routeTool = _routeTool();
    final tools = [
      if (showSpeedQuality) ...[
        _toolText(
          key: const ValueKey('player-speed'),
          tooltip: '倍速',
          label: '${widget.speed}x',
          onPressed: widget.enabled ? () => _panel(widget.onSpeed) : null,
          width: 50,
          fontSize: 13,
        ),
        _toolText(
          key: const ValueKey('player-quality'),
          tooltip: '清晰度',
          label: widget.qualityLabel,
          onPressed: widget.enabled ? () => _panel(widget.onQuality) : null,
          width: 52,
        ),
        if (routeTool != null) routeTool,
      ],
      if (showEpisodes)
        _toolIcon(
          key: const ValueKey('player-episodes'),
          tooltip: '选集',
          icon: Icons.grid_view_rounded,
          onPressed: widget.enabled ? () => _panel(widget.onEpisodes) : null,
        ),
      // 内嵌未全屏时「更多」在顶栏右上角，底栏不再重复（批次六）。
      if (widget.onSettings != null && !widget.compactChrome)
        _toolIcon(
          key: const ValueKey('player-settings'),
          tooltip: '更多',
          icon: Icons.more_vert_rounded,
          onPressed: widget.enabled ? () => _panel(widget.onSettings!) : null,
        ),
      if (showCompare) _enhancementCompareButton(),
      if (showVolume)
        _toolIcon(
          key: const ValueKey('player-volume'),
          tooltip: '音量',
          icon: volume == 0
              ? Icons.volume_off_rounded
              : Icons.volume_up_rounded,
          onPressed: widget.enabled
              ? () => _panel(() => _openVolume(volume))
              : null,
        ),
      if (widget.onPictureInPicture != null)
        _toolIcon(
          key: const ValueKey('player-picture-in-picture'),
          tooltip: '画中画',
          icon: Icons.picture_in_picture_alt_rounded,
          onPressed: widget.enabled
              ? () => _panel(widget.onPictureInPicture!)
              : null,
        ),
      if (widget.onPageFullscreen != null)
        _toolIcon(
          key: const ValueKey('player-page-fullscreen'),
          tooltip: widget.pageFullscreen ? '退出页面全屏' : '页面全屏',
          icon: widget.pageFullscreen
              ? Icons.fit_screen_rounded
              : Icons.fit_screen_outlined,
          onPressed: widget.onPageFullscreen,
        ),
      _toolIcon(
        key: const ValueKey('player-fullscreen'),
        tooltip: widget.windowFullscreen ? '退出窗口全屏' : '窗口全屏',
        icon: widget.windowFullscreen
            ? Icons.fullscreen_exit_rounded
            : Icons.fullscreen_rounded,
        onPressed: widget.onFullscreen,
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
      child: _clusteredToolRow(tools),
    );
  }

  Widget _mobileControlRow({required bool fullscreen}) {
    final routeTool = _routeTool();
    final tools = [
      _toolText(
        key: const ValueKey('player-speed'),
        tooltip: '倍速',
        label: '${widget.speed}x',
        onPressed: widget.enabled ? () => _panel(widget.onSpeed) : null,
        width: 50,
        fontSize: 13,
      ),
      _toolText(
        key: const ValueKey('player-quality'),
        tooltip: '清晰度',
        label: widget.qualityLabel,
        onPressed: widget.enabled ? () => _panel(widget.onQuality) : null,
        width: 52,
      ),
      if (routeTool != null) routeTool,
      // 内嵌未全屏时「更多」在顶栏右上角，底栏不再重复（批次六）。
      if (widget.onSettings != null && !widget.compactChrome)
        _toolIcon(
          key: const ValueKey('player-settings'),
          tooltip: '更多',
          icon: Icons.more_vert_rounded,
          onPressed: widget.enabled ? () => _panel(widget.onSettings!) : null,
        ),
      if (fullscreen)
        _toolIcon(
          key: const ValueKey('player-episodes'),
          tooltip: '选集',
          icon: Icons.grid_view_rounded,
          onPressed: widget.enabled ? () => _panel(widget.onEpisodes) : null,
        ),
      if (widget.onPictureInPicture != null)
        _toolIcon(
          key: const ValueKey('player-picture-in-picture'),
          tooltip: '画中画',
          icon: Icons.picture_in_picture_alt_rounded,
          onPressed: widget.enabled
              ? () => _panel(widget.onPictureInPicture!)
              : null,
        ),
      _toolIcon(
        key: const ValueKey('player-fullscreen'),
        tooltip: fullscreen ? '退出全屏' : '全屏',
        icon: fullscreen
            ? Icons.fullscreen_exit_rounded
            : Icons.fullscreen_rounded,
        onPressed: widget.onFullscreen,
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 0),
      child: _clusteredToolRow(tools),
    );
  }

  Future<void> _openVolume(double initialVolume) async {
    var volume = initialVolume.clamp(0.0, 100.0);
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 140),
      pageBuilder: (dialogContext, animation, secondaryAnimation) =>
          StatefulBuilder(
            builder: (context, setState) => SafeArea(
              child: Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: EdgeInsets.only(
                    right: widget.swipeEnabled ? 12 : 20,
                    bottom: widget.fullscreen ? 88 : 74,
                  ),
                  child: Material(
                    color: Colors.black.withValues(alpha: .88),
                    borderRadius: BorderRadius.circular(18),
                    child: SizedBox(
                      width: 62,
                      height: 192,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            tooltip: volume == 0 ? '恢复音量' : '静音',
                            constraints: const BoxConstraints.tightFor(
                              width: 44,
                              height: 40,
                            ),
                            padding: EdgeInsets.zero,
                            onPressed: () {
                              final next = volume == 0 ? 100.0 : 0.0;
                              setState(() => volume = next);
                              unawaited(widget.player.setVolume(next));
                            },
                            icon: Icon(
                              volume == 0
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              size: 22,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(
                            width: 44,
                            height: 112,
                            child: RotatedBox(
                              quarterTurns: -1,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  activeTrackColor: kPlayerAccentColor,
                                  thumbColor: kPlayerAccentColor,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 6,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 14,
                                  ),
                                ),
                                child: Slider(
                                  value: volume,
                                  max: 100,
                                  divisions: 20,
                                  onChanged: (value) {
                                    setState(() => volume = value);
                                    unawaited(widget.player.setVolume(value));
                                  },
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            height: 28,
                            child: Center(
                              child: Text(
                                '${volume.round()}%',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      transitionBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position:
                  Tween<Offset>(
                    begin: const Offset(.04, .08),
                    end: Offset.zero,
                  ).animate(
                    CurvedAnimation(parent: animation, curve: Curves.easeOut),
                  ),
              child: child,
            ),
          ),
    );
  }

  Widget _enhancementCompareButton() {
    final enhancement = widget.enhancement;
    if (enhancement == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: enhancement,
      builder: (_, _) {
        if (!enhancement.canCompare) return const SizedBox.shrink();
        return _toolIcon(
          key: const ValueKey('player-enhancement-compare'),
          tooltip: enhancement.comparing ? '原画对比中，点击恢复增强' : '原画对比',
          icon: Icons.compare_rounded,
          onPressed: widget.enabled
              ? () {
                  widget.interactions.cancel();
                  unawaited(enhancement.toggleCompare());
                  _show();
                }
              : null,
          selected: enhancement.comparing,
        );
      },
    );
  }

  Widget _gestureFeedback() => AnimatedBuilder(
    animation: widget.interactions,
    builder: (context, _) {
      final feedback = widget.interactions.feedback;
      if (feedback.isEmpty) return const SizedBox.shrink();
      return IgnorePointer(
        child: Align(
          alignment: const Alignment(0, -.5),
          child: Container(
            margin: const EdgeInsets.all(16),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.black87,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              feedback,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                height: 1.2,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _boostBadge() => AnimatedBuilder(
    animation: widget.interactions,
    builder: (context, _) {
      final boosting = widget.interactions.boosting && widget.enabled;
      return IgnorePointer(
        child: AnimatedOpacity(
          key: const ValueKey('player-boost-badge'),
          opacity: boosting ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: EdgeInsets.only(top: _topChromeInset() + 6, right: 12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .34),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.fast_forward_rounded,
                        size: 14,
                        color: Colors.white70,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '${widget.interactions.currentBoostRate.toStringAsFixed(1)}x',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          height: 1,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _ProgressRow extends StatefulWidget {
  const _ProgressRow({
    required this.player,
    required this.enabled,
    required this.active,
    required this.onSeek,
    required this.onDragStart,
    required this.onDragEnd,
  });

  final PlayerStateFeed player;
  final bool enabled;
  final bool active;
  final Future<void> Function(Duration) onSeek;
  final VoidCallback onDragStart;
  final VoidCallback onDragEnd;

  @override
  State<_ProgressRow> createState() => _ProgressRowState();
}

class _ProgressRowState extends State<_ProgressRow> {
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _refreshTimer;
  double? _seekValue;

  /// 拖动落点保持：松手 seek 后引擎进度追上来之前，显示继续
  /// 停在落点，不被旧进度拽回（见 native_pane_chrome 的
  /// progressDisplayValue 说明）。
  double? _settledValue;
  DateTime? _settledAt;

  @override
  void initState() {
    super.initState();
    for (final stream in [
      widget.player.positionStream,
      widget.player.durationStream,
      widget.player.bufferStream,
    ]) {
      _subscriptions.add(stream.listen((_) => _scheduleRefresh()));
    }
    _scheduleRefresh();
  }

  @override
  void didUpdateWidget(_ProgressRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled) {
      _seekValue = null;
      _settledValue = null;
      _settledAt = null;
    }
    if (widget.active && !oldWidget.active) _scheduleRefresh();
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  void _scheduleRefresh() {
    if (!mounted || !widget.active || _refreshTimer != null) return;
    _refreshTimer = Timer(const Duration(milliseconds: 250), () {
      _refreshTimer = null;
      if (mounted && widget.active) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.player;
    final duration = state.duration.inMilliseconds / 1000;
    final position = state.position.inMilliseconds / 1000;
    final shownPosition = progressDisplayValue(
      live: position,
      dragValue: _seekValue,
      settledValue: _settledValue,
      settledAt: _settledAt,
      now: DateTime.now(),
    );
    final buffered = state.buffer.inMilliseconds / 1000;
    // 时间单行「已播 / 总时长」13sp 置于进度条左侧（2026-11-28
    // 用户实报：旧版上下两行叠显被点名，合并成一行）。
    final timeStyle = TextStyle(
      fontSize: 13,
      height: 1.25,
      color: Colors.white.withValues(alpha: .82),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
      child: SizedBox(
        height: 36,
        child: Row(
          children: [
            Text(
              '${formatPosition(shownPosition)} / '
              '${formatPosition(duration)}',
              style: timeStyle,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  // 已播段与滑块走播放器统一主色（应用蓝），
                  // 不再吃视频面暗主题的紫种子；缓冲段保留
                  // 白色半透明（主流播放器通例）。滑块
                  // 7.5→6.5 与细轨搭配（2026-11-29 改版）。
                  trackHeight: 2.5,
                  activeTrackColor: kPlayerAccentColor,
                  inactiveTrackColor: Colors.white.withValues(alpha: .24),
                  secondaryActiveTrackColor: Colors.white38,
                  thumbColor: kPlayerAccentColor,
                  overlayColor: kPlayerAccentColor.withValues(alpha: .18),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6.5,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                ),
                child: Slider(
                  key: const ValueKey('player-progress'),
                  value: shownPosition.clamp(
                    0,
                    duration > 0 ? duration : 1,
                  ),
                  max: duration > 0 ? duration : 1,
                  secondaryTrackValue: buffered.clamp(
                    0,
                    duration > 0 ? duration : 1,
                  ),
                  semanticFormatterCallback: formatPosition,
                  onChangeStart: widget.enabled && duration > 0
                      ? (_) {
                          setState(() {
                            _settledValue = null;
                            _settledAt = null;
                          });
                          widget.onDragStart();
                        }
                      : null,
                  onChanged: !widget.enabled || duration <= 0
                      ? null
                      : (value) {
                          setState(() => _seekValue = value);
                        },
                  onChangeEnd: (value) {
                    if (widget.enabled && duration > 0) {
                      widget.onSeek(
                        Duration(milliseconds: (value * 1000).round()),
                      );
                      setState(() {
                        _settledValue = value;
                        _settledAt = DateTime.now();
                        _seekValue = null;
                      });
                    } else {
                      setState(() => _seekValue = null);
                    }
                    widget.onDragEnd();
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
