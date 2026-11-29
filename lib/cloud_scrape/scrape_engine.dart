/// 刮削引擎：按分型取有序站点链、逐站回退收集、按字段级
/// 优先级合并；封面做 DMM 高清升级与占位图过滤（宽≥700）。
library;

import 'adapters.dart';
import 'adapters_generic.dart';
import 'cid_map.dart';
import 'scrape_http.dart';
import 'scrape_models.dart';
import 'scrape_settings.dart';
import 'site_declarations.dart';

/// 字段级合并（纯函数，可测）：每个字段按优先级表取第一个
/// 非空值，并记来源。优先级表没覆盖的适配器按链序补在后面。
ScrapedMeta mergeByPriority(
  Map<String, ScrapedMeta> results,
  Map<String, List<String>> priorities,
  List<String> chainOrder, {
  required String code,
}) {
  List<String> orderFor(String field) {
    final seen = <String>{};
    return [
      for (final id in [...?priorities[field], ...chainOrder])
        if (seen.add(id) && results.containsKey(id)) id,
    ];
  }

  T pick<T>(String field, T Function(ScrapedMeta) get, bool Function(T) has) {
    for (final id in orderFor(field)) {
      final value = get(results[id]!);
      if (has(value)) return value;
    }
    return get(ScrapedMeta(code: code));
  }

  String pickStr(String field, String Function(ScrapedMeta) get) =>
      pick<String>(field, get, (v) => v.isNotEmpty);

  final sources = <String, String>{};
  void note(String field, Object? value) {
    if (value == null) return;
    if (value is String && value.isEmpty) return;
    if (value is List && value.isEmpty) return;
    if (value is num && value == 0) return;
    for (final id in orderFor(field)) {
      final meta = results[id]!;
      final dynamic v = switch (field) {
        'title' => meta.title,
        'originalTitle' => meta.originalTitle,
        'overview' => meta.overview,
        'cover' => meta.coverUrl,
        'fanart' => meta.fanartUrl,
        'stills' => meta.stills,
        'actresses' => meta.actresses,
        'director' => meta.director,
        'maker' => meta.maker,
        'label' => meta.label,
        'series' => meta.series,
        'releaseDate' => meta.releaseDate,
        'runtime' => meta.runtimeMinutes,
        'genres' => meta.genres,
        'rating' => meta.rating,
        'ratingCount' => meta.ratingCount,
        'year' => meta.year,
        'mediaType' => meta.mediaType,
        _ => null,
      };
      if (v == value || (v is List && value is List && v.length == value.length && v.toString() == value.toString())) {
        sources[field] = id;
        return;
      }
    }
  }

  final title = pickStr('title', (m) => m.title);
  final originalTitle = pickStr('originalTitle', (m) => m.originalTitle);
  final overview = pickStr('overview', (m) => m.overview);
  final cover = pickStr('cover', (m) => m.coverUrl);
  final fanart = pickStr('fanart', (m) => m.fanartUrl);
  final stills = pick<List<String>>('stills', (m) => m.stills, (v) => v.isNotEmpty);
  final actresses = pick<List<String>>(
    'actresses',
    (m) => m.actresses,
    (v) => v.isNotEmpty,
  );
  final director = pickStr('director', (m) => m.director);
  final maker = pickStr('maker', (m) => m.maker);
  final label = pickStr('label', (m) => m.label);
  final series = pickStr('series', (m) => m.series);
  final releaseDate = pickStr('releaseDate', (m) => m.releaseDate);
  final runtime = pick<int>('runtime', (m) => m.runtimeMinutes, (v) => v > 0);
  final genres = pick<List<String>>('genres', (m) => m.genres, (v) => v.isNotEmpty);
  final rating = pick<double>('rating', (m) => m.rating, (v) => v > 0);
  final ratingCount = pick<int>('ratingCount', (m) => m.ratingCount, (v) => v > 0);
  final year = pickStr('year', (m) => m.year);
  final mediaType = pickStr('mediaType', (m) => m.mediaType);

  // 头像按 actresses 的优先级序逐名合并（先到先得）。
  final avatars = <String, String>{};
  for (final id in orderFor('actresses')) {
    for (final e in results[id]!.actressAvatars.entries) {
      avatars.putIfAbsent(e.key, () => e.value);
    }
  }

  note('title', title);
  note('originalTitle', originalTitle);
  note('overview', overview);
  note('cover', cover);
  note('fanart', fanart);
  note('stills', stills);
  note('actresses', actresses);
  note('director', director);
  note('maker', maker);
  note('label', label);
  note('series', series);
  note('releaseDate', releaseDate);
  note('runtime', runtime);
  note('genres', genres);
  note('rating', rating);
  note('ratingCount', ratingCount);
  note('year', year);
  note('mediaType', mediaType);

  return ScrapedMeta(
    code: code,
    title: title,
    originalTitle: originalTitle,
    overview: overview,
    coverUrl: cover,
    fanartUrl: fanart,
    stills: stills,
    actresses: actresses,
    actressAvatars: avatars,
    director: director,
    maker: maker,
    label: label,
    series: series,
    releaseDate: releaseDate,
    runtimeMinutes: runtime,
    genres: genres,
    rating: rating,
    ratingCount: ratingCount,
    year: year,
    mediaType: mediaType,
    fieldSources: sources,
  );
}

/// 装配全部适配器（id → 适配器）。未接入的注册表站点不在此
/// 表里，引擎自动跳过。
Map<String, ScrapeAdapter> buildAdapters(ScrapeHttp http) {
  final adapters = <String, ScrapeAdapter>{
    'local': LocalLibraryAdapter(),
    'javdb': JavdbAppAdapter(),
    'thejavdb': TheJavdbAdapter(http),
    'r18dev': R18DevAdapter(http),
    'dmm': DmmAdapter(http),
    'tmdb': TmdbAdapter(),
    'douban': DoubanAdapter(http),
    'bangumi': BangumiAdapter(http),
    'tvmaze': TvMazeAdapter(http),
    'official': OfficialAdapter(http),
  };
  for (final spec in genericSpecs.values) {
    adapters[spec.id] = GenericSiteAdapter(spec, http);
  }
  return adapters;
}

class ScrapeEngine {
  ScrapeEngine({
    required this.http,
    required this.settings,
    Map<String, ScrapeAdapter>? adapters,
  }) : adapters = adapters ?? buildAdapters(http),
       _avatarResolver = ActressAvatarResolver(http) {
    declarations = buildSiteDeclarations(this.adapters);
  }

  final ScrapeHttp http;
  final ScrapeSettings settings;
  final Map<String, ScrapeAdapter> adapters;

  /// 站点自描述汇总（自动归组）：整组关掉的组，链上站点
  /// 全部跳过。
  late final Map<String, SiteDeclaration> declarations;
  final ActressAvatarResolver _avatarResolver;

  static const _adultKinds = {
    ScrapeKind.coded,
    ScrapeKind.uncensored,
    ScrapeKind.fc2,
    ScrapeKind.amateur,
    ScrapeKind.cidJoined,
  };

  /// 跑一条链。返回合并结果（可能不完整）；整条链无一家有
  /// 任何字段时回 null。
  Future<ScrapedMeta?> scrape(ScrapeQuery query) async {
    if (query.kind == ScrapeKind.unknown) return null;
    if (_adultKinds.contains(query.kind) && !settings.adultChainEnabled) {
      return null;
    }
    if (query.kind == ScrapeKind.guochan && !settings.guochanChainEnabled) {
      return null;
    }
    final chain = (settings.chains[query.kind] ?? const <String>[])
        .where(
          (id) =>
              settings.siteOn(id) &&
              settings.groupOn(groupOfSite(id, declarations)) &&
              adapters.containsKey(id) &&
              adapters[id]!.kinds.contains(query.kind),
        )
        .toList();
    if (chain.isEmpty) return null;

    final results = <String, ScrapedMeta>{};
    final startedAt = DateTime.now();
    var tried = 0;
    for (final id in chain) {
      if (tried >= settings.maxAdaptersPerScrape) break;
      if (DateTime.now().difference(startedAt).inSeconds >
          settings.totalBudgetSeconds) {
        break;
      }
      tried++;
      try {
        final meta = await adapters[id]!
            .fetch(query)
            .timeout(Duration(seconds: settings.requestTimeoutSeconds));
        if (meta != null) results[id] = meta;
      } catch (_) {
        // 单站失败/超时：继续回退下一站。
      }
      final merged = mergeByPriority(
        results,
        settings.fieldPriorities,
        chain,
        code: query.code,
      );
      if (_richEnough(merged, query.kind)) break;
    }
    if (results.isEmpty) return null;
    var merged = mergeByPriority(
      results,
      settings.fieldPriorities,
      chain,
      code: query.code,
    );

    merged = await _upgradeCover(merged, query);
    merged = await _validateCover(merged, results, chain);
    merged = await _fillAvatars(merged);
    return merged;
  }

  /// 富集早停：门槛已过且关键字段齐，不再往下打扰链上站点。
  bool _richEnough(ScrapedMeta meta, ScrapeKind kind) {
    if (!meta.complete) return false;
    if (kind == ScrapeKind.normal) return meta.overview.isNotEmpty;
    return meta.overview.isNotEmpty &&
        meta.actresses.isNotEmpty &&
        meta.rating > 0;
  }

  /// 封面高清升级：有 cid 且当前封面不是 DMM 时，探 DMM 大图
  /// 能用就换（封面链口径：优先 DMM 高清）。
  ///
  /// 升级只对「已有且本身合格」的封面做：现封面为空不凭 cid
  /// 猜图（没封面就是没刮成，门槛口径）；现封面过不了占位
  /// 过滤时不升级，留给 [_validateCover] 按优先级回退换站
  /// 或清空——拿 DMM 猜图盖掉无效封面会把小图/占位图的问题
  /// 藏起来（引擎测试钉死这三条口径）。
  Future<ScrapedMeta> _upgradeCover(ScrapedMeta meta, ScrapeQuery query) async {
    if (!settings.coverUpgradeEnabled) return meta;
    if (meta.coverUrl.isEmpty) return meta;
    final cid = query.cid.isNotEmpty ? query.cid : codeToCid(query.code);
    if (cid.isEmpty) return meta;
    final candidate = dmmPosterUrl(cid);
    if (meta.coverUrl == candidate) return meta;
    if (!await http.acceptCover(
      meta.coverUrl,
      minWidth: settings.placeholderMinWidth,
    )) {
      return meta;
    }
    if (await http.acceptCover(
      candidate,
      minWidth: settings.placeholderMinWidth,
    )) {
      return meta.copyWith(
        coverUrl: candidate,
        fieldSources: {...meta.fieldSources, 'cover': 'dmm'},
      );
    }
    return meta;
  }

  /// 封面占位过滤：最终封面探宽小于阈值就按优先级在已收集
  /// 结果里换下一张；全军覆没则清空封面（门槛自然不过，
  /// 不拿小图/占位图冒充刮成）。
  Future<ScrapedMeta> _validateCover(
    ScrapedMeta meta,
    Map<String, ScrapedMeta> results,
    List<String> chain,
  ) async {
    if (meta.coverUrl.isEmpty) return meta;
    if (await http.acceptCover(
      meta.coverUrl,
      minWidth: settings.placeholderMinWidth,
    )) {
      return meta;
    }
    final order = <String>{...?settings.fieldPriorities['cover'], ...chain};
    var probes = 0;
    for (final id in order) {
      if (probes >= 3) break;
      final candidate = results[id]?.coverUrl ?? '';
      if (candidate.isEmpty || candidate == meta.coverUrl) continue;
      probes++;
      if (await http.acceptCover(
        candidate,
        minWidth: settings.placeholderMinWidth,
      )) {
        return meta.copyWith(
          coverUrl: candidate,
          fieldSources: {...meta.fieldSources, 'cover': id},
        );
      }
    }
    return meta.copyWith(coverUrl: '');
  }

  /// 女优头像补链（gFriends/minnano）：只补缺的。
  Future<ScrapedMeta> _fillAvatars(ScrapedMeta meta) async {
    if (meta.actresses.isEmpty) return meta;
    final missing = meta.actresses
        .where((n) => !meta.actressAvatars.containsKey(n))
        .toList();
    if (missing.isEmpty) return meta;
    if (!settings.groupOn(ScrapeSiteGroup.avatar)) return meta;
    if (!settings.siteOn('gfriends') && !settings.siteOn('minnano')) {
      return meta;
    }
    try {
      final filled = await _avatarResolver.resolve(
        meta.actresses,
        meta.actressAvatars,
      );
      return meta.copyWith(actressAvatars: filled);
    } catch (_) {
      return meta;
    }
  }
}
