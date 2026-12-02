import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// XBPQ 规则的全部字段角色（按页面层级分组）。
/// 人工对照点选元素后，可指定它属于哪个角色，生成对应锚点。
const _roleGroups = <String, List<String>>{
  '列表页': ['数组', '标题', '链接', '图片', '副标题', '详情url'],
  '详情页': ['影片名称', '简介', '封面', '类型', '导演', '主演', '状态'],
  '播放页': [
    '播放数组', '线路数组', '播放列表', '播放标题', '播放链接',
    '线路标题', '跳转播放链接',
  ],
  '搜索页': ['搜索数组', '搜索标题', '搜索链接', '搜索图片'],
};

/// 人工对照识别页（2026-12-03 重构）。
///
/// 1. WebView 打开真实网页，点选元素 → 生成 CSS 选择器 + 提取方式；
/// 2. 锚点类型按实际页面情况分组提供，且支持自定义输入；
/// 3. 修复"角色与锚点类型不一致"：每个角色按语义生成正确的 p: 锚点。
class ElementPickerScreen extends StatefulWidget {
  const ElementPickerScreen({
    super.key,
    required this.url,
    required this.onPicked,
  });

  final String url;

  /// 回调：字段角色 + 生成的锚点
  final void Function(String role, String anchor) onPicked;

  @override
  State<ElementPickerScreen> createState() => _ElementPickerScreenState();
}

class _ElementPickerScreenState extends State<ElementPickerScreen> {
  late final WebViewController _controller;
  String? _picked;
  String _role = '数组';
  String _group = '列表页';
  bool _picking = false;
  final _customRole = TextEditingController();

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

  @override
  void dispose() {
    _customRole.dispose();
    super.dispose();
  }

  Future<void> _installPicker() async {
    await _controller.runJavaScript(r'''
      (function(){
        if (window.__pickerInstalled) return;
        window.__pickerInstalled = true;
        function cssPath(el){
          if (!el || el.tagName === 'BODY') return 'body';
          var parts = [];
          var cur = el;
          for (var i=0; i<5 && cur && cur.tagName !== 'BODY'; i++){
            var tag = cur.tagName.toLowerCase();
            var cls = (cur.className && typeof cur.className === 'string')
              ? cur.className.trim().split(/\s+/).filter(Boolean)[0] : '';
            var seg = tag + (cls ? '.' + cls : '');
            var id = cur.getAttribute('id');
            if (id && !/^\d/.test(id)) seg = tag + '#' + id;
            if (cur.parentElement){
              var sib = Array.prototype.filter.call(cur.parentElement.children,
                function(x){return x.tagName===cur.tagName && x.className===cur.className;});
              if (sib.length>1) seg += ':nth-child('+(sib.indexOf(cur)+1)+')';
            }
            parts.unshift(seg);
            cur = cur.parentElement;
          }
          return parts.join(' ');
        }
        document.addEventListener('click', function(e){
          if (!window.__picking) return;
          e.preventDefault(); e.stopPropagation();
          var el = e.target;
          var sel = cssPath(el);
          var text = (el.innerText || '').trim().slice(0,80);
          var href = el.getAttribute('href') || '';
          var src = el.getAttribute('data-src') || el.getAttribute('src') || '';
          var title = el.getAttribute('title') || '';
          var alt = el.getAttribute('alt') || '';
          var tag = el.tagName.toLowerCase();
          ElementPick.postMessage(
            sel + '\n标签:' + tag + '\n文本:' + text +
            '\nhref:' + href + '\nsrc:' + src +
            '\ntitle:' + title + '\nalt:' + alt
          );
        }, true);
      })();
    ''');
  }

  void _togglePicking() {
    _picking = !_picking;
    _controller.runJavaScript('window.__picking = ${_picking ? 'true' : 'false'};');
    setState(() {});
  }

  /// 按角色语义生成锚点（修复角色与锚点类型不一致）。
  String _anchorFromPicked(String role) {
    if (_picked == null) return '';
    final lines = _picked!.split('\n');
    final sel = lines.isNotEmpty ? lines.first.trim() : '';
    if (sel.isEmpty) return '';
    String attr(String name) {
      for (final l in lines) {
        if (l.startsWith('$name:')) return l.substring(name.length + 1).trim();
      }
      return '';
    }
    final href = attr('href');
    final src = attr('src');
    final title = attr('title');
    final alt = attr('alt');

    // 角色 → 提取方式
    if (role.contains('数组') || role.contains('列表') || role.contains('线路数组')) {
      return 'p:$sel'; // 容器：直接选元素
    }
    if (role.contains('标题') || role.contains('名称') || role.contains('导演') ||
        role.contains('主演') || role.contains('类型') || role.contains('状态')) {
      if (title.isNotEmpty) return 'p:$sel [title]';
      if (alt.isNotEmpty) return 'p:$sel [alt]';
      return 'p:$sel'; // 元素文本
    }
    if (role.contains('链接')) {
      if (href.isNotEmpty) return 'p:$sel [href]';
      return 'p:$sel a[href]';
    }
    if (role.contains('图片') || role.contains('封面') || role.contains('海报')) {
      if (src.isNotEmpty) return 'p:$sel [src]||p:$sel [data-src]';
      return 'p:$sel img[data-src]||p:$sel img[src]';
    }
    if (role.contains('简介')) return 'p:$sel';
    if (role.contains('播放')) {
      if (href.isNotEmpty) return 'p:$sel [href]';
      return 'p:$sel a[href]';
    }
    // 自定义角色：给一个基础元素锚点，用户可手动改
    return 'p:$sel';
  }

  void _apply() {
    final role = _customRole.text.trim().isNotEmpty
        ? _customRole.text.trim()
        : _role;
    final anchor = _anchorFromPicked(role);
    if (anchor.isEmpty) return;
    widget.onPicked(role, anchor);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final roles = [...(_roleGroups[_group] ?? const <String>[])];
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
                  ? '点选已开启：在网页上点一个元素，自动生成锚点'
                  : '点右上角手形开启点选，再点网页里要识别的元素',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
            ),
          ),
          Expanded(child: WebViewWidget(controller: _controller)),
          if (_picked != null) ...[
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 320),
              padding: const EdgeInsets.all(12),
              color: colors.primaryContainer.withValues(alpha: 0.4),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('已选元素：', style: TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    SelectableText(
                      _picked!,
                      style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                    ),
                    const SizedBox(height: 10),
                    // 页面层级切换
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final g in _roleGroups.keys)
                          ChoiceChip(
                            label: Text(g),
                            selected: _group == g,
                            onSelected: (_) {
                              setState(() {
                                _group = g;
                                _role = (_roleGroups[g] ?? const ['数组']).first;
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 该层级下的锚点类型
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final r in roles)
                          ChoiceChip(
                            label: Text(r),
                            selected: _role == r && _customRole.text.isEmpty,
                            onSelected: (_) {
                              setState(() {
                                _role = r;
                                _customRole.clear();
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 自定义类型
                    TextField(
                      controller: _customRole,
                      decoration: const InputDecoration(
                        labelText: '自定义类型（可选，如：影片名称/播放数组）',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const ValueKey('picker-apply'),
                      onPressed: _apply,
                      icon: const Icon(Icons.check),
                      label: Text('应用为「${_customRole.text.trim().isNotEmpty ? _customRole.text.trim() : _role}」'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
