/// 站点自动归组：归组不靠人工名单，靠适配器注册时的自描述
/// （主类型＋兼属分型＋字段覆盖＋影视系别）。新适配器只要
/// 如实声明，buildSiteDeclarations 汇总后自动落组；跨型的
/// 按主类型归组、兼属在设置页标注。
library;

import 'scrape_models.dart';

/// 设置页的站点分组（顺序即展示顺序）。
enum ScrapeSiteGroup {
  coded('番号 · 有码'),
  uncensored('番号 · 无码'),
  fc2('FC2'),
  amateur('番号 · 素人'),
  guochan('国产成人'),
  western('欧美'),
  mediaTmdb('影视库 · TMDB 系'),
  mediaDouban('影视库 · 豆瓣系'),
  avatar('女优头像源');

  const ScrapeSiteGroup(this.label);
  final String label;
}

/// 分型中文短名（兼属标注用）。
String kindLabel(ScrapeKind kind) => switch (kind) {
  ScrapeKind.coded => '有码',
  ScrapeKind.uncensored => '无码',
  ScrapeKind.fc2 => 'FC2',
  ScrapeKind.amateur => '素人',
  ScrapeKind.cidJoined => '连写cid',
  ScrapeKind.guochan => '国产',
  ScrapeKind.western => '欧美',
  ScrapeKind.normal => '影视',
  ScrapeKind.unknown => '未识别',
};

/// 一个站点的自描述汇总。
class SiteDeclaration {
  const SiteDeclaration({
    required this.id,
    required this.primaryKind,
    required this.alsoKinds,
    required this.fieldsCovered,
    this.mediaFamily = '',
    this.avatarSource = false,
  });

  final String id;

  /// 主类型（归组依据）。
  final ScrapeKind primaryKind;

  /// 兼属分型（认但非主类型，设置页标注「兼：…」）。
  final Set<ScrapeKind> alsoKinds;

  /// 能提供的字段。
  final Set<String> fieldsCovered;

  /// 影视系别（普通影视再分 TMDB 系/豆瓣系用）。
  final String mediaFamily;

  /// 是否头像源（独立成组）。
  final bool avatarSource;
}

/// 归组判定（纯函数）：头像源独立组；普通影视按系别分
/// TMDB 系/豆瓣系；其余按主类型一组。
ScrapeSiteGroup groupOfDeclaration(SiteDeclaration declaration) {
  if (declaration.avatarSource) return ScrapeSiteGroup.avatar;
  if (declaration.primaryKind == ScrapeKind.normal) {
    return declaration.mediaFamily == 'douban'
        ? ScrapeSiteGroup.mediaDouban
        : ScrapeSiteGroup.mediaTmdb;
  }
  return switch (declaration.primaryKind) {
    ScrapeKind.coded || ScrapeKind.cidJoined => ScrapeSiteGroup.coded,
    ScrapeKind.uncensored => ScrapeSiteGroup.uncensored,
    ScrapeKind.fc2 => ScrapeSiteGroup.fc2,
    ScrapeKind.amateur => ScrapeSiteGroup.amateur,
    ScrapeKind.guochan => ScrapeSiteGroup.guochan,
    ScrapeKind.western => ScrapeSiteGroup.western,
    _ => ScrapeSiteGroup.coded,
  };
}

/// 未接入适配器的站点（注册表里有、适配器表里没有）的兜底
/// 声明：归组照样自动，只是设置页不可勾。
const Map<String, SiteDeclaration> _fallbackDeclarations = {
  'theporndb': SiteDeclaration(
    id: 'theporndb',
    primaryKind: ScrapeKind.western,
    alsoKinds: {},
    fieldsCovered: {'title', 'cover', 'actresses', 'genres'},
  ),
  'theporndb_movies': SiteDeclaration(
    id: 'theporndb_movies',
    primaryKind: ScrapeKind.western,
    alsoKinds: {},
    fieldsCovered: {'title', 'cover', 'actresses', 'genres'},
  ),
  'javmenu': SiteDeclaration(
    id: 'javmenu',
    primaryKind: ScrapeKind.coded,
    alsoKinds: {},
    fieldsCovered: {'title', 'cover'},
  ),
  'libredmm': SiteDeclaration(
    id: 'libredmm',
    primaryKind: ScrapeKind.coded,
    alsoKinds: {},
    fieldsCovered: {'title', 'cover', 'overview', 'actresses'},
  ),
  'gfriends': SiteDeclaration(
    id: 'gfriends',
    primaryKind: ScrapeKind.coded,
    alsoKinds: {},
    fieldsCovered: {'avatar'},
    avatarSource: true,
  ),
  'minnano': SiteDeclaration(
    id: 'minnano',
    primaryKind: ScrapeKind.coded,
    alsoKinds: {},
    fieldsCovered: {'avatar'},
    avatarSource: true,
  ),
  'xslist': SiteDeclaration(
    id: 'xslist',
    primaryKind: ScrapeKind.coded,
    alsoKinds: {},
    fieldsCovered: {},
    avatarSource: true,
  ),
};

/// 汇总全部站点声明：已接入的从适配器自描述生成，未接入的
/// 用兜底声明。返回 id → 声明。
Map<String, SiteDeclaration> buildSiteDeclarations(
  Map<String, ScrapeAdapter> adapters,
) {
  final out = <String, SiteDeclaration>{..._fallbackDeclarations};
  for (final adapter in adapters.values) {
    out[adapter.id] = SiteDeclaration(
      id: adapter.id,
      primaryKind: adapter.primaryKind,
      alsoKinds: adapter.kinds.difference({adapter.primaryKind}),
      fieldsCovered: adapter.fieldsCovered,
      mediaFamily: adapter.mediaFamily,
    );
  }
  return out;
}

/// 按 id 归组（声明表由调用方构建并传入）。
ScrapeSiteGroup groupOfSite(
  String id,
  Map<String, SiteDeclaration> declarations,
) {
  final declaration = declarations[id];
  if (declaration == null) return ScrapeSiteGroup.coded;
  return groupOfDeclaration(declaration);
}
