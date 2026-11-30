import 'dart:async';
import 'dart:convert';

import '../cloud_drive/cloud_115_offline.dart';
import '../content_http.dart';
import '../models.dart';
import 'actress_models.dart';
import 'javdb_api.dart';

/// 1wk.top（MyAV 番号库）网页取数（2026-11-30）：磁力补位
/// 与剧照补位共用同一套搜索/详情取数。实证（本机经代理全
/// 链，报告 onewk_integration_20261130/REPORT.md）：
/// - 搜索与 javpk 同款令牌制：/search.php 表单隐藏字段
///   code+hash，带令牌 GET 搜索、按帖子卡番号认亲；
/// - 详情页磁力表与 javpk 同模板（table#Magnet-cont、链
///   接 id 藏 base64 磁力）：SSIS-123 实证 28 条、NNOD-001
///   实证 9 条，全验真；
/// - 详情页剧照在「预览图片」区的 #hiddenButton 容器里，
///   是 DMM 官方样本图：SSIS-123 实证 10 张、NNOD-001 与
///   MADM-225 各 20 张；
/// - 全站正文区块大量以 base64 内联脚本（atob）下发，任
///   何解析前先 [onewkDecodeBlocks] 解码拼合。

/// 可注入取数（测试用）：给 URL 回响应文本。
typedef OnewkFetch = Future<String> Function(String url);

const onewkBaseUrl = 'https://1wk.top';

/// 解码页面里全部 atob("...") 块并拼到原文后：本站把列
/// 表卡、筛选、详情元数据等区块 base64 编码后由脚本写回
/// 页面，裸 HTML 里找不到。解不出的块跳过（原文照常返）。
String onewkDecodeBlocks(String html) {
  final blocks = RegExp(r'atob\("([A-Za-z0-9+/=]+)"\)').allMatches(html);
  if (blocks.isEmpty) return html;
  final out = StringBuffer(html);
  for (final block in blocks) {
    try {
      var source = block.group(1)!;
      while (source.length % 4 != 0) {
        source += '=';
      }
      out.write('\n');
      out.write(utf8.decode(base64Decode(source), allowMalformed: true));
    } catch (_) {
      // 单块解不出不拖垮整页解析。
    }
  }
  return out.toString();
}

/// 搜索令牌（与 javpk 同款表单）：从（已解码的）搜索页里
/// 抽隐藏字段 code+hash，抽不到回 null。
({String code, String hash})? onewkSearchTokenOf(String html) {
  final code = RegExp(r'name="code"\s+value="(\d+)"').firstMatch(html);
  final hash = RegExp(r'name="hash"\s+value="([0-9a-fA-F]+)"').firstMatch(html);
  if (code == null || hash == null) return null;
  return (code: code.group(1)!, hash: hash.group(1)!);
}

/// 搜索结果认亲：帖子卡（div.post.grid）里的时间行 span
/// 带番号（卡片标题不含番号），任一 span 与查询番号等价
/// （等价键集合有交集，含序号前缀互认）才认；回详情路径
/// （/c/ 开头的站内路径），认不到回 null。
String? onewkArticlePathOf(String searchHtml, String code) {
  final cardStart = RegExp(r'class="post grid"');
  final starts = cardStart.allMatches(searchHtml).toList();
  for (var i = 0; i < starts.length; i++) {
    final begin = starts[i].start;
    final end = i + 1 < starts.length ? starts[i + 1].start : searchHtml.length;
    final block = searchHtml.substring(begin, end);
    final href = RegExp(r'href="(/c/[^"]+)"').firstMatch(block);
    if (href == null) continue;
    for (final span in RegExp(
      r'<span class="time">([^<]*)</span>',
    ).allMatches(block)) {
      final cardCode = span.group(1)!.trim();
      if (cardCode.isNotEmpty && avCodeKeysOverlap(cardCode, code)) {
        return href.group(1)!;
      }
    }
  }
  return null;
}

final _onewkSizePattern = RegExp(
  r'\[(\d+(?:\.\d+)?)\s*(GiB|GB|MiB|MB|TiB|TB)\]',
  caseSensitive: false,
);
final _onewkDatePattern = RegExp(
  r'\[(\d{4})-(\d{2})-(\d{2})(?:\d{2}:\d{2})?\]',
);

/// 详情页磁力表解析（纯函数）：与 javpk 同模板——磁力藏
/// 在 `<table id="Magnet-cont">` 各行链接的 id 里（base64
/// 编码、内含 &amp; 转义），解码还原后逐条验真（magnet
/// 前缀 + infohash 完整才收）。名字里的 [大小][日期] 拆
/// 进 sizeLabel/date，行尾格的标记进 tags。
List<MagnetLink> onewkMagnetsOf(String detailHtml) {
  final table = RegExp(
    r'<table id="Magnet-cont"[^>]*>([\s\S]*?)</table>',
  ).firstMatch(detailHtml);
  if (table == null) return const [];
  final links = <MagnetLink>[];
  final seen = <String>{};
  for (final row in RegExp(
    r'<tr>([\s\S]*?)</tr>',
  ).allMatches(table.group(1)!)) {
    final body = row.group(1)!;
    final anchor = RegExp(
      r'<a id="([A-Za-z0-9+/=]{40,})"[^>]*>([\s\S]*?)</a>',
    ).firstMatch(body);
    if (anchor == null) continue;
    final magnet = _onewkDecodeMagnet(anchor.group(1)!);
    if (magnet == null) continue;
    final hash = pan115InfoHashOf(magnet);
    if (hash.isEmpty || !seen.add(hash)) continue;
    var name = javdbHtmlUnescape(
      anchor.group(2)!.replaceAll(RegExp(r'<[^>]+>'), ''),
    ).replaceAll(RegExp('[\\u200B\\u200C\\u200D\\uFEFF]'), '').trim();
    var sizeLabel = '';
    final size = _onewkSizePattern.firstMatch(name);
    if (size != null) {
      sizeLabel = '${size.group(1)}${size.group(2)}';
      name = name.replaceFirst(size.group(0)!, '');
    }
    var date = '';
    final dateMatch = _onewkDatePattern.firstMatch(name);
    if (dateMatch != null) {
      date = '${dateMatch.group(1)}${dateMatch.group(2)}${dateMatch.group(3)}';
      name = name.replaceFirst(dateMatch.group(0)!, '');
    }
    name = name.replaceAll(RegExp(r'\[\s*\]'), '').trim();
    if (name.isEmpty) name = javdbHtmlUnescape(anchor.group(2)!).trim();
    final tags = <String>[];
    final afterAnchor = body.substring(anchor.end);
    for (final span in RegExp(
      r'<span[^>]*>([^<]*)</span>',
    ).allMatches(afterAnchor)) {
      final tag = javdbHtmlUnescape(span.group(1)!).trim();
      if (tag.isNotEmpty && !tags.contains(tag)) tags.add(tag);
    }
    links.add(
      MagnetLink(
        name: name,
        url: magnet,
        sizeLabel: sizeLabel,
        date: date,
        tags: tags,
      ),
    );
  }
  return links;
}

/// base64 解码 + 转义还原 + 验真：不是完整磁力回 null。
String? _onewkDecodeMagnet(String encoded) {
  try {
    var source = encoded.trim();
    while (source.length % 4 != 0) {
      source += '=';
    }
    final decoded = utf8
        .decode(base64Decode(source), allowMalformed: true)
        .replaceAll('&amp;', '&')
        .trim();
    if (!decoded.toLowerCase().startsWith('magnet:?xt=urn:btih:')) {
      return null;
    }
    if (pan115InfoHashOf(decoded).isEmpty) return null;
    return decoded;
  } catch (_) {
    return null;
  }
}

/// 详情页剧照解析（纯函数）：只认「预览图片」区
/// #hiddenButton 容器内的图片链接——该容器就是站方剧照
/// 区，相关推荐位不在其中，天然防混入；容器外一张不收。
/// 按出现序去重返回。
List<String> onewkStillsOf(String detailHtml) {
  final marker = detailHtml.indexOf('id="hiddenButton"');
  if (marker < 0) return const [];
  // 从容器开标签起做 div 深度配平，截出容器范围。
  final open = detailHtml.lastIndexOf('<div', marker);
  if (open < 0) return const [];
  var depth = 0;
  var end = detailHtml.length;
  final tagPattern = RegExp(r'<div\b|</div>');
  for (final tag in tagPattern.allMatches(detailHtml, open)) {
    if (tag.group(0)!.startsWith('</')) {
      depth--;
      if (depth == 0) {
        end = tag.end;
        break;
      }
    } else {
      depth++;
    }
  }
  final scope = detailHtml.substring(open, end);
  final stills = <String>[];
  final seen = <String>{};
  for (final match in RegExp(
    r'<a href="(https?://[^"]+?\.(?:jpg|jpeg|png))"',
  ).allMatches(scope)) {
    final url = match.group(1)!;
    if (seen.add(url)) stills.add(url);
  }
  if (stills.isEmpty) {
    for (final match in RegExp(
      r'data-src="(https?://[^"]+?\.(?:jpg|jpeg|png))"',
    ).allMatches(scope)) {
      final url = match.group(1)!;
      if (seen.add(url)) stills.add(url);
    }
  }
  return stills;
}

/// 按番号取详情页（已解码全文）：搜索页取令牌 → 带令牌
/// 搜索认亲 → 拉详情。任一步落空回 null；令牌抽不到是站
/// 方改版、抛错让调用方记日志。
Future<String?> _onewkDetailHtml(OnewkFetch fetch, String code) async {
  final searchPage = onewkDecodeBlocks(await fetch('$onewkBaseUrl/search.php'));
  final token = onewkSearchTokenOf(searchPage);
  if (token == null) {
    throw StateError('onewk search token missing');
  }
  final searchUrl =
      '$onewkBaseUrl/search.php?s=${Uri.encodeQueryComponent(code)}'
      '&code=${token.code}&hash=${token.hash}';
  final searchHtml = onewkDecodeBlocks(await fetch(searchUrl));
  final path = onewkArticlePathOf(searchHtml, code);
  if (path == null) return null;
  return onewkDecodeBlocks(await fetch('$onewkBaseUrl$path'));
}

/// 1wk 按番号取磁力全程。查不到回空。
Future<List<MagnetLink>> onewkMagnetsForCode(
  OnewkFetch fetch,
  String code,
) async {
  final detail = await _onewkDetailHtml(fetch, code);
  if (detail == null) return const [];
  return onewkMagnetsOf(detail);
}

/// 1wk 按番号取剧照全程。查不到回空。
Future<List<String>> onewkStillsForCode(OnewkFetch fetch, String code) async {
  final detail = await _onewkDetailHtml(fetch, code);
  if (detail == null) return const [];
  return onewkStillsOf(detail);
}

/// 默认取数：桌面 UA 直连（与 JavDB 网页路同一套头）。
Future<String> _defaultFetch(String url) {
  return ContentHttp()
      .get(
        url,
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
              'AppleWebKit/537.36 (KHTML, like Gecko) '
              'Chrome/126.0 Safari/537.36',
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'zh-TW,zh;q=0.9,en;q=0.8',
        },
      )
      .timeout(const Duration(seconds: 25));
}

/// 剧照补位链的生产入口（默认取数版）。
Future<List<String>> onewkStillsForCodeDefault(String code) =>
    onewkStillsForCode(_defaultFetch, code);
