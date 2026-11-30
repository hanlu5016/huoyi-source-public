import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import 'actress_models.dart';
import 'javdb_api.dart';

/// 演员库列表落盘缓存（2026-11-30 用户令「每次打开演员库都
/// 要重新获取视频列表这个要修复，能每次打开不用重新拉取，
/// 加个刷新按钮」）。
///
/// 定位：作品页各分类第一屏（本地主体＋挂载段＋在线尾段的
/// 第一批合并结果）与名单页三家合并第一屏（本地名单＋JavDB
/// 段＋MissAV 段）取到后落盘，下次打开演员库先出缓存、
/// **不自动重拉**——没有 TTL、没有后台悄悄刷，失效只认两
/// 件事：①用户点「刷新」按钮（页面绕过缓存强取并覆写）；
/// ②key 里的指纹变了（作品 key 含库文件指纹＋挂载集合指
/// 纹，名单 key 含换库/数据代次——导入新库、挂载/取消挂载
/// 都会让旧 key 自然落空）。进程内会话缓存（NvkuEntryCache）
/// 是它上面的一层快路，口径与这里一致（命中不出网）。
///
/// 存储：一份 JSON 文件落应用私有目录（与挂载登记同路
/// 数）。读写全程守卫：文件坏了/解不出就当未命中并顺手清
/// 掉坏项，下次取数成功再写回——缓存损坏自愈，不许把页面
/// 卡死在坏缓存上。
class ActressListDiskCache {
  ActressListDiskCache({Future<Directory> Function()? directoryResolver})
    : _directoryResolver = directoryResolver ?? _defaultDirectory;

  static final ActressListDiskCache instance = ActressListDiskCache();

  static Future<Directory> _defaultDirectory() =>
      getApplicationDocumentsDirectory();

  final Future<Directory> Function() _directoryResolver;

  static const _maxWorksKeys = 12;
  static const _maxRosterKeys = 8;

  Future<File> _file() async {
    final dir = await _directoryResolver();
    return File(p.join(dir.path, 'actress_list_disk_cache.json'));
  }

  /// 内存镜像为准：页面多段结果分多次落盘（本地段先落、
  /// 在线段随后补落），旧式「读文件→改→写文件」两次交错
  /// 时先落的旧包会盖掉后落的新包。现行口径：镜像在加载
  /// 完成后只在同步段内更新（无等待点、天然串行）；落盘
  /// 排队写「执行那一刻的最新镜像」，内容只会是当下或更
  /// 新、永不回退；读只等首次加载、不等落盘队列——落盘
  /// 慢或挂死不许把读写一起拖死。
  Map<String, dynamic>? _mem;
  var _loaded = false;
  Future<Map<String, dynamic>>? _loading;
  Future<void> _fileChain = Future<void>.value();

  Future<Map<String, dynamic>> _loadAll() async {
    if (_loaded) return _mem!;
    final loading = _loading ??= _loadFromFile();
    final all = await loading;
    if (!_loaded) {
      _mem = all;
      _loaded = true;
    }
    return _mem!;
  }

  Future<Map<String, dynamic>> _loadFromFile() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) return decoded;
      }
    } catch (_) {
      // 坏文件当空：后续写入会整份覆写，自愈。
    }
    return <String, dynamic>{};
  }

  /// 排队落盘（调用方不等）：写执行那一刻的最新镜像。
  void _persistSoon() {
    _fileChain = _fileChain.then((_) async {
      try {
        final file = await _file();
        await file.writeAsString(jsonEncode(_mem ?? <String, dynamic>{}));
      } catch (_) {
        // 落不下不挡功能：本次会话内还有进程缓存兜底。
      }
    });
  }

  Map<String, dynamic> _section(
    Map<String, dynamic> all,
    String name,
    int maxKeys,
  ) {
    final raw = all[name];
    final section = raw is Map<String, dynamic>
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    // LRU：按 savedAt 倒序只留最新 maxKeys 个。
    if (section.length > maxKeys) {
      final keys = section.keys.toList()
        ..sort((a, b) {
          final ea = section[a];
          final eb = section[b];
          final ta = ea is Map ? (ea['savedAt'] as num?)?.toInt() ?? 0 : 0;
          final tb = eb is Map ? (eb['savedAt'] as num?)?.toInt() ?? 0 : 0;
          return tb.compareTo(ta);
        });
      for (final key in keys.skip(maxKeys)) {
        section.remove(key);
      }
    }
    all[name] = section;
    return section;
  }

  // —— 作品第一屏 ——

  Future<ActressWorksDiskEntry?> readWorks(String key) async {
    final all = await _loadAll();
    final section = all['works'];
    if (section is! Map<String, dynamic>) return null;
    final raw = section[key];
    if (raw is! Map<String, dynamic>) return null;
    try {
      return ActressWorksDiskEntry.fromJson(raw);
    } catch (_) {
      // 单项坏了：清掉这一项，自愈回落取数。
      section.remove(key);
      _persistSoon();
      return null;
    }
  }

  Future<void> writeWorks(String key, ActressWorksDiskEntry entry) async {
    final all = await _loadAll();
    final section = _section(all, 'works', _maxWorksKeys);
    section[key] = entry.toJson();
    _persistSoon();
  }

  // —— 名单第一屏 ——

  Future<ActressRosterDiskEntry?> readRoster(String key) async {
    final all = await _loadAll();
    final section = all['roster'];
    if (section is! Map<String, dynamic>) return null;
    final raw = section[key];
    if (raw is! Map<String, dynamic>) return null;
    try {
      return ActressRosterDiskEntry.fromJson(raw);
    } catch (_) {
      section.remove(key);
      _persistSoon();
      return null;
    }
  }

  Future<void> writeRoster(String key, ActressRosterDiskEntry entry) async {
    final all = await _loadAll();
    final section = _section(all, 'roster', _maxRosterKeys);
    section[key] = entry.toJson();
    _persistSoon();
  }

  /// 全清（导入新库完成时由页面顺手调一次作双保险；主失效
  /// 口径是 key 指纹，见类注释）。
  Future<void> clearAll() async {
    _mem = <String, dynamic>{};
    _loaded = true;
    _loading = null;
    _fileChain = _fileChain.then((_) async {
      try {
        final file = await _file();
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 删不掉不挡功能：key 指纹已经换了，旧项自然落空。
      }
    });
  }
}

/// 作品第一屏落盘项：合并后的第一屏行（本地主体＋挂载段＋
/// 在线尾段第一批）＋翻页状态＋挂载行的详情重建资料。
class ActressWorksDiskEntry {
  const ActressWorksDiskEntry({
    required this.savedAtMs,
    required this.rows,
    required this.hasMore,
    required this.primaryDone,
    this.mountedRefs = const {},
  });

  final int savedAtMs;
  final List<Drama> rows;

  /// 恢复后还能不能往下翻（主流或任一合并段还有）。
  final bool hasMore;

  /// 主流（本地主体/搜索主流）是否已翻完：恢复后滚动直接
  /// 进合并段续取（段内状态从头走、靠番号去重防重复）。
  final bool primaryDone;

  /// 挂载行（source = 挂载源 id）的详情重建资料，按 Drama
  /// id 索引：进程重启后注册表是空的，点开挂载卡靠这份资
  /// 料重建挂载详情页入参，不用回库里翻行。
  final Map<String, MountedWorkRef> mountedRefs;

  Map<String, dynamic> toJson() => {
    'savedAt': savedAtMs,
    'rows': [for (final row in rows) row.toJson()],
    'hasMore': hasMore,
    'primaryDone': primaryDone,
    if (mountedRefs.isNotEmpty)
      'mounted': {
        for (final e in mountedRefs.entries) e.key: e.value.toJson(),
      },
  };

  factory ActressWorksDiskEntry.fromJson(Map<String, dynamic> json) {
    return ActressWorksDiskEntry(
      savedAtMs: (json['savedAt'] as num?)?.toInt() ?? 0,
      rows: [
        for (final row in json['rows'] as List? ?? const [])
          if (row is Map) Drama.fromJson(Map<String, dynamic>.from(row)),
      ],
      hasMore: json['hasMore'] == true,
      primaryDone: json['primaryDone'] == true,
      mountedRefs: {
        for (final e in (json['mounted'] as Map<String, dynamic>? ?? {}).entries)
          if (e.value is Map)
            e.key: MountedWorkRef.fromJson(
              Map<String, dynamic>.from(e.value as Map),
            ),
      },
    );
  }
}

/// 挂载库一行作品的详情重建资料（挂载详情页入参的原料）。
class MountedWorkRef {
  const MountedWorkRef({
    required this.mountPath,
    required this.mountName,
    required this.rowKey,
    required this.title,
    required this.cover,
    required this.category,
    required this.rawPlay,
    this.code = '',
  });

  final String mountPath;
  final String mountName;
  final String rowKey;
  final String title;
  final String cover;
  final String category;
  final String rawPlay;
  final String code;

  Map<String, dynamic> toJson() => {
    'p': mountPath,
    'n': mountName,
    'k': rowKey,
    't': title,
    'c': cover,
    'g': category,
    'r': rawPlay,
    'd': code,
  };

  factory MountedWorkRef.fromJson(Map<String, dynamic> json) =>
      MountedWorkRef(
        mountPath: json['p'] as String? ?? '',
        mountName: json['n'] as String? ?? '',
        rowKey: json['k'] as String? ?? '',
        title: json['t'] as String? ?? '',
        cover: json['c'] as String? ?? '',
        category: json['g'] as String? ?? '',
        rawPlay: json['r'] as String? ?? '',
        code: json['d'] as String? ?? '',
      );
}

/// 名单第一屏落盘项：三家合并的第一屏快照（本地名单第一
/// 页＋JavDB 段已到手部分＋MissAV 段已到手部分）＋各段翻
/// 页状态。恢复后滚动按状态续翻（在线段续页是翻页取数、
/// 不是打开重拉）。
class ActressRosterDiskEntry {
  const ActressRosterDiskEntry({
    required this.savedAtMs,
    required this.persons,
    required this.hasMore,
    required this.rawOffset,
    this.javdbActors = const [],
    this.javdbPage = 1,
    this.javdbHasMore = true,
    this.missavPersons = const [],
    this.missavPage = 1,
    this.missavHasMore = true,
  });

  final int savedAtMs;
  final List<ActressPerson> persons;
  final bool hasMore;
  final int rawOffset;
  final List<JavdbActor> javdbActors;
  final int javdbPage;
  final bool javdbHasMore;
  final List<RosterPerson> missavPersons;
  final int missavPage;
  final bool missavHasMore;

  Map<String, dynamic> toJson() => {
    'savedAt': savedAtMs,
    'persons': [for (final person in persons) actressPersonToJson(person)],
    'hasMore': hasMore,
    'rawOffset': rawOffset,
    'javdb': [for (final actor in javdbActors) javdbActorToJson(actor)],
    'javdbPage': javdbPage,
    'javdbHasMore': javdbHasMore,
    'missav': [
      for (final person in missavPersons) rosterPersonToJson(person),
    ],
    'missavPage': missavPage,
    'missavHasMore': missavHasMore,
  };

  factory ActressRosterDiskEntry.fromJson(Map<String, dynamic> json) {
    return ActressRosterDiskEntry(
      savedAtMs: (json['savedAt'] as num?)?.toInt() ?? 0,
      persons: [
        for (final row in json['persons'] as List? ?? const [])
          if (row is Map)
            actressPersonFromJson(Map<String, dynamic>.from(row)),
      ],
      hasMore: json['hasMore'] == true,
      rawOffset: (json['rawOffset'] as num?)?.toInt() ?? 0,
      javdbActors: [
        for (final row in json['javdb'] as List? ?? const [])
          if (row is Map) JavdbActor.fromJson(Map<String, dynamic>.from(row)),
      ],
      javdbPage: (json['javdbPage'] as num?)?.toInt() ?? 1,
      javdbHasMore: json['javdbHasMore'] != false,
      missavPersons: [
        for (final row in json['missav'] as List? ?? const [])
          if (row is Map)
            rosterPersonFromJson(Map<String, dynamic>.from(row)),
      ],
      missavPage: (json['missavPage'] as num?)?.toInt() ?? 1,
      missavHasMore: json['missavHasMore'] != false,
    );
  }
}

/// ActressPerson 全字段落盘（名单恢复后点卡进详情页要靠
/// localId/各源身份取数，少一个字段就少一条路，全存）。
Map<String, dynamic> actressPersonToJson(ActressPerson person) => {
  'id': person.localId,
  'name': person.displayName,
  'aliases': person.aliases,
  'sex': person.sex,
  'avatar': person.avatarUrl,
  'tags': person.tags,
  'works': person.worksCount,
  'rosterWorks': person.rosterWorks,
  'fc': person.fromChaoliu,
  'fw': person.fromWhos,
  'fm': person.fromMissav,
  'cid': person.chaoliuId,
  'wid': person.whosSlug,
  'mid': person.missavPath,
  'mrank': person.missavRank,
  'rec': person.recommended,
  'synced': person.filmsSyncedAt,
  'enriched': person.enrichedAt,
  'rating': person.rating,
  'exact': person.exactWorks,
  'about': person.about,
  'wrank': person.whosRank,
};

ActressPerson actressPersonFromJson(Map<String, dynamic> json) =>
    ActressPerson(
      localId: (json['id'] as num?)?.toInt() ?? 0,
      displayName: json['name'] as String? ?? '',
      aliases: [
        for (final v in json['aliases'] as List? ?? const [])
          if (v is String) v,
      ],
      sex: json['sex'] as String? ?? '',
      avatarUrl: json['avatar'] as String? ?? '',
      tags: [
        for (final v in json['tags'] as List? ?? const []) if (v is String) v,
      ],
      worksCount: (json['works'] as num?)?.toInt() ?? 0,
      rosterWorks: (json['rosterWorks'] as num?)?.toInt() ?? 0,
      fromChaoliu: json['fc'] == true,
      fromWhos: json['fw'] == true,
      fromMissav: json['fm'] == true,
      chaoliuId: json['cid'] as String? ?? '',
      whosSlug: json['wid'] as String? ?? '',
      missavPath: json['mid'] as String? ?? '',
      missavRank: (json['mrank'] as num?)?.toInt(),
      recommended: json['rec'] == true,
      filmsSyncedAt: (json['synced'] as num?)?.toInt(),
      enrichedAt: (json['enriched'] as num?)?.toInt(),
      rating: (json['rating'] as num?)?.toDouble(),
      exactWorks: (json['exact'] as num?)?.toInt() ?? 0,
      about: {
        for (final e in (json['about'] as Map<String, dynamic>? ?? {}).entries)
          e.key: e.value?.toString() ?? '',
      },
      whosRank: (json['wrank'] as num?)?.toInt(),
    );

/// JavdbActor 落盘（字段名与 JavdbActor.fromJson 的口径对
/// 齐，恢复直接走 fromJson）。
Map<String, dynamic> javdbActorToJson(JavdbActor actor) => {
  'id': actor.id,
  'name': actor.name,
  'avatar_url': actor.avatarUrl,
  'gender': actor.gender,
  'videos_count': actor.videosCount,
};

/// RosterPerson 落盘（源枚举按名字存）。
Map<String, dynamic> rosterPersonToJson(RosterPerson person) => {
  'src': person.source.name,
  'sid': person.sourceId,
  'name': person.name,
  'sex': person.sex,
  'avatar': person.avatarUrl,
  'tags': person.tags,
  'hint': person.worksHint,
  'rec': person.recommended,
  'rating': person.rating,
  'exact': person.exactWorks,
  'aliases': person.aliases,
  'about': person.about,
};

RosterPerson rosterPersonFromJson(Map<String, dynamic> json) {
  var source = ActressRosterSourceId.missav;
  for (final value in ActressRosterSourceId.values) {
    if (value.name == json['src']) source = value;
  }
  return RosterPerson(
    source: source,
    sourceId: json['sid'] as String? ?? '',
    name: json['name'] as String? ?? '',
    sex: json['sex'] as String? ?? '',
    avatarUrl: json['avatar'] as String? ?? '',
    tags: [
      for (final v in json['tags'] as List? ?? const []) if (v is String) v,
    ],
    worksHint: (json['hint'] as num?)?.toInt() ?? 0,
    recommended: json['rec'] == true,
    rating: (json['rating'] as num?)?.toDouble(),
    exactWorks: (json['exact'] as num?)?.toInt() ?? 0,
    aliases: [
      for (final v in json['aliases'] as List? ?? const []) if (v is String) v,
    ],
    about: {
      for (final e in (json['about'] as Map<String, dynamic>? ?? {}).entries)
        e.key: e.value?.toString() ?? '',
    },
  );
}
