import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

import 'package:moyi/alt_core_startup_watchdog.dart';
import 'package:moyi/exo_render_mode.dart';
import 'package:moyi/native_pane_chrome.dart';
import 'package:moyi/player_controls.dart';
import 'package:moyi/player_interactions.dart';
import 'package:moyi/player_overlay_settings.dart';
import 'package:moyi/vlc_player_bridge.dart';

import 'player_fixtures.dart';

void main() {
  group('第一报：内嵌 EXO 渲染方式生效值', () {
    test('内嵌未全屏强制纹理（表面渲染在容器里画面上移出框）', () {
      expect(
        effectiveExoRenderMode(
          selected: ExoRenderMode.surface,
          embedded: true,
          embeddedFullscreen: false,
        ),
        ExoRenderMode.texture,
      );
    });

    test('内嵌切全屏后回到用户选择（画面贴窗口原点，表面安全）', () {
      expect(
        effectiveExoRenderMode(
          selected: ExoRenderMode.surface,
          embedded: true,
          embeddedFullscreen: true,
        ),
        ExoRenderMode.surface,
      );
    });

    test('独立播放页不干预用户选择', () {
      expect(
        effectiveExoRenderMode(
          selected: ExoRenderMode.surface,
          embedded: false,
          embeddedFullscreen: false,
        ),
        ExoRenderMode.surface,
      );
      expect(
        effectiveExoRenderMode(
          selected: ExoRenderMode.texture,
          embedded: false,
          embeddedFullscreen: false,
        ),
        ExoRenderMode.texture,
      );
    });
  });

  group('第二报：VLC 起播看门狗', () {
    test('30 秒未起播判失败且只判一次', () {
      final watchdog = AltCoreStartupWatchdog();
      final t0 = DateTime(2026, 11, 30, 23, 0);
      watchdog.arm('s1|https://x/v.mp4', t0);
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 29)), started: false),
        isFalse,
      );
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 30)), started: false),
        isTrue,
      );
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 31)), started: false),
        isFalse,
      );
    });

    test('起播了就撤防，不再判失败', () {
      final watchdog = AltCoreStartupWatchdog();
      final t0 = DateTime(2026, 11, 30, 23, 0);
      watchdog.arm('s1|https://x/v.mp4', t0);
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 10)), started: true),
        isFalse,
      );
      expect(watchdog.armed, isFalse);
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 60)), started: false),
        isFalse,
      );
    });

    test('同计划重复布防不重置计时，换计划才重新布防', () {
      final watchdog = AltCoreStartupWatchdog();
      final t0 = DateTime(2026, 11, 30, 23, 0);
      watchdog.arm('s1|https://x/v.mp4', t0);
      watchdog.arm('s1|https://x/v.mp4', t0.add(const Duration(seconds: 20)));
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 30)), started: false),
        isTrue,
      );
      watchdog.arm('s2|https://x/v2.mp4', t0.add(const Duration(seconds: 30)));
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 59)), started: false),
        isFalse,
      );
      expect(
        watchdog.check(now: t0.add(const Duration(seconds: 60)), started: false),
        isTrue,
      );
    });
  });

  group('第二报：VLC 请求头预判', () {
    test('只有 UA/Referer 时不跳过', () {
      expect(
        vlcUndeliverableHeaders({
          'User-Agent': 'Mozilla/5.0',
          'Referer': 'https://site/',
        }),
        isEmpty,
      );
      expect(vlcUndeliverableHeaders({'Referrer': 'https://s/'}), isEmpty);
    });

    test('带 Cookie/签名头判为递不到', () {
      expect(vlcUndeliverableHeaders({'Cookie': 'a=b'}), ['cookie']);
      expect(
        vlcUndeliverableHeaders({'User-Agent': 'x', 'X-Sign': 'v'}),
        ['x-sign'],
      );
    });

    test('空值头不算递不到（115 空 UA 契约要放行）', () {
      expect(vlcUndeliverableHeaders({'User-Agent': ''}), isEmpty);
      expect(vlcUndeliverableHeaders({'Cookie': '  '}), isEmpty);
    });
  });

  group('第四报：横滑快进读在播核读数', () {
    PlayerInteractions buildInteractions({
      required List<Duration> seeks,
      bool withCoreReadings = true,
    }) {
      final platform = ScriptedPlayer();
      final player = Player(platformPlayer: platform);
      addTearDown(() async {
        await player.dispose();
      });
      // 不 open：media_kit 那台保持待命零状态，模拟 EXO 在播、
      // MPV 待命的场景——旧代码读它时长恒零、横滑永远进不去。
      return PlayerInteractions(
        player: player,
        available: () => true,
        baseSpeed: () => 1,
        swipeSeek: () => 90,
        onTogglePlayback: () {},
        onFullscreen: () {},
        onEpisode: (_) => '',
        onSeek: (target) async => seeks.add(target),
        positionOf: withCoreReadings
            ? () => const Duration(minutes: 30)
            : null,
        durationOf: withCoreReadings
            ? () => const Duration(minutes: 120)
            : null,
        playingOf: withCoreReadings ? () => true : null,
        completedOf: withCoreReadings ? () => false : null,
      );
    }

    PointerDownEvent downAt(double x) => PointerDownEvent(
      pointer: 1,
      position: Offset(x, 200),
      buttons: kPrimaryButton,
      kind: PointerDeviceKind.touch,
      timeStamp: Duration.zero,
    );

    test('横滑显示目标位置、松手才 seek（读数来自在播核回调）', () async {
      final seeks = <Duration>[];
      final interactions = buildInteractions(seeks: seeks);
      interactions.pointerDown(
        downAt(100),
        swipeEnabled: true,
        height: 400,
        width: 800,
      );
      interactions.pointerMove(
        const PointerMoveEvent(
          pointer: 1,
          position: Offset(300, 200),
          buttons: kPrimaryButton,
          kind: PointerDeviceKind.touch,
          timeStamp: Duration(milliseconds: 50),
        ),
      );
      // 拖动中只显示预览，不 seek。
      expect(seeks, isEmpty);
      expect(interactions.feedback, contains('30:22'));
      expect(interactions.feedback, contains('+22 秒'));
      interactions.pointerUp(
        const PointerUpEvent(
          pointer: 1,
          position: Offset(300, 200),
          buttons: 0,
          kind: PointerDeviceKind.touch,
          timeStamp: Duration(milliseconds: 100),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      // 锚点 30:00 ＋ 满屏 90 秒 × 拖动 200/800 → 30:22.5。
      expect(seeks, [const Duration(milliseconds: 1822500)]);
      interactions.dispose();
    });

    test('左滑快退同理', () async {
      final seeks = <Duration>[];
      final interactions = buildInteractions(seeks: seeks);
      interactions.pointerDown(
        downAt(500),
        swipeEnabled: true,
        height: 400,
        width: 800,
      );
      interactions.pointerMove(
        const PointerMoveEvent(
          pointer: 1,
          position: Offset(300, 200),
          buttons: kPrimaryButton,
          kind: PointerDeviceKind.touch,
          timeStamp: Duration(milliseconds: 50),
        ),
      );
      expect(interactions.feedback, contains('-22 秒'));
      interactions.pointerUp(
        const PointerUpEvent(
          pointer: 1,
          position: Offset(300, 200),
          buttons: 0,
          kind: PointerDeviceKind.touch,
          timeStamp: Duration(milliseconds: 100),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(seeks, [const Duration(milliseconds: 1777500)]);
      interactions.dispose();
    });

    test('没有在播核读数且 MPV 待命（时长零）时横滑不进快进（原门槛）', () async {
      final seeks = <Duration>[];
      final interactions = buildInteractions(
        seeks: seeks,
        withCoreReadings: false,
      );
      interactions.pointerDown(
        downAt(100),
        swipeEnabled: true,
        height: 400,
        width: 800,
      );
      interactions.pointerMove(
        const PointerMoveEvent(
          pointer: 1,
          position: Offset(300, 200),
          buttons: kPrimaryButton,
          kind: PointerDeviceKind.touch,
          timeStamp: Duration(milliseconds: 50),
        ),
      );
      interactions.pointerUp(
        const PointerUpEvent(
          pointer: 1,
          position: Offset(300, 200),
          buttons: 0,
          kind: PointerDeviceKind.touch,
          timeStamp: Duration(milliseconds: 100),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(seeks, isEmpty);
      interactions.dispose();
    });
  });

  group('第四报：进度条落点保持（防回声拽回）', () {
    test('progressDisplayValue：拖动优先、落点保持、追上/超时交还', () {
      final t0 = DateTime(2026, 11, 30, 23, 0);
      // 拖动中：拖动值优先。
      expect(
        progressDisplayValue(
          live: 10,
          dragValue: 50,
          settledValue: null,
          settledAt: null,
          now: t0,
        ),
        50,
      );
      // 松手后引擎还没追上（实时 10、落点 50）：保持落点。
      expect(
        progressDisplayValue(
          live: 10,
          dragValue: null,
          settledValue: 50,
          settledAt: t0,
          now: t0.add(const Duration(seconds: 1)),
        ),
        50,
      );
      // 引擎追到落点 1.5 秒内：交还实时。
      expect(
        progressDisplayValue(
          live: 49,
          dragValue: null,
          settledValue: 50,
          settledAt: t0,
          now: t0.add(const Duration(seconds: 1)),
        ),
        49,
      );
      // 保持超过 3 秒仍没追上：交还实时（不许永远钉住）。
      expect(
        progressDisplayValue(
          live: 10,
          dragValue: null,
          settledValue: 50,
          settledAt: t0,
          now: t0.add(const Duration(seconds: 4)),
        ),
        10,
      );
    });

    testWidgets('NativePaneControlBar 松手后滑块停在落点不被旧进度拽回', (
      tester,
    ) async {
      final seeks = <Duration>[];
      Widget bar(Duration position) => MaterialApp(
        home: Scaffold(
          body: NativePaneControlBar(
            position: position,
            duration: const Duration(seconds: 100),
            playing: true,
            speed: 1,
            onPlayPause: () {},
            onSeek: seeks.add,
            onSpeedSelected: (_) {},
          ),
        ),
      );
      await tester.pumpWidget(bar(const Duration(seconds: 10)));
      expect(tester.widget<Slider>(find.byType(Slider)).value, 10000);
      await tester.drag(find.byType(Slider), const Offset(240, 0));
      await tester.pump();
      expect(seeks, hasLength(1));
      final target = seeks.single.inMilliseconds.toDouble();
      expect(target, greaterThan(10000));
      // 宿主还没把新进度喂回来（position 仍是 10 秒）：滑块
      // 必须停在落点，而不是被拽回 10000（落点存的是未取整
      // 的拖动值、seek 回调取整到毫秒，容差 1ms）。
      expect(
        tester.widget<Slider>(find.byType(Slider)).value,
        closeTo(target, 1),
      );
      // 引擎追到落点附近后交还实时进度。
      await tester.pumpWidget(
        bar(Duration(milliseconds: target.round() + 1000)),
      );
      expect(
        tester.widget<Slider>(find.byType(Slider)).value,
        target + 1000,
      );
    });
  });

  group('第五报：全屏常驻进度条隐藏条件', () {
    test('非全屏＋设置始终展示＋控制层隐藏 → 常驻', () {
      expect(
        residentProgressRowVisible(
          controlsVisible: false,
          enabled: true,
          fullscreen: false,
          settings: const OverlayDisplaySettings(),
        ),
        isTrue,
      );
    });

    test('全屏时不常驻（随控制层一同隐藏）', () {
      expect(
        residentProgressRowVisible(
          controlsVisible: false,
          enabled: true,
          fullscreen: true,
          settings: const OverlayDisplaySettings(),
        ),
        isFalse,
      );
    });

    test('控制层可见/不可用/设置非始终展示时都不常驻', () {
      expect(
        residentProgressRowVisible(
          controlsVisible: true,
          enabled: true,
          fullscreen: false,
          settings: const OverlayDisplaySettings(),
        ),
        isFalse,
      );
      expect(
        residentProgressRowVisible(
          controlsVisible: false,
          enabled: false,
          fullscreen: false,
          settings: const OverlayDisplaySettings(),
        ),
        isFalse,
      );
      expect(
        residentProgressRowVisible(
          controlsVisible: false,
          enabled: true,
          fullscreen: false,
          settings: const OverlayDisplaySettings(
            progressVisibility: ProgressVisibility.onDrag,
          ),
        ),
        isFalse,
      );
    });
  });
}
