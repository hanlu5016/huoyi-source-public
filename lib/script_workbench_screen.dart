import 'package:flutter/material.dart';

import '../core_bridge.dart' show AppRepository;
import 'script_workbench.dart';

/// 脚本工作台 v2（2026-12-03 重做 UI）。
/// 布局：左侧文件列表；右侧三个标签【编辑】【测试】【结果】。
/// 点测试后自动切到结果标签，每步结果独立大卡片；导出可选目录。
class ScriptWorkbenchScreen extends StatefulWidget {
  const ScriptWorkbenchScreen({super.key, required this.repository});
  final AppRepository repository;

  @override
  State<ScriptWorkbenchScreen> createState() => _ScriptWorkbenchScreenState();
}

class _ScriptWorkbenchScreenState extends State<ScriptWorkbenchScreen>
    with SingleTickerProviderStateMixin {
  late final WorkbenchController _ctrl;
  late final TabController _tab;
  List<SourceFile> _files = const [];
  SourceFile? _current;
  final _editor = TextEditingController();
  final List<StepResult> _results = [];
  String? _validateMsg;
  bool _validateOk = false;
  bool _busy = false;
  String? _lastRunStep;

  final _category = TextEditingController();
  final _query = TextEditingController();
  final _vodId = TextEditingController();
  final _playId = TextEditingController();
  final _page = TextEditingController(text: '1');

  @override
  void initState() {
    super.initState();
    _ctrl = WorkbenchController(repository: widget.repository);
    _tab = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _editor.dispose();
    _category.dispose();
    _query.dispose();
    _vodId.dispose();
    _playId.dispose();
    _page.dispose();
    _tab.dispose();
    super.dispose();
  }

  Future<void> _pickFiles() async {
    final files = await _ctrl.pickFiles();
    if (files.isNotEmpty && mounted) {
      setState(() {
        _files = files;
        _current = null;
        _results.clear();
      });
    }
  }

  Future<void> _pickFolder() async {
    final dir = await _ctrl.pickFolder();
    if (dir != null && mounted) {
      setState(() {
        _files = _ctrl.listFiles();
        _current = null;
        _results.clear();
      });
      if (_files.isEmpty) {
        _snack('目录里没找到 .js/.py 文件，请用「选择脚本文件」');
      }
    }
  }

  void _openFile(SourceFile f) {
    setState(() {
      _current = f;
      _editor.text = _ctrl.read(f);
      _results.clear();
      _validateMsg = null;
      _tab.index = 0;
    });
  }

  void _saveFile() {
    final f = _current;
    if (f == null) return;
    _ctrl.write(f, _editor.text);
    setState(() {
      _files = _ctrl.listFiles();
    });
    _snack('已保存 ${f.name}');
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
    _ctrl.write(f, _editor.text);
    setState(() {
      _busy = true;
      _lastRunStep = step;
    });
    // 直接切到结果页，让用户看得到在跑
    _tab.index = 2;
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
    // 让用户自己选导出目录
    final dir = await _ctrl.pickExportDir();
    if (dir == null || dir.isEmpty) {
      _snack('已取消导出');
      return;
    }
    final path = await _ctrl.exportResults(
      file: f,
      script: _editor.text,
      results: _results,
      exportDir: dir,
    );
    if (mounted) {
      _snack('已导出到：\n$path\n（把这个文件发给 AI 即可辅助改源）');
    }
  }

  Future<void> _reload() async {
    // AI 改完源文件后重载
    final f = _current;
    if (f == null) return;
    setState(() => _editor.text = _ctrl.read(f));
    _snack('已重载 ${f.name}');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), duration: const Duration(seconds: 4)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('脚本工作台'),
        actions: [
          IconButton(
            key: const ValueKey('wb-reload'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _reload,
            tooltip: '重载源文件（AI 改完后点）',
          ),
        ],
      ),
      body: Row(
        children: [
          // 左侧文件栏（固定 210）
          _filePanel(colors),
          const VerticalDivider(width: 1),
          // 右侧：标签页
          if (_current == null)
            const Expanded(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    '先从左侧选择脚本文件\n（点「选择脚本文件」多选 .js/.py，或选文件夹）',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, color: Colors.grey),
                  ),
                ),
              ),
            )
          else
            Expanded(child: _workPanel(colors)),
        ],
      ),
    );
  }

  Widget _filePanel(ColorScheme colors) {
    return SizedBox(
      width: 210,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: const ValueKey('wb-pick-files'),
                onPressed: _pickFiles,
                icon: const Icon(Icons.code),
                label: const Text('选择脚本文件'),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const ValueKey('wb-pick-folder'),
                onPressed: _pickFolder,
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('选择源文件夹'),
              ),
            ),
          ),
          if (_ctrl.exportDir != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Text(
                '导出目录：${_ctrl.exportDir}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant),
              ),
            ),
          const Divider(),
          Expanded(
            child: ListView.builder(
              itemCount: _files.length,
              itemBuilder: (_, i) {
                final f = _files[i];
                final selected = _current?.path == f.path;
                return ListTile(
                  dense: true,
                  selected: selected,
                  selectedTileColor: colors.primaryContainer.withValues(alpha: 0.4),
                  leading: Icon(Icons.code, size: 18,
                      color: selected ? colors.primary : null),
                  title: Text(f.name, maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12,
                          fontWeight: selected ? FontWeight.bold : null)),
                  onTap: () => _openFile(f),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _workPanel(ColorScheme colors) {
    return Column(
      children: [
        TabBar(
          controller: _tab,
          tabs: const [
            Tab(icon: Icon(Icons.play_circle_outline_rounded), text: '编辑'),
            Tab(icon: Icon(Icons.play_arrow_rounded), text: '测试'),
            Tab(icon: Icon(Icons.play_circle_filled_rounded), text: '结果'),
          ],
        ),
        // 文件名 + 操作条（常驻）
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
          child: Row(
            children: [
              Text(_current!.name, style: const TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              if (_validateMsg != null)
                Flexible(
                  child: Text(
                    _validateMsg!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11,
                        color: _validateOk ? colors.primary : colors.error),
                  ),
                ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : _validate,
                icon: const Icon(Icons.check_rounded, size: 16),
                label: const Text('校验'),
              ),
              const SizedBox(width: 6),
              FilledButton.icon(
                onPressed: _saveFile,
                icon: const Icon(Icons.save_rounded, size: 16),
                label: const Text('保存'),
              ),
            ],
          ),
        ),
        Expanded(
          child: TabBarView(
            controller: _tab,
            children: [
              _editorTab(colors),
              _testTab(colors),
              _resultTab(colors),
            ],
          ),
        ),
      ],
    );
  }

  Widget _editorTab(ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: TextField(
        controller: _editor,
        maxLines: null,
        expands: true,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.4),
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          hintText: '脚本内容（可直接编辑，AI 也可改这个文件）',
        ),
      ),
    );
  }

  Widget _testTab(ColorScheme colors) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('测试参数', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _field('分类ID', _category, 140),
              _field('页码', _page, 100),
              _field('搜索词', _query, 160),
              _field('详情ID', _vodId, 140),
              _field('播放ID', _playId, 160),
            ],
          ),
          const SizedBox(height: 24),
          Text('分步执行', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text('点任意按钮 → 自动跳到「结果」标签显示该项结果',
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final s in ['home', 'category', 'search', 'detail', 'play'])
                SizedBox(
                  width: 130,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _run(s),
                    icon: const Icon(Icons.play_circle_outline_rounded),
                    label: Text(s),
                  ),
                ),
            ],
          ),
          if (_busy && _lastRunStep != null) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                const SizedBox(width: 16, height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Text('正在测试 $_lastRunStep …（结果页会自动显示）'),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _field(String label, TextEditingController c, double w) {
    return SizedBox(
      width: w,
      child: TextField(
        controller: c,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      ),
    );
  }

  Widget _resultTab(ColorScheme colors) {
    if (_busy && _results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text('正在测试 $_lastRunStep …'),
          ],
        ),
      );
    }
    if (_results.isEmpty) {
      return const Center(
        child: Text('还没有测试结果\n去「测试」标签点一个按钮',
            textAlign: TextAlign.center, style: TextStyle(color: Colors.grey)),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Text('测试结果（${_results.length}）',
                  style: Theme.of(context).textTheme.titleMedium),
              const Spacer(),
              OutlinedButton.icon(
                key: const ValueKey('wb-clear'),
                onPressed: () => setState(() => _results.clear()),
                icon: const Icon(Icons.delete_sweep_outlined, size: 16),
                label: const Text('清空'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const ValueKey('wb-export'),
                onPressed: _exportResults,
                icon: const Icon(Icons.save_rounded, size: 16),
                label: const Text('导出（选目录）'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: _results.length,
            itemBuilder: (_, i) => _resultCard(_results[i], colors),
          ),
        ),
      ],
    );
  }

  Widget _resultCard(StepResult r, ColorScheme colors) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(r.ok ? Icons.check_rounded : Icons.delete_sweep_outlined,
                    color: r.ok ? colors.primary : colors.error, size: 20),
                const SizedBox(width: 8),
                Text(r.step.toUpperCase(),
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(width: 10),
                Text('${r.elapsedMs}ms · ${r.parsed.length}条',
                    style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
              ],
            ),
            if (r.error.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: colors.errorContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: SelectableText('错误：${r.error}',
                    style: TextStyle(fontSize: 12, color: colors.error)),
              ),
            ],
            if (r.parsed.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('解析结果（${r.parsed.length}条）：',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 4),
              ...r.parsed.take(20).map((item) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: SelectableText(
                  item.entries.map((e) => '${e.key}=${e.value}').join('  |  '),
                  maxLines: 2,
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              )),
            ],
            if (r.raw.isNotEmpty) ...[
              const SizedBox(height: 10),
              ExpansionTile(
                dense: true,
                title: const Text('原始返回（点开看完整数据）',
                    style: TextStyle(fontSize: 12)),
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    color: colors.surfaceContainerHighest,
                    child: SelectableText(r.raw,
                        style: const TextStyle(fontSize: 10, fontFamily: 'monospace')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
