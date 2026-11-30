/// 刮削设置：出厂预置档随包、用户改动落盘、恢复默认一键
/// 回到预置值。设置页打开就是已设好的值，不需要用户先调。
///
/// 预置口径：主链站点全勾、冷门不勾；常用归档分类默认启用
/// （欧美链未接入令牌，分类默认不勾）；自动刮开、成人链开、
/// 国产链开、封面高清升级开；归档模式「真实优先」——但真实
/// 移动只在网盘能力支持且刮成＋分类明确时发生（见归档规划）。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'mdcx_checklist.dart';
import 'scrape_models.dart';
import 'site_declarations.dart';

/// 归档模式。
enum ArchiveMode {
  /// 不归档。
  off,

  /// 只做页内虚拟分类，不动网盘文件。
  virtualOnly,

  /// 支持建夹/移动的网盘走真实归档，其余虚拟分类。
  realFirst,
}

/// 归档分类（预置文件夹名，顺序即设置页与筛选行顺序）。
const List<String> archiveCategoryNames = [
  '电影',
  '电视剧',
  '动漫',
  '纪录片',
  '综艺',
  '有码',
  '无码',
  'FC2',
  '国产成人',
  '欧美',
  '素人',
  '未识别',
];

/// 默认启用的归档分类：常用全开；欧美链需令牌未接入，默认
/// 不勾（勾上也只会虚拟归类，见报告）。
const Set<String> defaultArchiveCategories = {
  '电影',
  '电视剧',
  '动漫',
  '纪录片',
  '综艺',
  '有码',
  '无码',
  'FC2',
  '国产成人',
  '素人',
  '未识别',
};

/// 各分型的有序站点链（预置值；引擎按此顺序回退，站点被
/// 设置页取消勾选时跳过）。
Map<ScrapeKind, List<String>> defaultChains() => {
  ScrapeKind.coded: [
    'local',
    'javdb',
    'thejavdb',
    'dmm',
    'r18dev',
    'javbus',
    'javlibrary',
    'jav321',
    'airav',
    'hdouban',
    'iqqtv',
    'javday',
    'hscangku',
    'freejavbt',
    'cableav',
    'avsex',
    'xcity',
    'official',
  ],
  ScrapeKind.uncensored: [
    'local',
    'javdb',
    'avsox',
    'thejavdb',
    'javbus',
    'kin8',
    'official',
    'airav',
    'javlibrary',
    'lulubar',
  ],
  ScrapeKind.fc2: [
    'local',
    'fc2',
    'fc2ppvdb',
    'fc2club',
    'fc2hub',
    'javdb',
    'avsox',
  ],
  ScrapeKind.amateur: [
    'local',
    'mgstage',
    'mywife',
    'javdb',
    'thejavdb',
    'avwiki',
    'dmm',
    'official',
  ],
  ScrapeKind.cidJoined: [
    'dmm',
    'local',
    'javdb',
    'thejavdb',
    'r18dev',
    'javbus',
    'javlibrary',
  ],
  ScrapeKind.guochan: [
    'cnmdb',
    'madouqu',
    'mdtv',
    'guochan',
    'hdouban',
    'lulubar',
    'love6',
    'mmtv',
  ],
  ScrapeKind.western: ['theporndb'],
  ScrapeKind.normal: ['tmdb', 'douban', 'bangumi', 'tvmaze'],
  ScrapeKind.unknown: [],
};

/// 字段级优先级（预置值）：每个字段一条站点序，合并时按序
/// 取第一个非空。分工据调查：封面/剧照优先 DMM 高清、中文
/// 标题 JavDB、简介 DMM 系、评分 JavDB、女优头像另走头像链。
Map<String, List<String>> defaultFieldPriorities() => {
  'cover': [
    'dmm',
    'thejavdb',
    'javdb',
    'local',
    'r18dev',
    'tmdb',
    'douban',
    'bangumi',
    'javbus',
    'avsox',
    'mgstage',
    'cnmdb',
  ],
  'fanart': ['dmm', 'javdb', 'thejavdb'],
  'stills': ['dmm', 'javdb', 'thejavdb'],
  'title': [
    'javdb',
    'thejavdb',
    'dmm',
    'local',
    'airav',
    'cnmdb',
    'tmdb',
    'douban',
  ],
  'originalTitle': ['dmm', 'thejavdb', 'javdb'],
  'overview': ['thejavdb', 'dmm', 'r18dev', 'local', 'tmdb', 'douban', 'bangumi'],
  'actresses': ['javdb', 'thejavdb', 'dmm', 'local', 'avwiki', 'mgstage'],
  'director': ['dmm', 'thejavdb', 'local'],
  'maker': ['dmm', 'thejavdb', 'javdb', 'local'],
  'label': ['dmm', 'thejavdb', 'javdb'],
  'series': ['dmm', 'thejavdb', 'javdb', 'local'],
  'releaseDate': ['dmm', 'thejavdb', 'javdb', 'local'],
  'runtime': ['thejavdb', 'dmm', 'javdb', 'local'],
  'genres': ['dmm', 'thejavdb', 'javdb', 'tmdb'],
  'rating': ['javdb', 'thejavdb'],
  'ratingCount': ['javdb', 'thejavdb'],
  'year': ['tmdb', 'douban', 'bangumi'],
  'mediaType': ['tmdb', 'bangumi'],
};

class ScrapeSettings {
  ScrapeSettings({
    this.autoScrape = true,
    // 网盘自动整理（2026-11-30 用户令）：识别成功的视频自
    // 动归入「媒体库/女优专辑/番号夹」，用户亲令的常开行
    // 为（与广告自动处置同口径），设置里可关。
    this.autoOrganize = true,
    this.adultChainEnabled = true,
    this.guochanChainEnabled = true,
    this.coverUpgradeEnabled = true,
    // 安全口径（2026-11-28 二轮）：真实归档默认关——不默认搬
    // 用户网盘里的文件；出厂档只做页内虚拟分类，用户在设置
    // 里主动选「真实优先」后，能力支持的家才真移。存量用户
    // 已存的档（若曾选过真实优先）按存档走，不被默认值覆盖。
    this.archiveMode = ArchiveMode.virtualOnly,
    Map<String, bool>? siteEnabled,
    Map<String, bool>? groupEnabled,
    Set<String>? archiveCategories,
    Map<ScrapeKind, List<String>>? chains,
    Map<String, List<String>>? fieldPriorities,
    this.requestTimeoutSeconds = 12,
    this.totalBudgetSeconds = 45,
    this.maxAdaptersPerScrape = 8,
    this.concurrency = 2,
    this.positiveCacheTtlHours = 168,
    this.negativeCacheTtlMinutes = 60,
    this.placeholderMinWidth = 700,
    this.hostMinIntervalMs = 800,
    this.tmdbLanguage = 'zh-CN',
  }) : siteEnabled = siteEnabled ?? defaultSiteEnabled(),
       groupEnabled = groupEnabled ?? defaultGroupEnabled(),
       archiveCategories = archiveCategories ?? {...defaultArchiveCategories},
       chains = chains ?? defaultChains(),
       fieldPriorities = fieldPriorities ?? defaultFieldPriorities();

  bool autoScrape;
  bool autoOrganize;
  bool adultChainEnabled;
  bool guochanChainEnabled;
  bool coverUpgradeEnabled;
  ArchiveMode archiveMode;

  /// 站点勾选（id → 是否启用）。未接入的站点恒不可勾。
  Map<String, bool> siteEnabled;

  /// 站点分组整组启停（组名 → 是否启用，组名见
  /// ScrapeSiteGroup）。站点生效＝单站勾选且所在组启用。
  Map<String, bool> groupEnabled;

  /// 启用的归档分类名集合。
  Set<String> archiveCategories;

  Map<ScrapeKind, List<String>> chains;
  Map<String, List<String>> fieldPriorities;

  int requestTimeoutSeconds;
  int totalBudgetSeconds;
  int maxAdaptersPerScrape;
  int concurrency;
  int positiveCacheTtlHours;
  int negativeCacheTtlMinutes;
  int placeholderMinWidth;
  int hostMinIntervalMs;
  String tmdbLanguage;

  /// 出厂预置档。
  factory ScrapeSettings.defaults() => ScrapeSettings();

  /// 站点默认勾选：已接入且注册表标默认开的才勾。
  static Map<String, bool> defaultSiteEnabled() => {
    for (final e in siteRegistry) e.id: e.implemented && e.defaultOn,
  };

  /// 分组默认全开（整组关是用户级动作，预置不关任何组）。
  static Map<String, bool> defaultGroupEnabled() => {
    for (final g in ScrapeSiteGroup.values) g.name: true,
  };

  bool groupOn(ScrapeSiteGroup group) => groupEnabled[group.name] ?? true;

  bool siteOn(String id) {
    final entry = siteEntryOf(id);
    if (entry == null || !entry.implemented) return false;
    return siteEnabled[id] ?? entry.defaultOn;
  }

  Map<String, dynamic> toJson() => {
    'autoScrape': autoScrape,
    'autoOrganize': autoOrganize,
    'adultChainEnabled': adultChainEnabled,
    'guochanChainEnabled': guochanChainEnabled,
    'coverUpgradeEnabled': coverUpgradeEnabled,
    'archiveMode': archiveMode.name,
    'siteEnabled': siteEnabled,
    'groupEnabled': groupEnabled,
    'archiveCategories': archiveCategories.toList(),
    'chains': {
      for (final e in chains.entries) e.key.name: e.value,
    },
    'fieldPriorities': fieldPriorities,
    'requestTimeoutSeconds': requestTimeoutSeconds,
    'totalBudgetSeconds': totalBudgetSeconds,
    'maxAdaptersPerScrape': maxAdaptersPerScrape,
    'concurrency': concurrency,
    'positiveCacheTtlHours': positiveCacheTtlHours,
    'negativeCacheTtlMinutes': negativeCacheTtlMinutes,
    'placeholderMinWidth': placeholderMinWidth,
    'hostMinIntervalMs': hostMinIntervalMs,
    'tmdbLanguage': tmdbLanguage,
  };

  factory ScrapeSettings.fromJson(Map<String, dynamic> json) {
    final d = ScrapeSettings.defaults();
    Map<String, bool> boolMap(Object? v, Map<String, bool> base) {
      final out = {...base};
      if (v is Map) {
        for (final e in v.entries) {
          out[e.key.toString()] = e.value == true;
        }
      }
      return out;
    }

    Map<String, bool> siteMap(Object? v) => boolMap(v, d.siteEnabled);

    Map<ScrapeKind, List<String>> chainMap(Object? v) {
      final out = defaultChains();
      if (v is Map) {
        for (final e in v.entries) {
          final kind = ScrapeKind.values.asNameMap()[e.key.toString()];
          if (kind != null && e.value is List) {
            out[kind] = [for (final x in e.value as List) x.toString()];
          }
        }
      }
      return out;
    }

    Map<String, List<String>> prioMap(Object? v) {
      final out = defaultFieldPriorities();
      if (v is Map) {
        for (final e in v.entries) {
          if (e.value is List) {
            out[e.key.toString()] = [
              for (final x in e.value as List) x.toString(),
            ];
          }
        }
      }
      return out;
    }

    int intOr(Object? v, int fallback) =>
        v is num ? v.toInt() : (int.tryParse('${v ?? ''}') ?? fallback);

    return ScrapeSettings(
      autoScrape: json['autoScrape'] != false,
      autoOrganize: json['autoOrganize'] != false,
      adultChainEnabled: json['adultChainEnabled'] != false,
      guochanChainEnabled: json['guochanChainEnabled'] != false,
      coverUpgradeEnabled: json['coverUpgradeEnabled'] != false,
      archiveMode:
          ArchiveMode.values.asNameMap()[json['archiveMode']?.toString()] ??
          ArchiveMode.virtualOnly,
      siteEnabled: siteMap(json['siteEnabled']),
      groupEnabled: boolMap(json['groupEnabled'], d.groupEnabled),
      archiveCategories: json['archiveCategories'] is List
          ? {
              for (final x in json['archiveCategories'] as List) x.toString(),
            }
          : {...defaultArchiveCategories},
      chains: chainMap(json['chains']),
      fieldPriorities: prioMap(json['fieldPriorities']),
      requestTimeoutSeconds: intOr(json['requestTimeoutSeconds'], 12),
      totalBudgetSeconds: intOr(json['totalBudgetSeconds'], 45),
      maxAdaptersPerScrape: intOr(json['maxAdaptersPerScrape'], 8),
      concurrency: intOr(json['concurrency'], 2),
      positiveCacheTtlHours: intOr(json['positiveCacheTtlHours'], 168),
      negativeCacheTtlMinutes: intOr(json['negativeCacheTtlMinutes'], 60),
      placeholderMinWidth: intOr(json['placeholderMinWidth'], 700),
      hostMinIntervalMs: intOr(json['hostMinIntervalMs'], 800),
      tmdbLanguage: json['tmdbLanguage']?.toString() ?? 'zh-CN',
    );
  }
}

/// 设置落盘（SharedPreferences，用户改完即存）。
class ScrapeSettingsStore {
  static const _key = 'cloud_scrape_settings_v1';

  static Future<ScrapeSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return ScrapeSettings.defaults();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return ScrapeSettings.fromJson(decoded);
      }
    } catch (_) {
      // 存档损坏：回预置档，不让设置把刮削整条链带崩。
    }
    return ScrapeSettings.defaults();
  }

  static Future<void> save(ScrapeSettings settings) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(settings.toJson()));
  }

  /// 恢复默认：落盘一份全新预置档并返回它。
  static Future<ScrapeSettings> restoreDefaults() async {
    final defaults = ScrapeSettings.defaults();
    await save(defaults);
    return defaults;
  }
}
