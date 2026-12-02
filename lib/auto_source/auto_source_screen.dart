import 'package:flutter/material.dart';

import '../core_bridge.dart' show AppRepository;
import '../local_store.dart';
import '../rule_editor_screen.dart';
import 'auto_source.dart';

/// 自动写源页（方案B）：输入网址 → 自动分析 → 生成 XBPQ 规则 →
/// 预览 → 跳规则编辑器试跑/导入。
class AutoSourceScreen extends StatefulWidget {
  const AutoSourceScreen({
    super.key,
    required this.repository,
    this.store,
  });
  final AppRepository repository;
  final LocalStore? store;

  @override
  State<AutoSourceScreen> createState() => _AutoSourceScreenState();
}

class _AutoSourceScreenState extends State<AutoSourceScreen> {
  final _url = TextEditingController();
  final _analyzer = AutoSourceAnalyzer();
  AutoSourceResult? _result;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _analyze() async {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请先输入源网址');
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      setState(() => _error = '网址需以 http:// 或 https:// 开头');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      final r = await _analyzer.analyze(url);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = '分析失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openInEditor() {
    final r = _result;
    if (r == null || !r.verifyOk) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RuleEditorScreen(
          repository: widget.repository,
          store: widget.store,
          initialRule: r.ruleJson,
          initialBase: r.sourceUrl,
          initialName: r.sourceName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('自动写源')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '输入一个源网址，自动分析页面结构并生成 XBPQ 规则；'
            '生成后可跳到规则编辑器试跑、微调并导入为站点。',
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: '源网址',
              hintText: 'https://example.com/',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _busy ? null : _analyze,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.auto_fix_high),
            label: Text(_busy ? '正在分析…' : '分析并生成规则'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: TextStyle(color: colors.error)),
          ],
          if (_result != null) ...[
            const SizedBox(height: 20),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          _result!.verifyOk ? Icons.check_circle : Icons.info,
                          color: _result!.verifyOk ? colors.primary : colors.error,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '判型：${_result!.kindLabel}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _result!.verifyMessage,
                      style: TextStyle(
                        color: _result!.verifyOk ? colors.onSurfaceVariant : colors.error,
                        fontSize: 13,
                      ),
                    ),
                    for (final n in _result!.notes) ...[
                      const SizedBox(height: 4),
                      Text('· $n', style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    ],
                    const SizedBox(height: 12),
                    Text('生成的 XBPQ 规则：',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      color: colors.surfaceContainerHighest,
                      child: SelectableText(
                        _result!.ruleJson,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_result!.verifyOk)
                      FilledButton.icon(
                        onPressed: _openInEditor,
                        icon: const Icon(Icons.edit),
                        label: const Text('在规则编辑器中试跑/导入'),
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
