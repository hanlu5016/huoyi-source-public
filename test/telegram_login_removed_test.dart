import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/app_theme_config.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/mine_page.dart';
import 'package:moyi/settings_screen.dart';
import 'package:moyi/tg_list_postprocess.dart';
import 'package:moyi/zakatv_builtin.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// 电报（TDLib）登入整套拆除后的守卫（2026-11-30 用户令）：
/// 「我的」页与设置页都不许再有电报登入入口；旧残留状态不许
/// 引发异常；靠公共镜像取数的 jar 电报站源不靠登入，不受影响。
void main() {
  Future<LocalStore> storeWithLegacyLeftovers() async {
    // 假装设备上有旧版留下的杂项键（登入态本体当年在 TDLib
    // 文件目录里、不在偏好存储；这里验证的是任何残留都不许
    // 把页面带崩或带回登入入口）。
    SharedPreferences.setMockInitialValues({
      'appThemeMode': AppThemeMode.purpleNeon.name,
      'telegram_phone_hint': '+8613800000000',
      'telegram_channels_cache': '{"stale":true}',
    });
    final store = LocalStore(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    return store;
  }

  Future<void> pumpMine(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await storeWithLegacyLeftovers();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeConfig.forTheme(AppThemeMode.purpleNeon).toThemeData(),
        home: Scaffold(
          body: MinePage(
            repository: FixtureRepository(),
            store: store,
            sourceLabel: '测试 (1)',
            onOpenDrama: (_) {},
            onOpenSaved: ({required bool history}) {},
            onSettingsPressed: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('我的页帐户组不再有电报登入行，残留状态不引发异常', (tester) async {
    await pumpMine(tester);
    expect(find.text('电报'), findsNothing);
    expect(find.text('设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页没有任何电报登入入口', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await storeWithLegacyLeftovers();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppThemeConfig.forTheme(AppThemeMode.purpleNeon).toThemeData(),
        home: SettingsScreen(repository: FixtureRepository(), store: store),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('电报'), findsNothing);
    expect(find.textContaining('电报'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('jar 电报站源不靠登入：注册与壳侧后处理保持不变', () {
    final keys = zakatvBuiltinSites.map((s) => s.key).toSet();
    expect(keys, containsAll(<String>['ZakaTg', 'ZakaTgMovie', 'ZakaTgPianku']));
    expect(
      tgPostProcessAppliesToClass('com.github.catvod.spider.ZakaTgAllAmns'),
      isTrue,
    );
    expect(
      tgPostProcessAppliesToClass('com.github.catvod.spider.ZakaTgMovieAmns'),
      isTrue,
    );
  });
}
