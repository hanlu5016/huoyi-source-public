/// 站点注册表：MDCx 爬虫底账（2026-11-28 拉取 sqzw-x/mdcx
/// master 现行爬虫文件清单，43 个文件归并为 39 个站点条目）
/// ＋调查补充站点＋影视库站点组。设置页的站点勾选、引擎的
/// 适配器装配、报告对账都以这张表为准。
///
/// implemented=false 的只有两类：需要用户令牌的（theporndb）
/// 与调查明确不建议/无数据价值的（javmenu、libredmm、xslist）。
/// liveVerified 只认本机真拉到数据的：thejavdb（全字段 JSON）、
/// dmm 图床（200 且尺寸达标）、javdb（App 接口实拉，见报告）。
library;

/// 站点分组（设置页两组）。
enum SiteGroup {
  /// 番号链组（成人链全部站点＋头像源）。
  codeChain,

  /// 影视库站点组（普通影视链）。
  mediaLibrary,
}

class SiteEntry {
  const SiteEntry({
    required this.id,
    required this.name,
    required this.group,
    required this.implemented,
    required this.defaultOn,
    this.mdcxFile = '',
    this.liveVerified = false,
    this.note = '',
  });

  final String id;
  final String name;
  final SiteGroup group;

  /// 是否已接入适配器（false＝没接，报告里单列原因）。
  final bool implemented;

  /// 预置默认是否勾选（主链勾、冷门不勾）。
  final bool defaultOn;

  /// MDCx 仓库里的爬虫文件名（非 MDCx 站为空）。
  final String mdcxFile;

  /// 本机是否真拉到过数据（不是首页可达，是刮削链实证）。
  final bool liveVerified;

  final String note;
}

const List<SiteEntry> siteRegistry = [
  // ---------------- MDCx 底账（番号链组） ----------------
  SiteEntry(
    id: 'javdb',
    name: 'JavDB（App 签名接口）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'javdb_new.py',
    liveVerified: true,
    note: '免 CF 通道一：App 签名接口直连，复用演员库现行客户端',
  ),
  SiteEntry(
    id: 'dmm',
    name: 'DMM / FANZA',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'dmm_new/',
    liveVerified: true,
    note: '字段最全＋高清图升级（番号→cid 前缀表）',
  ),
  SiteEntry(
    id: 'javbus',
    name: 'JavBus',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'javbus.py',
    note: '本机出口落到人机校验页，全链未验',
  ),
  SiteEntry(
    id: 'javlibrary',
    name: 'JavLibrary',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'javlibrary.py / javlibrary_new.py',
    note: '常遇 CF，未验',
  ),
  SiteEntry(
    id: 'jav321',
    name: 'Jav321',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'jav321.py',
  ),
  SiteEntry(
    id: 'avsox',
    name: 'AVSOX（无码）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'avsox.py',
    note: '免 CF 通道五：镜像 avsox.click 本机可达，刮削未验',
  ),
  SiteEntry(
    id: 'fc2',
    name: 'FC2 官网',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'fc2.py',
    note: '按 FC2 数字 id 直达详情',
  ),
  SiteEntry(
    id: 'fc2ppvdb',
    name: 'FC2PPVDB',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'fc2ppvdb.py',
  ),
  SiteEntry(
    id: 'fc2club',
    name: 'FC2Club',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'fc2club.py',
  ),
  SiteEntry(
    id: 'fc2hub',
    name: 'FC2Hub',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'fc2hub.py',
  ),
  SiteEntry(
    id: 'mgstage',
    name: 'MGStage（素人）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'mgstage.py',
    note: '素人一手源，按番号直达（带年龄验证 Cookie）',
  ),
  SiteEntry(
    id: 'airav',
    name: 'airav（中文标题）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'airav.py',
  ),
  SiteEntry(
    id: 'airav_cc',
    name: 'airav.cc（镜像）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'airav_cc.py',
  ),
  SiteEntry(
    id: 'kin8',
    name: '金8天国（无码）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'kin8.py',
  ),
  SiteEntry(
    id: 'xcity',
    name: 'XCity',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'xcity.py',
  ),
  SiteEntry(
    id: 'cnmdb',
    name: 'CNMDB（国产）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'cnmdb.py',
    note: '国产成人链主站：中文标题检索',
  ),
  SiteEntry(
    id: 'madouqu',
    name: '麻豆区（国产）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'madouqu.py',
  ),
  SiteEntry(
    id: 'mdtv',
    name: '麻豆TV（国产）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'mdtv.py',
  ),
  SiteEntry(
    id: 'guochan',
    name: '国产聚合',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'guochan.py',
  ),
  SiteEntry(
    id: 'hdouban',
    name: 'HDouban',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'hdouban.py',
  ),
  SiteEntry(
    id: 'hscangku',
    name: 'HS 仓库',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'hscangku.py',
  ),
  SiteEntry(
    id: 'iqqtv',
    name: 'IQTV',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'iqqtv.py / iqqtv_new.py',
  ),
  SiteEntry(
    id: 'javday',
    name: 'JavDay',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'javday.py',
  ),
  SiteEntry(
    id: 'freejavbt',
    name: 'FreeJavBT',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'freejavbt.py',
    note: '磁力向站点，元数据薄',
  ),
  SiteEntry(
    id: 'cableav',
    name: 'CableAV',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'cableav.py',
  ),
  SiteEntry(
    id: 'love6',
    name: 'Love6',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'love6.py',
  ),
  SiteEntry(
    id: 'lulubar',
    name: 'Lulubar',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'lulubar.py',
  ),
  SiteEntry(
    id: 'mmtv',
    name: 'MMTV',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'mmtv.py',
  ),
  SiteEntry(
    id: 'avsex',
    name: 'AVSex',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'avsex.py',
  ),
  SiteEntry(
    id: 'mywife',
    name: 'MyWife（素人）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'mywife.py',
  ),
  SiteEntry(
    id: 'official',
    name: '制作商官网（前缀路由）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: 'official.py',
    note: '番号前缀→厂商官网，匹配不到不发请求；在预置主链内（有码/素人链尾），默认开',
  ),
  SiteEntry(
    id: 'prestige',
    name: 'PRESTIGE 官网',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'prestige.py',
    note: '经 official 路由的厂商规格',
  ),
  SiteEntry(
    id: 'dahlia',
    name: 'DAHLIA 官网',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'dahlia.py',
    note: '经 official 路由的厂商规格',
  ),
  SiteEntry(
    id: 'faleno',
    name: 'FALENO 官网',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'faleno.py',
    note: '经 official 路由的厂商规格',
  ),
  SiteEntry(
    id: 'fantastica',
    name: 'FANTASTICA 官网',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'fantastica.py',
    note: '经 official 路由的厂商规格',
  ),
  SiteEntry(
    id: 'giga',
    name: 'GIGA 官网',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'giga.py',
    note: '经 official 路由的厂商规格',
  ),
  SiteEntry(
    id: 'getchu',
    name: 'Getchu（动漫/游戏）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    mdcxFile: 'getchu.py / getchu_dl.py / getchu_dmm.py',
    note: '标题检索，偏动漫与游戏',
  ),
  SiteEntry(
    id: 'theporndb',
    name: 'ThePornDB（欧美）',
    group: SiteGroup.codeChain,
    implemented: false,
    defaultOn: false,
    mdcxFile: 'theporndb.py',
    note: '没有：接口必须带用户 API 令牌，本批未接入',
  ),
  SiteEntry(
    id: 'theporndb_movies',
    name: 'ThePornDB Movies（欧美）',
    group: SiteGroup.codeChain,
    implemented: false,
    defaultOn: false,
    mdcxFile: 'theporndb_movies.py',
    note: '没有：同上，需令牌',
  ),
  // ---------------- 调查补充（非 MDCx） ----------------
  SiteEntry(
    id: 'local',
    name: '本地女优库',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    liveVerified: true,
    note: '链首：零网络，复用演员库导入的工作库',
  ),
  SiteEntry(
    id: 'thejavdb',
    name: 'TheJavDB API',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    liveVerified: true,
    note: '免 CF 通道三：API 化 JavDB 数据，本机实拉全字段',
  ),
  SiteEntry(
    id: 'r18dev',
    name: 'R18.dev',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    mdcxFile: '',
    note: '免 CF 通道四（自称）：DMM 系 JSON API；本机出口回 403，未验',
  ),
  SiteEntry(
    id: 'avwiki',
    name: 'avwiki（素人女优名）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    note: '只补素人真实女优名',
  ),
  SiteEntry(
    id: 'javmenu',
    name: 'JavMenu',
    group: SiteGroup.codeChain,
    implemented: false,
    defaultOn: false,
    note: '没有：调查实证数据质量差、标题插广告，建议不启用',
  ),
  SiteEntry(
    id: 'libredmm',
    name: 'LibreDMM',
    group: SiteGroup.codeChain,
    implemented: false,
    defaultOn: false,
    note: '没有：与 R18.dev 同为 DMM 系 API 化镜像，二选一未接入',
  ),
  SiteEntry(
    id: 'gfriends',
    name: 'gFriends（女优头像）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: true,
    note: 'GitHub 头像仓库直取',
  ),
  SiteEntry(
    id: 'minnano',
    name: 'minnano-av（女优资料）',
    group: SiteGroup.codeChain,
    implemented: true,
    defaultOn: false,
    note: '头像/资料兜底，检索页有挑战保护，未验',
  ),
  SiteEntry(
    id: 'xslist',
    name: 'Xslist',
    group: SiteGroup.codeChain,
    implemented: false,
    defaultOn: false,
    note: '没有：仅作外部 ID 关联，无刮削字段',
  ),
  // ---------------- 影视库站点组 ----------------
  SiteEntry(
    id: 'tmdb',
    name: 'TMDB',
    group: SiteGroup.mediaLibrary,
    implemented: true,
    defaultOn: true,
    note: '普通影视主链，复用现行 TmdbService（含其内部兜底）',
  ),
  SiteEntry(
    id: 'douban',
    name: '豆瓣',
    group: SiteGroup.mediaLibrary,
    implemented: true,
    defaultOn: true,
    note: '中文回退（suggest 接口）；本机出口回 403，未验',
  ),
  SiteEntry(
    id: 'bangumi',
    name: 'Bangumi',
    group: SiteGroup.mediaLibrary,
    implemented: true,
    defaultOn: true,
    note: '动漫/中文回退；本机探测未拿到命中，未验',
  ),
  SiteEntry(
    id: 'tvmaze',
    name: 'TVMaze',
    group: SiteGroup.mediaLibrary,
    implemented: true,
    defaultOn: false,
    note: '欧美剧兜底',
  ),
];

/// 按 id 查注册表条目。
SiteEntry? siteEntryOf(String id) {
  for (final e in siteRegistry) {
    if (e.id == id) return e;
  }
  return null;
}

/// 五条免 CF 直连通道（调查口径，报告对账用）：
/// 1. JavDB App 签名接口（apidd 系，javdb 适配器）；
/// 2. tp.spfcas.com 无水印原图（JavDB 图床原图，封面链）；
/// 3. TheJavDB API（api.thejavdb.net）；
/// 4. R18.dev JSON API；
/// 5. AVSOX/JavBus 免代理镜像（avsox.click / busdmm.shop）。
const List<String> cfFreeChannels = [
  'JavDB App 签名接口',
  'tp.spfcas.com 无水印原图',
  'TheJavDB API',
  'R18.dev JSON API',
  'AVSOX/JavBus 免代理镜像',
];
