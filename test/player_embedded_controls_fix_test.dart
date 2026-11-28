import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/player_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';

class EmbeddedRouteRepository extends RouteRepository {
  @override
  Future<String> cover(Drama drama, {bool force = false}) async => '';

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    bool adBlock = true,
    int quality = 0,
    int route = 0,
  }) async {
    final plan = await super.resolve(
      drama,
      episode,
      adBlock: adBlock,
      quality: quality,
      route: route,
    );
    // 与 detail_embedded_player_test 同口径：回环地址跳过真实 HTTP
    // 预解析，播放才能在测试里走到就绪态。
    return plan.withUrl(
      plan.url.replaceFirst('https://media.test', 'http://127.0.0.1'),
    );
  }
}

/// 批次三（2026-11-28 用户真机实报）回归钉：
/// 1. 进度区时间单行「已播 / 总时长」，不许再上下两行；
/// 2. 内嵌播放中无操作数秒后控件层与进度条一起自动隐藏，
///    点画面唤回（复用控制层既有 4 秒隐藏计时器＋内嵌进度条
///    不再走「始终展示」常驻）；
/// 3. 内嵌按钮紧凑尺寸：常驻返回/顶栏钮 34、中央钮 46、
///    底部工具条视觉高 30。
/// 批次六（同日晚间用户对着 +1 截图逐项下令）追加钉：
/// 4. 常驻返回再缩到 28，且跟随控件层一起自动隐藏/唤回
///    （此前它在控制层之外单独画、永远常驻）；
/// 5. 内嵌顶栏投屏删除、旋转图标只剩一个（方向菜单内嵌不画）、
///    「更多」移到顶栏右上角。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const frameChannel = MethodChannel('moyi/frame_extractor');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    messenger.setMockMethodCallHandler(frameChannel, (_) async => null);
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(frameChannel, null);
  });

  Future<void> settleOperations(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> settleDispose(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }
    await settleOperations(tester);
  }

  Future<void> waitForPlayerReady(WidgetTester tester) async {
    for (var i = 0; i < 30; i++) {
      final veil = find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byType(CircularProgressIndicator),
      );
      if (veil.evaluate().isEmpty) return;
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('embedded player: single-line time, compact buttons, auto-hide', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = EmbeddedRouteRepository();
      final store = LocalStore(await SharedPreferences.getInstance());
      final created = <ScriptedPlayer>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: DetailScreen(
            drama: FixtureRepository.free,
            repository: repository,
            store: store,
            playerFactory: () {
              final platform = ScriptedPlayer();
              created.add(platform);
              return Player(platformPlayer: platform);
            },
            videoBuilder: (controls) => controls,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('detail-poster-play')));
      await settleOperations(tester);
      await tester.pump(const Duration(milliseconds: 300));
      await waitForPlayerReady(tester);
      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(created, hasLength(1));
      expect(created.single.state.playing, isTrue);

      // —— 3. 紧凑尺寸（批次六：常驻返回再缩一档 34→28） ——
      expect(
        tester.getSize(find.byKey(const ValueKey('player-permanent-back'))),
        const Size(28, 28),
      );
      // —— 5. 批次六：投屏已删、旋转只剩一个、「更多」在顶栏 ——
      expect(find.byTooltip('投屏'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(PlayerScreen),
          matching: find.byIcon(Icons.screen_rotation_alt_rounded),
        ),
        findsOneWidget,
      );
      final playerTop = tester.getTopLeft(find.byType(PlayerScreen)).dy;
      expect(
        tester.getCenter(find.byKey(const ValueKey('player-settings'))).dy -
            playerTop,
        lessThan(56),
      );
      final pauseButton = find.widgetWithIcon(
        IconButton,
        Icons.pause_rounded,
      );
      final centerButton = tester.widget<IconButton>(pauseButton);
      expect(tester.getSize(pauseButton), const Size(46, 46));
      expect(centerButton.iconSize, 30);
      final speedTool = find.byKey(const ValueKey('player-speed'));
      expect(
        tester
            .getSize(
              find.descendant(
                of: speedTool,
                matching: find.byType(AnimatedContainer),
              ),
            )
            .height,
        30,
      );

      // —— 1. 时间单行 ——
      final timeTexts = find.descendant(
        of: find.byType(PlayerScreen),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              RegExp(r'^\d+:\d{2} / \d+:\d{2}$').hasMatch(widget.data ?? ''),
        ),
      );
      expect(timeTexts, findsOneWidget);
      // 不许再有单独成行的总时长文本（旧两行版的第二行）。
      expect(
        find.descendant(
          of: find.byType(PlayerScreen),
          matching: find.text('2:00'),
        ),
        findsNothing,
      );

      // —— 2. 自动隐藏：播放中无操作 5 秒 → 控件与进度条都不可点 ——
      expect(speedTool.hitTestable(), findsOneWidget);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 500));
      }
      expect(speedTool.hitTestable(), findsNothing);
      expect(
        find
            .byKey(const ValueKey('player-progress'))
            .hitTestable(),
        findsNothing,
      );
      // —— 4. 批次六：常驻返回跟随控件层一起隐藏 ——
      expect(
        find.byKey(const ValueKey('player-permanent-back')).hitTestable(),
        findsNothing,
      );
      // 点画面唤回。
      await tester.tap(find.byKey(const ValueKey('player-gesture-surface')));
      await tester.pump(const Duration(milliseconds: 400));
      // 常驻返回的显隐经帧后回调同步到宿主再重建，比控件层晚一帧。
      await tester.pump();
      expect(speedTool.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('player-permanent-back')).hitTestable(),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('player-permanent-back')));
      await settleOperations(tester);
      await settleDispose(tester);
      expect(find.byType(PlayerScreen), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
