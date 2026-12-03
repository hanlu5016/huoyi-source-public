import 'dart:convert';

import 'recorder_screen.dart';

/// 产物类型：决定走哪条导入通道。
enum GeneratedKind { xbpq, jsSpider }

/// 验证结果：带详细错误信息，便于调试。
class ValidationResult {
  const ValidationResult({
    required this.ok,
    required this.errors,
    required this.warnings,
  });

  final bool ok;
  final List<String> errors;
  final List<String> warnings;

  String get message => ok
      ? (warnings.isEmpty ? '验证通过' : '验证通过（${warnings.length} 条提示）')
      : errors.join('\n');
}

/// 从录制结果归纳出的取流方案。
class RecordedPlan {
  const RecordedPlan({
    required this.kind,
    required this.playUrl,
    required this.method,
    required this.headers,
    required this.body,
    required this.script,
    required this.sourceName,
    required this.notes,
    required this.validation,
  });

  final GeneratedKind kind;
  final String playUrl;
  final String method;
  final Map<String, String> headers;
  final String body;
  final String script;
  final String sourceName;
  final List<String> notes;
  final ValidationResult validation;

  /// 文件名（导入 JS 蜘蛛用）
  String get fileName => '${sourceName.isEmpty ? 'site' : sourceName}.js';
}

/// 录制请求分析器 + 脚本生成器 + 验证器。
class RecorderAnalyzer {
  const RecorderAnalyzer();

  RecordedPlan analyze(
    String siteUrl,
    List<RecordedRequest> requests,
    List<String> mediaUrls,
  ) {
    final notes = <String>[];

    // 1. 选播放请求：响应含 m3u8 的优先
    RecordedRequest? playReq;
    for (final r in requests) {
      if (r.responseMedia.isNotEmpty) { playReq = r; break; }
    }
    if (playReq == null) {
      for (final r in requests) {
        if (r.isMedia) { playReq = r; break; }
      }
    }

    final playUrl = playReq?.url ??
        (mediaUrls.isNotEmpty ? mediaUrls.first : '');

    if (playReq != null) {
      notes.add('播放请求：${playReq.method} ${_short(playReq.url)}');
      if (playReq.body.isNotEmpty) notes.add('请求体：${_short(playReq.body)}');
    } else if (mediaUrls.isNotEmpty) {
      notes.add('未捕获请求，但有媒体地址：${_short(mediaUrls.first)}');
    } else {
      notes.add('未录到播放请求——请在网页里点播放按钮触发取流');
    }

    final method = playReq?.method ?? 'GET';
    final headers = playReq?.headers ?? const <String, String>{};
    final body = playReq?.body ?? '';

    // 2. 生成完整合法 JS 蜘蛛脚本
    final script = _buildJsSpider(
      siteUrl, playUrl, method, headers, body, mediaUrls,
    );
    notes.add('已生成完整 JS 蜘蛛（含 play/主页/详情），可导入为播放源');

    String name = '';
    try { name = Uri.parse(siteUrl).host.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_'); }
    catch (_) {}

    // 3. 验证脚本
    final validation = validateJsSpider(script);

    return RecordedPlan(
      kind: GeneratedKind.jsSpider,
      playUrl: playUrl,
      method: method,
      headers: headers,
      body: body,
      script: script,
      sourceName: name,
      notes: notes,
      validation: validation,
    );
  }

  /// 生成完整合法 JS 蜘蛛（TVBox 协议）：IIFE + var X + 主页/详情/play + module.exports。
  String _buildJsSpider(
    String siteUrl,
    String url,
    String method,
    Map<String, String> headers,
    String body,
    List<String> mediaUrls,
  ) {
    final buf = StringBuffer();
    buf.writeln('(function () {');
    buf.writeln("var X = {};");
    buf.writeln("X.MV = 'auto_${_slug(siteUrl)}';");
    buf.writeln("X.BASE = ${jsonEncode(siteUrl)};");
    buf.writeln("X.UA = 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36';");
    buf.writeln();
    buf.writeln('X._headers = function () {');
    buf.writeln('  return ${jsonEncode(headers)};');
    buf.writeln('};');
    buf.writeln();

    // 主页：返回空分类（录制源主要为播放服务）
    buf.writeln('X.homeContent = function () {');
    buf.writeln('  return JSON.stringify({class: [], list: []});');
    buf.writeln('};');
    buf.writeln();

    // 主页VOD
    buf.writeln('X.homeVodContent = function () {');
    buf.writeln('  return JSON.stringify({list: []});');
    buf.writeln('};');
    buf.writeln();

    // 详情：返回一个带 play 入口的详情（用录制到的 URL 作为 id）
    buf.writeln('X.detailContent = function (ids) {');
    buf.writeln('  var id = String(ids || "");');
    buf.writeln(r'  var vod = {vod_id: id, vod_name: "录制源", vod_pic: "", vod_play_from: "auto", vod_play_url: "第1集$" + id};');
    buf.writeln('  return JSON.stringify({list: [vod]});');
    buf.writeln('};');
    buf.writeln();

    // 播放：核心——重放录制请求或从直链返回 m3u8
    buf.writeln('X.playerContent = function (flag, id, flags) {');
    if (_isMedia(url)) {
      // 录制到的就是 m3u8：直接返回
      buf.writeln('  return JSON.stringify({parse: 0, playUrl: ${jsonEncode(url)}, url: ${jsonEncode(url)}});');
    } else if (method.toUpperCase() == 'POST' && body.isNotEmpty) {
      buf.writeln('  var resp = req({url: ${jsonEncode(url)}, method: "POST",');
      buf.writeln('    headers: X._headers(), body: ${jsonEncode(body)}});');
      buf.writeln('  if (!resp) return JSON.stringify({parse: 0, playUrl: "", url: ""});');
      buf.writeln('  var text = typeof resp.text === "function" ? resp.text() : String(resp);');
      buf.writeln('  var m3u8 = X._findM3u8(text);');
      buf.writeln('  return JSON.stringify({parse: 0, playUrl: m3u8, url: m3u8});');
    } else {
      buf.writeln('  var resp = req({url: ${jsonEncode(url)}, headers: X._headers()});');
      buf.writeln('  if (!resp) return JSON.stringify({parse: 0, playUrl: "", url: ""});');
      buf.writeln('  var text = typeof resp.text === "function" ? resp.text() : String(resp);');
      buf.writeln('  var m3u8 = X._findM3u8(text);');
      buf.writeln('  return JSON.stringify({parse: 0, playUrl: m3u8, url: m3u8});');
    }
    buf.writeln('};');
    buf.writeln();

    // 从文本找 m3u8 的辅助函数
    buf.writeln('X._findM3u8 = function (text) {');
    buf.writeln('  text = String(text || "");');
    buf.writeln('  var mm = text.match(/https?:\\/\\/[^\\s"\'<>]+?\\.m3u8[^\\s"\'<>]*/);');
    buf.writeln('  if (mm) return mm[0];');
    buf.writeln('  try { var o = JSON.parse(text); return o.videoSrc || o.playUrl || o.m3u8 || o.url || ""; } catch (e) {}');
    buf.writeln('  return "";');
    buf.writeln('};');
    buf.writeln();

    // 导出（TVBox JS 蜘蛛标准）
    buf.writeln('if (typeof module !== "undefined" && module.exports) {');
    buf.writeln('  module.exports = X;');
    buf.writeln('} else {');
    buf.writeln('  globalThis.spider = X;');
    buf.writeln('}');
    buf.writeln('})();');
    return buf.toString();
  }

  /// JS 蜘蛛静态验证：检查必需的运行时函数结构，给详细错误。
  ValidationResult validateJsSpider(String script) {
    final errors = <String>[];
    final warnings = <String>[];
    if (script.trim().isEmpty) {
      errors.add('脚本为空');
      return ValidationResult(ok: false, errors: errors, warnings: warnings);
    }
    // 必需函数（TVBox 协议）
    final required = ['playerContent', 'detailContent', 'homeContent'];
    for (final fn in required) {
      if (!RegExp(r'\b' + fn + r'\b').hasMatch(script)) {
        errors.add('缺少必需函数 $fn() —— JS 蜘蛛必须提供该函数');
      }
    }
    // 括号配平粗检
    final opens = script.split('{').length - 1;
    final closes = script.split('}').length - 1;
    if (opens != closes) {
      errors.add('大括号不配对：{ 有 $opens 个，} 有 $closes 个');
    }
    final po = script.split('(').length - 1;
    final pc = script.split(')').length - 1;
    if (po != pc) {
      errors.add('小括号不配对：( 有 $po 个，) 有 $pc 个');
    }
    // 导出检查
    if (!script.contains('module.exports') && !script.contains('globalThis')) {
      warnings.add('未找到模块导出（module.exports / globalThis），部分环境可能无法加载');
    }
    // 播放地址检查
    if (!script.contains('.m3u8') && !script.contains('playUrl')) {
      warnings.add('脚本中未出现 m3u8/playUrl，可能无法取到播放地址');
    }
    return ValidationResult(
      ok: errors.isEmpty,
      errors: errors,
      warnings: warnings,
    );
  }

  bool _isMedia(String url) => RegExp(
    r'\.(m3u8|mpd|mp4|m4v|mov|flv|m4s|webm)(\?|#|$)',
    caseSensitive: false,
  ).hasMatch(url);

  String _slug(String s) {
    return s.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_').replaceAll(RegExp(r'_+'), '_');
  }

  String _short(String s, [int n = 80]) =>
      s.length > n ? '${s.substring(0, n)}…' : s;
}
