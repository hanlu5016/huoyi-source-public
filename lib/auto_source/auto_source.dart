import 'dart:convert';

import 'package:html/parser.dart' as html_parser;

import '../content_http.dart';

/// 自动写源分析器（2026-12-02，方案B）。
///
/// 输入一个源网址 → 抓页面 → 判型（MacCMS / JSON API / 通用 HTML /
/// CF 挑战）→ 推断列表锚点 → 生成 XBPQ 规则 JSON → 粗验。
/// 逻辑对齐独立工具 auto-source/auto_source.py。
///
/// 生成的是项目原生 XBPQ 规则（native/core/provider_xbpq.go 可解析），
/// 交给 RuleEditorScreen 预览/试跑/导入。

enum AutoSourceKind { maccms, json, html, blocked }

class AutoSourceResult {
  const AutoSourceResult({
    required this.kind,
    required this.rule,
    required this.notes,
    required this.verifyOk,
    required this.verifyMessage,
    required this.sourceUrl,
    this.sourceName = '',
  });

  final AutoSourceKind kind;
  final Map<String, String> rule;
  final List<String> notes;
  final bool verifyOk;
  final String verifyMessage;

  /// 用户输入的源网址（试跑/保存时作为 base 用）。
  final String sourceUrl;

  /// 建议的站点名（域名）。
  final String sourceName;

  String get ruleJson => const JsonEncoder.withIndent('  ').convert(rule);

  String get kindLabel => switch (kind) {
    AutoSourceKind.maccms => 'MacCMS 苹果CMS',
    AutoSourceKind.json => 'JSON API',
    AutoSourceKind.html => '通用 HTML',
    AutoSourceKind.blocked => 'Cloudflare/403 挑战',
  };
}

class AutoSourceAnalyzer {
  AutoSourceAnalyzer({ContentHttp? http}) : _http = http ?? ContentHttp();
  final ContentHttp _http;

  /// 分析网址，生成规则。
  Future<AutoSourceResult> analyze(String url) async {
    final body = await _fetch(url);
    final kind = _classify(body);
    final rule = _buildRule(url, kind, body);
    final notes = <String>[];
    if (kind == AutoSourceKind.blocked) {
      notes.add('站点返回 Cloudflare/403 挑战，本工具无法解析，需过盾/代理');
    } else {
      notes.add('播放锚点为通用兜底，请在规则编辑器里试跑/微调');
    }
    final (verifyOk, verifyMsg) = _verify(body, rule, kind);
    String name = '';
    try {
      name = Uri.parse(url).host;
    } catch (_) {}
    return AutoSourceResult(
      kind: kind,
      rule: rule,
      notes: notes,
      verifyOk: verifyOk,
      verifyMessage: verifyMsg,
      sourceUrl: url,
      sourceName: name,
    );
  }

  Future<String?> _fetch(String url) async {
    try {
      return await _http.get(
        url,
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
          'Accept': 'text/html,application/json,*/*',
        },
        timeout: const Duration(seconds: 25),
      );
    } catch (_) {
      return null;
    }
  }

  AutoSourceKind _classify(String? body) {
    if (body == null || body.isEmpty) return AutoSourceKind.blocked;
    final low = body.toLowerCase();
    if (low.contains('cf-chl') ||
        low.contains('challenge-platform') ||
        low.contains('just a moment')) {
      return AutoSourceKind.blocked;
    }
    final trimmed = body.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return AutoSourceKind.json;
    }
    if (low.contains('vod-list') ||
        low.contains('index.php/vod') ||
        low.contains('module-item') ||
        low.contains('myui-vodlist')) {
      return AutoSourceKind.maccms;
    }
    return AutoSourceKind.html;
  }

  Map<String, String> _buildRule(String url, AutoSourceKind kind, String? body) {
    Uri? uri;
    try {
      uri = Uri.parse(url);
    } catch (_) {}
    final base = uri != null ? '${uri.scheme}://${uri.host}/' : '$url/';
    final rule = <String, String>{
      '主页url': base,
      '分类': r'全部$1',
      // 2026-12-02 修复：分类url 不能对任何站都套 MacCMS 假路径，
      // 否则通用 HTML 站试跑必然 404。默认用用户输入的原网址
      // （那个页面就是列表页）；MacCMS 分支下面再覆盖成真模板。
      '分类url': url,
    };
    switch (kind) {
      case AutoSourceKind.maccms:
        // 只有确认是 MacCMS 才用它的分类模板
        rule['分类url'] = '${base}vod-list-id-{cateId}-pg-{catePg}.html';
        rule.addAll({
          '数组': '<a class="myui-vodlist__thumb"&&</a>||<div class="module-item"&&</div>',
          '标题': 'title="&&"',
          '图片': 'data-original="&&"||data-src="&&"',
          '链接': 'href="&&"',
          '副标题': 'class="pic_text text-right">&&</span>',
        });
        break;
      case AutoSourceKind.json:
        final inf = _inferJson(body ?? '');
        if (inf.isNotEmpty) {
          rule.addAll(inf);
          rule['分类url'] = url;
        }
        break;
      case AutoSourceKind.html:
        final inf = _inferHtml(body ?? '');
        rule.addAll(inf);
        break;
      case AutoSourceKind.blocked:
        break;
    }
    // 播放字段通用兜底
    rule.putIfAbsent('详情url', () => '${base}detail/{id}.html');
    rule.putIfAbsent('播放数组', () => "mac_url='&&'||<li&&</li>");
    rule.putIfAbsent('播放列表', () => '#');
    rule.putIfAbsent('播放标题', () => r'&&$');
    rule.putIfAbsent('播放链接', () => r'$&&');
    return rule;
  }

  /// 频次评分：8~120 是列表卡片典型区间，给最高分；
  /// 太少（网格容器）或太多（标签/装饰）都降权。
  int _freqScore(int n) {
    if (n >= 8 && n <= 120) return 30;
    if (n >= 5 && n < 8) return 15;
    if (n > 120 && n <= 300) return 10;
    return 0;
  }

  /// class 名含"卡片/条目"语义的加分（用于优先选内容容器而非标签）。
  int _cardScore(String cls) {
    final c = cls.toLowerCase();
    var s = 0;
    if (c.contains('card')) s += 4;
    if (c.contains('item')) s += 3;
    if (c.contains('vod')) s += 3;
    if (c.contains('list')) s += 2;
    if (c.contains('grid')) s += 2;
    if (c.contains('poster')) s += 1;
    // 明显的子元素（cover/link/score/badge/title）降权，优先父容器
    if (RegExp(r'(__|-)').hasMatch(c) &&
        ['cover', 'link', 'score', 'badge', 'title', 'overlay', 'circle', 'label']
            .any((k) => c.endsWith(k))) {
      s -= 5;
    }
    return s;
  }

  /// 通用 HTML：找重复≥3次、块内含多样链接的 class 容器。
  Map<String, String> _inferHtml(String body) {
    final freq = <String, int>{};
    for (final m in RegExp(r'class="([^"]{3,60})"').allMatches(body)) {
      for (final c in m.group(1)!.split(RegExp(r'\s+'))) {
        if (c.length > 3) freq[c] = (freq[c] ?? 0) + 1;
      }
    }
    final cands = freq.entries.where((e) => e.value >= 3).toList()
      // 2026-12-02：优先"卡片/条目"容器（名字含 card/item/list/vod），
      // 再按频次。否则纯按次数会选中 tag/label 这类非内容容器
      // （实测 hg-tag 162 次 > hg-drama-card 46 次，选错锚点）。
      ..sort((a, b) {
        // 综合分 = 语义分 * 10 + 频次分。频次 8~120 是"卡片列表"的
        // 典型区间（网格容器只有几个、tag 有上百个，都降权）。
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
      final hrefs = <String>{};
      for (final m in RegExp('class="$cls"').allMatches(body)) {
        final start = m.start;
        final end = (start + 600).clamp(0, body.length);
        final window = body.substring(start, end);
        for (final h in RegExp(r'href=.([^\s>]+).').allMatches(window)) {
          hrefs.add(h.group(1)!);
        }
      }
      if (hrefs.length < 2) continue;
      // 2026-12-02：标题锚点从容器块里实测——title=/alt=/文本节点，
      // 哪个存在用哪个（短剧站常把标题放 alt，没有 title 属性）。
      final firstBlock = RegExp('class="$cls"')
          .allMatches(body)
          .map((m) => body.substring(
              m.start, (m.start + 1200).clamp(0, body.length)))
          .first;
      final lowerBlock = firstBlock.toLowerCase();
      String titleAnchor;
      if (lowerBlock.contains('title=')) {
        titleAnchor = 'title="&&"';
      } else if (lowerBlock.contains('alt=')) {
        titleAnchor = 'alt="&&"';
      } else if (lowerBlock.contains('<h3') || lowerBlock.contains('<h2')) {
        titleAnchor = 'p:h3||p:h2';
      } else {
        titleAnchor = 'class="${cls}__title">&&</';
      }
      return {
        '数组': 'class="$cls"&&</a>',
        '标题': titleAnchor,
        '链接': 'href="&&"',
        '图片': 'data-original="&&"||data-src="&&"||src="&&"',
        '副标题': 'class="updated">&&</div>',
      };
    }
    return {};
  }

  /// JSON API：找顶层数组 + 标题/链接键 → j: 路径。
  Map<String, String> _inferJson(String body) {
    Object? root;
    try {
      root = jsonDecode(body);
    } catch (_) {
      return {};
    }
    if (root is! Map) return {};
    for (final entry in root.entries) {
      final v = entry.value;
      if (v is! List || v.isEmpty || v.first is! Map) continue;
      final first = v.first as Map;
      final out = <String, String>{'数组': 'j:${entry.key}'};
      for (final k in first.keys) {
        final lk = k.toString().toLowerCase();
        if (!out.containsKey('标题') &&
            ['title', 'name', 'vod_name', 'text'].contains(lk)) {
          out['标题'] = 'j:$k';
        }
        if (!out.containsKey('链接') &&
            ['url', 'link', 'href', 'vod_play_url', 'id'].contains(lk)) {
          out['链接'] = 'j:$k';
        }
      }
      return out;
    }
    return {};
  }

  (bool, String) _verify(String? body, Map<String, String> rule, AutoSourceKind kind) {
    if (kind == AutoSourceKind.blocked) {
      return (false, '站点有挑战页，无法自动粗验');
    }
    for (final k in ['数组', '标题', '链接']) {
      if ((rule[k] ?? '').isEmpty) return (false, '缺字段：$k');
    }
    final m = RegExp(r'class="([^"]+)"&&').firstMatch(rule['数组'] ?? '');
    if (m != null && body != null) {
      final cnt = body.split(m.group(1)!).length - 1;
      if (cnt < 3) {
        return (false, '数组锚点 ${m.group(1)} 只出现 $cnt 次(<3)，可能选错容器');
      }
    }
    return (true, '粗验通过（锚点在页面重复出现）；请在规则编辑器里真实试跑');
  }
}
