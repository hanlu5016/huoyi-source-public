import 'package:flutter/material.dart';

import '../core_bridge.dart' show AppRepository;
import 'script_workbench.dart';

/// 脚本工作台 v3（2026-12-04 响应式重做）。
///
/// 布局按屏宽自适应：
/// - 窄屏（手机竖屏，<600dp）：上下布局——顶部文件选择条 + 标签页占满全宽；
/// - 宽屏（平板/横屏，>=600dp）：左侧文件栏 + 右侧标签页。
/// v2 的固定 210dp 侧栏在手机上把编辑器挤成一条窄缝，本版修掉。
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
      if (files.length == 1) _openFile(files.first);
    }
  }

  Future<void> _pickFolder() async {
    final dir = await _ctrl.pickFolder();
    if (dir != null && mounted) {
      final list = _ctrl.listFiles();
      setState(() {
        _files = list;
        _current = null;
        _results.clear();
      });
      if (list.isEmpty) {
        _snack('目录里没找到 .js/.py 文件，请用「选择脚本文件」');
      }
    }
  }

  /// 2026-12-04：新建脚本——选类型、填名字和基础 URL，生成模板文件。
  Future<void> _newScript() async {
    final nameCtl = TextEditingController(text: 'my_spider');
    final baseCtl = TextEditingController(text: 'https://');
    var type = ScriptType.js;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setD) => AlertDialog(
          title: const Text('新建脚本'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<ScriptType>(
                  segments: const [
                    ButtonSegment(value: ScriptType.js, label: Text('JS')),
                    ButtonSegment(value: ScriptType.py, label: Text('PY')),
                    ButtonSegment(value: ScriptType.xbpq, label: Text('XBPQ')),
                  ],
                  selected: {type},
                  onSelectionChanged: (s) => setD(() => type = s.first),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtl,
                  decoration: const InputDecoration(
                    labelText: '文件名',
                    hintText: 'my_spider（自动补 .js/.py/.json）',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: baseCtl,
                  decoration: const InputDecoration(
                    labelText: '站点基础 URL',
                    hintText: 'https://example.com',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  _ctrl.exportDir != null
                      ? '保存到：${_ctrl.exportDir}'
                      : '保存到：未选目录（会提示选择）',
                  style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(ctx2).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('创建')),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) {
      nameCtl.dispose();
      baseCtl.dispose();
      return;
    }
    final name = nameCtl.text.trim();
    final base = baseCtl.text.trim();
    nameCtl.dispose();
    baseCtl.dispose();
    // 没设导出目录就先让用户选一个
    var dir = _ctrl.exportDir;
    if (dir == null || dir.isEmpty) {
      try {
        dir = await _ctrl.pickExportDir();
      } catch (_) {
        dir = null;
      }
      if (!mounted) return;
      if (dir == null || dir.isEmpty) {
        _snack('未选择保存目录，已取消');
        return;
      }
    }
    try {
      final f = _ctrl.createScript(
        type: type, name: name, baseUrl: base, dir: dir,
      );
      setState(() {
        _files = _ctrl.listFiles();
      });
      _openFile(f);
      _snack('已创建 ${f.name}');
    } catch (e) {
      _snack('创建失败：$e');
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
    setState(() => _files = _ctrl.listFiles());
    _snack('已保存 ${f.name}');
  }

  Future<void> _validate() async {
    final f = _current;
    if (f == null) return;
    setState(() => _busy = true);
    final r = await _ctrl.validate(f, _editor.text);
    if (mounted) {
      setState(() {
        _validateOk = r.ok;
        _validateMsg = r.message;
        _busy = false;
      });
    }
  }

  Future<void> _run(String step) async {
    final f = _current;
    if (f == null) return;
    _ctrl.write(f, _editor.text);
    setState(() {
      _busy = true;
      _lastRunStep = step;
    });
    _tab.animateTo(2);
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
    if (mounted) {
      setState(() {
        _results.insert(0, result);
        _busy = false;
      });
    }
  }

  Future<void> _exportResults() async {
    final f = _current;
    if (f == null || _results.isEmpty) return;
    // 2026-12-04：去掉"下载目录"选项——记住上次的导出目录，没选过
    // 才弹目录选择器；之后每次一键导出到同一目录（覆盖旧结果）。
    var dir = _ctrl.exportDir;
    if (dir == null || dir.isEmpty) {
      try {
        dir = await _ctrl.pickExportDir();
      } catch (_) {
        dir = null;
      }
      if (!mounted) return;
      if (dir == null || dir.isEmpty) {
        _snack('未选择导出目录，已取消');
        return;
      }
      setState(() {}); // 左栏显示已选目录
    }
    String path;
    try {
      path = await _ctrl.exportResults(
        file: f,
        script: _editor.text,
        results: _results,
        exportDir: dir,
      );
    } catch (e) {
      if (mounted) _snack('导出失败：$e\n（若为 Permission denied，删掉旧结果文件再试）');
      return;
    }
    if (mounted) {
      _snack('已导出（覆盖旧文件）：\n$path');
    }
  }
  Future<void> _reload() async {
    final f = _current;
    if (f == null) {
      setState(() => _files = _ctrl.listFiles());
      return;
    }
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('脚本工作台'),
        actions: [
          IconButton(
            key: const ValueKey('wb-reload'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _reload,
            tooltip: '重载源文件',
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 600;
          return wide ? _wideLayout(context) : _narrowLayout(context);
        },
      ),
    );
  }

  // ---------- 窄屏：上下布局 ----------
  Widget _narrowLayout(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        // 顶部：选文件 + 当前文件选择
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          color: colors.surfaceContainerHighest.withValues(alpha: 0.4),
          child: Row(
            children: [
              OutlinedButton.icon(
                key: const ValueKey('wb-pick-files'),
                onPressed: _pickFiles,
                icon: const Icon(Icons.code, size: 18),
                label: const Text('选文件'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const ValueKey('wb-new'),
                onPressed: _newScript,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('新建'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const ValueKey('wb-pick-folder'),
                onPressed: _pickFolder,
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                label: const Text('选目录'),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _files.isEmpty
                    ? Text('未选文件',
                        style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant))
                    : DropdownButtonHideUnderline(
                        child: DropdownButton<SourceFile>(
                          isExpanded: true,
                          value: _current,
                          hint: Text('选择文件（${_files.length}）',
                              style: const TextStyle(fontSize: 12)),
                          items: [
                            for (final f in _files)
                              DropdownMenuItem(
                                value: f,
                                child: Text(f.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13)),
                              ),
                          ],
                          onChanged: (f) { if (f != null) _openFile(f); },
                        ),
                      ),
              ),
            ],
          ),
        ),
        if (_current == null)
          const Expanded(
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '点「选文件」多选 .js / .py 脚本\n选好后从上面的下拉框切换',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Colors.grey),
                ),
              ),
            ),
          )
        else
          Expanded(child: _workArea(context, compact: true)),
      ],
    );
  }

  // ---------- 宽屏：左右布局 ----------
  Widget _wideLayout(BuildContext context) {
    return Row(
      children: [
        _sidePanel(context),
        const VerticalDivider(width: 1),
        if (_current == null)
          const Expanded(
            child: Center(
              child: Text('从左侧选择脚本文件',
                  style: TextStyle(fontSize: 15, color: Colors.grey)),
            ),
          )
        else
          Expanded(child: _workArea(context, compact: false)),
      ],
    );
  }

  Widget _sidePanel(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 240,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _pickFiles,
                icon: const Icon(Icons.code, size: 18),
                label: const Text('选择脚本文件'),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _pickFolder,
                icon: const Icon(Icons.folder_open_outlined, size: 18),
                label: const Text('选择源文件夹'),
              ),
            ),
          ),
          const Divider(),
          Expanded(
            child: ListView.builder(
              itemCount: _files.length,
              itemBuilder: (_, i) {
                final f = _files[i];
                final sel = _current?.path == f.path;
                return ListTile(
                  dense: true,
                  selected: sel,
                  selectedTileColor: colors.primaryContainer.withValues(alpha: 0.4),
                  leading: Icon(Icons.code, size: 18,
                      color: sel ? colors.primary : null),
                  title: Text(f.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13,
                          fontWeight: sel ? FontWeight.bold : null)),
                  onTap: () => _openFile(f),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _workArea(BuildContext context, {required bool compact}) {
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        // 文件操作条
        Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 14, vertical: 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _current!.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: _busy ? null : _validate,
                icon: Icon(Icons.check_rounded, size: 20,
                    color: _validateMsg == null
                        ? null
                        : (_validateOk ? colors.primary : colors.error)),
                tooltip: '校验',
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: _saveFile,
                icon: const Icon(Icons.save_rounded, size: 20),
                tooltip: '保存',
              ),
            ],
          ),
        ),
        if (_validateMsg != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: (_validateOk ? colors.primaryContainer : colors.errorContainer)
                  .withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(_validateMsg!,
                style: TextStyle(fontSize: 11,
                    color: _validateOk ? colors.onPrimaryContainer : colors.error)),
          ),
        // 标签页（文字式，窄屏不会被裁）
        TabBar(
          controller: _tab,
          labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
          tabs: const [
            Tab(height: 40, text: '编辑'),
            Tab(height: 40, text: '测试'),
            Tab(height: 40, text: '结果'),
          ],
        ),
        Expanded(
          child: TabBarView(
            controller: _tab,
            children: [
              _editorTab(),
              _testTab(context),
              _resultTab(context),
            ],
          ),
        ),
      ],
    );
  }

  Widget _editorTab() {
    // 代码区：等宽字，横向可滚，避免窄屏逐字折行
    return Padding(
      padding: const EdgeInsets.all(10),
      child: TextField(
        controller: _editor,
        maxLines: null,
        expands: true,
        textAlignVertical: TextAlignVertical.top,
        style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.5),
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          isDense: true,
          contentPadding: EdgeInsets.all(10),
          hintText: '脚本内容',
        ),
      ),
    );
  }

  Widget _testTab(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text('测试参数', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _field('分类ID', _category, 130),
            _field('页码', _page, 90),
            _field('搜索词', _query, 150),
            _field('详情ID', _vodId, 130),
            _field('播放ID', _playId, 150),
          ],
        ),
        const SizedBox(height: 20),
        Text('分步执行', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        Text('点按钮后自动切到「结果」标签',
            style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final s in ['home', 'category', 'search', 'detail', 'play'])
              FilledButton(
                onPressed: _busy ? null : () => _run(s),
                child: Text(s),
              ),
          ],
        ),
        if (_busy && _lastRunStep != null) ...[
          const SizedBox(height: 20),
          Row(
            children: [
              const SizedBox(
                  width: 16, height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Text('正在测试 $_lastRunStep …'),
            ],
          ),
        ],
      ],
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
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        ),
        style: const TextStyle(fontSize: 13),
      ),
    );
  }

  Widget _resultTab(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (_busy && _results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 14),
            Text('正在测试 $_lastRunStep …'),
          ],
        ),
      );
    }
    if (_results.isEmpty) {
      return const Center(
        child: Text('还没有结果\n去「测试」标签点一个按钮',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey)),
      );
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              Text('结果（${_results.length}）',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              const Spacer(),
              TextButton(
                onPressed: () => setState(() => _results.clear()),
                child: const Text('清空'),
              ),
              const SizedBox(width: 4),
              FilledButton.icon(
                key: const ValueKey('wb-export'),
                onPressed: _exportResults,
                icon: const Icon(Icons.save_rounded, size: 16),
                label: const Text('导出'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            itemCount: _results.length,
            itemBuilder: (_, i) => _resultCard(_results[i], colors),
          ),
        ),
      ],
    );
  }

  Widget _resultCard(StepResult r, ColorScheme colors) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(r.ok ? Icons.check_rounded : Icons.delete_sweep_outlined,
                    color: r.ok ? colors.primary : colors.error, size: 18),
                const SizedBox(width: 6),
                Text(r.step.toUpperCase(),
                    style: const TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(width: 8),
                Text('${r.elapsedMs}ms · ${r.parsed.length}条',
                    style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant)),
              ],
            ),
            if (r.error.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colors.errorContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: SelectableText(r.error,
                    style: TextStyle(fontSize: 11, color: colors.error)),
              ),
            ],
            if (r.parsed.isNotEmpty) ...[
              const SizedBox(height: 8),
              ...r.parsed.take(15).map((item) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: SelectableText(
                      item.entries.map((e) => '${e.key}=${e.value}').join('  |  '),
                      maxLines: 2,
                      style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace'),
                    ),
                  )),
            ],
            if (r.raw.isNotEmpty)
              ExpansionTile(
                dense: true,
                tilePadding: EdgeInsets.zero,
                title: const Text('原始返回', style: TextStyle(fontSize: 12)),
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    color: colors.surfaceContainerHighest,
                    child: SelectableText(r.raw,
                        style: const TextStyle(
                            fontSize: 10, fontFamily: 'monospace')),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
