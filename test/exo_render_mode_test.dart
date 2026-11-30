import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/exo_render_mode.dart';
import 'package:moyi/tvbox_player_bridge.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// EXO 渲染方式（2026-11-30 用户令）：设置落盘记住、视图类型
/// 映射真接到原生两个平台视图类型（表面/纹理）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('默认表面渲染，存取往返一致', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    expect(ExoRenderModeStorage.read(preferences), ExoRenderMode.surface);

    await ExoRenderModeStorage.write(preferences, ExoRenderMode.texture);
    expect(ExoRenderModeStorage.read(preferences), ExoRenderMode.texture);

    await ExoRenderModeStorage.write(preferences, ExoRenderMode.surface);
    expect(ExoRenderModeStorage.read(preferences), ExoRenderMode.surface);
  });

  test('坏值回落表面渲染', () {
    expect(ExoRenderMode.parse('nonsense'), ExoRenderMode.surface);
    expect(ExoRenderMode.parse(null), ExoRenderMode.surface);
    expect(ExoRenderMode.parse('texture'), ExoRenderMode.texture);
  });

  test('渲染方式映射到原生平台视图类型', () {
    expect(
      TvboxPlayerController.viewTypeForMode(ExoRenderMode.surface),
      TvboxPlayerController.viewType,
    );
    expect(
      TvboxPlayerController.viewTypeForMode(ExoRenderMode.texture),
      TvboxPlayerController.textureViewType,
    );
    expect(TvboxPlayerController.textureViewType, 'moyi/tvboxplayer_texture');
  });
}
