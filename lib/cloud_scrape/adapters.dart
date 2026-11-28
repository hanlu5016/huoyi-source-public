/// 手写适配器：本地女优库、JavDB App 接口、TheJavDB、R18.dev、
/// DMM（cid 高清图＋详情页）、TMDB、豆瓣、Bangumi、TVMaze、
/// 女优头像（gFriends/minnano）。网页规格站见 adapters_generic。
library;

import '../actress/actress_database.dart';
import '../actress/actress_film_library.dart';
import '../actress/actress_json_fallback.dart';
import '../actress/javdb_api.dart';
import '../tmdb/tmdb_config.dart';
import '../tmdb/tmdb_service.dart';
import 'cid_map.dart';
import 'html_extract.dart';
import 'scrape_http.dart';
import 'scrape_models.dart';

const _adultKinds = {
  ScrapeKind.coded,
  ScrapeKind.uncensored,
  ScrapeKind.fc2,
  ScrapeKind.amateur,
  ScrapeKind.cidJoined,
};

/// 本地女优库：复用演员库导入的工作库按番号查（零网络）。
/// 库没导入/打不开时回 null，链自动落到下一站。
class LocalLibraryAdapter extends ScrapeAdapter {
  LocalLibraryAdapter({FilmLibraryService? filmLibrary})
    : _filmLibrary = filmLibrary;

  FilmLibraryService? _filmLibrary;
  FilmLibraryService get _film => _filmLibrary ??= FilmLibraryService(
    database: SqfliteActressDatabase.instance,
  );

  @override
  String get id => 'local';

  @override
  Set<ScrapeKind> get kinds => _adultKinds;
  @override
  ScrapeKind get primaryKind => ScrapeKind.coded;

  @override
  Set<String> get fieldsCovered => {
    'title',
    'cover',
    'overview',
    'actresses',
    'avatar',
    'director',
    'releaseDate',
    'genres',
  };


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (!query.hasCode) return null;
    try {
      final entries = await _film.entriesForCodes([query.code]);
      final slug = filmSlugCode(query.code);
      if (slug.isEmpty) return null;
      for (final entry in entries) {
        if (filmSlugCode(entry.vodId) != slug &&
            filmSlugCode(entry.vodCode) != slug) {
          continue;
        }
        return _fromEntry(entry, query.code);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  ScrapedMeta _fromEntry(ActressJsonEntry entry, String code) {
    final actresses = entry.vodActor
        .split(RegExp(r'[,、/]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    return ScrapedMeta(
      code: code,
      title: entry.vodName,
      overview: entry.vodContent,
      coverUrl: entry.vodPic,
      actresses: actresses,
      actressAvatars: entry.vodActressPic.isNotEmpty && actresses.isNotEmpty
          ? {actresses.first: entry.vodActressPic}
          : const {},
      director: entry.vodDirector,
      releaseDate: entry.vodPubdate,
      year: entry.vodYear,
      genres: entry.typeName.isEmpty ? const [] : [entry.typeName],
    );
  }
}

/// JavDB App 签名接口：复用演员库现行客户端（免 CF 通道一；
/// 封面走 tp.spfcas.com 无水印原图＝通道二）。番号精确相等
/// 才认，不拿相近番号冒充。
class JavdbAppAdapter extends ScrapeAdapter {
  JavdbAppAdapter({JavdbApiClient? client}) : _client = client;

  JavdbApiClient? _client;
  JavdbApiClient get client => _client ??= JavdbApiClient();

  @override
  String get id => 'javdb';

  @override
  Set<ScrapeKind> get kinds => _adultKinds;
  @override
  ScrapeKind get primaryKind => ScrapeKind.coded;

  @override
  Set<String> get fieldsCovered => {
    'title',
    'originalTitle',
    'cover',
    'stills',
    'actresses',
    'avatar',
    'director',
    'maker',
    'label',
    'series',
    'releaseDate',
    'runtime',
    'genres',
    'rating',
    'ratingCount',
  };


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (!query.hasCode) return null;
    final wanted = query.code.trim().toUpperCase();
    final movies = await client.searchMovies(query.code);
    JavdbMovie? hit;
    for (final movie in movies) {
      if (movie.number.trim().toUpperCase() == wanted) {
        hit = movie;
        break;
      }
    }
    if (hit == null) return null;
    JavdbMovieExtra extra = const JavdbMovieExtra();
    try {
      extra = await client.movieExtra(hit.id);
    } catch (_) {
      // 详情失败不拖垮列表字段。
    }
    var maker = '', label = '', series = '', director = '';
    for (final (tag, value) in extra.extraInfo) {
      if (tag.contains('导演') || tag.contains('監督')) director = value;
      if (tag.contains('制作') || tag.contains('メーカー')) maker = value;
      if (tag.contains('发行') || tag.contains('レーベル')) label = value;
      if (tag.contains('系列') || tag.contains('シリーズ')) series = value;
    }
    final scoreText = extra.score.isNotEmpty ? extra.score : hit.score;
    return ScrapedMeta(
      code: query.code,
      title: hit.title,
      originalTitle: extra.originTitle,
      coverUrl: extra.poster.isNotEmpty ? extra.poster : hit.poster,
      stills: extra.stills.isNotEmpty ? extra.stills : hit.previewImages,
      actresses: [for (final a in extra.actors) a.name],
      actressAvatars: {
        for (final a in extra.actors)
          if (a.avatarUrl.isNotEmpty) a.name: a.avatarUrl,
      },
      director: director,
      maker: maker,
      label: label,
      series: series,
      releaseDate: hit.releaseDate,
      runtimeMinutes: hit.durationMinutes,
      genres: extra.tags,
      rating: double.tryParse(scoreText) ?? 0,
      ratingCount: extra.scoreCount,
    );
  }
}

/// TheJavDB API（免 CF 通道三）：GET /v1/movies/{番号} 直回
/// 全字段 JSON（2026-11-28 本机实拉 SSIS-001 验证字段形态）。
class TheJavdbAdapter extends ScrapeAdapter {
  TheJavdbAdapter(this._http);
  final ScrapeHttp _http;

  @override
  String get id => 'thejavdb';

  @override
  Set<ScrapeKind> get kinds => _adultKinds;
  @override
  ScrapeKind get primaryKind => ScrapeKind.coded;

  @override
  Set<String> get fieldsCovered => {
    'title',
    'overview',
    'cover',
    'actresses',
    'director',
    'maker',
    'label',
    'series',
    'releaseDate',
    'runtime',
    'genres',
    'rating',
  };


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (!query.hasCode) return null;
    final data = await _http.getJson(
      Uri.parse(
        'https://api.thejavdb.net/v1/movies/${Uri.encodeComponent(query.code)}',
      ),
    );
    if (data is! Map<String, dynamic>) return null;
    String str(String key) => data[key]?.toString() ?? '';
    List<String> strList(String key) => data[key] is List
        ? [for (final e in data[key] as List) e.toString()]
        : const [];
    final universal = str('universal_id');
    if (universal.isNotEmpty &&
        universal.toUpperCase() != query.code.toUpperCase()) {
      return null;
    }
    return ScrapedMeta(
      code: query.code,
      title: str('title'),
      overview: str('description'),
      coverUrl: str('fullcover_url'),
      actresses: strList('actresses'),
      director: strList('directors').isEmpty
          ? ''
          : strList('directors').first,
      maker: str('maker'),
      label: str('label'),
      series: str('series'),
      releaseDate: str('release_date'),
      runtimeMinutes: (data['duration'] as num?)?.toInt() ?? 0,
      genres: strList('genres'),
      rating:
          double.tryParse(str('score')) ?? double.tryParse(str('rating')) ?? 0,
    );
  }
}

/// R18.dev（DMM 系 JSON API）：本机出口回 403、字段形态未
/// 实证，解析按 DMM 系常见键名宽容取，命中与否待真机验。
class R18DevAdapter extends ScrapeAdapter {
  R18DevAdapter(this._http);
  final ScrapeHttp _http;

  @override
  String get id => 'r18dev';

  @override
  Set<ScrapeKind> get kinds => _adultKinds;
  @override
  ScrapeKind get primaryKind => ScrapeKind.coded;

  @override
  Set<String> get fieldsCovered => {
    'title',
    'overview',
    'cover',
    'actresses',
    'director',
    'maker',
    'label',
    'series',
    'releaseDate',
    'runtime',
    'genres',
  };


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (!query.hasCode) return null;
    final data = await _http.getJson(
      Uri.parse(
        'https://r18.dev/videos/vod/movies/detail/-/dvd_id=${Uri.encodeComponent(query.code)}/json',
      ),
    );
    if (data is! Map<String, dynamic>) return null;
    String pick(List<String> keys) {
      for (final key in keys) {
        final v = data[key];
        if (v != null && v.toString().isNotEmpty) return v.toString();
      }
      return '';
    }

    List<String> names(String key) {
      final v = data[key];
      if (v is List) {
        return [
          for (final e in v)
            if (e is Map && e['name'] != null)
              e['name'].toString()
            else if (e is String)
              e,
        ];
      }
      return const [];
    }

    var cover = pick(['poster_url', 'cover_url', 'image_url']);
    final images = data['images'];
    if (cover.isEmpty && images is Map) {
      cover =
          images['poster']?.toString() ?? images['cover']?.toString() ?? '';
    }
    return ScrapedMeta(
      code: query.code,
      title: pick(['title', 'name']),
      overview: pick(['description', 'comment', 'synopsis']),
      coverUrl: cover,
      actresses: names('actresses'),
      director: names('directors').isEmpty ? '' : names('directors').first,
      maker: pick(['maker', 'studio']),
      label: pick(['label']),
      series: pick(['series']),
      releaseDate: pick(['release_date', 'releaseDate']),
      runtimeMinutes:
          int.tryParse(pick(['runtime', 'duration'])) ?? 0,
      genres: names('genres'),
    );
  }
}

/// DMM：番号→cid 推高清图（封面/横版/剧照，地址形态已实证），
/// 详情页能取到时再补字段（网页版需日本 IP，本机多半取不到，
/// 图不依赖页面、照常回）。
class DmmAdapter extends ScrapeAdapter {
  DmmAdapter(this._http);
  final ScrapeHttp _http;

  @override
  String get id => 'dmm';

  @override
  Set<ScrapeKind> get kinds => _adultKinds;
  @override
  ScrapeKind get primaryKind => ScrapeKind.coded;

  @override
  Set<String> get fieldsCovered => {
    'cover',
    'fanart',
    'stills',
    'title',
    'overview',
    'releaseDate',
    'maker',
    'label',
    'series',
    'director',
  };


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    final cid = query.cid.isNotEmpty ? query.cid : codeToCid(query.code);
    if (cid.isEmpty) return null;
    var meta = ScrapedMeta(
      code: query.code,
      coverUrl: dmmPosterUrl(cid),
      fanartUrl: dmmFanartUrl(cid),
      stills: [for (var i = 1; i <= 5; i++) dmmFanartUrl(cid, index: i)],
    );
    final html = await _http.getText(
      Uri.parse('https://www.dmm.co.jp/digital/videoa/-/detail/=/cid=$cid/'),
    );
    if (html != null) {
      final text = htmlToText(html);
      meta = meta.copyWith(
        title: cleanPageTitle(
          metaContent(html, 'og:title'),
          code: query.code,
        ),
        overview: metaContent(html, 'og:description'),
        releaseDate: labeledValue(text, ['発売日', '配信開始日']),
        maker: labeledValue(text, ['メーカー', '制作商']),
        label: labeledValue(text, ['レーベル', '系列']),
        series: labeledValue(text, ['シリーズ']),
        director: labeledValue(text, ['監督', '导演']),
      );
    }
    return meta;
  }
}

/// TMDB（普通影视主链）：复用现行 TmdbService（含其 TVMaze/
/// Bangumi 内部兜底与缓存），转成统一元数据。
class TmdbAdapter extends ScrapeAdapter {
  TmdbAdapter({TmdbService? service, TmdbConfig? config})
    : _service = service,
      _config = config;

  TmdbService? _service;
  TmdbConfig? _config;

  @override
  String get id => 'tmdb';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.normal};
  @override
  String get mediaFamily => 'tmdb';

  @override
  Set<String> get fieldsCovered => {
    'title',
    'originalTitle',
    'overview',
    'cover',
    'fanart',
    'actresses',
    'releaseDate',
    'year',
    'runtime',
    'rating',
    'mediaType',
  };


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (query.searchTitle.isEmpty) return null;
    final service = _service ?? TmdbService.instance;
    final meta = await service.fetchMetadata(
      title: query.searchTitle,
      year: query.year.isEmpty ? null : query.year,
    );
    if (meta == null) return null;
    final config = _config ?? await TmdbConfig.load();
    return ScrapedMeta(
      title: meta.title,
      originalTitle: meta.originalTitle,
      overview: meta.overview,
      coverUrl: meta.posterUrl(config),
      fanartUrl: meta.backdropUrl(config),
      actresses: [for (final c in meta.cast) c.name],
      releaseDate: meta.year,
      year: meta.year,
      runtimeMinutes: meta.runtime,
      rating: meta.voteAverage ?? 0,
      mediaType: meta.mediaType,
    );
  }
}

/// 豆瓣（中文回退）：suggest 接口回标题/年份/海报（小图，
/// 过不过占位图过滤由引擎按宽度口径裁）。本机 403 未验。
class DoubanAdapter extends ScrapeAdapter {
  DoubanAdapter(this._http);
  final ScrapeHttp _http;

  @override
  String get id => 'douban';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.normal};
  @override
  String get mediaFamily => 'douban';

  @override
  Set<String> get fieldsCovered =>
      {'title', 'originalTitle', 'cover', 'year', 'mediaType'};


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (query.searchTitle.isEmpty) return null;
    final data = await _http.getJson(
      Uri.parse(
        'https://movie.douban.com/j/subject_suggest?q=${Uri.encodeComponent(query.searchTitle)}',
      ),
      headers: {'Referer': 'https://movie.douban.com/'},
    );
    if (data is! List || data.isEmpty) return null;
    for (final row in data) {
      if (row is! Map) continue;
      final title = row['title']?.toString() ?? '';
      if (title.isEmpty) continue;
      final year = row['year']?.toString() ?? '';
      if (query.year.isNotEmpty && year.isNotEmpty && year != query.year) {
        continue;
      }
      return ScrapedMeta(
        title: title,
        originalTitle: row['sub_title']?.toString() ?? '',
        coverUrl: row['img']?.toString() ?? '',
        year: year,
        releaseDate: year,
        mediaType: row['type']?.toString() == 'tv' ? 'tv' : 'movie',
      );
    }
    return null;
  }
}

/// Bangumi（动漫/中文回退）：旧版检索接口，与 TmdbService 内
/// 部兜底同路；本机探测未拿到命中，未验。
class BangumiAdapter extends ScrapeAdapter {
  BangumiAdapter(this._http);
  final ScrapeHttp _http;

  @override
  String get id => 'bangumi';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.normal};
  @override
  String get mediaFamily => 'douban';

  @override
  Set<String> get fieldsCovered =>
      {'title', 'originalTitle', 'cover', 'mediaType'};


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (query.searchTitle.isEmpty) return null;
    final data = await _http.getJson(
      Uri.parse(
        'https://api.bgm.tv/search/subject/${Uri.encodeComponent(query.searchTitle)}?type=2&responseGroup=small',
      ),
    );
    if (data is! Map<String, dynamic>) return null;
    final list = data['list'];
    if (list is! List || list.isEmpty) return null;
    for (final row in list) {
      if (row is! Map) continue;
      final nameCn = row['name_cn']?.toString() ?? '';
      final name = row['name']?.toString() ?? '';
      if (nameCn.isEmpty && name.isEmpty) continue;
      final images = row['images'];
      return ScrapedMeta(
        title: nameCn.isNotEmpty ? nameCn : name,
        originalTitle: name,
        coverUrl: images is Map
            ? (images['large']?.toString() ??
                  images['medium']?.toString() ??
                  '')
            : '',
        mediaType: 'tv',
      );
    }
    return null;
  }
}

/// TVMaze（欧美剧兜底）。
class TvMazeAdapter extends ScrapeAdapter {
  TvMazeAdapter(this._http);
  final ScrapeHttp _http;

  @override
  String get id => 'tvmaze';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.normal};
  @override
  String get mediaFamily => 'tmdb';

  @override
  Set<String> get fieldsCovered =>
      {'title', 'overview', 'cover', 'year', 'releaseDate', 'mediaType'};


  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (query.searchTitle.isEmpty) return null;
    final data = await _http.getJson(
      Uri.parse(
        'https://api.tvmaze.com/search/shows?q=${Uri.encodeComponent(query.searchTitle)}',
      ),
    );
    if (data is! List || data.isEmpty) return null;
    for (final row in data) {
      if (row is! Map) continue;
      final show = row['show'];
      if (show is! Map) continue;
      final name = show['name']?.toString() ?? '';
      if (name.isEmpty) continue;
      final premiered = show['premiered']?.toString() ?? '';
      final image = show['image'];
      return ScrapedMeta(
        title: name,
        overview: htmlToText(show['summary']?.toString() ?? ''),
        coverUrl: image is Map
            ? (image['original']?.toString() ??
                  image['medium']?.toString() ??
                  '')
            : '',
        year: premiered.length >= 4 ? premiered.substring(0, 4) : '',
        releaseDate: premiered,
        mediaType: 'tv',
      );
    }
    return null;
  }
}

/// 女优头像补链：JavDB 演员头像之外，gFriends（GitHub 仓库
/// 索引直取）→ minnano 顺序补，只补缺的、最多补前 3 名。
class ActressAvatarResolver {
  ActressAvatarResolver(this._http);
  final ScrapeHttp _http;

  Map<String, String>? _gfriendsIndex;

  Future<Map<String, String>> resolve(
    List<String> actresses,
    Map<String, String> existing,
  ) async {
    final out = {...existing};
    final missing = actresses.where((n) => !out.containsKey(n)).take(3);
    for (final name in missing) {
      final url =
          await _gfriendsAvatar(name) ?? await _minnanoAvatar(name);
      if (url != null && url.isNotEmpty) out[name] = url;
    }
    return out;
  }

  Future<String?> _gfriendsAvatar(String name) async {
    try {
      _gfriendsIndex ??= await _loadGfriendsIndex();
      return _gfriendsIndex?[name];
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> _loadGfriendsIndex() async {
    final data = await _http.getJson(
      Uri.parse(
        'https://raw.githubusercontent.com/gfriends/gfriends/master/Filetree.json',
      ),
    );
    final out = <String, String>{};
    if (data is List) {
      for (final path in data) {
        final p = path.toString();
        final base = p.split('/').last;
        final name = base.replaceAll(RegExp(r'\.(jpg|png|jpeg)$'), '');
        if (name.isNotEmpty) {
          out[name] =
              'https://raw.githubusercontent.com/gfriends/gfriends/master/$p';
        }
      }
    }
    return out;
  }

  Future<String?> _minnanoAvatar(String name) async {
    final html = await _http.getText(
      Uri.parse(
        'https://minnano-av.com/search?q=${Uri.encodeComponent(name)}',
      ),
    );
    if (html == null) return null;
    final img = RegExp(
      r"""<img[^>]+src=["']([^"']*(?:actress|avatar)[^"']*)["']""",
      caseSensitive: false,
    ).firstMatch(html);
    return img?.group(1);
  }
}
