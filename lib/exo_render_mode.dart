import 'package:shared_preferences/shared_preferences.dart';

/// EXO 核的渲染方式（2026-11-30 用户令「渲染添加进去」，照
/// OK影视的渲染选择）：
///
/// - [surface] 表面渲染：Media3 PlayerView 的 surface_view，
///   现行默认，省电、画质直通。
/// - [texture] 纹理渲染：texture_view，画面先进 Flutter 纹理，
///   某些设备上悬浮层/截图/画中画兼容更好，略费电。
///
/// 只对 EXO（tvbox 原生面）有意义：MPV/MDK 没有这回事，菜单
/// 里也只在 EXO 在播时出现（player_screen 按核传参，别的核
/// 传 null 不渲染这一项）。原生侧是两个平台视图类型（表面版
/// `moyi/tvboxplayer` 与纹理版 `moyi/tvboxplayer_texture`，
/// 纹理版由布局文件以 surface_type=texture_view 真inflate
/// 出 PlayerView），切换＝换平台视图类型，面板按当前进度
/// 原地重开，立即生效。
enum ExoRenderMode {
  surface('surface', '表面渲染'),
  texture('texture', '纹理渲染');

  const ExoRenderMode(this.id, this.label);

  final String id;
  final String label;

  static ExoRenderMode parse(String? value) => ExoRenderMode.values
      .firstWhere((mode) => mode.id == value, orElse: () => ExoRenderMode.surface);
}

class ExoRenderModeStorage {
  static const String key = 'exoRenderMode';

  static ExoRenderMode read(SharedPreferences preferences) =>
      ExoRenderMode.parse(preferences.getString(key));

  static Future<void> write(
    SharedPreferences preferences,
    ExoRenderMode mode,
  ) => preferences.setString(key, mode.id);
}
