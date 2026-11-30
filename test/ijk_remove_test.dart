import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/player_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// IJK 整套拆除契约（2026-11-30）：ijkplayer 原生库在用户机
/// （鸿蒙容器）加载不了，用户裁决删除。本组钉拆除后的口径：
/// - 枚举只剩 EXO/MPV/MDK 三核，切核选项里没有 IJK；
/// - 存量 playerCore='ijk' 读时回落 MPV（仿当年 mdk 退役的
///   读时回落法），且落盘值不被改写；
/// - EroShort 钉站改钉 MPV。
void main() {
  test('枚举只剩三核，没有 ijk', () {
    expect(PlayerCore.values, [
      PlayerCore.exo,
      PlayerCore.mpv,
      PlayerCore.mdk,
    ]);
    expect(
      PlayerCore.values.any((core) => core.id == 'ijk'),
      isFalse,
    );
  });

  test("存量 'ijk' 经 parse 读时回落 MPV", () {
    expect(PlayerCore.parse('ijk'), PlayerCore.mpv);
  });

  test("落盘存的是 'ijk' 时读回 MPV，且落盘值不改写", () async {
    SharedPreferences.setMockInitialValues({'playerCore': 'ijk'});
    final preferences = await SharedPreferences.getInstance();
    expect(PlayerCoreStorage.read(preferences), PlayerCore.mpv);
    // 读时回落不动存储：原值仍是 'ijk'，靠 parse 每次回落。
    expect(preferences.getString('playerCore'), 'ijk');
  });

  test('切核选项只有三核且无 IJK 项', () {
    final options = playerCoreOptions(exoAvailable: true);
    expect(options.length, 3);
    expect(
      options.map((option) => option.core),
      [PlayerCore.exo, PlayerCore.mpv, PlayerCore.mdk],
    );
  });

  test('EroShort 钉站改钉 MPV（原钉 IJK）', () {
    for (final stored in PlayerCore.values) {
      expect(
        effectivePlayerCore(stored: stored, siteId: 'jar:zakatv:EroShort'),
        PlayerCore.mpv,
      );
    }
    expect(pinnedSitePlayerCores, {'jar:zakatv:EroShort': PlayerCore.mpv});
  });
}
