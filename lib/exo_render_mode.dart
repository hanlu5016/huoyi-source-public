import 'package:shared_preferences/shared_preferences.dart';

/// EXO 核的渲染方式（2026-11-30 用户令「渲染添加进去」，照
/// OK影视的渲染选择）：
///
/// - [surface] 表面渲染：Media3 PlayerView 的 surface_view，
///   现行默认，省电、画质直通。
/// - [texture] 纹理渲染：texture_view，画面先进 Flutter 纹理，
///   某些设备上悬浮层/截图/画中画兼容更好，略费电。
///
/// 只对 EXO（tvbox 原生面）有意义：其他核没有这回事，菜单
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

/// 内嵌面的实际渲染方式：详情页内嵌（未全屏）时强制纹理
/// 渲染。表面渲染（SurfaceView）的画面由系统窗口合成器按
/// 窗口坐标摆放，在鸿蒙卓易通容器里会丢掉视图在窗口内的
/// 纵向偏移、整幅画跑到屏幕最上方、顶部钻进状态栏下被切
/// （2026-11-30 用户真机实证：内嵌画面上移约状态栏＋标题
/// 栏之高）；纹理渲染的画面先进 Flutter 纹理再由引擎合成，
/// 位置由布局决定，不受这条影响。全屏时画面本就贴窗口原
/// 点，用用户选的方式不变；用户选择照旧落盘，本函数只决
/// 定「这一面实际用哪个」。
ExoRenderMode effectiveExoRenderMode({
  required ExoRenderMode selected,
  required bool embedded,
  required bool embeddedFullscreen,
}) {
  if (embedded && !embeddedFullscreen) return ExoRenderMode.texture;
  return selected;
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
