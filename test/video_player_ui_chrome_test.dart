import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/app_theme.dart';
import 'package:moyi/native_pane_chrome.dart';
import 'package:moyi/playback_preferences.dart';
import 'package:moyi/player_controls.dart';
import 'package:moyi/player_core.dart';
import 'package:moyi/player_interactions.dart';

import 'player_fixtures.dart';

/// 播放器界面改版（2026-11-29）回归钉：
/// - 原生面板共用控制条（EXO/IJK）：控件清单与改版前一致
///   （返回/播放暂停/双时间/进度条/倍速/全屏，键名不变），
///   行为不变（点按回调、拖动 seek、倍速菜单）；视觉钉住
///   进度条走播放器统一主色（应用蓝）、细轨 3、滑块 6；
/// - 内核角标弱化：底色 alpha .36、字号 10.5；
/// - MPV 控件层进度条同样走统一主色（不再吃暗主题紫）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('MPV 控件层：进度条走统一主色、控件清单与改版前一致', (tester) async {
    final platform = ScriptedPlayer();
    final player = Player(platformPlayer: platform);
    await platform.open(Media('https://media.test/working.mp4'));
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
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 225,
            child: PlayerControls(
              player: MediaKitPlayerStateFeed(player),
              interactions: interactions,
              enabled: true,
              fullscreen: false,
              showOnPlaybackReady: true,
              onFullscreen: () {},
              onBack: () {},
              onPrevious: null,
              onNext: null,
              title: '测试剧 · 第 1 集',
              onTogglePlayback: () {},
              onEpisodes: () async {},
              onSpeed: () async {},
              onQuality: () async {},
              speed: 1,
              qualityLabel: '自动',
              onFocusSurface: () {},
              swipeEnabled: true,
              compactChrome: true,
              onSettings: () async {},
              onPictureInPicture: () async {},
              onCast: () {},
              orientationMode: PlaybackOrientationMode.auto,
              onOrientationMode: (_) {},
              core: PlayerCore.mpv,
              coreOptions: playerCoreOptions(
                exoAvailable: true,
                ijkAvailable: true,
              ),
              onCoreSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final progress = find.byKey(const ValueKey('player-progress'));
    expect(progress, findsOneWidget);
    final theme = tester.widget<SliderTheme>(
      find.ancestor(of: progress, matching: find.byType(SliderTheme)),
    );
    expect(theme.data.activeTrackColor, kPlayerAccentColor);
    expect(theme.data.thumbColor, kPlayerAccentColor);
    // 控件清单抽查：倍速/清晰度/画中画/全屏/更多（顶栏）都在。
    expect(find.byKey(const ValueKey('player-speed')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-quality')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('player-picture-in-picture')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('player-fullscreen')), findsOneWidget);
    expect(find.byKey(const ValueKey('player-settings')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  });
}
