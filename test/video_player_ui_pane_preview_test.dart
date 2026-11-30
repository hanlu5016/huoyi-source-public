// 视频播放器界面改版预览（原生面板控制条＋内核角标）：只做
// 测试内截图，不改业务代码。场景与用户 2026-11-29 真机截图
// 对齐：内嵌态（米色详情页上 400x225 播放面、EXO 角标右上、
// 底部控制条）与全屏态（800x450 满幅）。
// 一测一张：调过 toImage 的测试收尾会挂起，跑单测、超时杀掉
// 只取 PNG。阶段由 --dart-define=PREVIEW_STAGE=before/after 决定
// 文件名后缀。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/native_pane_chrome.dart';
import 'package:moyi/player_core.dart';

const _previewDir =
    '/home/hatch/workspace/huoyi_new/video_player_ui_20261129/previews';
const _stage = String.fromEnvironment('PREVIEW_STAGE', defaultValue: 'before');

/// 假视频画面：暖色调渐变＋几块明暗矩形，模拟一帧实拍画面，
/// 让控件的衬底/阴影/配色问题能看出来。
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

Widget _paneScene({required bool fullscreen}) {
  final bar = NativePaneControlBar(
    position: const Duration(seconds: 18),
    duration: const Duration(hours: 1, minutes: 42, seconds: 45),
    playing: true,
    speed: 1.0,
    onBack: () {},
    onFullscreen: () {},
    isFullscreen: fullscreen,
    backKey: const ValueKey('tvbox-back'),
    fullscreenKey: const ValueKey('tvbox-fullscreen'),
    onPlayPause: () {},
    onSeek: (_) {},
    onSpeedSelected: (_) {},
  );
  final pane = Stack(
    fit: StackFit.expand,
    children: [
      _fakeFrame(),
      Positioned(
        top: 8,
        right: 8,
        child: PlayerCoreBadge(core: PlayerCore.exo, onTap: () {}),
      ),
      Positioned(bottom: 0, left: 0, right: 0, child: bar),
    ],
  );
  if (fullscreen) return pane;
  // 内嵌态：播放面躺在米色详情页上（与用户截图同境）。
  return ColoredBox(
    color: const Color(0xFFF1EAD8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 225, child: pane),
        const Expanded(child: SizedBox()),
      ],
    ),
  );
}

Future<void> _capture(
  WidgetTester tester, {
  required String name,
  required Size viewSize,
  required Widget home,
}) async {
  tester.view.physicalSize = viewSize;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        // 等值复刻真实视频面主题 AppTheme.dark 的关键项
        // （暗色＋紫种子 primary 0xFFB14BFF）：改版前裸 Slider
        // 吃的正是这个紫；不引 app_theme 是为了让预览编译
        // 足迹小、配额紧时也能跑。
        theme: ThemeData(
          brightness: Brightness.dark,
          colorScheme: const ColorScheme.dark(
            primary: Color(0xFFB14BFF),
            surface: Color(0xFF150C26),
          ),
          fontFamily: 'PreviewCJK',
        ),
        home: Scaffold(body: home),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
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

  testWidgets('pane embedded', (tester) async {
    await _capture(
      tester,
      name: 'pane_embedded_$_stage',
      viewSize: const Size(400, 300),
      home: _paneScene(fullscreen: false),
    );
  });

  testWidgets('pane fullscreen', (tester) async {
    await _capture(
      tester,
      name: 'pane_fullscreen_$_stage',
      viewSize: const Size(800, 450),
      home: _paneScene(fullscreen: true),
    );
  });
}
