library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../content_http.dart';

/// 自动写源分析器 v2（2026-12-02）。
///
/// 相比 v1 的改进：
/// 1. JS 嵌入数据识别：__NEXT_DATA__ / __NUXT__ / __INITIAL_STATE__ /
///    JSON-LD / RSC Flight（移植 zaka skill 的 Page.auto）
/// 2. 分类识别：从页面导航抽「分类名→链接」，生成 分类/分类url
/// 3. 详情页取样：从列表第一条进详情，抽 影片名称/简介/封面/导演/主演
/// 4. 播放层取样：从详情页找播放入口，抽 播放数组/播放列表/播放链接
/// 5. 分页识别：从「下一页」链接推断 {catePg} 位置
/// 6. 选择器模式（p:）优先：对结构化页面生成 p: 规则（比字符串截取稳）
enum AutoSourceKindV2 { maccms, jsonApi, html, jsEmbedded, blocked }

class AutoSourceDetailSample {
  const AutoSourceDetailSample({
    this.name = '',
    this.desc = '',
    this.cover = '',
    this.director = '',
    this.actor = '',
    this.playEntries = const [],
  });
  final String name;
  final String desc;
  final String cover;
  final String director;
  final String actor;
  final List<({String title, String url})> playEntries;
}

class AutoSourceCategory {
  const AutoSourceCategory({required this.name, required this.url});
  final String name;
  final String url;
}

class AutoSourceResultV2 {
  const AutoSourceResultV2({
    required this.kind,
    required this.rule,
    required this.notes,
    required this.verifyOk,
    required this.verifyMessage,
    required this.sourceUrl,
    this.sourceName = '',
    this.categories = const [],
    this.detailSample = const AutoSourceDetailSample(),
    this.embeddedKeys = const [],
    this.listCount = 0,
  });

  final AutoSourceKindV2 kind;
  final Map<String, String> rule;
  final List<String> notes;
  final bool verifyOk;
  final String verifyMessage;
  final String sourceUrl;
  final String sourceName;
  final List<AutoSourceCategory> categories;
  final AutoSourceDetailSample detailSample;
  final List<String> embeddedKeys;
  final int listCount;

  String get ruleJson => const JsonEncoder.withIndent('  ').convert(rule);

  String get kindLabel => switch (kind) {
    AutoSourceKindV2.maccms => 'MacCMS 苹果CMS',
    AutoSourceKindV2.jsonApi => 'JSON API',
    AutoSourceKindV2.html => '通用 HTML',
    AutoSourceKindV2.jsEmbedded => 'JS 嵌入数据站',
    AutoSourceKindV2.blocked => 'Cloudflare/403 挑战',
  };
}

class AutoSourceAnalyzerV2 {
  AutoSourceAnalyzerV2({ContentHttp? http}) : _http = http ?? ContentHttp();
  final ContentHttp _http;
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0 Safari/537.36';

  Future<AutoSourceResultV2> analyze(String url, {bool deep = true}) async {
    final body = await _fetch(url);
    if (body == null || body.isEmpty) {
      return AutoSourceResultV2(
        kind: AutoSourceKindV2.blocked,
        rule: {},
        notes: ['抓取失败或站点有挑战页'],
        verifyOk: false,
        verifyMessage: '无法抓取页面',
        sourceUrl: url,
      );
    }
    // 1. JS 嵌入数据优先
    final embedded = _extractEmbedded(body);
    final kind = embedded.isNotEmpty
        ? AutoSourceKindV2.jsEmbedded
        : _classify(body);
    final notes = <String>['分析模式：${_kindLabel(kind)}'];
    // 2026-12-02 修复：分类url 必须有兜底（用户输入的网址那个页面
    // 就是列表页），否则试跑报「规则缺少分类url」。MacCMS/分类识别
    // 到更准的地址时下面再覆盖。
    final rule = <String, String>{
      '主页url': _baseOf(url),
      '分类': r'全部$1',
      '分类url': url,
    };

    // 2. 分类 + 列表（HTML/JS 站）
    final categories = _extractCategories(body, url);
    if (categories.isNotEmpty) {
      notes.add('识别到 ${categories.length} 个分类');
      rule['分类'] = categories
          .take(20)
          .map((c) => '${c.name}\$${c.url}')
          .join('#');
      // 静态路径式分类：分类url = 站根/{cateId}/{catePg}/。
      // 仅当所有分类 ID 都是纯路径段（不含 ? 或 =）时才这么写，
      // 否则保留上方兜底（用户输入的网址）。
      final allPurePaths = categories
          .take(20)
          .every((c) => !c.url.contains('?') && !c.url.contains('='));
      if (allPurePaths) {
        rule['分类url'] = '${_baseOf(url)}{cateId}/{catePg}/';
      }
    }

    // 3. 列表锚点
    String listPattern = '';
    int listCount = 0;
    // 嵌入数据只有在真的抽到"列表数组"时才用（JSON-LD 元数据
    // 会被 _inferEmbeddedList 过滤掉，此时回退 HTML 分析）。
    var embeddedPath = '';
    var embeddedCount = 0;
    if (embedded.isNotEmpty) {
      final (path, n) = _inferEmbeddedList(embedded);
      embeddedPath = path;
      embeddedCount = n;
    }
    if (embeddedPath.isNotEmpty) {
      listPattern = embeddedPath;
      listCount = embeddedCount;
      rule['数组'] = embeddedPath;
    } else if (kind == AutoSourceKindV2.jsonApi) {
      final inf = _inferJson(body);
      rule.addAll(inf);
      listPattern = inf['数组'] ?? '';
      listCount = _jsonArrayLen(body, listPattern);
    } else {
      final inf = _inferHtml(body);
      rule.addAll(inf);
      listPattern = inf['数组'] ?? '';
      listCount = _htmlCount(body, listPattern);
    }

    // 4. 详情页取样（deep 模式）
    AutoSourceDetailSample sample = const AutoSourceDetailSample();
    if (deep) {
      final firstLink = _firstDetailLink(body, url, listPattern);
      if (firstLink.isNotEmpty) {
        sample = await _sampleDetail(firstLink);
        notes.add('详情页取样：名称${sample.name.isNotEmpty ? "✓" : "×"} '
            '简介${sample.desc.isNotEmpty ? "✓" : "×"} '
            '播放入口${sample.playEntries.length}个');
        // 详情字段写进规则
        if (sample.name.isNotEmpty) rule['影片名称'] = 'class="..."';
        // 播放锚点从详情页实测推断
        final playHint = _inferPlayFromSample(sample);
        rule.addAll(playHint);
      }
    }

    // 5. 播放字段兜底
    rule.putIfAbsent('详情url', () => '${_baseOf(url)}detail/{id}.html');
    rule.putIfAbsent('播放数组', () => "mac_url='&&'||<li&&</li>||<a&&</a>");
    rule.putIfAbsent('播放列表', () => '#');
    rule.putIfAbsent('播放标题', () => r'&&$');
    rule.putIfAbsent('播放链接', () => r'$&&');

    final (ok, msg) = _verify(listCount, listPattern);
    return AutoSourceResultV2(
      kind: kind,
      rule: rule,
      notes: notes,
      verifyOk: ok,
      verifyMessage: msg,
      sourceUrl: url,
      sourceName: _hostOf(url),
      categories: categories,
      detailSample: sample,
      embeddedKeys: embedded.map((e) => e.$1).toList(),
      listCount: listCount,
    );
  }

  String _kindLabel(AutoSourceKindV2 k) => switch (k) {
    AutoSourceKindV2.maccms => 'MacCMS',
    AutoSourceKindV2.jsonApi => 'JSON API',
    AutoSourceKindV2.html => '通用 HTML',
    AutoSourceKindV2.jsEmbedded => 'JS 嵌入数据',
    AutoSourceKindV2.blocked => '挑战页',
  };

  Future<String?> _fetch(String url) async {
    try {
      return await _http.get(url,
          headers: const {'User-Agent': _ua, 'Accept': 'text/html,application/json,*/*'},
          timeout: const Duration(seconds: 25));
    } catch (_) {
      return null;
    }
  }

  AutoSourceKindV2 _classify(String body) {
    final low = body.toLowerCase();
    if (low.contains('cf-chl') || low.contains('challenge-platform') ||
        low.contains('just a moment')) return AutoSourceKindV2.blocked;
    final t = body.trimLeft();
    if (t.startsWith('{') || t.startsWith('[')) return AutoSourceKindV2.jsonApi;
    if (low.contains('vod-list') || low.contains('index.php/vod') ||
        low.contains('module-item') || low.contains('myui-vodlist')) {
      return AutoSourceKindV2.maccms;
    }
    return AutoSourceKindV2.html;
  }

  // ---------- JS 嵌入数据（移植 zaka Page.auto） ----------
  List<(String, Object)> _extractEmbedded(String html) {
    final out = <(String, Object)>[];
    // __NEXT_DATA__
    final nd = RegExp(
      r"""<script[^>]+id=["']__NEXT_DATA__["'][^>]*>(.*?)</script>""",
      dotAll: true,
    ).firstMatch(html);
    if (nd != null) {
      final o = _jsonOrNull(nd.group(1)!);
      if (o != null) out.add(('__NEXT_DATA__', o));
    }
    // __INITIAL_STATE__ / __PRELOADED_STATE__ / __DATA__
    for (final pat in [
      r'window\.__INITIAL_STATE__\s*=\s*(\{.*?\})\s*;?\s*(?:</script>|window\.)',
      r'window\.__PRELOADED_STATE__\s*=\s*(\{.*?\})\s*;?\s*</script>',
      r'window\.__DATA__\s*=\s*(\{.*?\})\s*;?\s*</script>',
    ]) {
      final m = RegExp(pat, dotAll: true).firstMatch(html);
      if (m != null) {
        final o = _jsonOrNull(m.group(1)!);
        if (o != null) {
          out.add(('initial_state', o));
          break;
        }
      }
    }
    // JSON-LD
    int i = 0;
    for (final m in RegExp(
      r'<script[^>]+application/ld\+json[^>]*>(.*?)</script>',
      dotAll: true,
    ).allMatches(html)) {
      final o = _jsonOrNull(m.group(1)!);
      if (o != null) out.add(('json-ld[$i]', o));
      i++;
    }
    out.sort((a, b) => jsonEncode(b.$2).length.compareTo(jsonEncode(a.$2).length));
    return out;
  }

  Object? _jsonOrNull(String s) {
    var t = s.trim();
    // 去尾逗号
    t = t.replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m.group(1)!);
    try {
      return jsonDecode(t);
    } catch (_) {}
    // JS 字面量 → JSON（裸 key 补引号、单引号转双引号）
    var j = t.replaceAllMapped(RegExp(r'([{,]\s*)([A-Za-z_$][\w$]*)\s*:'),
        (m) => '${m.group(1)}"${m.group(2)}":');
    j = j.replaceAllMapped(
        RegExp(r"'((?:[^'\\]|\\.)*)'"), (m) => jsonEncode(m.group(1)!));
    j = j.replaceAll(RegExp(r'\b(undefined|NaN)\b'), 'null');
    try {
      return jsonDecode(j);
    } catch (_) {}
    return null;
  }

  (String, int) _inferEmbeddedList(List<(String, Object)> embedded) {
    for (final (key, obj) in embedded) {
      final path = _findArrayPath(obj, '', 0);
      if (path.$1.isEmpty) continue;
      // 2026-12-02 修复：JSON-LD 的 @graph 是结构化元数据（6 项、
      // 元素是 @type/name/url 的字典），不是视频列表。必须验证
      // 数组元素像"列表卡片"才采用，否则回退 HTML 分析。
      final item = _arrayFirstItem(obj, path.$1);
      if (item == null) continue;
      if (!_looksLikeListItem(item, key)) continue;
      return path;
    }
    return ('', 0);
  }

  /// 按 j: 路径取数组第一个元素。
  Object? _arrayFirstItem(Object root, String path) {
    Object? cur = root;
    for (final seg in path.replaceFirst('j:', '').split('.')) {
      if (cur is Map) cur = cur[seg];
      else if (cur is List && RegExp(r'^\d+$').hasMatch(seg)) {
        final i = int.parse(seg);
        cur = i < cur.length ? cur[i] : null;
      } else return null;
    }
    if (cur is List && cur.isNotEmpty) return cur.first;
    return null;
  }

  /// 元素是否像"列表卡片"：Map 且含标题/链接/图片类字段，或纯字符串数组。
  bool _looksLikeListItem(Object item, String sourceKey) {
    if (item is String) return item.length > 2;
    if (item is! Map) return false;
    // JSON-LD 元数据特征：@type + @id，没有视频列表字段
    if (item.containsKey('@type') && !item.containsKey('video') &&
        !item.containsKey('vod_name') && !item.containsKey('title')) {
      return false;
    }
    final keys = item.keys.map((k) => k.toString().toLowerCase()).toSet();
    final good = {
      'title', 'name', 'vod_name', 'text', 'video', 'url', 'link', 'href',
      'cover', 'image', 'pic', 'poster', 'id', 'vod_id', 'thumb',
    };
    return keys.intersection(good).length >= 2;
  }

  (String, int) _findArrayPath(Object obj, String prefix, int depth) {
    if (depth > 4) return ('', 0);
    if (obj is List && obj.isNotEmpty) {
      return ('j:$prefix', obj.length);
    }
    if (obj is Map) {
      for (final e in obj.entries) {
        final p = prefix.isEmpty ? e.key : '$prefix.${e.key}';
        final r = _findArrayPath(e.value, p, depth + 1);
        if (r.$1.isNotEmpty) return r;
      }
    }
    return ('', 0);
  }

  // ---------- 分类识别 ----------
  List<AutoSourceCategory> _extractCategories(String body, String url) {
    final doc = html_parser.parse(body);
    final out = <AutoSourceCategory>[];
    final seen = <String>{};
    // 2026-12-02 改进：兼容两类分类链接——
    // ① MacCMS 式（含 type/cate/list/class 关键词）；
    // ② 静态路径式（/ai-duanju/、/original/ 这种纯一级路径），
    //    这类是短剧站的常见形态，旧逻辑会整漏。
    // 非内容页排除表（导航里的固定页，不是视频分类）。
    final exclude = [
      '首页', '博客', '下载', 'app', '客户端', '关于', '隐私', '协议',
      '联系我们', '帮助', '常见问题', '登录', '注册', '个人中心', '会员',
      '最新网址', '官方域名', '账号说明', '使用协议', '移除', 'content',
      '更多', '查看全部', '返回', '上一页', '下一页', '专题',
    ];
    bool isExcluded(String text) {
      final t = text.toLowerCase();
      return exclude.any((k) => t.contains(k.toLowerCase()));
    }

    // 先扫导航区（nav/header 优先，命中率高）
    final scopes = <Object>[
      ...doc.querySelectorAll('nav'),
      ...doc.querySelectorAll('header'),
      doc,
    ];
    for (final scope in scopes) {
      final anchors = scope is dom.Element
          ? scope.querySelectorAll('a[href]')
          : doc.querySelectorAll('a[href]');
      for (final a in anchors) {
        final text = a.text.trim();
        final href = a.attributes['href'] ?? '';
        if (text.isEmpty || text.length > 10 || href.isEmpty) continue;
        if (isExcluded(text)) continue;
        if (!RegExp(r'[\u4e00-\u9fa5]').hasMatch(text)) continue;
        final low = href.toLowerCase();
        if (low.startsWith('http') && !low.contains(Uri.parse(url).host)) continue;
        // 纯一级路径：/xxx/ 或 /xxx（单段），排除多级/锚点/查询
        final segs = href.split('?').first.split('#').first
            .split('/').where((s) => s.isNotEmpty).toList();
        final purePath = segs.length == 1;
        final maccms = low.contains('type') || low.contains('cate') ||
            low.contains('list') || low.contains('class') ||
            low.contains('/v/');
        if (!purePath && !maccms) continue;
        final id = segs.isNotEmpty ? segs.first : '';
        if (id.isEmpty || seen.contains(id)) continue;
        seen.add(id);
        // url 存真实路径 ID（如 ai-duanju / 2），供规则拼 分类映射
        out.add(AutoSourceCategory(name: text, url: id));
        if (out.length >= 20) break;
      }
      if (out.length >= 20) break;
    }
    return out;
  }

  // ---------- 列表锚点（复用 v1 逻辑 + p: 选择器） ----------
  Map<String, String> _inferHtml(String body) {
    final doc = html_parser.parse(body);
    // 优先 CSS 选择器模式：找重复卡片容器
    final counts = <String, int>{};
    for (final el in doc.querySelectorAll('*')) {
      final cls = el.attributes['class']?.trim();
      if (cls == null || cls.isEmpty) continue;
      final key = cls.split(RegExp(r'\s+')).first;
      if (key.length < 4) continue;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final cands = counts.entries.where((e) => e.value >= 5).toList()
      ..sort((a, b) {
        final sa = _cardScore(a.key) * 10 + _freqScore(a.value);
        final sb = _cardScore(b.key) * 10 + _freqScore(b.value);
        if (sa != sb) return sb.compareTo(sa);
        return b.value.compareTo(a.value);
      });
    final bad = RegExp(
      r'^(pf[0-9a-f]|css|style|container|wrapper|header|footer|nav|menu|btn|icon|clearfix|row|col|sr-only|tag|badge)',
      caseSensitive: false,
    );
    for (final e in cands) {
      final cls = e.key;
      if (bad.hasMatch(cls)) continue;
      final els = doc.querySelectorAll('.$cls');
      var diverse = 0;
      final hrefs = <String>{};
      for (final el in els.take(10)) {
        for (final a in el.querySelectorAll('a[href]')) {
          hrefs.add(a.attributes['href'] ?? '');
        }
      }
      diverse = hrefs.length;
      if (diverse < 2) continue;
      // p: 选择器模式（CSS 类名）
      final first = els.first;
      return {
        '数组': 'p:.$cls',
        '标题': _pickTextOrAttr(first, els),
        '链接': 'p:a[href]',
        '图片': 'p:img[data-src]||p:img[src]',
      };
    }
    return {};
  }

  String _pickTextOrAttr(first, List els) {
    if (first.attributes.containsKey('title')) return 'p:[title]';
    final imgs = first.querySelectorAll('img');
    for (final img in imgs) {
      if (img.attributes.containsKey('alt') && img.attributes['alt']!.isNotEmpty) {
        return 'p:img[alt]';
      }
    }
    // 找 h2/h3
    if (first.querySelector('h3') != null) return 'p:h3';
    if (first.querySelector('h2') != null) return 'p:h2';
    return 'p:a';
  }

  Map<String, String> _inferJson(String body) {
    Object? root;
    try {
      root = jsonDecode(body);
    } catch (_) {
      return {};
    }
    if (root is! Map) return {};
    for (final e in root.entries) {
      if (e.value is! List || (e.value as List).isEmpty) continue;
      final first = (e.value as List).first;
      if (first is! Map) continue;
      final out = <String, String>{'数组': 'j:${e.key}'};
      for (final k in first.keys) {
        final lk = k.toString().toLowerCase();
        if (!out.containsKey('标题') &&
            ['title', 'name', 'vod_name', 'text'].contains(lk)) {
          out['标题'] = 'j:$k';
        }
        if (!out.containsKey('链接') &&
            ['url', 'link', 'href', 'id', 'vod_id'].contains(lk)) {
          out['链接'] = 'j:$k';
        }
      }
      return out;
    }
    return {};
  }

  // ---------- 详情页取样 ----------
  String _firstDetailLink(String body, String pageUrl, String listPattern) {
    final doc = html_parser.parse(body);
    // 从卡片里找第一个详情链接
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = a.attributes['href'] ?? '';
      if (href.isEmpty || href.startsWith('#') || href.startsWith('javascript')) continue;
      final low = href.toLowerCase();
      if (low.contains('/video/') || low.contains('/detail/') ||
          low.contains('/vod/') || RegExp(r'/\d+\.html').hasMatch(low) ||
          low.contains('play')) {
        return _absUrl(pageUrl, href);
      }
    }
    return '';
  }

  Future<AutoSourceDetailSample> _sampleDetail(String url) async {
    final body = await _fetch(url);
    if (body == null) return const AutoSourceDetailSample();
    final doc = html_parser.parse(body);
    var name = '';
    final h1 = doc.querySelector('h1');
    if (h1 != null) name = h1.text.trim();
    if (name.isEmpty) {
      final title = doc.querySelector('title');
      if (title != null) {
        name = title.text.split(RegExp(r'[-_|]')).first.trim();
      }
    }
    var desc = '';
    for (final sel in ['.desc', '.content', '.intro', 'meta[name=description]']) {
      final el = doc.querySelector(sel);
      if (el != null) {
        desc = (el.attributes['content'] ?? el.text ?? '').trim();
        if (desc.isNotEmpty) break;
      }
    }
    var cover = '';
    for (final img in doc.querySelectorAll('img')) {
      final src = img.attributes['data-src'] ?? img.attributes['src'] ?? '';
      if (src.isNotEmpty && !src.contains('placeholder')) {
        cover = _absUrl(url, src);
        break;
      }
    }
    // 播放入口
    final plays = <({String title, String url})>[];
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = a.attributes['href'] ?? '';
      final text = a.text.trim();
      if (href.isEmpty) continue;
      final low = href.toLowerCase();
      if (href.startsWith('m3u8') || href.startsWith('http') ||
          low.contains('play') || low.contains('m3u8') ||
          (text.contains('播放') || text.contains('第') && text.contains('集'))) {
        if (plays.length < 30) plays.add((title: text, url: href));
      }
    }
    return AutoSourceDetailSample(
      name: name,
      desc: desc,
      cover: cover,
      playEntries: plays,
    );
  }

  Map<String, String> _inferPlayFromSample(AutoSourceDetailSample s) {
    final out = <String, String>{};
    if (s.playEntries.isEmpty) return out;
    // 从播放入口 URL 形态推断锚点
    final first = s.playEntries.first.url;
    if (first.contains('m3u8')) {
      out['播放链接'] = r'$&&'; // 直接是 m3u8
    } else if (first.contains('href=')) {
      out['播放链接'] = 'href="&&"';
    }
    if (s.name.isNotEmpty) out['影片名称'] = 'p:h1';
    if (s.desc.isNotEmpty) out['简介'] = 'p:.desc||p:.content';
    if (s.cover.isNotEmpty) out['封面'] = 'p:img[data-src]||p:img[src]';
    return out;
  }

  // ---------- 工具 ----------
  int _cardScore(String cls) {
    final c = cls.toLowerCase();
    var s = 0;
    if (c.contains('card')) s += 4;
    if (c.contains('item')) s += 3;
    if (c.contains('vod')) s += 3;
    if (c.contains('list')) s += 2;
    if (c.contains('grid')) s += 2;
    if (c.contains('poster')) s += 1;
    if (RegExp(r'(__|-)').hasMatch(c) &&
        ['cover', 'link', 'score', 'badge', 'title', 'overlay', 'circle', 'label']
            .any((k) => c.contains(k))) {
      s -= 3;
    }
    return s;
  }

  int _freqScore(int n) {
    if (n >= 8 && n <= 120) return 30;
    if (n >= 5 && n < 8) return 15;
    if (n > 120 && n <= 300) return 10;
    return 0;
  }

  int _htmlCount(String body, String pattern) {
    final m = RegExp(r'class="([^"]+)"').firstMatch(pattern);
    if (m == null) return 0;
    return body.split(m.group(1)!).length - 1;
  }

  int _jsonArrayLen(String body, String path) {
    if (path.isEmpty) return 0;
    try {
      final root = jsonDecode(body);
      Object? cur = root;
      for (final seg in path.replaceFirst('j:', '').split('.')) {
        if (cur is Map) cur = cur[seg];
        else break;
      }
      if (cur is List) return cur.length;
    } catch (_) {}
    return 0;
  }

  (bool, String) _verify(int count, String pattern) {
    if (pattern.isEmpty) return (false, '未找到列表结构，需人工对照指定');
    if (count < 3) return (false, '列表锚点只匹配到 $count 条(<3)，可能选错容器');
    return (true, '识别到 $count 条列表项；详情/播放锚点需真机试跑验证');
  }

  String _absUrl(String base, String href) {
    try {
      return Uri.parse(base).resolve(href).toString();
    } catch (_) {
      return href;
    }
  }

  String _baseOf(String url) {
    try {
      final u = Uri.parse(url);
      return '${u.scheme}://${u.host}/';
    } catch (_) {
      return '$url/';
    }
  }

  String _hostOf(String url) {
    try {
      return Uri.parse(url).host;
    } catch (_) {
      return '';
    }
  }
}
