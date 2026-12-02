import 'dart:convert';

import 'recorder_screen.dart';

/// 从录制结果归纳出的取流方案。
class RecordedPlan {
  const RecordedPlan({
    required this.playUrl,
    required this.method,
    required this.headers,
    required this.body,
    required this.script,
    required this.sourceName,
    required this.notes,
  });

  final String playUrl;
  final String method;
  final Map<String, String> headers;
  final String body;
  final String script;
  final String sourceName;
  final List<String> notes;
}

/// 录制请求分析器：从录制的网络请求里反推播放请求，生成 goja JS 蜘蛛。
///
/// 核心逻辑：
/// 1. 优先用"响应里含 m3u8 的请求"（真正产出播放地址的那条）；
/// 2. 其次用"URL 本身就是 m3u8 的请求"；
/// 3. 归纳 URL/参数模板，生成可直接被 App JS 蜘蛛运行时执行的脚本。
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
    // 2. 其次 URL 本身是媒体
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
      notes.add('未捕获到请求，但有媒体地址：${_short(mediaUrls.first)}');
    } else {
      notes.add('未录到播放请求——请在网页里点播放按钮触发取流');
    }

    final method = playReq?.method ?? 'GET';
    final headers = playReq?.headers ?? const <String, String>{};
    final body = playReq?.body ?? '';

    // 3. 生成 JS 蜘蛛脚本
    final script = _buildScript(playUrl, method, headers, body, mediaUrls);
    notes.add('已生成 goja JS 蜘蛛脚本，注册后走 App 内置 JS 蜘蛛运行时播放');

    String name = '';
    try { name = Uri.parse(siteUrl).host; } catch (_) {}

    return RecordedPlan(
      playUrl: playUrl,
      method: method,
      headers: headers,
      body: body,
      script: script,
      sourceName: name,
      notes: notes,
    );
  }

  /// 生成可被 App JS 蜘蛛运行时执行的脚本。
  /// 运行时暴露：request/get/req/fetch/btoa/atob/Buffer/pdfa/pdfh/pd/setResult。
  String _buildScript(
    String url,
    String method,
    Map<String, String> headers,
    String body,
    List<String> mediaUrls,
  ) {
    final buf = StringBuffer();
    buf.writeln('// 自动写源·取流录制生成（通用模块）');
    buf.writeln('function play() {');

    // 情况A：录制到的 URL 本身就是 m3u8 —— 直接返回，最简单可靠
    if (_isMedia(url)) {
      buf.writeln('  setResult({url: ${jsonEncode(url)}, parse: 0});');
      buf.writeln('}');
      buf.writeln('play();');
      return buf.toString();
    }

    // 情况B：录到了 API 请求 —— 重放它，从响应里提取 m3u8
    buf.writeln('  var headers = ${jsonEncode(headers)};');
    if (method.toUpperCase() == 'POST' && body.isNotEmpty) {
      buf.writeln('  var body = ${jsonEncode(body)};');
      buf.writeln('  var resp = req({url: ${jsonEncode(url)}, method: "POST",');
      buf.writeln('    headers: headers, body: body});');
    } else {
      buf.writeln('  var resp = req({url: ${jsonEncode(url)}, headers: headers});');
    }
    buf.writeln('  if (!resp) return;');
    buf.writeln('  var text = typeof resp.text === "function" ? resp.text() : String(resp);');
    // 用 JS 正则直接匹配，避免复杂转义；再兜底解析 JSON 字段
    buf.writeln('  var mm = text.match(/https?:\\/\\/[^\\s"\'<>]+?\\.m3u8[^\\s"\'<>]*/);');
    buf.writeln('  var m3u8 = mm ? mm[0] : "";');
    buf.writeln('  if (!m3u8 && resp.json) {');
    buf.writeln('    try { var o = resp.json(); m3u8 = o.videoSrc || o.playUrl || o.m3u8 || ""; } catch(e) {}');
    buf.writeln('  }');
    buf.writeln('  if (m3u8) setResult({url: String(m3u8), parse: 0});');
    buf.writeln('}');
    buf.writeln('play();');
    return buf.toString();
  }

  bool _isMedia(String url) => RegExp(
    r'\.(m3u8|mpd|mp4|m4v|mov|flv|m4s|webm)(\?|#|$)',
    caseSensitive: false,
  ).hasMatch(url);

  String _short(String s, [int n = 80]) =>
      s.length > n ? '${s.substring(0, n)}…' : s;
}
