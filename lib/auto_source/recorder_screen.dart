import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 一条录制的网络请求。
class RecordedRequest {
  RecordedRequest({
    required this.method,
    required this.url,
    this.headers = const {},
    this.body = '',
    this.isMedia = false,
    this.responseMedia = const [],
  });

  final String method;
  final String url;
  final Map<String, String> headers;
  final String body;
  final bool isMedia;
  final List<String> responseMedia;

  Map<String, dynamic> toJson() => {
    'method': method,
    'url': url,
    'headers': headers,
    'body': body,
    'isMedia': isMedia,
    'responseMedia': responseMedia,
  };
}

/// 网站取流录制器（通用模块，2026-12-03）。
///
/// 复用项目现有 MediaSniffer.probeScript 的思路，增强为记录完整请求：
/// 用 WebView 打开任意视频站详情页，用户手动点播放，hook 捕获
/// fetch/XHR/WebSocket/<video> 请求与响应里的明文 m3u8，反推取流规则。
/// 关键：hook 在浏览器端，拿到的是 JS 解密后的真实播放地址，与加密方式无关。
class RecorderScreen extends StatefulWidget {
  const RecorderScreen({
    super.key,
    required this.url,
    required this.onFinished,
  });

  final String url;

  /// 录制完成后回传：所有请求 + 命中的媒体地址列表
  final void Function(List<RecordedRequest> requests, List<String> mediaUrls)
      onFinished;

  @override
  State<RecorderScreen> createState() => _RecorderScreenState();
}

class _RecorderScreenState extends State<RecorderScreen> {
  late final WebViewController _controller;
  final List<RecordedRequest> _requests = [];
  final List<String> _media = [];
  String? _lastStatus;
  bool _recording = true;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36',
      )
      ..addJavaScriptChannel('RecordedReq', onMessageReceived: (m) {
        try {
          final o = jsonDecode(m.message) as Map<String, dynamic>;
          final req = RecordedRequest(
            method: (o['method'] ?? 'GET').toString(),
            url: (o['url'] ?? '').toString(),
            headers: Map<String, String>.from(
              (o['headers'] as Map? ?? {}).map((k, v) => MapEntry('$k', '$v')),
            ),
            body: (o['body'] ?? '').toString(),
            isMedia: o['isMedia'] == true,
            responseMedia: (o['responseMedia'] as List? ?? const [])
                .map((e) => e.toString())
                .toList(),
          );
          if (!mounted) return;
          setState(() {
            _requests.add(req);
            for (final u in req.responseMedia) {
              if (!_media.contains(u)) _media.add(u);
            }
            if (req.isMedia && !_media.contains(req.url)) _media.add(req.url);
          });
        } catch (_) {}
      })
      ..addJavaScriptChannel('RecordedMedia', onMessageReceived: (m) {
        if (!mounted) return;
        setState(() {
          if (!_media.contains(m.message)) _media.add(m.message);
        });
      })
      ..setNavigationDelegate(NavigationDelegate(
        onPageFinished: (_) async {
          await _installHook();
          if (mounted) setState(() => _lastStatus = '页面加载完成，hook 已注入');
        },
      ))
      ..loadRequest(Uri.parse(widget.url));
  }

  /// 注入增强 hook：在 MediaSniffer 基础上记录完整请求 URL/headers/body。
  Future<void> _installHook() async {
    await _controller.runJavaScript(r'''
(function () {
  if (window.__recorderInstalled) return;
  window.__recorderInstalled = true;
  var mediaPattern = /\.(m3u8|mpd|mp4|m4v|mov|flv|m4s|webm|m4a|aac|mp3|wav|ogg)(\?|#|$)/i;
  var textPattern = /https?:\/\/[^\s"'<>\\]+?\.(?:m3u8|mpd|mp4|m4v|mov|flv|m4s|webm|m4a|aac|mp3|wav|ogg)(?:\?[^\s"'<>\\]*)?/gi;

  function extractMedia(text) {
    if (typeof text !== 'string') return [];
    var out = [];
    var found = text.match(textPattern);
    if (found) found.forEach(function (u) { if (out.indexOf(u) < 0) out.push(u); });
    return out;
  }
  function isMediaUrl(url) {
    return typeof url === 'string' && mediaPattern.test(url);
  }
  function record(req) {
    try { RecordedReq.postMessage(JSON.stringify(req)); } catch (e) {}
  }
  function reportMedia(url) {
    if (isMediaUrl(url)) {
      try { RecordedMedia.postMessage(url); } catch (e) {}
    }
  }

  // ---- XHR ----
  var openOrig = XMLHttpRequest.prototype.open;
  var sendOrig = XMLHttpRequest.prototype.send;
  var setHeaderOrig = XMLHttpRequest.prototype.setRequestHeader;
  XMLHttpRequest.prototype.open = function (method, url) {
    this.__rec = { method: method, url: String(url), headers: {}, body: '' };
    reportMedia(this.__rec.url);
    return openOrig.apply(this, arguments);
  };
  XMLHttpRequest.prototype.setRequestHeader = function (k, v) {
    if (this.__rec) this.__rec.headers[k] = v;
    return setHeaderOrig.apply(this, arguments);
  };
  XMLHttpRequest.prototype.send = function (body) {
    var xhr = this;
    if (xhr.__rec) {
      xhr.__rec.body = (typeof body === 'string') ? body.slice(0, 4000) : '';
      xhr.addEventListener('load', function () {
        var found = [];
        try { found = extractMedia(xhr.responseText); } catch (e) {}
        var rec = xhr.__rec;
        rec.responseMedia = found;
        rec.isMedia = isMediaUrl(rec.url) || found.length > 0;
        record(rec);
        found.forEach(reportMedia);
      });
    }
    return sendOrig.apply(this, arguments);
  };

  // ---- fetch ----
  var fetchOrig = window.fetch;
  if (fetchOrig) {
    window.fetch = function (input, init) {
      var url = typeof input === 'string' ? input : (input && input.url) || '';
      var method = (init && init.method) || (input && input.method) || 'GET';
      var headers = {};
      try {
        var h = (init && init.headers) || (input && input.headers);
        if (h && h.forEach) h.forEach(function (v, k) { headers[k] = v; });
        else if (h) for (var k2 in h) headers[k2] = h[k2];
      } catch (e) {}
      var body = '';
      try { if (init && init.body && typeof init.body === 'string') body = init.body.slice(0, 4000); } catch (e) {}
      reportMedia(url);
      var result = fetchOrig.apply(this, arguments);
      try {
        result.then(function (response) {
          try {
            response.clone().text().then(function (text) {
              var found = extractMedia(text);
              record({ method: method, url: String(url), headers: headers,
                body: body, responseMedia: found,
                isMedia: isMediaUrl(url) || found.length > 0 });
              found.forEach(reportMedia);
            }).catch(function () {});
          } catch (e) {}
          return response;
        });
      } catch (e) {}
      return result;
    };
  }

  // ---- WebSocket ----
  var wsOrig = window.WebSocket;
  if (wsOrig) {
    window.WebSocket = function (url, protocols) {
      reportMedia(String(url));
      record({ method: 'WS', url: String(url), headers: {}, body: '',
        responseMedia: [], isMedia: isMediaUrl(url) });
      var ws = protocols ? new wsOrig(url, protocols) : new wsOrig(url);
      try {
        ws.addEventListener('message', function (e) {
          try {
            var found = extractMedia(typeof e.data === 'string' ? e.data : '');
            found.forEach(reportMedia);
          } catch (err) {}
        });
      } catch (e) {}
      return ws;
    };
    window.WebSocket.prototype = wsOrig.prototype;
  }

  // ---- DOM / video / performance ----
  function scanDom() {
    document.querySelectorAll('video,audio,source,embed,object').forEach(function (n) {
      reportMedia(n.currentSrc || n.src || n.data || '');
    });
    document.querySelectorAll('script').forEach(function (n) {
      extractMedia(n.textContent || '').forEach(reportMedia);
    });
    if (window.performance && performance.getEntriesByType) {
      performance.getEntriesByType('resource').forEach(function (e) {
        reportMedia(e.name);
      });
    }
  }
  new MutationObserver(scanDom).observe(document.documentElement, {
    childList: true, subtree: true, attributes: true, attributeFilter: ['src']
  });
  scanDom();
})();
''');
  }

  void _finish() {
    if (!_recording) return;
    setState(() => _recording = false);
    widget.onFinished(List.unmodifiable(_requests), List.unmodifiable(_media));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('取流录制器'),
        actions: [
          IconButton(
            key: const ValueKey('recorder-finish'),
            icon: const Icon(Icons.done),
            onPressed: _finish,
            tooltip: '完成录制并生成规则',
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            color: colors.primaryContainer.withValues(alpha: 0.4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '在下方网页里手动点播放，工具会抓取解密后的真实 m3u8 地址。',
                  style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
                ),
                const SizedBox(height: 4),
                Text(
                  '${_lastStatus ?? '正在加载…'} · 请求 ${_requests.length} 条 · 媒体 ${_media.length} 条',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
          if (_media.isNotEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              color: colors.tertiaryContainer.withValues(alpha: 0.5),
              child: Text(
                '抓到播放地址：${_media.first}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
              ),
            ),
          Expanded(flex: 3, child: WebViewWidget(controller: _controller)),
          // 录制到的请求列表（下半屏）
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Text('录制的请求（${_requests.length}）',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: _requests.length,
                    itemBuilder: (_, i) {
                      final r = _requests[i];
                      return ListTile(
                        dense: true,
                        leading: Icon(
                          r.isMedia ? Icons.play_circle : Icons.http,
                          color: r.isMedia ? colors.primary : null,
                          size: 18,
                        ),
                        title: Text(
                          '${r.method} ${r.url}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                        ),
                        subtitle: r.responseMedia.isNotEmpty
                            ? Text('→ ${r.responseMedia.first}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10, color: colors.primary))
                            : null,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
