import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/ijk_video_pane.dart';
import 'package:moyi/player_controls.dart';
import 'package:moyi/player_interactions.dart';
import 'package:moyi/tvbox_video_pane.dart';

import 'player_fixtures.dart';

/// 统一状态源（2026-11-30 EXO 界面与 MPV 一致令的落点）：
/// 同一套 PlayerControls 靠 PlayerStateFeed 读状态，MPV 走
/// media_kit 适配、EXO/IJK 走句柄广播流。本组钉：
/// - 句柄 update* → feed 快照/流同步（进度/缓冲/尺寸/播停）；
/// - EXO feed 驱动 PlayerControls 时进度走字、4 秒无操作
///   自动隐藏（全屏进度条不隐藏的修法落点）、点屏再现。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('TvboxPlayerStateFeed 透传句柄快照与广播流', () async {
    final handle = TvboxPlaybackHandle();
    final feed = TvboxPlayerStateFeed(handle);
    expect(feed.playing, isFalse);
    expect(feed.position, Duration.zero);

    final positions = <Duration>[];
    final sub = feed.positionStream.listen(positions.add);
    handle.updatePosition(const Duration(seconds: 42));
    handle.updateDuration(const Duration(minutes: 10));
    handle.updatePlaying(true);
    handle.updateBuffering(true);
    handle.updateBuffered(const Duration(minutes: 3));
    handle.updateVideoSize(1920, 1080);
    await Future<void>.delayed(Duration.zero);

    expect(feed.position, const Duration(seconds: 42));
    expect(feed.duration, const Duration(minutes: 10));
    expect(feed.playing, isTrue);
    expect(feed.buffering, isTrue);
    expect(feed.buffer, const Duration(minutes: 3));
    expect(feed.videoWidth, 1920);
    expect(feed.videoHeight, 1080);
    expect(positions, [const Duration(seconds: 42)]);
    // 同值重复 update 不重复广播（防控件层无谓重建）。
    handle.updatePosition(const Duration(seconds: 42));
    await Future<void>.delayed(Duration.zero);
    expect(positions.length, 1);
    await sub.cancel();
  });

  test('IjkPlayerStateFeed 缓冲回落进度、尺寸透传', () {
    final handle = IjkPlaybackHandle();
    final feed = IjkPlayerStateFeed(handle);
    handle.updatePosition(const Duration(seconds: 7));
    handle.updateVideoSize(1280, 720);
    expect(feed.buffer, const Duration(seconds: 7));
    expect(feed.videoWidth, 1280);
    expect(feed.videoHeight, 720);
  });

  testWidgets('EXO feed 驱动统一控件层：4 秒自动隐藏、点屏再现', (
    tester,
  ) async {
    final handle = TvboxPlaybackHandle();
    handle.updatePlaying(true);
    handle.updateDuration(const Duration(minutes: 10));
    handle.updatePosition(const Duration(seconds: 30));
    final platform = ScriptedPlayer();
    final player = Player(platformPlayer: platform);
    final interactions = PlayerInteractions(
      player: player,
      available: () => true,
      baseSpeed: () => 1.0,
      swipeSeek: () => 60,
      onTogglePlayback: () {},
      onFullscreen: () {},
      onEpisode: (_) => '',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 450,
            child: PlayerControls(
              player: TvboxPlayerStateFeed(handle),
              interactions: interactions,
              enabled: true,
              fullscreen: true,
              showOnPlaybackReady: true,
              onFullscreen: () {},
              onBack: () {},
              onPrevious: null,
              onNext: null,
              title: 'EXO 对齐测试',
              onTogglePlayback: () {},
              onEpisodes: () async {},
              onSpeed: () async {},
              onQuality: () async {},
              speed: 1,
              qualityLabel: '自动',
              onFocusSurface: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    double controlsOpacity() => tester
        .widget<AnimatedOpacity>(
          find
              .descendant(
                of: find.byType(PlayerControls),
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        )
        .opacity;

    // 在播且刚显示：控件层可见。
    expect(controlsOpacity(), 1);
    // 4 秒无操作（加动画时长余量）：自动隐藏——与 MPV 同口径。
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 300));
    expect(controlsOpacity(), 0);
    // 点屏再现。
    await tester.tap(find.byKey(const ValueKey('player-gesture-surface')));
    await tester.pump();
    expect(controlsOpacity(), 1);
    // 暂停时不自动隐藏（与 MPV 同口径：暂停态常驻）。
    handle.updatePlaying(false);
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(controlsOpacity(), 1);
  });
}
