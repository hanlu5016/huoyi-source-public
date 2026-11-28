/// 通用网页规格适配器：一张站点规格表驱动——详情直达或
/// 搜索页找详情链接，再从详情页提取 og/JSON-LD/标签字段。
/// 每站的字段精度不如手写适配器，但链回退与字段合并由引擎
/// 统一兜底；本站没提全不影响别站补字段。
library;

import 'html_extract.dart';
import 'scrape_http.dart';
import 'scrape_models.dart';

/// 站点规格。URL 模板占位符：{code} 番号、{codeLower} 小写
/// 番号、{num} 番号纯数字段、{cid}、{title} 检索标题（已编码）。
class SiteSpec {
  const SiteSpec({
    required this.id,
    required this.kinds,
    this.detailUrl,
    this.searchUrl,
    this.detailLinkPattern,
    this.headers,
    this.titleSearch = false,
    this.primary,
    this.mediaFamily = '',
  });

  final String id;
  final Set<ScrapeKind> kinds;

  /// 主类型（自动归组用）：跨型规格显式声明主类型，如 avsox
  /// 主无码、lulubar 主有码；为空时按默认序推导。
  final ScrapeKind? primary;

  /// 影视系别（getchu 等普通影视规格用）。
  final String mediaFamily;

  /// 详情页直达模板（有则不用搜索）。
  final String? detailUrl;

  /// 搜索页模板（直达没有时用）。
  final String? searchUrl;

  /// 搜索页里挑详情链接的正则（对 href 匹配）；为空时取第一
  /// 个含番号段的链接。
  final String? detailLinkPattern;

  final Map<String, String>? headers;

  /// 检索词用标题而非番号（国产站）。
  final bool titleSearch;

  String _fill(String template, ScrapeQuery query) {
    final num = query.code.replaceAll(RegExp(r'[^0-9]'), '');
    return template
        .replaceAll('{code}', Uri.encodeComponent(query.code))
        .replaceAll('{codeLower}', Uri.encodeComponent(query.code.toLowerCase()))
        .replaceAll('{num}', num)
        .replaceAll('{cid}', Uri.encodeComponent(query.cid))
        .replaceAll(
          '{title}',
          Uri.encodeComponent(
            query.searchTitle.isNotEmpty ? query.searchTitle : query.code,
          ),
        );
  }

  String? detailUri(ScrapeQuery query) =>
      detailUrl == null ? null : _fill(detailUrl!, query);

  String? searchUri(ScrapeQuery query) =>
      searchUrl == null ? null : _fill(searchUrl!, query);
}

/// 通用规格适配器。
class GenericSiteAdapter extends ScrapeAdapter {
  GenericSiteAdapter(this.spec, this._http);

  final SiteSpec spec;
  final ScrapeHttp _http;

  @override
  String get id => spec.id;

  @override
  Set<ScrapeKind> get kinds => spec.kinds;

  @override
  ScrapeKind get primaryKind => spec.primary ?? defaultPrimaryKind(spec.kinds);

  @override
  String get mediaFamily => spec.mediaFamily;

  @override
  Set<String> get fieldsCovered => const {
    'title',
    'cover',
    'overview',
    'actresses',
    'maker',
    'label',
    'series',
    'director',
    'releaseDate',
    'runtime',
  };

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (!spec.titleSearch && !query.hasCode) return null;
    if (spec.titleSearch && query.searchTitle.isEmpty && !query.hasCode) {
      return null;
    }
    String? pageUrl = spec.detailUri(query);
    String? html;
    if (pageUrl != null) {
      html = await _http.getText(Uri.parse(pageUrl), headers: spec.headers);
    }
    if (html == null) {
      final search = spec.searchUri(query);
      if (search == null) return null;
      final searchHtml = await _http.getText(
        Uri.parse(search),
        headers: spec.headers,
      );
      if (searchHtml == null) return null;
      // 搜索页本身带卡片图时先记一笔（详情进不去也有封面候选）。
      final cardMeta = _extract(searchHtml, search, query);
      pageUrl = _pickDetailLink(searchHtml, search, query);
      if (pageUrl == null) return cardMeta.complete ? cardMeta : null;
      html = await _http.getText(Uri.parse(pageUrl), headers: spec.headers);
      if (html == null) return cardMeta.complete ? cardMeta : null;
    }
    final meta = _extract(html, pageUrl!, query);
    return meta.title.isEmpty && meta.coverUrl.isEmpty ? null : meta;
  }

  String? _pickDetailLink(String html, String base, ScrapeQuery query) {
    final hrefs = RegExp(
      r"""href=["']([^"']+)["']""",
      caseSensitive: false,
    ).allMatches(html).map((m) => m.group(1)!);
    final pattern = spec.detailLinkPattern;
    if (pattern != null) {
      final re = RegExp(pattern, caseSensitive: false);
      for (final href in hrefs) {
        if (re.hasMatch(href)) return absolutize(base, href);
      }
    }
    final slug = query.code.toLowerCase();
    final joined = slug.replaceAll('-', '');
    for (final href in hrefs) {
      final lower = href.toLowerCase();
      if (slug.isNotEmpty && (lower.contains(slug) || lower.contains(joined))) {
        return absolutize(base, href);
      }
    }
    return null;
  }

  ScrapedMeta _extract(String html, String baseUrl, ScrapeQuery query) {
    var title = cleanPageTitle(
      metaContent(html, 'og:title'),
      code: query.code,
    );
    var cover = absolutize(baseUrl, metaContent(html, 'og:image'));
    var overview = metaContent(html, 'og:description');
    var actresses = <String>[];
    var stills = <String>[];
    for (final block in jsonLdBlocks(html)) {
      if (title.isEmpty) title = block['name']?.toString() ?? '';
      if (cover.isEmpty) {
        final image = block['image'];
        if (image is String) cover = absolutize(baseUrl, image);
        if (image is List && image.isNotEmpty) {
          cover = absolutize(baseUrl, image.first.toString());
          stills = [
            for (final e in image) absolutize(baseUrl, e.toString()),
          ];
        }
      }
      if (overview.isEmpty) {
        overview = block['description']?.toString() ?? '';
      }
      final actor = block['actor'];
      if (actor is List) {
        actresses = [
          for (final a in actor)
            if (a is Map && a['name'] != null) a['name'].toString(),
        ];
      }
    }
    final text = htmlToText(html);
    if (actresses.isEmpty) {
      final raw = labeledValue(text, ['出演者', '女優', '女优', '演员', 'Actress']);
      if (raw.isNotEmpty) {
        actresses = raw
            .split(RegExp(r'[,、，/]'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty && s.length <= 30)
            .toList();
      }
    }
    final dateMatch = RegExp(r'(20\d{2})[-/](\d{1,2})[-/](\d{1,2})').firstMatch(
      labeledValue(text, ['発売日', '発行日', '发布日期', '配信開始日']).isNotEmpty
          ? labeledValue(text, ['発売日', '発行日', '发布日期', '配信開始日'])
          : text,
    );
    final runtimeText = labeledValue(text, ['収録時間', '収録時間', '时长', 'Runtime']);
    final runtimeDigits = RegExp(r'\d+').firstMatch(runtimeText);
    return ScrapedMeta(
      code: query.code,
      title: title,
      overview: overview,
      coverUrl: cover,
      stills: stills,
      actresses: actresses,
      maker: labeledValue(text, ['メーカー', '制作商', 'Maker']),
      label: labeledValue(text, ['レーベル', '发行商', 'Label']),
      series: labeledValue(text, ['シリーズ', '系列', 'Series']),
      director: labeledValue(text, ['監督', '导演', 'Director']),
      releaseDate: dateMatch == null
          ? ''
          : '${dateMatch.group(1)}-${dateMatch.group(2)!.padLeft(2, '0')}-${dateMatch.group(3)!.padLeft(2, '0')}',
      runtimeMinutes: runtimeDigits == null
          ? 0
          : int.tryParse(runtimeDigits.group(0)!) ?? 0,
    );
  }
}

/// 制作商官网（official 路由）：番号前缀→厂商规格，匹配不到
/// 不发请求（amane 口径）。
class OfficialAdapter extends ScrapeAdapter {
  OfficialAdapter(this._http);

  final ScrapeHttp _http;

  static const _prefixRoutes = <String, String>{
    'ABW': 'prestige',
    'ABP': 'prestige',
    'CHN': 'prestige',
    'DOMM': 'prestige',
    'FNS': 'faleno',
    'DLDSS': 'dahlia',
    'GIG': 'giga',
  };

  @override
  String get id => 'official';

  @override
  ScrapeKind get primaryKind => ScrapeKind.coded;

  @override
  Set<String> get fieldsCovered => const {
    'title',
    'cover',
    'overview',
    'actresses',
    'maker',
    'label',
    'series',
    'director',
    'releaseDate',
    'runtime',
  };

  @override
  Set<ScrapeKind> get kinds => {
    ScrapeKind.coded,
    ScrapeKind.uncensored,
    ScrapeKind.amateur,
    ScrapeKind.cidJoined,
  };

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    if (!query.hasCode) return null;
    final prefix = query.code.split('-').first.toUpperCase();
    final targetId = _prefixRoutes[prefix];
    if (targetId == null) return null;
    final spec = genericSpecs[targetId];
    if (spec == null) return null;
    return GenericSiteAdapter(spec, _http).fetch(query);
  }
}

const _coded = {
  ScrapeKind.coded,
  ScrapeKind.uncensored,
  ScrapeKind.cidJoined,
};
const _fc2 = {ScrapeKind.fc2};
const _guochan = {ScrapeKind.guochan};

/// 通用规格表（id 与注册表一致）。地址形态按各站公开结构
/// 写，多数未在本机验通——注册表 liveVerified 如实标未验，
/// 刮不到由链回退兜底，不影响主链。
final Map<String, SiteSpec> genericSpecs = {
  'javbus': SiteSpec(
    id: 'javbus',
    kinds: _coded,
    detailUrl: 'https://www.javbus.com/{code}',
    searchUrl: 'https://www.javbus.com/search/{code}',
  ),
  'javlibrary': SiteSpec(
    id: 'javlibrary',
    kinds: _coded,
    searchUrl: 'http://www.javlibrary.com/cn/vl_searchbyid.php?keyword={code}',
    detailLinkPattern: r'\?v=jav[a-z0-9]+',
  ),
  'jav321': SiteSpec(
    id: 'jav321',
    kinds: _coded,
    searchUrl: 'https://www.jav321.com/search?q={code}',
    detailLinkPattern: r'/video/',
  ),
  'avsox': SiteSpec(
    id: 'avsox',
    primary: ScrapeKind.uncensored,
    kinds: {ScrapeKind.uncensored, ScrapeKind.coded, ScrapeKind.fc2},
    searchUrl: 'https://avsox.click/cn/search/{code}',
    detailLinkPattern: r'/movie/',
  ),
  'fc2': SiteSpec(
    id: 'fc2',
    kinds: _fc2,
    detailUrl: 'https://adult.contents.fc2.com/article/{num}/',
  ),
  'fc2ppvdb': SiteSpec(
    id: 'fc2ppvdb',
    kinds: _fc2,
    detailUrl: 'https://fc2ppvdb.com/articles/{num}',
    searchUrl: 'https://fc2ppvdb.com/search?q={code}',
  ),
  'fc2club': SiteSpec(
    id: 'fc2club',
    kinds: _fc2,
    searchUrl: 'https://fc2club.com/search?q={code}',
  ),
  'fc2hub': SiteSpec(
    id: 'fc2hub',
    kinds: _fc2,
    searchUrl: 'https://fc2hub.com/search/{code}',
  ),
  'mgstage': SiteSpec(
    id: 'mgstage',
    kinds: {ScrapeKind.amateur, ScrapeKind.coded},
    detailUrl: 'https://www.mgstage.com/product/product_detail/{code}/',
    headers: {'Cookie': 'adc=1'},
  ),
  'airav': SiteSpec(
    id: 'airav',
    kinds: _coded,
    searchUrl: 'https://airav.io/search?q={code}',
  ),
  'airav_cc': SiteSpec(
    id: 'airav_cc',
    kinds: _coded,
    searchUrl: 'https://airav.cc/search?q={code}',
  ),
  'kin8': SiteSpec(
    id: 'kin8',
    kinds: {ScrapeKind.uncensored},
    searchUrl: 'https://www.kin8tengoku.com/search/{code}',
  ),
  'xcity': SiteSpec(
    id: 'xcity',
    kinds: _coded,
    searchUrl: 'https://xcity.jp/search/?q={code}',
  ),
  'cnmdb': SiteSpec(
    id: 'cnmdb',
    kinds: _guochan,
    searchUrl: 'https://cnmdb.net/search?q={title}',
    titleSearch: true,
  ),
  'madouqu': SiteSpec(
    id: 'madouqu',
    kinds: _guochan,
    searchUrl: 'https://madouqu.com/search/{title}',
    titleSearch: true,
  ),
  'mdtv': SiteSpec(
    id: 'mdtv',
    kinds: _guochan,
    searchUrl: 'https://mdtv.com/search/{title}',
    titleSearch: true,
  ),
  'guochan': SiteSpec(
    id: 'guochan',
    kinds: _guochan,
    searchUrl: 'https://www.guochanav.com/search?q={title}',
    titleSearch: true,
  ),
  'hdouban': SiteSpec(
    id: 'hdouban',
    primary: ScrapeKind.coded,
    kinds: {..._coded, ScrapeKind.guochan},
    searchUrl: 'https://hdouban.com/search?q={code}',
  ),
  'hscangku': SiteSpec(
    id: 'hscangku',
    kinds: _coded,
    searchUrl: 'https://hscangku.com/search/{code}',
  ),
  'iqqtv': SiteSpec(
    id: 'iqqtv',
    kinds: _coded,
    searchUrl: 'https://iqqtv.com/search?q={code}',
  ),
  'javday': SiteSpec(
    id: 'javday',
    kinds: _coded,
    searchUrl: 'https://javday.tv/search/{code}',
  ),
  'freejavbt': SiteSpec(
    id: 'freejavbt',
    kinds: _coded,
    searchUrl: 'https://freejavbt.com/search/{code}',
  ),
  'cableav': SiteSpec(
    id: 'cableav',
    kinds: _coded,
    searchUrl: 'https://cableav.tv/search/{code}',
  ),
  'love6': SiteSpec(
    id: 'love6',
    primary: ScrapeKind.coded,
    kinds: {..._coded, ScrapeKind.guochan},
    searchUrl: 'https://love6.tv/search/{code}',
  ),
  'lulubar': SiteSpec(
    id: 'lulubar',
    primary: ScrapeKind.coded,
    kinds: {..._coded, ScrapeKind.guochan},
    searchUrl: 'https://lulubar.com/search/{code}',
  ),
  'mmtv': SiteSpec(
    id: 'mmtv',
    primary: ScrapeKind.coded,
    kinds: {..._coded, ScrapeKind.guochan},
    searchUrl: 'https://mmtv.tv/search/{code}',
  ),
  'avsex': SiteSpec(
    id: 'avsex',
    kinds: _coded,
    searchUrl: 'https://avsex.net/search/{code}',
  ),
  'mywife': SiteSpec(
    id: 'mywife',
    kinds: {ScrapeKind.amateur},
    searchUrl: 'https://mywife.cc/search?q={code}',
  ),
  'avwiki': SiteSpec(
    id: 'avwiki',
    kinds: {ScrapeKind.amateur},
    searchUrl: 'https://av-wiki.net/?s={code}',
  ),
  'prestige': SiteSpec(
    id: 'prestige',
    kinds: _coded,
    searchUrl: 'https://www.prestige-av.com/search?q={code}',
  ),
  'dahlia': SiteSpec(
    id: 'dahlia',
    kinds: _coded,
    searchUrl: 'https://dahliatv.jp/search?q={code}',
  ),
  'faleno': SiteSpec(
    id: 'faleno',
    kinds: _coded,
    searchUrl: 'https://faleno.jp/search?q={code}',
  ),
  'fantastica': SiteSpec(
    id: 'fantastica',
    kinds: _coded,
    searchUrl: 'https://fantastica.jp/search?q={code}',
  ),
  'giga': SiteSpec(
    id: 'giga',
    kinds: _coded,
    searchUrl: 'https://www.giga-web.jp/search?q={code}',
  ),
  'getchu': SiteSpec(
    id: 'getchu',
    primary: ScrapeKind.normal,
    mediaFamily: 'douban',
    kinds: {ScrapeKind.normal},
    searchUrl:
        'https://www.getchu.com/search/search.phtml?search_keyword={title}',
    titleSearch: true,
  ),
};
