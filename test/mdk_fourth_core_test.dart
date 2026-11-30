import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/mdk_player_bridge.dart';
import 'package:moyi/mdk_video_pane.dart';
import 'package:moyi/player_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// MDK（fvp）恢复入列的口径测试（2026-11-30）：
/// 探活真值（本机测试环境没有 libfvp.so，必须判不可用且不
/// 注册——fvp 的库缺失异常是在其内部异步回调里抛的，注册前
/// 不探库就会漏成无人接的异步错误）、落盘读回、句柄与统一
/// 状态源接线、面板在无计划时能建出自带控件条。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MdkRegistry.resetForTest();
    MdkAvailability.resetForTest();
  });

  group('MdkRegistry probe', () {
    test('library probe fails cleanly when libfvp is absent', () {
      // 测试机（Linux）没有 fvp 原生库：探库必须回 false，
      // 不许抛异常穿透。
      expect(MdkRegistry.probeLibrary(), isFalse);
    });

    test('ensureRegistered refuses to register without the library', () {
      expect(MdkRegistry.ensureRegistered(), isFalse);
      expect(MdkRegistry.registered, isFalse);
    });
  });

  group('MdkAvailability', () {
    test('ensure caches the probed verdict', () async {
      expect(MdkAvailability.cachedOrNull, isNull);
      final verdict = await MdkAvailability.ensure();
      expect(verdict, isFalse);
      expect(MdkAvailability.cachedOrNull, isFalse);
      // 第二问走缓存（同进程结论不变），结果一致。
      expect(await MdkAvailability.ensure(), isFalse);
    });

    test('resetForTest clears the cache', () async {
      await MdkAvailability.ensure();
      expect(MdkAvailability.cachedOrNull, isNotNull);
      MdkAvailability.resetForTest();
      expect(MdkAvailability.cachedOrNull, isNull);
    });
  });

  group('storage', () {
    test('mdk round-trips through PlayerCoreStorage', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await PlayerCoreStorage.write(prefs, PlayerCore.mdk);
      expect(PlayerCoreStorage.read(prefs), PlayerCore.mdk);
      expect(prefs.getString(PlayerCoreStorage.key), 'mdk');
    });

    test('existing stored values are read back untouched', () async {
      // 存量迁移当年是读时回落、从未改写存储：存 'mpv' 的
      // 用户恢复枚举后仍是 mpv，存 'mdk' 的回到 mdk。
      SharedPreferences.setMockInitialValues({'playerCore': 'mpv'});
      var prefs = await SharedPreferences.getInstance();
      expect(PlayerCoreStorage.read(prefs), PlayerCore.mpv);
      SharedPreferences.setMockInitialValues({'playerCore': 'mdk'});
      prefs = await SharedPreferences.getInstance();
      expect(PlayerCoreStorage.read(prefs), PlayerCore.mdk);
    });
  });

  group('MdkPlaybackHandle', () {
    test('defaults and detached controls are safe no-ops', () async {
      final handle = MdkPlaybackHandle();
      expect(handle.speed, 1.0);
      expect(handle.position, Duration.zero);
      expect(handle.duration, Duration.zero);
      expect(handle.playing, isFalse);
      expect(handle.completed, isFalse);
      await handle.play();
      await handle.pause();
      await handle.seek(const Duration(seconds: 5));
      await handle.setSpeed(1.5);
      expect(handle.speed, 1.5);
    });

    test('updates mirror into fields and streams', () async {
      final handle = MdkPlaybackHandle();
      final positions = <Duration>[];
      final subscription = handle.positionStream.listen(positions.add);
      handle.updatePosition(const Duration(seconds: 3));
      handle.updatePosition(const Duration(seconds: 3));
      handle.updatePosition(const Duration(seconds: 4));
      handle.updateDuration(const Duration(minutes: 2));
      handle.updatePlaying(true);
      handle.updateBuffering(true);
      handle.updateVideoSize(1920, 1080);
      await Future<void>.delayed(Duration.zero);
      expect(handle.position, const Duration(seconds: 4));
      expect(handle.duration, const Duration(minutes: 2));
      expect(handle.playing, isTrue);
      expect(handle.buffering, isTrue);
      expect(handle.videoWidth, 1920);
      expect(handle.videoHeight, 1080);
      expect(handle.positionSeconds, 4);
      // 同值不重复发流。
      expect(positions, [const Duration(seconds: 3), const Duration(seconds: 4)]);
      await subscription.cancel();
    });
  });

  group('MdkPlayerStateFeed', () {
    test('reads through the handle; buffer falls back to position', () async {
      final handle = MdkPlaybackHandle();
      final feed = MdkPlayerStateFeed(handle);
      handle.updatePosition(const Duration(seconds: 9));
      handle.updateDuration(const Duration(seconds: 90));
      handle.updatePlaying(true);
      handle.updateVideoSize(1280, 720);
      expect(feed.position, const Duration(seconds: 9));
      expect(feed.duration, const Duration(seconds: 90));
      expect(feed.buffer, const Duration(seconds: 9));
      expect(feed.playing, isTrue);
      expect(feed.videoWidth, 1280);
      expect(feed.videoHeight, 720);
      // video_player 不带音量读数：名义 100，与 IJK 同口径。
      expect(feed.volume, 100);
      await feed.setVolume(40);
      await feed.seek(const Duration(seconds: 1));
    });
  });

  group('MdkVideoPane', () {
    testWidgets('builds its own chrome when no plan is set', (tester) async {
      final handle = MdkPlaybackHandle();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MdkVideoPane(
              plan: null,
              startPosition: 0,
              autoplay: true,
              handle: handle,
              onCompleted: () {},
              onError: (_) {},
              onBack: () {},
              onFullscreen: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('mdk-back')), findsOneWidget);
      expect(find.byKey(const ValueKey('mdk-fullscreen')), findsOneWidget);
    });

    testWidgets('external chrome hides the built-in bar', (tester) async {
      final handle = MdkPlaybackHandle();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MdkVideoPane(
              plan: null,
              startPosition: 0,
              autoplay: true,
              handle: handle,
              onCompleted: () {},
              onError: (_) {},
              onBack: () {},
              onFullscreen: () {},
              externalChrome: true,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('mdk-back')), findsNothing);
    });
  });
}
