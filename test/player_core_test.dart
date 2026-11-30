import 'package:moyi/ijk_video_pane.dart';
import 'package:moyi/player_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parse falls back to mpv for unknown values', () {
    expect(PlayerCore.parse('mpv'), PlayerCore.mpv);
    expect(PlayerCore.parse('exo'), PlayerCore.exo);
    expect(PlayerCore.parse('ijk'), PlayerCore.ijk);
    expect(PlayerCore.parse(null), PlayerCore.mpv);
    expect(PlayerCore.parse('bogus'), PlayerCore.mpv);
  });

  test('parse reads mdk back as mdk (restored 2026-11-30)', () {
    // 口径反转：MDK 退役期的迁移是读时回落（parse 把 'mdk'
    // 当未知值落到 mpv）、从未改写存储值；枚举恢复后存量
    // 'mdk' 原样读回 MDK，现选其他核的用户存的不是 'mdk'，
    // 不受任何扰动。
    expect(PlayerCore.parse('mdk'), PlayerCore.mdk);
  });

  test('guo follows the stored core', () {
    expect(
      effectivePlayerCore(stored: PlayerCore.exo),
      PlayerCore.exo,
    );
    expect(
      effectivePlayerCore(stored: PlayerCore.ijk),
      PlayerCore.ijk,
    );
    expect(
      effectivePlayerCore(stored: PlayerCore.mpv),
      PlayerCore.mpv,
    );
  });

  test('other players keep their stored core', () {
    expect(
      effectivePlayerCore(stored: PlayerCore.exo),
      PlayerCore.exo,
    );
    expect(
      effectivePlayerCore(stored: PlayerCore.ijk),
      PlayerCore.ijk,
    );
  });

  test('dialog titles carry engine names', () {
    expect(PlayerCore.mpv.dialogTitle, 'MPV (media_kit)');
    expect(PlayerCore.mdk.dialogTitle, 'MDK (fvp)');
    expect(PlayerCore.ijk.dialogTitle, 'IJK (ijkplayer)');
    expect(PlayerCore.exo.dialogTitle, 'EXO (Media3)');
  });

  test('every core has a description', () {
    for (final core in PlayerCore.values) {
      expect(core.description.isNotEmpty, isTrue);
      expect(core.label.isNotEmpty, isTrue);
    }
  });

  test('options enable all cores when exo and ijk are available', () {
    final options = playerCoreOptions(
      exoAvailable: true,
      ijkAvailable: true,
    );
    expect(options.length, 4);
    expect(options.every((option) => option.enabled), isTrue);
  });

  test('options disable mdk with note when it is unavailable', () {
    final options = playerCoreOptions(
      exoAvailable: true,
      ijkAvailable: true,
      mdkAvailable: false,
      mdkDisabledNote: '本机 MDK 播放库加载失败',
    );
    final mdk = options.firstWhere((option) => option.core == PlayerCore.mdk);
    expect(mdk.enabled, isFalse);
    expect(mdk.disabledNote, '本机 MDK 播放库加载失败');
    expect(
      options
          .where((option) => option.core != PlayerCore.mdk)
          .every((option) => option.enabled),
      isTrue,
    );
  });

  test('options disable exo when it is unavailable', () {
    final options = playerCoreOptions(
      exoAvailable: false,
      ijkAvailable: true,
    );
    final exo = options.firstWhere((option) => option.core == PlayerCore.exo);
    expect(exo.enabled, isFalse);
    expect(exo.disabledNote, '仅 Android 可用');
    expect(
      options
          .where((option) => option.core != PlayerCore.exo)
          .every((option) => option.enabled),
      isTrue,
    );
  });

  test('options disable ijk when it is unavailable', () {
    final options = playerCoreOptions(
      exoAvailable: true,
      ijkAvailable: false,
    );
    final ijk = options.firstWhere((option) => option.core == PlayerCore.ijk);
    expect(ijk.enabled, isFalse);
    expect(ijk.disabledNote, '仅 Android 可用');
    expect(
      options
          .where((option) => option.core != PlayerCore.ijk)
          .every((option) => option.enabled),
      isTrue,
    );
  });

  test('ijk handle defaults and speed tracking', () async {
    final handle = IjkPlaybackHandle();
    expect(handle.speed, 1.0);
    expect(handle.position, Duration.zero);
    expect(handle.duration, Duration.zero);
    expect(handle.playing, isFalse);
    expect(handle.completed, isFalse);
    expect(handle.positionSeconds, 0);
    expect(handle.durationSeconds, 0);
    await handle.setSpeed(1.5);
    expect(handle.speed, 1.5);
    await handle.play();
    await handle.pause();
    await handle.seek(const Duration(seconds: 10));
  });
}
