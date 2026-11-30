import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/playback_preferences.dart';
import 'package:moyi/player_controls.dart';
import 'package:moyi/player_core.dart';
import 'package:moyi/player_interactions.dart';

import 'player_fixtures.dart';

/// 批次六（2026-11-28 用户对着 20261128+1 内嵌截图逐项下令）
/// 控件级回归钉，只测内嵌紧凑形态（compactChrome）与常规形态
/// 的对照：
/// - 内嵌：投屏删除、旋转图标只剩一个（方向菜单不画）、「更多」
///   在顶栏右上角、画中画入口在且触控缩到 44x36、顶栏返回缩到
///   28、顶栏与底栏一律去圆形/胶囊底板、内核胶囊触控变矮；
/// - 常规（全屏/单机页）：以上全部照旧——投屏在、方向菜单在、
///   「更多」在底栏、返回 42 带圆底、画中画触控 48x48。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> mountControls(
    WidgetTester tester, {
    required bool compactChrome,
  }) async {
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
        theme: ThemeData.dark(),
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
              compactChrome: compactChrome,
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
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  testWidgets('内嵌紧凑：投屏删、旋转单个、更多在顶栏、画中画缩小、去底板', (
    tester,
  ) async {
    await mountControls(tester, compactChrome: true);

    // 投屏整个删掉。
    expect(find.byTooltip('投屏'), findsNothing);
    // 方向菜单不画，旋转图标只剩「旋转与全屏」一个。
    expect(find.byTooltip('方向控制'), findsNothing);
    expect(find.byIcon(Icons.screen_rotation_alt_rounded), findsOneWidget);
    expect(find.byTooltip('旋转与全屏'), findsOneWidget);
    // 「更多」在顶栏（400x225 画布上中心纵坐标贴顶）。
    final settings = find.byKey(const ValueKey('player-settings'));
    expect(settings, findsOneWidget);
    expect(tester.getCenter(settings).dy, lessThan(60));
    // 画中画入口在，触控缩到 44x36。
    final pip = find.byKey(const ValueKey('player-picture-in-picture'));
    expect(pip, findsOneWidget);
    expect(tester.getSize(pip), const Size(44, 36));
    // 顶栏返回缩到 28。
    expect(tester.getSize(find.byTooltip('返回')), const Size(28, 28));
    // 去底板：返回钮的祖先 DecoratedBox 不许再有实色底（只剩
    // 控制层整体的渐变衬底，它的 color 为 null）。
    final backAncestors = find.ancestor(
      of: find.byTooltip('返回'),
      matching: find.byType(DecoratedBox),
    );
    for (final element in backAncestors.evaluate()) {
      final decoration = (element.widget as DecoratedBox).decoration;
      if (decoration is BoxDecoration) {
        expect(
          decoration.color,
          isNull,
          reason: '内嵌顶栏按钮不许再有实色圆底：$decoration',
        );
      }
    }
    // 底栏工具键去胶囊底：倍速键的视觉容器底色透明。
    final speedVisual = tester.widget<AnimatedContainer>(
      find.descendant(
        of: find.byKey(const ValueKey('player-speed')),
        matching: find.byType(AnimatedContainer),
      ),
    );
    expect(
      (speedVisual.decoration as BoxDecoration).color,
      Colors.transparent,
    );
    await unmount(tester);
  });

  testWidgets('常规形态：投屏/方向菜单/底栏更多/圆底全部照旧', (tester) async {
    await mountControls(tester, compactChrome: false);

    expect(find.byTooltip('投屏'), findsOneWidget);
    expect(find.byTooltip('方向控制'), findsOneWidget);
    // 方向菜单（自动档图标）＋「旋转与全屏」两个旋转图标都在。
    expect(find.byIcon(Icons.screen_rotation_alt_rounded), findsNWidgets(2));
    // 「更多」仍在底栏行。
    final settings = find.byKey(const ValueKey('player-settings'));
    expect(settings, findsOneWidget);
    expect(tester.getCenter(settings).dy, greaterThan(140));
    // 画中画触控仍是 48x48。
    expect(
      tester.getSize(find.byKey(const ValueKey('player-picture-in-picture'))),
      const Size(48, 48),
    );
    // 顶栏返回仍是 42。
    expect(tester.getSize(find.byTooltip('返回')), const Size(42, 42));
    await unmount(tester);
  });

  testWidgets('内核切换触控：内嵌比常规矮一档', (tester) async {
    await mountControls(tester, compactChrome: true);
    final compactHeight = tester
        .getSize(find.byKey(const ValueKey('player-core-dropdown')))
        .height;
    await unmount(tester);
    await mountControls(tester, compactChrome: false);
    final regularHeight = tester
        .getSize(find.byKey(const ValueKey('player-core-dropdown')))
        .height;
    expect(compactHeight, lessThan(regularHeight));
    await unmount(tester);
  });
}
