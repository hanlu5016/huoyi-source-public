import 'package:shared_preferences/shared_preferences.dart';

import 'playback_preferences.dart';

/// EXO 核的播放通道（2026-11-30 用户令「播放通道也加进
/// EXO」，与渲染方式并排放在播放器菜单里，两项独立组合）。
///
/// 两档实际走的原生解码路径（TvboxPlayerPlugin 的
/// renderersFactory 按 decoderMode 分派，不是只挂名字）：
///
/// - [system] 系统通道（默认）：decoderMode='optimized'，
///   原生侧用裸 DefaultRenderersFactory——系统 MediaCodec
///   硬解优先，即现行路径，省电、性能最好。
/// - [backup] 备用通道：decoderMode='software'，原生侧在
///   DefaultRenderersFactory 上叠三件：①软解优先的
///   MediaCodecSelector（OMX.google./c2.google. 软件解码器
///   排前）；②setEnableDecoderFallback(true)——某个解码器
///   初始化/解码失败时自动换其他解码器重试；③扩展渲染
///   EXTENSION_RENDERER_MODE_PREFER——构建里有扩展渲染器
///   （如 FFmpeg 音频）时优先用。专救系统通道的格式兼容
///   问题：有画没声、黑屏只有声、老格式播不了。
///   注意：当前安装包没有打进 FFmpeg 扩展（build.gradle
///   只有 media3-exoplayer/hls/dash/ui），③在现包里是
///   无操作、为以后接扩展留的口；备用通道现行实际生效
///   的是①＋②。
///
/// 只对 EXO 有意义：MPV/IJK 没有这回事，菜单里也只在 EXO
/// 在播时出现（player_screen 按核传参）。电视模式下解码
/// 由电视自己的三档选择管（_televisionDecoderApplies 时
/// 本通道不接管面板，见 player_screen 的有效解码取值）。
enum ExoPlaybackChannel {
  system('system', '系统通道'),
  backup('backup', '备用通道');

  const ExoPlaybackChannel(this.id, this.label);

  final String id;
  final String label;

  /// 传给原生 open/setDecoderMode 的 decoderMode 字面量，
  /// 与 TelevisionDecoder 的 name 同源（面板开播 prop 也
  /// 走同一个值，避免两套字符串）。
  String get decoderMode => televisionDecoder.name;

  /// 面板 decoderMode prop 的取值：系统通道＝optimized
  /// （原生默认工厂），备用通道＝software（原生软解路）。
  TelevisionDecoder get televisionDecoder => switch (this) {
    ExoPlaybackChannel.system => TelevisionDecoder.optimized,
    ExoPlaybackChannel.backup => TelevisionDecoder.software,
  };

  static ExoPlaybackChannel parse(String? value) =>
      ExoPlaybackChannel.values.firstWhere(
        (channel) => channel.id == value,
        orElse: () => ExoPlaybackChannel.system,
      );
}

class ExoPlaybackChannelStorage {
  static const String key = 'exoPlaybackChannel';

  static ExoPlaybackChannel read(SharedPreferences preferences) =>
      ExoPlaybackChannel.parse(preferences.getString(key));

  static Future<void> write(
    SharedPreferences preferences,
    ExoPlaybackChannel channel,
  ) => preferences.setString(key, channel.id);
}
