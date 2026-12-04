import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 自动爬虫分析页（2026-12-04）。
///
/// 用 WebView 加载目标页（可等 JS 渲染完成），注入分析脚本：
///   1. 遍历全部元素，按「同标签同 class 重复次数」统计候选列表容器；
///   2. 逐项分析每个候选：块内是否有多样链接、是否有图片、是否有文字；
///   3. 剔除无用元素（导航/页脚/广告/纯装饰/无链接）；
///   4. 选出最可能的列表容器与标题/链接/图片锚点，生成 XBPQ 规则；
/// 结果以列表形式展示，可一键写入规则编辑框。
class AutoCrawlerScreen extends StatefulWidget {
  const AutoCrawlerScreen({
    super.key,
    required this.url,
    required this.onResult,
  });

  final String url;

  /// 回调：生成的 XBPQ 规则 JSON 文本
  final void Function(String ruleJson, List<String> notes) onResult;

  @override
  State<AutoCrawlerScreen> createState() => _AutoCrawlerScreenState();
}

class _AutoCrawlerScreenState extends State<AutoCrawlerScreen> {
  late final WebViewController _controller;
  bool _analyzing = false;
  bool _pageReady = false;
  List<_Candidate> _candidates = const [];
  Map<String, dynamic>? _best;
  String? _status;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
      )
      ..addJavaScriptChannel('CrawlerResult', onMessageReceived: (m) {
        _handleResult(m.message);
      })
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) {
          if (mounted) setState(() => _pageReady = true);
        },
      ))
      ..loadRequest(Uri.parse(widget.url));
  }

  void _handleResult(String raw) {
    try {
      final d = jsonDecode(raw) as Map<String, dynamic>;
      final list = (d['candidates'] as List? ?? const [])
          .map((e) => _Candidate.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      setState(() {
        _candidates = list;
        _best = d['best'] is Map ? Map<String, dynamic>.from(d['best'] as Map) : null;
        _analyzing = false;
        _status = '分析完成：${list.length} 个候选容器';
      });
    } catch (e) {
      setState(() {
        _analyzing = false;
        _status = '解析结果失败：$e';
      });
    }
  }

  /// 注入自动分析脚本。
  Future<void> _analyze() async {
    setState(() {
      _analyzing = true;
      _status = '正在遍历 DOM…';
      _candidates = const [];
      _best = null;
    });
    try {
      await _controller.runJavaScript(_analyzeScript);
    } catch (e) {
      if (mounted) {
        setState(() {
          _analyzing = false;
          _status = '注入失败：$e';
        });
      }
    }
  }

  static const _analyzeScript = r'''
(function () {
  function send(obj) {
    try { CrawlerResult.postMessage(JSON.stringify(obj)); } catch (e) {}
  }
  // 无用元素黑名单（导航/页脚/广告/纯装饰）
  var BAD_TAGS = {NAV:1, HEADER:1, FOOTER:1, ASIDE:1, SCRIPT:1, STYLE:1,
                  NOSCRIPT:1, IFRAME:1, FORM:1, INPUT:1, SELECT:1, BUTTON:1};
  var BAD_CLASS = /(nav|menu|header|footer|breadcrumb|pagination|pager|ad[s_-]?|banner|popup|modal|cookie|sidebar|widget|social|share|comment|related|recommend|tag[s]?|filter|sort|search|login|register|topbar|toolbar)/i;

  function isBad(el) {
    if (BAD_TAGS[el.tagName]) return true;
    var cls = (el.className && typeof el.className === 'string') ? el.className : '';
    if (cls && BAD_CLASS.test(cls)) return true;
    var id = el.id || '';
    if (id && BAD_CLASS.test(id)) return true;
    return false;
  }

  // 统计所有元素的 (tag + 首个class) 频次
  var counter = {};   // key -> count
  var samples = {};   // key -> first element
  var all = document.querySelectorAll('body *');
  for (var i = 0; i < all.length; i++) {
    var el = all[i];
    if (isBad(el)) continue;
    var cls = (el.className && typeof el.className === 'string')
        ? el.className.trim().split(/\s+/)[0] : '';
    if (!cls) continue;
    if (cls.length < 4) continue;
    var key = el.tagName.toLowerCase() + '.' + cls;
    counter[key] = (counter[key] || 0) + 1;
    if (!samples[key]) samples[key] = el;
  }

  // 候选：重复 >= 3
  var keys = [];
  for (var k in counter) {
    if (counter[k] >= 3) keys.push(k);
  }
  // 按分数排序：重复数 + 语义加分
  function score(k, n) {
    var s = n;
    if (/card|item|vod|list|grid|poster|movie|video|drama/i.test(k)) s += 30;
    if (/thumb|cover|pic/i.test(k)) s += 10;
    return s;
  }
  keys.sort(function (a, b) {
    return score(b, counter[b]) - score(a, counter[a]);
  });

  var candidates = [];
  var limit = Math.min(keys.length, 20);
  for (var ki = 0; ki < limit; ki++) {
    var key = keys[ki];
    var el = samples[key];
    var n = counter[key];
    var clsName = key.split('.').slice(1).join('.');
    var sel = '.' + clsName;

    // 分析块内链接多样性
    var els = document.querySelectorAll(sel);
    var hrefs = {}, imgs = 0, texts = 0;
    var sampleCount = Math.min(els.length, 12);
    for (var j = 0; j < sampleCount; j++) {
      var one = els[j];
      var as = one.querySelectorAll('a[href]');
      for (var ai = 0; ai < as.length; ai++) {
        var h = as[ai].getAttribute('href') || '';
        if (h && h !== '#' && h.indexOf('javascript') !== 0) hrefs[h] = 1;
      }
      if (one.querySelector('img')) imgs++;
      var txt = (one.textContent || '').trim();
      if (txt.length > 4) texts++;
    }
    var hrefList = Object.keys(hrefs);
    if (hrefList.length < 2) continue;   // 链接不多样 → 不是列表

    // 推断标题锚点
    var first = els[0];
    var titleAnchor = '';
    if (first) {
      var h3 = first.querySelector('h3');
      var h2 = first.querySelector('h2');
      var aWithTitle = first.querySelector('a[title]');
      var imgAlt = first.querySelector('img[alt]');
      if (h3) titleAnchor = 'p:h3';
      else if (h2) titleAnchor = 'p:h2';
      else if (aWithTitle) titleAnchor = 'p:a[title]';
      else if (imgAlt) titleAnchor = 'p:img[alt]';
      else titleAnchor = 'p:a';
    }

    candidates.push({
      key: key,
      selector: sel,
      count: n,
      hrefVariety: hrefList.length,
      imgRatio: sampleCount ? Math.round(imgs * 100 / sampleCount) : 0,
      textRatio: sampleCount ? Math.round(texts * 100 / sampleCount) : 0,
      titleAnchor: titleAnchor,
      sampleHref: hrefList.slice(0, 3)
    });
  }

  var best = candidates.length ? candidates[0] : null;
  send({candidates: candidates, best: best});
})();
''';

  void _applyBest() {
    final best = _best;
    if (best == null) return;
    final sel = (best['selector'] ?? '').toString();
    final titleAnchor = (best['titleAnchor'] ?? 'p:a').toString();
    final base = widget.url;
    final rule = {
      '主页url': base,
      '分类': r'全部$1',
      '分类url': base,
      '数组': 'p:$sel',
      '标题': titleAnchor,
      '链接': 'p:a[href]',
      '图片': 'p:img[data-src]||p:img[src]',
      '副标题': 'p:.note||p:.update',
      '详情url': '${base}detail/{id}.html',
      '播放数组': r"mac_url='&&'||<li&&</li>",
      '播放列表': '#',
      '播放标题': r'&&$',
      '播放链接': r'$&&',
    };
    final notes = [
      '自动爬虫选中容器：$sel（${best['count']} 个）',
      '链接多样性：${best['hrefVariety']} 个不同链接',
      '图片覆盖：${best['imgRatio']}%',
      '文本覆盖：${best['textRatio']}%',
      '标题锚点：$titleAnchor',
      '注意：详情/播放锚点仍是兜底值，需在规则编辑器里试跑微调',
    ];
    widget.onResult(
      const JsonEncoder.withIndent('  ').convert(rule),
      notes,
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('自动爬虫分析'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => _controller.reload(),
            tooltip: '重新加载页面',
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            color: colors.primaryContainer.withValues(alpha: 0.3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _pageReady ? '页面已加载，可点「开始分析」遍历 DOM' : '正在加载页面…',
                  style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
                ),
                if (_status != null) ...[
                  const SizedBox(height: 4),
                  Text(_status!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: _analyzing || !_pageReady ? null : _analyze,
                      icon: _analyzing
                          ? const SizedBox(width: 14, height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.check_rounded, size: 18),
                      label: Text(_analyzing ? '分析中…' : '开始分析'),
                    ),
                    const SizedBox(width: 10),
                    if (_best != null)
                      FilledButton.icon(
                        onPressed: _applyBest,
                        icon: const Icon(Icons.check, size: 18),
                        label: const Text('应用最佳结果'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(flex: 2, child: WebViewWidget(controller: _controller)),
          if (_candidates.isNotEmpty)
            Expanded(
              flex: 2,
              child: ListView.builder(
                itemCount: _candidates.length,
                itemBuilder: (_, i) {
                  final c = _candidates[i];
                  final isBest = _best != null && c.selector == _best!['selector'];
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    color: isBest ? colors.primaryContainer.withValues(alpha: 0.4) : null,
                    child: ListTile(
                      dense: true,
                      leading: Text('${c.count}',
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      title: Text(c.selector,
                          style: const TextStyle(fontSize: 12, fontFamily: 'monospace')),
                      subtitle: Text(
                        '链接${c.hrefVariety}种 · 图${c.imgRatio}% · 文${c.textRatio}% · $titleLabel(c.titleAnchor)',
                        style: const TextStyle(fontSize: 10),
                      ),
                      trailing: isBest
                          ? Icon(Icons.star, size: 18, color: colors.primary)
                          : null,
                      onTap: () {
                        setState(() => _best = {
                          'selector': c.selector,
                          'count': c.count,
                          'hrefVariety': c.hrefVariety,
                          'imgRatio': c.imgRatio,
                          'textRatio': c.textRatio,
                          'titleAnchor': c.titleAnchor,
                        });
                      },
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  String titleLabel(String a) => switch (a) {
    'p:h3' => 'h3',
    'p:h2' => 'h2',
    'p:a[title]' => 'a[title]',
    'p:img[alt]' => 'img[alt]',
    _ => 'a',
  };
}

class _Candidate {
  _Candidate({
    required this.selector,
    required this.count,
    required this.hrefVariety,
    required this.imgRatio,
    required this.textRatio,
    required this.titleAnchor,
  });

  final String selector;
  final int count;
  final int hrefVariety;
  final int imgRatio;
  final int textRatio;
  final String titleAnchor;

  factory _Candidate.fromJson(Map<String, dynamic> j) => _Candidate(
        selector: (j['selector'] ?? '').toString(),
        count: (j['count'] as num?)?.toInt() ?? 0,
        hrefVariety: (j['hrefVariety'] as num?)?.toInt() ?? 0,
        imgRatio: (j['imgRatio'] as num?)?.toInt() ?? 0,
        textRatio: (j['textRatio'] as num?)?.toInt() ?? 0,
        titleAnchor: (j['titleAnchor'] ?? 'p:a').toString(),
      );
}
