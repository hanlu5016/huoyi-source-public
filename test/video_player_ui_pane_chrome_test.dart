import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/native_pane_chrome.dart';
import 'package:moyi/player_core.dart';

/// 播放器界面改版（2026-11-29）回归钉：
/// - 原生面板共用控制条（EXO/IJK）：控件清单与改版前一致
///   （返回/播放暂停/双时间/进度条/倍速/全屏，键名不变），
///   行为不变（点按回调、拖动 seek、倍速菜单）；视觉钉住
///   进度条走播放器统一主色（应用蓝）、细轨 3、滑块 6；
/// - 内核角标弱化：底色 alpha .36、字号 10.5；
/// - MPV 控件层进度条同样走统一主色（不再吃暗主题紫）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Widget barHost({required List<String> log, bool fullscreen = false}) {
    return MaterialApp(
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: const ColorScheme.dark(primary: Color(0xFFB14BFF)),
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: NativePaneControlBar(
            position: const Duration(seconds: 18),
            duration: const Duration(hours: 1, minutes: 42, seconds: 45),
            playing: true,
            speed: 1.0,
            onBack: () => log.add('back'),
            onFullscreen: () => log.add('fullscreen'),
            isFullscreen: fullscreen,
            backKey: const ValueKey('tvbox-back'),
            fullscreenKey: const ValueKey('tvbox-fullscreen'),
            onPlayPause: () => log.add('playpause'),
            onDragStateChanged: (d) => log.add('drag:$d'),
            onSeek: (t) => log.add('seek:${t.inSeconds}'),
            onSeekSettled: (t) => log.add('settled:${t.inSeconds}'),
            onSpeedSelected: (s) => log.add('speed:$s'),
          ),
        ),
      ),
    );
  }

  testWidgets('原生面板控制条：控件清单齐、时间格式对、配色走应用蓝', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(barHost(log: log));

    expect(find.byKey(const ValueKey('tvbox-back')), findsOneWidget);
    expect(find.byKey(const ValueKey('tvbox-fullscreen')), findsOneWidget);
    expect(find.byTooltip('返回'), findsOneWidget);
    expect(find.byTooltip('全屏'), findsOneWidget);
    expect(find.byTooltip('暂停'), findsOneWidget);
    expect(find.byTooltip('倍速'), findsOneWidget);
    expect(find.text('00:18'), findsOneWidget);
    expect(find.text('01:42:45'), findsOneWidget);
    expect(find.text('1.0x'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    final theme = tester.widget<SliderTheme>(
      find.ancestor(
        of: find.byType(Slider),
        matching: find.byType(SliderTheme),
      ),
    );
    expect(theme.data.activeTrackColor, kPlayerAccentColor);
    expect(theme.data.thumbColor, kPlayerAccentColor);
    expect(theme.data.trackHeight, 3);
  });

  testWidgets('原生面板控制条：点按与倍速菜单行为不变', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(barHost(log: log));

    await tester.tap(find.byKey(const ValueKey('tvbox-back')));
    await tester.tap(find.byTooltip('暂停'));
    await tester.tap(find.byKey(const ValueKey('tvbox-fullscreen')));
    expect(log, containsAll(['back', 'playpause', 'fullscreen']));

    await tester.tap(find.text('1.0x'));
    await tester.pumpAndSettle();
    expect(find.text('2.0x'), findsOneWidget);
    await tester.tap(find.text('2.0x'));
    await tester.pumpAndSettle();
    expect(log, contains('speed:2.0'));
  });

  testWidgets('原生面板控制条：拖动进度条 seek 到落点并报拖动态', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(barHost(log: log));

    final sliderRect = tester.getRect(find.byType(Slider));
    final gesture = await tester.startGesture(
      Offset(sliderRect.left + sliderRect.width * 0.18, sliderRect.center.dy),
    );
    await tester.pump();
    await gesture.moveTo(
      Offset(sliderRect.left + sliderRect.width * 0.5, sliderRect.center.dy),
    );
    await tester.pump();
    await gesture.up();
    await tester.pump();

    expect(log.first, 'drag:true');
    expect(log, contains('drag:false'));
    final seek = log.firstWhere((e) => e.startsWith('seek:'));
    final seconds = int.parse(seek.split(':')[1]);
    // 总长 6165 秒，拖到中点附近（允许手势量化误差）。
    expect(seconds, inInclusiveRange(2900, 3300));
    expect(log, contains('settled:$seconds'));
  });

  testWidgets('内核角标弱化：底色变浅、字号变小，点按仍可用', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: const ColorScheme.dark(primary: Color(0xFFB14BFF)),
      ),
        home: Scaffold(
          body: Center(
            child: PlayerCoreBadge(
              core: PlayerCore.exo,
              onTap: () => taps++,
            ),
          ),
        ),
      ),
    );
    final container = tester.widget<Container>(
      find.descendant(
        of: find.byType(PlayerCoreBadge),
        matching: find.byType(Container),
      ),
    );
    final decoration = container.decoration as BoxDecoration;
    expect(decoration.color!.a, closeTo(0.36, 0.001));
    final text = tester.widget<Text>(find.text('EXO'));
    expect(text.style!.fontSize, 10.5);
    await tester.tap(find.byType(PlayerCoreBadge));
    expect(taps, 1);
  });

}
