import 'package:flutter/material.dart';

import '../core_bridge.dart' show AppRepository;
import 'script_workbench.dart';

/// 脚本工作台（2026-12-03 完整版）。
/// 选本地文件夹 → 浏览/编辑 .js/.py 源 → 分步执行测试 → 导出结果给 AI 辅助。
class ScriptWorkbenchScreen extends StatefulWidget {
  const ScriptWorkbenchScreen({super.key, required this.repository});
  final AppRepository repository;

  @override
  State<ScriptWorkbenchScreen> createState() => _ScriptWorkbenchScreenState();
}

class _ScriptWorkbenchScreenState extends State<ScriptWorkbenchScreen> {
  late final WorkbenchController _ctrl;
  List<SourceFile> _files = const [];
  SourceFile? _current;
  final _editor = TextEditingController();
  final List<StepResult> _results = [];
  String? _validateMsg;
  bool _validateOk = false;
  bool _busy = false;
  // 分步参数
  final _category = TextEditingController();
  final _query = TextEditingController();
  final _vodId = TextEditingController();
  final _playId = TextEditingController();
  final _page = TextEditingController(text: '1');

  @override
  void initState() {
    super.initState();
    _ctrl = WorkbenchController(repository: widget.repository);
  }

  @override
  void dispose() {
    _editor.dispose();
    _category.dispose();
    _query.dispose();
    _vodId.dispose();
    _playId.dispose();
    _page.dispose();
    super.dispose();
  }

  Future<void> _pickFolder() async {
    final dir = await _ctrl.pickFolder();
    if (dir != null) {
      setState(() {
        _files = _ctrl.listFiles();
        _current = null;
        _results.clear();
      });
    }
  }

  Future<void> _pickFiles() async {
    final files = await _ctrl.pickFiles();
    if (files.isNotEmpty) {
      setState(() {
        _files = files;
        _current = null;
        _results.clear();
      });
    }
  }

  void _openFile(SourceFile f) {
    setState(() {
      _current = f;
      _editor.text = _ctrl.read(f);
      _results.clear();
      _validateMsg = null;
    });
  }

  void _saveFile() {
    final f = _current;
    if (f == null) return;
    _ctrl.write(f, _editor.text);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已保存 ${f.name}')),
    );
  }

  Future<void> _validate() async {
    final f = _current;
    if (f == null) return;
    setState(() => _busy = true);
    final r = await _ctrl.validate(f, _editor.text);
    if (mounted) setState(() {
      _validateOk = r.ok;
      _validateMsg = r.message;
      _busy = false;
    });
  }

  Future<void> _run(String step) async {
    final f = _current;
    if (f == null) return;
    setState(() => _busy = true);
    // 保存当前编辑内容再跑
    _ctrl.write(f, _editor.text);
    final result = await _ctrl.runStep(
      file: f,
      script: _editor.text,
      step: step,
      category: _category.text.trim(),
      page: int.tryParse(_page.text.trim()) ?? 1,
      query: _query.text.trim(),
      vodId: _vodId.text.trim(),
      flag: 'auto',
      playId: _playId.text.trim(),
    );
    if (mounted) setState(() {
      _results.insert(0, result);
      _busy = false;
    });
  }

  Future<void> _exportResults() async {
    final f = _current;
    if (f == null || _results.isEmpty) return;
    // 导出目录：用当前源文件夹（AI 可读该目录）
    final dir = _ctrl.folder ?? '';
    if (dir.isEmpty) return;
    final path = await _ctrl.exportResults(
      file: f,
      script: _editor.text,
      results: _results,
      exportDir: dir,
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('结果已导出：${path.split('/').last}\n把这个文件名发给 AI 即可辅助改源')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('脚本工作台'),
        actions: [
          IconButton(
            key: const ValueKey('wb-refresh'),
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() {
              _files = _ctrl.listFiles();
              if (_current != null) {
                final match = _files.where((f) => f.path == _current!.path);
                if (match.isNotEmpty) _editor.text = _ctrl.read(match.first);
              }
            }),
            tooltip: '刷新（AI 改完源文件后点这里重载）',
          ),
        ],
      ),
      body: Row(
        children: [
          // 左侧：文件夹 + 文件列表
          SizedBox(
            width: 200,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    children: [
                      FilledButton.icon(
                        key: const ValueKey('wb-pick-files'),
                        onPressed: _pickFiles,
                        icon: const Icon(Icons.code),
                        label: const Text('选择脚本文件'),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton.icon(
                        key: const ValueKey('wb-pick-folder'),
                        onPressed: _pickFolder,
                        icon: const Icon(Icons.folder_open),
                        label: const Text('选择源文件夹'),
                      ),
                    ],
                  ),
                ),
                if (_ctrl.folder != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(_ctrl.folder!,
                        maxLines: 2, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant)),
                  ),
                const Divider(),
                Expanded(
                  child: ListView.builder(
                    itemCount: _files.length,
                    itemBuilder: (_, i) {
                      final f = _files[i];
                      return ListTile(
                        dense: true,
                        selected: _current?.path == f.path,
                        leading: Icon(
                          Icons.code,
                          size: 16,
                        ),
                        title: Text(f.name, maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12)),
                        onTap: () => _openFile(f),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          const VerticalDivider(),
          // 右侧：编辑 + 测试 + 结果
          if (_current == null)
            const Expanded(
              child: Center(child: Text('请选择一个源文件夹，再点开 .js / .py 文件')),
            )
          else
            Expanded(
              child: Column(
                children: [
                  // 顶部：文件名 + 保存/校验
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        Text(_current!.name,
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                        const Spacer(),
                        OutlinedButton.icon(
                          onPressed: _busy ? null : _validate,
                          icon: const Icon(Icons.check_circle_outline),
                          label: const Text('校验'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _saveFile,
                          icon: const Icon(Icons.save),
                          label: const Text('保存'),
                        ),
                      ],
                    ),
                  ),
                  if (_validateMsg != null)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.symmetric(horizontal: 12),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: _validateOk
                            ? colors.primaryContainer.withValues(alpha: 0.4)
                            : colors.errorContainer.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(_validateMsg!,
                          style: TextStyle(fontSize: 11,
                              color: _validateOk ? colors.primary : colors.error)),
                    ),
                  // 编辑区
                  Expanded(
                    flex: 3,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: TextField(
                        controller: _editor,
                        maxLines: null,
                        expands: true,
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 11),
                        decoration: const InputDecoration(
                          border: OutlineInputBorder(),
                          hintText: '脚本内容（可直接编辑，AI 也可改这个文件）',
                        ),
                      ),
                    ),
                  ),
                  // 分步参数
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        SizedBox(width: 90, child: TextField(controller: _category,
                          decoration: const InputDecoration(labelText: '分类ID', isDense: true))),
                        SizedBox(width: 70, child: TextField(controller: _page,
                          decoration: const InputDecoration(labelText: '页', isDense: true))),
                        SizedBox(width: 110, child: TextField(controller: _query,
                          decoration: const InputDecoration(labelText: '搜索词', isDense: true))),
                        SizedBox(width: 110, child: TextField(controller: _vodId,
                          decoration: const InputDecoration(labelText: '详情ID', isDense: true))),
                        SizedBox(width: 110, child: TextField(controller: _playId,
                          decoration: const InputDecoration(labelText: '播放ID', isDense: true))),
                      ],
                    ),
                  ),
                  // 分步执行按钮
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final s in ['home', 'category', 'search', 'detail', 'play'])
                          OutlinedButton(
                            onPressed: _busy ? null : () => _run(s),
                            child: Text(s),
                          ),
                        FilledButton.icon(
                          key: const ValueKey('wb-export'),
                          onPressed: _results.isEmpty ? null : _exportResults,
                          icon: const Icon(Icons.upload_file),
                          label: const Text('导出结果给AI'),
                        ),
                      ],
                    ),
                  ),
                  // 结果区
                  Expanded(
                    flex: 2,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: _results.length,
                      itemBuilder: (_, i) {
                        final r = _results[i];
                        return Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(r.ok ? Icons.check_circle : Icons.error,
                                        size: 16,
                                        color: r.ok ? colors.primary : colors.error),
                                    const SizedBox(width: 6),
                                    Text('${r.step} · ${r.elapsedMs}ms · ${r.parsed.length}条',
                                        style: const TextStyle(fontWeight: FontWeight.bold)),
                                  ],
                                ),
                                if (r.error.isNotEmpty)
                                  SelectableText(r.error,
                                      style: TextStyle(fontSize: 11, color: colors.error)),
                                for (final item in r.parsed.take(8))
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      item.entries.take(4).map((e) => '${e.key}=${e.value}').join(' | '),
                                      maxLines: 1, overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                                    ),
                                  ),
                                if (r.raw.isNotEmpty)
                                  ExpansionTile(
                                    title: const Text('原始返回', style: TextStyle(fontSize: 11)),
                                    children: [
                                      SelectableText(r.raw,
                                          style: const TextStyle(fontSize: 10, fontFamily: 'monospace')),
                                    ],
                                  ),
                              ],
                            ),
                          ),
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
