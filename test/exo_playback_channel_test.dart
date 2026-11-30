import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/exo_playback_channel.dart';
import 'package:moyi/exo_render_mode.dart';
import 'package:moyi/playback_preferences.dart';
import 'package:moyi/tvbox_player_bridge.dart';
import 'package:moyi/tvbox_video_pane.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// EXO 播放通道（2026-11-30 用户令）：系统通道＝原生默认
/// 工厂（decoderMode 'optimized'）、备用通道＝原生软解路
/// （decoderMode 'software'：软解优先＋解码回退＋扩展渲染
/// 优先）。这里验：落盘往返、档位到原生参数的映射、句柄
/// setDecoderMode 真把参数发到原生通道、与渲染方式互不
/// 干扰（两项独立组合）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('默认系统通道，存取往返一致', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    expect(
      ExoPlaybackChannelStorage.read(preferences),
      ExoPlaybackChannel.system,
    );

    await ExoPlaybackChannelStorage.write(
      preferences,
      ExoPlaybackChannel.backup,
    );
    expect(
      ExoPlaybackChannelStorage.read(preferences),
      ExoPlaybackChannel.backup,
    );

    await ExoPlaybackChannelStorage.write(
      preferences,
      ExoPlaybackChannel.system,
    );
    expect(
      ExoPlaybackChannelStorage.read(preferences),
      ExoPlaybackChannel.system,
    );
  });

  test('坏值回落系统通道', () {
    expect(ExoPlaybackChannel.parse('nonsense'), ExoPlaybackChannel.system);
    expect(ExoPlaybackChannel.parse(null), ExoPlaybackChannel.system);
    expect(ExoPlaybackChannel.parse('backup'), ExoPlaybackChannel.backup);
  });

  test('档位映射到原生 decoderMode：系统 optimized、备用 software', () {
    // 与面板 decoderMode prop 的 TelevisionDecoder 同源：
    // 原生 renderersFactory 只对 'software' 走软解路，其余
    // 走默认工厂——映射错一位通道就是假开关，这里钉死。
    expect(ExoPlaybackChannel.system.decoderMode, 'optimized');
    expect(ExoPlaybackChannel.backup.decoderMode, 'software');
    expect(
      ExoPlaybackChannel.system.televisionDecoder,
      TelevisionDecoder.optimized,
    );
    expect(
      ExoPlaybackChannel.backup.televisionDecoder,
      TelevisionDecoder.software,
    );
    for (final channel in ExoPlaybackChannel.values) {
      expect(channel.decoderMode, channel.televisionDecoder.name);
    }
  });

  test('与渲染方式共用一份存储互不干扰（独立组合）', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await ExoPlaybackChannelStorage.write(
      preferences,
      ExoPlaybackChannel.backup,
    );
    await ExoRenderModeStorage.write(preferences, ExoRenderMode.texture);
    expect(
      ExoPlaybackChannelStorage.read(preferences),
      ExoPlaybackChannel.backup,
    );
    expect(ExoRenderModeStorage.read(preferences), ExoRenderMode.texture);
    await ExoPlaybackChannelStorage.write(
      preferences,
      ExoPlaybackChannel.system,
    );
    expect(ExoRenderModeStorage.read(preferences), ExoRenderMode.texture);
  });

  test('句柄 setDecoderMode 把所选通道发到原生通道', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('moyi/tvboxplayer/42'),
          (call) async {
            calls.add(call);
            return null;
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('moyi/tvboxplayer/42'),
            null,
          ),
    );

    final controller = TvboxPlayerController.attach(42);
    final handle = TvboxPlaybackHandle()..attach(controller);

    await handle.setDecoderMode(ExoPlaybackChannel.backup.decoderMode);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'setDecoderMode');
    expect(calls.single.arguments, {'decoderMode': 'software'});

    // 开播路同口径：open 携带的 decoderMode 与菜单切换一致。
    calls.clear();
    await controller.open(
      url: 'https://example.invalid/movie.mp4',
      decoderMode: ExoPlaybackChannel.system.decoderMode,
    );
    expect(calls.single.method, 'open');
    expect(
      (calls.single.arguments as Map)['decoderMode'],
      'optimized',
    );
  });
}
