/// 刮后分类归档：分类判定、五家网盘能力表、归档规划。
///
/// 五家能力审计（2026-11-28 二轮，用户令「补上移动」后逐家
/// 补接口）：115（webapi files/add＋files/move）、夸克
/// （drive-pc file＋file/move）、百度（xpan create＋
/// filemanager move）、阿里（OpenAPI openFile/create＋
/// openFile/move）、移动云盘（hcy/file/create＋batchMove，
/// 形态据同源协议公开实现核实）的建夹/移动已沿各自现行
/// 鉴权/域名体系落码，请求构造/返回解析/错误路已夹具验，
/// 真账号实移逐家待真机验。
/// 执行器已注册（CloudDriveEngine.moveFileToCategoryFolder
/// 经 AppRepository 转手进刮削服务）。默认档只走虚拟分类
/// （安全口径见 scrape_settings），用户在设置里选「真实优
/// 先」后能力为 true 的家才真移；仍守硬规则：只移刮成且
/// 分类明确的，未识别永不真实移。
library;

import 'scrape_models.dart';
import 'scrape_settings.dart';

/// 网盘归档能力。
class ProviderArchiveCapability {
  const ProviderArchiveCapability({
    required this.canCreateFolder,
    required this.canMove,
    required this.auditNote,
  });

  final bool canCreateFolder;
  final bool canMove;
  final String auditNote;

  bool get supportsRealArchive => canCreateFolder && canMove;
}

/// 五家网盘能力表（key＝provider id）。canCreateFolder/
/// canMove 只在该家接口已落码时给 true；真账号实移逐家
/// 待真机验（本机无真账号），备注逐家写明。
const Map<String, ProviderArchiveCapability> providerArchiveCapabilities = {
  'pan115': ProviderArchiveCapability(
    canCreateFolder: true,
    canMove: true,
    auditNote: '115：webapi files/add（pid+name）＋files/move（fid+pid）已按 p115client 同族口径落码，夹具验过；真账号实移待真机验',
  ),
  'quark': ProviderArchiveCapability(
    canCreateFolder: true,
    canMove: true,
    auditNote: '夸克：drive-pc 的 POST file（建夹）＋file/move 已落码（同 Cookie 头与 pr/fr 参数），夹具验过；真账号实移待真机验',
  ),
  'baidu': ProviderArchiveCapability(
    canCreateFolder: true,
    canMove: true,
    auditNote: '百度：xpan method=create＋filemanager opera=move（按路径）已落码，夹具验过；真账号实移待真机验',
  ),
  'aliyun': ProviderArchiveCapability(
    canCreateFolder: true,
    canMove: true,
    auditNote: '阿里：OpenAPI openFile/create＋openFile/move 已落码，夹具验过；本家整体标注未实测，真账号实移待真机验',
  ),
  'yun139': ProviderArchiveCapability(
    canCreateFolder: true,
    canMove: true,
    auditNote: '移动云盘139：hcy/file/create（type=folder）＋batchMove（fileIds/toParentFileId）已落码——形态据同源协议公开实现核实、凡人侧同源树同口径，夹具验过；真账号实移待真机验',
  ),
};

/// 从条目源 id 里认出 provider id（源 id 形如 cloud:pan115）。
String providerIdOf(String sourceId) {
  for (final id in providerArchiveCapabilities.keys) {
    if (sourceId.contains(id)) return id;
  }
  return '';
}

/// 分类判定：成人按分型直判；普通影视按媒体类型＋类别词；
/// 判不出回「未识别」。
String decideArchiveCategory({
  required ScrapeKind kind,
  ScrapedMeta? meta,
}) {
  switch (kind) {
    case ScrapeKind.coded:
      return '有码';
    case ScrapeKind.uncensored:
      return '无码';
    case ScrapeKind.fc2:
      return 'FC2';
    case ScrapeKind.amateur:
      return '素人';
    case ScrapeKind.cidJoined:
      return '有码';
    case ScrapeKind.guochan:
      return '国产成人';
    case ScrapeKind.western:
      return '欧美';
    case ScrapeKind.unknown:
      return '未识别';
    case ScrapeKind.normal:
      if (meta == null) return '未识别';
      final genres = meta.genres.join(' ');
      if (genres.contains('纪录') || genres.contains('Documentary')) {
        return '纪录片';
      }
      if (genres.contains('动画') ||
          genres.contains('Animation') ||
          genres.contains('Anime')) {
        return '动漫';
      }
      if (genres.contains('综艺') ||
          genres.contains('真人秀') ||
          genres.contains('Reality') ||
          genres.contains('Talk')) {
        return '综艺';
      }
      if (meta.mediaType == 'tv') return '电视剧';
      if (meta.mediaType == 'movie') return '电影';
      return '未识别';
  }
}

enum ArchiveActionType {
  /// 不归档（模式关/分类未启用）。
  none,

  /// 页内虚拟分类（只记分类，不动网盘文件）。
  virtual,

  /// 真实归档（建夹＋移动，需网盘能力支持）。
  real,
}

class ArchiveAction {
  const ArchiveAction({
    required this.type,
    required this.category,
    required this.reason,
  });

  final ArchiveActionType type;
  final String category;
  final String reason;
}

/// 真实归档执行器（建夹＋移动）。实现已注册：多媒体页装配
/// 刮削服务时注入 _CloudArchiveMover，转手 AppRepository →
/// CloudDriveEngine.moveFileToCategoryFolder（建夹、幂等查
/// 成员、移动、逐条回结果）。能力表里 supportsRealArchive
/// 为 false 的家规划器不会判真，也就不会调到这里。
abstract class ArchiveMover {
  Future<bool> moveToCategory({
    required String providerId,
    required String itemKey,
    required String category,
  });
}

class ArchivePlanner {
  const ArchivePlanner({
    this.capabilities = providerArchiveCapabilities,
  });

  final Map<String, ProviderArchiveCapability> capabilities;

  ArchiveAction plan({
    required String providerId,
    required ScrapeKind kind,
    required ScrapedMeta? meta,
    required ScrapeSettings settings,
  }) {
    final category = decideArchiveCategory(kind: kind, meta: meta);
    if (settings.archiveMode == ArchiveMode.off) {
      return ArchiveAction(
        type: ArchiveActionType.none,
        category: category,
        reason: '归档已关闭',
      );
    }
    if (!settings.archiveCategories.contains(category)) {
      return ArchiveAction(
        type: ArchiveActionType.none,
        category: category,
        reason: '分类未启用',
      );
    }
    // 默认规则：真实移动只移「刮成且分类明确」的；未识别与
    // 没刮成的最多虚拟归类，永不真实移动。
    final canReal =
        settings.archiveMode == ArchiveMode.realFirst &&
        category != '未识别' &&
        meta != null &&
        meta.complete &&
        (capabilities[providerId]?.supportsRealArchive ?? false);
    if (canReal) {
      return ArchiveAction(
        type: ArchiveActionType.real,
        category: category,
        reason: '网盘支持建夹/移动且已刮成、分类明确',
      );
    }
    return ArchiveAction(
      type: ArchiveActionType.virtual,
      category: category,
      reason: settings.archiveMode == ArchiveMode.virtualOnly
          ? '归档模式为仅虚拟'
          : (capabilities[providerId]?.supportsRealArchive ?? false)
          ? '未刮成或分类不明确，只虚拟归类'
          : '该网盘在本应用内无建夹/移动能力，走虚拟分类',
    );
  }
}
