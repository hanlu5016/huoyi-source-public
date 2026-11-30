import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/ijk_player_bridge.dart';
import 'package:moyi/ijk_video_pane.dart';
import 'package:moyi/player_core.dart';
import 'package:moyi/player_core_fallback.dart';
import 'package:moyi/vlc_player_bridge.dart';
import 'package:moyi/vlc_video_pane.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 播放器全换 OK 阵容契约（2026-11-30）：四核名单、存量值
/// 迁移、探活门控（置灰在 player_core_test 的 options 组、
/// 这里钉探活本体与回退环跳过）、EroShort 钉站不随 IJK
/// 回归变动。本组取代同日早前的 ijk_remove_test 与
/// mdk_fourth_core_test（两份旧契约随全换作废，仍成立的断言
/// 已折进本组与 player_core_test）。
void main() {
  group('四核名单', () {
    test('枚举恰为 EXO/MPV/VLC/IJK，没有 mdk', () {
      expect(PlayerCore.values, [
        PlayerCore.exo,
        PlayerCore.mpv,
        PlayerCore.vlc,
        PlayerCore.ijk,
      ]);
      expect(PlayerCore.values.any((core) => core.id == 'mdk'), isFalse);
    });

    test('EroShort 钉站仍钉 MPV（IJK 回归不改钉）', () {
      for (final stored in PlayerCore.values) {
        expect(
          effectivePlayerCore(stored: stored, siteId: 'jar:zakatv:EroShort'),
          PlayerCore.mpv,
        );
      }
      expect(pinnedSitePlayerCores, {'jar:zakatv:EroShort': PlayerCore.mpv});
    });

    test("落盘存的是 'ijk' 时读回 IJK，且落盘值不改写", () async {
      SharedPreferences.setMockInitialValues({'playerCore': 'ijk'});
      final preferences = await SharedPreferences.getInstance();
      expect(PlayerCoreStorage.read(preferences), PlayerCore.ijk);
      expect(preferences.getString('playerCore'), 'ijk');
    });
  });

  group('探活本体（本机测试环境无原生库）', () {
    setUp(() {
      VlcAvailability.resetForTest();
      IjkAvailability.resetForTest();
    });

    test('VLC 探库回 false 不抛异常（非安卓/无 libvlc）', () {
      expect(VlcLibraryProbe.probeLibrary(), isFalse);
    });

    test('IJK 探库回 false 不抛异常（三件套任一缺失即否）', () {
      expect(IjkLibraryProbe.probeLibrary(), isFalse);
      expect(IjkLibraryProbe.libraries, [
        'libijkplayer.so',
        'libijkffmpeg.so',
        'libijksdl.so',
      ]);
    });

    test('VlcAvailability 缓存探活结论', () async {
      expect(VlcAvailability.cachedOrNull, isNull);
      expect(await VlcAvailability.ensure(), isFalse);
      expect(VlcAvailability.cachedOrNull, isFalse);
      expect(await VlcAvailability.ensure(), isFalse);
      VlcAvailability.resetForTest();
      expect(VlcAvailability.cachedOrNull, isNull);
    });

    test('IjkAvailability 缓存探活结论', () async {
      expect(IjkAvailability.cachedOrNull, isNull);
      expect(await IjkAvailability.ensure(), isFalse);
      expect(IjkAvailability.cachedOrNull, isFalse);
      IjkAvailability.resetForTest();
      expect(IjkAvailability.cachedOrNull, isNull);
    });
  });

  group('回退环探活门控', () {
    test('IJK 门控时从 MPV 出发跳过 IJK：EXO → VLC → 尽', () {
      final controller = CoreFallbackController(
        start: PlayerCore.mpv,
        unavailable: const {PlayerCore.ijk},
      );
      expect(controller.advance(CoreFailureKind.other), PlayerCore.exo);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.vlc);
      expect(controller.advance(CoreFailureKind.other), isNull);
      // 门控的核不记尝试。
      expect(controller.attempts, [
        PlayerCore.mpv,
        PlayerCore.exo,
        PlayerCore.vlc,
      ]);
      expect(controller.hasUntried, isFalse);
    });

    test('VLC+IJK 双门控时只剩 MPV/EXO 两路', () {
      final controller = CoreFallbackController(
        start: PlayerCore.exo,
        unavailable: const {PlayerCore.vlc, PlayerCore.ijk},
      );
      expect(controller.hasUntried, isTrue);
      expect(controller.advance(CoreFailureKind.decode), PlayerCore.mpv);
      expect(controller.advance(CoreFailureKind.decode), isNull);
      expect(controller.hasUntried, isFalse);
    });

    test('起始核是 VLC 时 IJK 门控仍生效（环序 VLC→跳 IJK→MPV）', () {
      final controller = CoreFallbackController(
        start: PlayerCore.vlc,
        unavailable: const {PlayerCore.ijk},
      );
      expect(controller.advance(CoreFailureKind.other), PlayerCore.mpv);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.exo);
      expect(controller.advance(CoreFailureKind.other), isNull);
    });

    test('起始核本人在门控集里不被自门控（调用方自担起始核）', () {
      final controller = CoreFallbackController(
        start: PlayerCore.ijk,
        unavailable: const {PlayerCore.ijk},
      );
      expect(controller.unavailable, isEmpty);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.mpv);
    });

    test('无门控时四核全环（与 player_core_fallback 组互证）', () {
      final controller = CoreFallbackController(start: PlayerCore.mpv);
      expect(controller.unavailable, isEmpty);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.exo);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.vlc);
      expect(controller.advance(CoreFailureKind.other), PlayerCore.ijk);
      expect(controller.advance(CoreFailureKind.other), isNull);
    });
  });

  group('统一状态源接线', () {
    test('VlcPlayerStateFeed 镜像句柄状态，buffer 回落进度', () {
      final handle = VlcPlaybackHandle();
      final feed = VlcPlayerStateFeed(handle);
      handle.updatePosition(const Duration(seconds: 30));
      handle.updateDuration(const Duration(seconds: 120));
      handle.updatePlaying(true);
      handle.updateVideoSize(1920, 1080);
      expect(feed.position, const Duration(seconds: 30));
      expect(feed.duration, const Duration(seconds: 120));
      expect(feed.playing, isTrue);
      expect(feed.videoWidth, 1920);
      // 还没报已缓冲位置时 buffer 回落当前进度（不编造）。
      expect(feed.buffer, const Duration(seconds: 30));
      handle.updateBuffered(const Duration(seconds: 90));
      expect(feed.buffer, const Duration(seconds: 90));
    });

    test('IjkPlayerStateFeed 镜像句柄状态', () {
      final handle = IjkPlaybackHandle();
      final feed = IjkPlayerStateFeed(handle);
      handle.updatePosition(const Duration(seconds: 12));
      handle.updateBuffering(true);
      expect(feed.position, const Duration(seconds: 12));
      expect(feed.buffering, isTrue);
      expect(feed.volume, 100);
    });
  });

  group('面板冒烟（非安卓测试环境）', () {
    testWidgets('VlcVideoPane 无计划时建得出（黑底占位）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VlcVideoPane(
              plan: null,
              startPosition: 0,
              autoplay: true,
              handle: VlcPlaybackHandle(),
              onCompleted: () {},
              onError: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(VlcVideoPane), findsOneWidget);
    });

    testWidgets('IjkVideoPane 无计划时建得出（黑底占位）', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: IjkVideoPane(
              plan: null,
              startPosition: 0,
              autoplay: true,
              handle: IjkPlaybackHandle(),
              onCompleted: () {},
              onError: (_) {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(IjkVideoPane), findsOneWidget);
    });
  });
}
