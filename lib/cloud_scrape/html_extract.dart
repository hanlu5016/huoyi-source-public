/// 网页字段提取小工具（通用适配器与 DMM 页共用）：og 标签、
/// JSON-LD、纯文本正则字段。提取不到回空，绝不猜。
library;

import 'dart:convert';

/// 取 <meta property/name="key" content="..."> 的 content。
String metaContent(String html, String key) {
  final re = RegExp(
    '<meta[^>]+(?:property|name)=["\']${RegExp.escape(key)}["\'][^>]*>',
    caseSensitive: false,
  );
  final tag = re.firstMatch(html)?.group(0);
  if (tag == null) return '';
  final content = RegExp(
    'content=["\']([^"\']*)["\']',
    caseSensitive: false,
  ).firstMatch(tag);
  return _decodeEntities(content?.group(1) ?? '');
}

String _decodeEntities(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

/// 全部 JSON-LD 块解析成 Map 列表（解析失败的块跳过）。
List<Map<String, dynamic>> jsonLdBlocks(String html) {
  final out = <Map<String, dynamic>>[];
  final re = RegExp(
    r"""<script[^>]+type=["']application/ld\+json["'][^>]*>([\s\S]*?)</script>""",
    caseSensitive: false,
  );
  for (final m in re.allMatches(html)) {
    try {
      final decoded = jsonDecode(m.group(1)!.trim());
      if (decoded is Map<String, dynamic>) out.add(decoded);
      if (decoded is List) {
        for (final e in decoded) {
          if (e is Map<String, dynamic>) out.add(e);
        }
      }
    } catch (_) {
      // 坏块跳过。
    }
  }
  return out;
}

/// 去标签纯文本（字段正则在纯文本上跑）。
String htmlToText(String html) {
  var text = html.replaceAll(
    RegExp(r'<script[\s\S]*?</script>', caseSensitive: false),
    ' ',
  );
  text = text.replaceAll(
    RegExp(r'<style[\s\S]*?</style>', caseSensitive: false),
    ' ',
  );
  text = text.replaceAll(RegExp(r'<[^>]+>'), ' ');
  return _decodeEntities(text).replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// 相对地址转绝对地址。
String absolutize(String base, String ref) {
  if (ref.isEmpty) return '';
  if (ref.startsWith('http://') || ref.startsWith('https://')) return ref;
  final uri = Uri.tryParse(base);
  if (uri == null) return ref;
  return uri.resolve(ref).toString();
}

/// 在纯文本里按「标签：值」形制取字段（多语种标签表由调用方
/// 给），值取到下一个已知标签或 60 字为止。
String labeledValue(String text, List<String> labels) {
  for (final label in labels) {
    final re = RegExp(
      '${RegExp.escape(label)}\\s*[:：]\\s*([^:：]{1,60})',
    );
    final m = re.firstMatch(text);
    if (m != null) {
      var value = m.group(1)!.trim();
      // 值里若混进下一个标签的冒号段，截到常见分隔处。
      value = value.split(RegExp(r'\s{2,}')).first.trim();
      if (value.isNotEmpty) return value;
    }
  }
  return '';
}

/// 标题清洗：去掉站点后缀与番号前缀重复段。
String cleanPageTitle(String title, {String code = ''}) {
  var t = title.trim();
  // 常见后缀：' | XXX'、' - XXX'、' – XXX'（只削最后一段）。
  t = t.replaceAll(RegExp(r'\s*[|｜]\s*[^|｜]{1,30}$'), '');
  if (code.isNotEmpty) {
    t = t.replaceAll(
      RegExp('^${RegExp.escape(code)}[\\s\\-_:：]*', caseSensitive: false),
      '',
    );
  }
  return t.trim();
}
