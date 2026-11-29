/// 网盘刮削数据模型：分型、元数据、适配器接口。
///
/// 刮削口径（据 2026-11-28 站点刮削开源调查）：以番号为钥匙、
/// 先按形态分型、每型一条有序站点链回退、多站结果按字段级
/// 优先级合并；成功门槛＝封面＋标题齐才算刮成，缺一律不算。
library;

/// 文件名分型。
enum ScrapeKind {
  /// 有码（标准字母-数字番号）。
  coded,

  /// 无码（无码厂牌番号或日期型番号）。
  uncensored,

  /// FC2（FC2-PPV-数字）。
  fc2,

  /// 素人（MGStage 数字前缀系列等）。
  amateur,

  /// 连写 cid（文件名直接是 DMM cid 形态，如 midv00123）。
  cidJoined,

  /// 国产成人（无番号，厂牌词/中文标题识别，独立链）。
  guochan,

  /// 欧美（厂牌词识别，指纹/标题型，本批链受限）。
  western,

  /// 普通影视（片名识别，走 TMDB 主链）。
  normal,

  /// 识别不出（不刮、不动）。
  unknown,
}

/// 一条刮削查询：分类器从文件名拆出的全部钥匙。
class ScrapeQuery {
  const ScrapeQuery({
    required this.rawName,
    required this.kind,
    this.code = '',
    this.cid = '',
    this.searchTitle = '',
    this.year = '',
    this.season,
    this.episode,
  });

  /// 原始文件名/文件夹名。
  final String rawName;
  final ScrapeKind kind;

  /// 归一番号（大写带横杠，如 SSIS-001；国产/普通为空）。
  final String code;

  /// DMM cid（连写形或由番号推导，见 cid_map）。
  final String cid;

  /// 标题检索词（国产/欧美/普通影视用）。
  final String searchTitle;

  final String year;
  final int? season;
  final int? episode;

  bool get hasCode => code.isNotEmpty;
}

/// 刮削元数据（字段级合并的产物）。空串/空表＝没刮到，
/// 界面与归档都不得把空当有。
class ScrapedMeta {
  const ScrapedMeta({
    this.code = '',
    this.title = '',
    this.originalTitle = '',
    this.overview = '',
    this.coverUrl = '',
    this.fanartUrl = '',
    this.stills = const [],
    this.actresses = const [],
    this.actressAvatars = const {},
    this.director = '',
    this.maker = '',
    this.label = '',
    this.series = '',
    this.releaseDate = '',
    this.runtimeMinutes = 0,
    this.genres = const [],
    this.rating = 0,
    this.ratingCount = 0,
    this.year = '',
    this.mediaType = '',
    this.fieldSources = const {},
  });

  final String code;
  final String title;
  final String originalTitle;
  final String overview;
  final String coverUrl;
  final String fanartUrl;
  final List<String> stills;
  final List<String> actresses;

  /// 女优名 → 头像地址（gFriends/minnano/JavDB 演员头像）。
  final Map<String, String> actressAvatars;
  final String director;
  final String maker;
  final String label;
  final String series;
  final String releaseDate;
  final int runtimeMinutes;
  final List<String> genres;

  /// 评分（0＝没刮到）；ratingCount 为评分人数。
  final double rating;
  final int ratingCount;

  /// 普通影视用：年份与媒体类型（movie/tv）。
  final String year;
  final String mediaType;

  /// 字段 → 提供该字段的适配器 id（合并留痕，界面可展示来源）。
  final Map<String, String> fieldSources;

  /// 成功门槛：封面＋标题齐。
  bool get complete => title.isNotEmpty && coverUrl.isNotEmpty;

  ScrapedMeta copyWith({
    String? code,
    String? title,
    String? originalTitle,
    String? overview,
    String? coverUrl,
    String? fanartUrl,
    List<String>? stills,
    List<String>? actresses,
    Map<String, String>? actressAvatars,
    String? director,
    String? maker,
    String? label,
    String? series,
    String? releaseDate,
    int? runtimeMinutes,
    List<String>? genres,
    double? rating,
    int? ratingCount,
    String? year,
    String? mediaType,
    Map<String, String>? fieldSources,
  }) {
    return ScrapedMeta(
      code: code ?? this.code,
      title: title ?? this.title,
      originalTitle: originalTitle ?? this.originalTitle,
      overview: overview ?? this.overview,
      coverUrl: coverUrl ?? this.coverUrl,
      fanartUrl: fanartUrl ?? this.fanartUrl,
      stills: stills ?? this.stills,
      actresses: actresses ?? this.actresses,
      actressAvatars: actressAvatars ?? this.actressAvatars,
      director: director ?? this.director,
      maker: maker ?? this.maker,
      label: label ?? this.label,
      series: series ?? this.series,
      releaseDate: releaseDate ?? this.releaseDate,
      runtimeMinutes: runtimeMinutes ?? this.runtimeMinutes,
      genres: genres ?? this.genres,
      rating: rating ?? this.rating,
      ratingCount: ratingCount ?? this.ratingCount,
      year: year ?? this.year,
      mediaType: mediaType ?? this.mediaType,
      fieldSources: fieldSources ?? this.fieldSources,
    );
  }

  Map<String, dynamic> toJson() => {
    'code': code,
    'title': title,
    'originalTitle': originalTitle,
    'overview': overview,
    'coverUrl': coverUrl,
    'fanartUrl': fanartUrl,
    'stills': stills,
    'actresses': actresses,
    'actressAvatars': actressAvatars,
    'director': director,
    'maker': maker,
    'label': label,
    'series': series,
    'releaseDate': releaseDate,
    'runtimeMinutes': runtimeMinutes,
    'genres': genres,
    'rating': rating,
    'ratingCount': ratingCount,
    'year': year,
    'mediaType': mediaType,
    'fieldSources': fieldSources,
  };

  factory ScrapedMeta.fromJson(Map<String, dynamic> json) {
    List<String> strList(Object? v) =>
        v is List ? [for (final e in v) e.toString()] : const [];
    Map<String, String> strMap(Object? v) => v is Map
        ? {for (final e in v.entries) e.key.toString(): e.value.toString()}
        : const {};
    return ScrapedMeta(
      code: json['code']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      originalTitle: json['originalTitle']?.toString() ?? '',
      overview: json['overview']?.toString() ?? '',
      coverUrl: json['coverUrl']?.toString() ?? '',
      fanartUrl: json['fanartUrl']?.toString() ?? '',
      stills: strList(json['stills']),
      actresses: strList(json['actresses']),
      actressAvatars: strMap(json['actressAvatars']),
      director: json['director']?.toString() ?? '',
      maker: json['maker']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      series: json['series']?.toString() ?? '',
      releaseDate: json['releaseDate']?.toString() ?? '',
      runtimeMinutes: (json['runtimeMinutes'] as num?)?.toInt() ?? 0,
      genres: strList(json['genres']),
      rating: (json['rating'] as num?)?.toDouble() ?? 0,
      ratingCount: (json['ratingCount'] as num?)?.toInt() ?? 0,
      year: json['year']?.toString() ?? '',
      mediaType: json['mediaType']?.toString() ?? '',
      fieldSources: strMap(json['fieldSources']),
    );
  }
}

/// 站点适配器统一接口。fetch 返回 null＝本站没刮到（不是错误），
/// 抛错由引擎按失败处理、继续走链下一站。
///
/// 自描述（自动归组用）：每个适配器声明自己认的分型
/// [kinds]、主类型 [primaryKind]、能给的字段 [fieldsCovered]、
/// 影视系别 [mediaFamily]；设置页与注册表据此自动归组，
/// 新适配器只要如实声明就自动进组，不靠人工排序。
abstract class ScrapeAdapter {
  /// 与站点注册表（mdcx_checklist）一致的 id。
  String get id;

  /// 本站认的分型。
  Set<ScrapeKind> get kinds;

  /// 主类型（归组依据）：跨型适配器归到主类型组，其余分型
  /// 在设置页标为「兼属」。默认按 [defaultPrimaryKind] 推。
  ScrapeKind get primaryKind => defaultPrimaryKind(kinds);

  /// 本站能提供的元数据字段名（设置页展示、归组留痕）。
  Set<String> get fieldsCovered => const {'title', 'cover'};

  /// 影视系别：'tmdb'（TMDB 系）/ 'douban'（豆瓣系）/ ''（非
  /// 影视库站点）。普通影视分型靠它再分 TMDB 系与豆瓣系两组。
  String get mediaFamily => '';

  Future<ScrapedMeta?> fetch(ScrapeQuery query);
}

/// 主类型默认推导序：身份性最强的分型优先（国产/FC2/素人
/// 身份明确，排在通用有码前；连写 cid 本质是有码的另一种
/// 钥匙，排有码后）。
const List<ScrapeKind> primaryKindPrecedence = [
  ScrapeKind.guochan,
  ScrapeKind.fc2,
  ScrapeKind.amateur,
  ScrapeKind.coded,
  ScrapeKind.cidJoined,
  ScrapeKind.uncensored,
  ScrapeKind.western,
  ScrapeKind.normal,
];

ScrapeKind defaultPrimaryKind(Set<ScrapeKind> kinds) {
  for (final kind in primaryKindPrecedence) {
    if (kinds.contains(kind)) return kind;
  }
  return ScrapeKind.normal;
}
