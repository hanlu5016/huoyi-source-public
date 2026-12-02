import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 人工对照识别页（2026-12-02，方案B增强）。
///
/// 用途：自动分析不准时，用 WebView 打开真实网页，用户点选页面元素，
/// 工具生成该元素的 CSS 选择器 + 提取方式（文本/href/src/属性），
/// 回填到规则的对应字段（数组/标题/链接/图片/播放）。
///
/// 这是 zaka skill「人工对照网页识别要素」的 App 内实现。
class ElementPickerScreen extends StatefulWidget {
  const ElementPickerScreen({
    super.key,
    required this.url,
    required this.onPicked,
  });

  final String url;

  /// 回调：字段角色 + 生成的锚点（如 p:.hg-drama-card / p:a[href]）
  final void Function(String role, String anchor) onPicked;

  @override
  State<ElementPickerScreen> createState() => _ElementPickerScreenState();
}

class _ElementPickerScreenState extends State<ElementPickerScreen> {
  late final WebViewController _controller;
  String? _picked;
  String _role = '数组';
  bool _picking = false;
  final _roles = ['数组', '标题', '链接', '图片', '副标题', '详情url', '播放数组', '播放链接'];

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/124.0 Safari/537.36',
      )
      ..addJavaScriptChannel(
        'ElementPick',
        onMessageReceived: (m) {
          if (!mounted) return;
          setState(() => _picked = m.message);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(onPageFinished: (_) => _installPicker()),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  /// 注入点选脚本：点击元素 → 生成稳定 CSS 选择器 + 提取方式。
  Future<void> _installPicker() async {
    await _controller.runJavaScript('''
      (function(){
        if (window.__pickerInstalled) return;
        window.__pickerInstalled = true;
        function cssPath(el){
          if (!el || el.tagName === 'BODY') return 'body';
          var parts = [];
          var cur = el;
          for (var i=0; i<4 && cur && cur.tagName !== 'BODY'; i++){
            var tag = cur.tagName.toLowerCase();
            var cls = (cur.className && typeof cur.className === 'string')
              ? cur.className.trim().split(/\\s+/).filter(Boolean)[0] : '';
            var seg = tag + (cls ? '.' + cls : '');
            // 同名兄弟加 nth-child
            if (cur.parentElement){
              var sib = Array.from(cur.parentElement.children).filter(function(x){return x.tagName===cur.tagName && x.className===cur.className;});
              if (sib.length>1) seg += ':nth-child('+(sib.indexOf(cur)+1)+')';
            }
            parts.unshift(seg);
            cur = cur.parentElement;
          }
          return parts.join(' ');
        }
        function describe(el){
          var sel = cssPath(el);
          var text = (el.innerText || '').trim().slice(0,60);
          var href = el.getAttribute('href') || '';
          var src = el.getAttribute('data-src') || el.getAttribute('src') || '';
          var attr = el.getAttribute('title') || el.getAttribute('alt') || '';
          return sel + '\\n文本:' + text + '\\nhref:' + href + '\\nsrc:' + src + '\\n属性:' + attr;
        }
        document.addEventListener('click', function(e){
          if (!window.__picking) return;
          e.preventDefault(); e.stopPropagation();
          var el = e.target;
          window.__lastPicked = describe(el);
          ElementPick.postMessage(window.__lastPicked);
        }, true);
      })();
    ''');
  }

  void _togglePicking() {
    _picking = !_picking;
    _controller.runJavaScript('window.__picking = ${_picking ? 'true' : 'false'};');
    setState(() {});
  }

  /// 把点选的元素描述转成锚点：取首行的 CSS 路径，转成 p: 选择器。
  String _anchorFromPicked() {
    if (_picked == null) return '';
    final firstLine = _picked!.split('\n').first.trim();
    if (firstLine.isEmpty) return '';
    switch (_role) {
      case '数组':
        return 'p:$firstLine';
      case '标题':
        if (_picked!.contains('属性:') &&
            RegExp(r'属性:.+').stringMatch(_picked!)!.length > 4) {
          return 'p:$firstLine [title]||p:$firstLine [alt]';
        }
        return 'p:$firstLine';
      case '链接':
        return 'p:$firstLine a[href]';
      case '图片':
        return 'p:$firstLine img[data-src]||p:$firstLine img[src]';
      case '详情url':
        return 'p:$firstLine a[href]';
      case '播放数组':
        return 'p:$firstLine';
      case '播放链接':
        return 'p:$firstLine a[href]';
      default:
        return 'p:$firstLine';
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('人工对照识别'),
        actions: [
          IconButton(
            key: const ValueKey('picker-toggle'),
            icon: Icon(_picking ? Icons.close : Icons.touch_app),
            color: _picking ? colors.error : null,
            onPressed: _togglePicking,
            tooltip: _picking ? '停止点选' : '开始点选',
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            color: colors.surfaceContainerHighest,
            child: Text(
              _picking
                  ? '点选模式已开启：在网页上点一个元素，自动生成锚点'
                  : '点右上角手形图标开启点选，然后在网页上点你要识别的元素',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ),
          Expanded(child: WebViewWidget(controller: _controller)),
          if (_picked != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              color: colors.primaryContainer.withValues(alpha: 0.4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('已选元素：', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 4),
                  SelectableText(_picked!, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final r in _roles)
                        ChoiceChip(
                          label: Text(r),
                          selected: _role == r,
                          onSelected: (_) => setState(() => _role = r),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const ValueKey('picker-apply'),
                    onPressed: () {
                      final anchor = _anchorFromPicked();
                      if (anchor.isEmpty) return;
                      widget.onPicked(_role, anchor);
                      Navigator.of(context).pop();
                    },
                    icon: const Icon(Icons.check),
                    label: Text('应用为「$_role」锚点'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
