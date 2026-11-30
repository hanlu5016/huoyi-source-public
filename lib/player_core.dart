import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum PlayerCore {
  exo('exo', 'EXO', 'Media3', 'Android 原生硬解，TV 最流畅'),
  mpv('mpv', 'MPV', 'media_kit', '稳定、功能丰富'),
  // MDK（fvp/libmdk）2026-11-30 恢复入列：魔蚁底子时期被退役
  // （parse 曾把存量 'mdk' 回落 mpv），本批按用户令补回凑四核。
  // 存量迁移是读时回落、从未改写存储值——老用户存的 'mdk'
  // 随枚举恢复自动回到 MDK，不动任何人的现选核。
  mdk('mdk', 'MDK', 'fvp', '软解能力强，格式覆盖广'),
  ijk('ijk', 'IJK', 'ijkplayer', '兼容性强，老片源兜底');

  const PlayerCore(this.id, this.label, this.engine, this.description);

  final String id;
  final String label;
  final String engine;
  final String description;

  String get dialogTitle => '$label ($engine)';

  static PlayerCore parse(String? value) => PlayerCore.values.firstWhere(
    (core) => core.id == value,
    orElse: () => PlayerCore.mpv,
  );
}

/// 按站固定的播放器内核：命中的站永远走指定内核，与全局设置无关；
/// 未命中的站仍走全局设置。只钉用户点名的站，别往里加别的站。
const Map<String, PlayerCore> pinnedSitePlayerCores = {
  'jar:zakatv:EroShort': PlayerCore.ijk,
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
  bool ijkAvailable = false,
  String? ijkDisabledNote,
  bool mdkAvailable = true,
  String? mdkDisabledNote,
}) {
  return PlayerCore.values.map((core) {
    if (core == PlayerCore.exo && !exoAvailable) {
      return PlayerCoreOption(
        core: core,
        enabled: false,
        disabledNote: '仅 Android 可用',
      );
    }
    if (core == PlayerCore.mdk && !mdkAvailable) {
      return PlayerCoreOption(
        core: core,
        enabled: false,
        disabledNote: mdkDisabledNote ?? '仅 Android 可用',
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
  bool ijkAvailable = false,
  String? ijkDisabledNote,
  bool mdkAvailable = true,
  String? mdkDisabledNote,
}) {
  final options = playerCoreOptions(
    exoAvailable: exoAvailable,
    ijkAvailable: ijkAvailable,
    ijkDisabledNote: ijkDisabledNote,
    mdkAvailable: mdkAvailable,
    mdkDisabledNote: mdkDisabledNote,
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
