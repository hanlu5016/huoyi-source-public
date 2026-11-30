import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PlayerCore {
  exo('exo', 'EXO', 'Media3', 'Android 原生硬解，TV 最流畅'),
  mpv('mpv', 'MPV', 'media_kit', '稳定、功能丰富'),
  // VLC（libVLC）2026-11-30 播放器全换 OK 阵容新接：FFmpeg
  // 系全软解（音视频全格式），官方构件自带 arm64 原生库。
  // 鸿蒙容器能否加载未验，桥层探活＋菜单置灰＋环内跳过兜底。
  vlc('vlc', 'VLC', 'libVLC', 'FFmpeg 系全软解，格式覆盖最广'),
  // IJK（ijkplayer 0.8.8）2026-11-30 全换 OK 阵容回归：同日
  // 早前曾因原生库在用户机（鸿蒙容器）加载不了被整套删除，
  // 本次按用户令回归，但探活＋置灰同批落地——探不过菜单
  // 置灰、回退环自动跳过，存量 'ijk' 探不过时读时回落 MPV。
  ijk('ijk', 'IJK', 'ijkplayer', '老牌软解核，怪流兼容好');
  // MDK（fvp/libmdk）2026-11-30 全换撤除：枚举摘除、桥/面/
  // 插件/依赖整套摘（见 ok_player_swap 报告）。存量
  // playerCore='mdk' 在 parse 里读时映射到 VLC（接它末位兜底
  // 角色的那一核），落盘不改写。

  const PlayerCore(this.id, this.label, this.engine, this.description);

  final String id;
  final String label;
  final String engine;
  final String description;

  String get dialogTitle => '$label ($engine)';

  static PlayerCore parse(String? value) {
    // MDK 撤除迁移：存量 'mdk' 读时映射 VLC（落盘不改写）。
    if (value == 'mdk') return PlayerCore.vlc;
    return PlayerCore.values.firstWhere(
      (core) => core.id == value,
      orElse: () => PlayerCore.mpv,
    );
  }
}

/// 按站固定的播放器内核：命中的站永远走指定内核，与全局设置无关；
/// 未命中的站仍走全局设置。只钉用户点名的站，别往里加别的站。
const Map<String, PlayerCore> pinnedSitePlayerCores = {
  // 原钉 IJK，2026-11-30 改钉 MPV：该站短片源一直由 MPV 兜底
  // 在播，钉它不改变实播路径。IJK 同日晚间随全换回归后此钉
  // 仍保持 MPV 不动（用户令）。
  'jar:zakatv:EroShort': PlayerCore.mpv,
};

PlayerCore effectivePlayerCore({
  required PlayerCore stored,
  String? siteId,
}) {
  if (siteId != null) {
    final pinned = pinnedSitePlayerCores[siteId];
    if (pinned != null) return pinned;
  }
  return stored;
}

class PlayerCoreOption {
  const PlayerCoreOption({
    required this.core,
    required this.enabled,
    this.disabledNote,
  });

  final PlayerCore core;
  final bool enabled;
  final String? disabledNote;
}

List<PlayerCoreOption> playerCoreOptions({
  required bool exoAvailable,
  bool vlcAvailable = true,
  String? vlcDisabledNote,
  bool ijkAvailable = true,
  String? ijkDisabledNote,
}) {
  return PlayerCore.values.map((core) {
    if (core == PlayerCore.exo && !exoAvailable) {
      return PlayerCoreOption(
        core: core,
        enabled: false,
        disabledNote: '仅 Android 可用',
      );
    }
    if (core == PlayerCore.vlc && !vlcAvailable) {
      return PlayerCoreOption(
        core: core,
        enabled: false,
        disabledNote: vlcDisabledNote ?? '仅 Android 可用',
      );
    }
    if (core == PlayerCore.ijk && !ijkAvailable) {
      return PlayerCoreOption(
        core: core,
        enabled: false,
        disabledNote: ijkDisabledNote ?? '仅 Android 可用',
      );
    }
    return PlayerCoreOption(core: core, enabled: true);
  }).toList();
}

class PlayerCoreBadge extends StatelessWidget {
  const PlayerCoreBadge({super.key, required this.core, required this.onTap});

  final PlayerCore core;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 弱化样式（2026-11-29 播放器界面改版）：这块角标是常驻
    // 提示不是操作主角——字号 12→10.5、底色 .45→.36、描边
    // .25→.14、内边距收紧，落在亮底色（如内嵌页面的米色
    // 信箱区）上不再是一块抢眼的灰疙瘩；点按切核行为不变。
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.36),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Text(
            core.label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
        ),
      ),
    );
  }
}

class PlayerCoreStorage {
  static const String key = 'playerCore';

  static PlayerCore read(SharedPreferences preferences) =>
      PlayerCore.parse(preferences.getString(key));

  static Future<void> write(SharedPreferences preferences, PlayerCore core) =>
      preferences.setString(key, core.id);
}

Future<PlayerCore?> showPlayerCoreDialog(
  BuildContext context,
  PlayerCore current, {
  required bool exoAvailable,
  bool vlcAvailable = true,
  String? vlcDisabledNote,
  bool ijkAvailable = true,
  String? ijkDisabledNote,
}) {
  final options = playerCoreOptions(
    exoAvailable: exoAvailable,
    vlcAvailable: vlcAvailable,
    vlcDisabledNote: vlcDisabledNote,
    ijkAvailable: ijkAvailable,
    ijkDisabledNote: ijkDisabledNote,
  );
  return showDialog<PlayerCore>(
    context: context,
    builder: (context) {
      final theme = Theme.of(context);
      return AlertDialog(
        title: const Text('切换播放器内核'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: options.map((option) {
            final selected = option.core == current;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
                color: selected
                    ? theme.colorScheme.primaryContainer
                    : theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: option.enabled
                      ? () => Navigator.of(context).pop(option.core)
                      : null,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: selected
                            ? theme.colorScheme.primary
                            : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                option.core.dialogTitle,
                                style: theme.textTheme.titleMedium,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                option.enabled
                                    ? option.core.description
                                    : (option.disabledNote ?? ''),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (selected)
                          Icon(
                            Icons.check_circle,
                            color: theme.colorScheme.primary,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      );
    },
  );
}
