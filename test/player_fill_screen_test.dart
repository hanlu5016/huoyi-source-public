import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/ijk_video_pane.dart';
import 'package:moyi/models.dart';
import 'package:moyi/playback_preferences.dart';
import 'package:moyi/player_menu.dart';
import 'package:moyi/tvbox_video_pane.dart';
import 'package:moyi/vlc_video_pane.dart';

/// 画面填充口径（2026-11-30 改版）：默认完整显示（整幅入框、
/// 留黑边），铺满是手动开关、落盘记住。此前各核写死 cover/
/// ZOOM 默认铺满，竖屏短剧被裁掉一大截（用户实报）。
void main() {
  group('共享偏好 fillScreen', () {
    test('缺省关＝完整显示', () {
      const prefs = PlaybackPreferences();
      expect(prefs.fillScreen, isFalse);
    });

    test('存量偏好没有此键时读为关，不许默认铺满', () {
      final restored = PlaybackPreferences.fromJson(const {});
      expect(restored.fillScreen, isFalse);
    });

    test('手动开铺满后 JSON 往返保持（落盘生效）', () {
      const prefs = PlaybackPreferences();
      final on = prefs.copyWith(fillScreen: true);
      expect(on.fillScreen, isTrue);
      final restored = PlaybackPreferences.fromJson(on.toJson());
      expect(restored.fillScreen, isTrue);
      final off = PlaybackPreferences.fromJson(
        restored.copyWith(fillScreen: false).toJson(),
      );
      expect(off.fillScreen, isFalse);
    });
  });

  group('面板缺省参数', () {
    test('EXO 面板 fillScreen 缺省 false（完整显示）', () {
      final pane = TvboxVideoPane(
        plan: null,
        startPosition: 0,
        autoplay: true,
        decoderMode: TelevisionDecoder.optimized,
        handle: TvboxPlaybackHandle(),
        onCompleted: () {},
        onError: (_) {},
      );
      expect(pane.fillScreen, isFalse);
    });

    test('VLC 面板 fillScreen 缺省 false（完整显示）', () {
      final pane = VlcVideoPane(
        plan: null,
        startPosition: 0,
        autoplay: true,
        handle: VlcPlaybackHandle(),
        onCompleted: () {},
        onError: (_) {},
      );
      expect(pane.fillScreen, isFalse);
    });

    test('IJK 面板 fillScreen 缺省 false（完整显示）', () {
      final pane = IjkVideoPane(
        plan: null,
        startPosition: 0,
        autoplay: true,
        handle: IjkPlaybackHandle(),
        onCompleted: () {},
        onError: (_) {},
      );
      expect(pane.fillScreen, isFalse);
    });
  });

  // 画框几何的落点随全换迁移：原 MDK 面在 Dart 侧算几何（本
  // 组原在此钉 9:16 两档尺寸）；VLC 改走 libVLC 原生缩放模式
  // （BEST_FIT/FIT_SCREEN）、IJK 在 Kotlin 侧按同几何公式算
  // SurfaceView 画框——两处都在原生侧，Dart 层只钉「偏好缺省
  // 关＋两面缺省 false＋菜单开关落盘」三件（本文件其余组），
  // 几何本体随真机验（见 ok_player_swap 报告未验项）。

  group('菜单「画面铺满」开关', () {
    final episodes = [
      Episode(const {'id': 'e1', 'currentEpisode': 1}, 1),
      Episode(const {'id': 'e2', 'currentEpisode': 2}, 2),
    ];

    Future<List<PlaybackPreferences>> pumpMenu(
      WidgetTester tester,
      PlaybackPreferences preferences,
    ) async {
      final saved = <PlaybackPreferences>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerMenu(
              section: PlayerMenuSection.settings,
              episodes: episodes,
              currentIndex: 0,
              preferences: preferences,
              qualities: const [],
              actualQuality: 0,
              local: false,
              favorite: false,
              mobile: true,
              onEpisode: (_) {},
              onPreferences: (next) async => saved.add(next),
              onFavorite: () async {},
              preloadStatus: '下一集播放地址已准备',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return saved;
    }

    testWidgets('默认关（完整显示），点开后整份偏好带 fillScreen=true 落盘', (
      tester,
    ) async {
      final saved = await pumpMenu(tester, const PlaybackPreferences());
      final tile = find.byKey(const ValueKey('player-fill-screen'));
      expect(tile, findsOneWidget);
      final widget = tester.widget<SwitchListTile>(tile);
      expect(widget.value, isFalse, reason: '默认完整显示，开关呈关态');
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
      expect(saved.single.fillScreen, isTrue);
    });

    testWidgets('已存铺满时开关呈开态，点关后落盘为完整显示', (tester) async {
      final saved = await pumpMenu(
        tester,
        const PlaybackPreferences(fillScreen: true),
      );
      final tile = find.byKey(const ValueKey('player-fill-screen'));
      final widget = tester.widget<SwitchListTile>(tile);
      expect(widget.value, isTrue);
      await tester.ensureVisible(tile);
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
      expect(saved.single.fillScreen, isFalse);
    });
  });
}
