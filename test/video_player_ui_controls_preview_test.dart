// 视频播放器界面改版预览（MPV 控件层 PlayerControls）：只做
// 测试内截图，不改业务代码。内嵌紧凑态 400x225（与批次六
// 同境）与全屏态 800x450 各一张；主题用真实视频面主题
// AppTheme.dark（紫种子——改版前滑块吃紫、改版后应走应用蓝）。
// 一测一张：调过 toImage 的测试收尾会挂起，跑单测、超时杀掉
// 只取 PNG。阶段由 --dart-define=PREVIEW_STAGE=before/after 决定。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:moyi/app_theme.dart';
import 'package:moyi/playback_preferences.dart';
import 'package:moyi/player_controls.dart';
import 'package:moyi/player_core.dart';
import 'package:moyi/player_interactions.dart';

import 'player_fixtures.dart';

const _previewDir =
    '/home/hatch/workspace/huoyi_new/video_player_ui_20261129/previews';
const _stage = String.fromEnvironment('PREVIEW_STAGE', defaultValue: 'before');

Widget _fakeFrame() {
  return Stack(
    fit: StackFit.expand,
    children: [
      Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0xFF3A3230), Color(0xFF8A7A68), Color(0xFFC9BBA6)],
          ),
        ),
      ),
      Positioned(
        left: 60,
        top: 0,
        bottom: 0,
        width: 46,
        child: Container(color: const Color(0xFF241F1E)),
      ),
      Positioned(
        right: 90,
        top: 26,
        width: 120,
        height: 150,
        child: Container(color: const Color(0x55F5EFE2)),
      ),
    ],
  );
}

Future<void> _capture(
  WidgetTester tester, {
  required String name,
  required Size viewSize,
  required bool fullscreen,
}) async {
  tester.view.physicalSize = viewSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final platform = ScriptedPlayer();
  final player = Player(platformPlayer: platform);
  await platform.open(
    Media(
      'https://media.test/working.mp4',
      start: const Duration(seconds: 18),
    ),
  );
  platform.state = platform.state.copyWith(
    buffer: const Duration(seconds: 70),
  );
  final interactions = PlayerInteractions(
    player: player,
    available: () => true,
    baseSpeed: () => 1.0,
    swipeSeek: () => 60,
    onTogglePlayback: () {},
    onFullscreen: () {},
    onEpisode: (_) => '',
  );
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark.copyWith(
          textTheme: AppTheme.dark.textTheme.apply(fontFamily: 'PreviewCJK'),
        ),
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              _fakeFrame(),
              PlayerControls(
                player: MediaKitPlayerStateFeed(player),
                interactions: interactions,
                enabled: true,
                fullscreen: fullscreen,
                showOnPlaybackReady: true,
                onFullscreen: () {},
                onBack: () {},
                onPrevious: () {},
                onNext: () {},
                title: '测试剧 · 第 1 集',
                onTogglePlayback: () {},
                onEpisodes: () async {},
                onSpeed: () async {},
                onQuality: () async {},
                speed: 1,
                qualityLabel: '自动',
                onFocusSurface: () {},
                swipeEnabled: true,
                compactChrome: !fullscreen,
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
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 400));
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 2.0);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  final bytes = data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  Directory(_previewDir).createSync(recursive: true);
  File('$_previewDir/$name.png').writeAsBytesSync(bytes);
}

void main() {
  setUpAll(() async {
    try {
      final bytes = File(
        '/home/hatch/workspace/huoyi_new/cjk_subset.ttf',
      ).readAsBytesSync();
      final loader = FontLoader('PreviewCJK')
        ..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    } catch (_) {}
  });

  testWidgets('controls embedded', (tester) async {
    await _capture(
      tester,
      name: 'controls_embedded_$_stage',
      viewSize: const Size(400, 225),
      fullscreen: false,
    );
  });

  testWidgets('controls fullscreen', (tester) async {
    await _capture(
      tester,
      name: 'controls_fullscreen_$_stage',
      viewSize: const Size(800, 450),
      fullscreen: true,
    );
  });
}
