import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import 'core_bridge.dart';
import 'local_store.dart';

class RuleEditorScreen extends StatefulWidget {
  const RuleEditorScreen({
    super.key,
    required this.repository,
    this.store,
    this.initialRule,
    this.initialBase,
    this.initialName,
  });

  final AppRepository repository;

  /// 2026-12-02：保存为站点后同步 UI 缓存（不传也能保存，仅少一次即时刷新）。
  final LocalStore? store;

  /// 2026-12-02：自动写源生成的规则 JSON，传入后预填到规则输入框。
  final String? initialRule;

  /// 自动写源分析的源网址/建议名，预填到 base/name（试跑要用正确域名）。
  final String? initialBase;
  final String? initialName;

  @override
  State<RuleEditorScreen> createState() => _RuleEditorScreenState();
}

class _RuleEditorScreenState extends State<RuleEditorScreen> {
  final _name = TextEditingController();
  final _base = TextEditingController();
  final _rule = TextEditingController();
  String _kind = '';
  bool _busy = false;
  String? _result;
  List<Map<String, String>> _preview = const [];

  @override
  void initState() {
    super.initState();
    // 自动写源生成的规则预填到输入框（用户可继续微调再试跑/导入）。
    final initial = widget.initialRule;
    if (initial != null && initial.isNotEmpty) {
      _rule.text = initial;
    }
    final base = widget.initialBase;
    if (base != null && base.isNotEmpty) _base.text = base;
    final name = widget.initialName;
    if (name != null && name.isNotEmpty) _name.text = name;
  }

  @override
  void dispose() {
    _name.dispose();
    _base.dispose();
    _rule.dispose();
    super.dispose();
  }

  Future<void> _validate() async {
    setState(() {
      _busy = true;
      _result = null;
      _preview = const [];
    });
    try {
      final checked = await widget.repository.validateCustomRule(
        name: _name.text,
        base: _base.text,
        rule: _rule.text,
        kind: _kind,
      );
      if (mounted) {
        setState(
          () => _result =
              '校验通过：${checked['name'] ?? ''}（${checked['base'] ?? ''}）',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _result = '校验失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runPreview() async {
    setState(() {
      _busy = true;
      _result = null;
      _preview = const [];
    });
    try {
      final items = await widget.repository.previewCustomRule(
        name: _name.text,
        base: _base.text,
        rule: _rule.text,
        kind: _kind,
      );
      if (mounted) {
        setState(() {
          _preview = items;
          _result = items.isEmpty ? '试跑成功：未取到条目' : '试跑成功：${items.length} 条';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _result = '试跑失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 2026-12-02：把规则保存为站点（自动写源闭环的最后一步）。
  Future<void> _saveAsSite() async {
    final name = _name.text.trim();
    final base = _base.text.trim();
    final rule = _rule.text.trim();
    if (name.isEmpty || rule.isEmpty) {
      setState(() => _result = '请先填写名称与规则 JSON');
      return;
    }
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      await widget.repository.addCustomSource(
        name: name,
        base: base,
        rule: rule,
        kind: _kind,
      );
      // 同步 App 侧站点缓存（不传 store 时跳过，重启也会从核心重载）
      final store = widget.store;
      if (store != null) {
        await store.syncCustomSources(await widget.repository.customSources());
      }
      if (mounted) {
        setState(() => _result = '已保存为站点「$name」，可在站点列表启用');
      }
    } catch (error) {
      if (mounted) setState(() => _result = '保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 2026-12-04：把当前规则导出为文件（.json）。
  /// XBPQ 规则本来是 JSON，导出后可在脚本工作台/其它工具里用，
  /// 也可以当备份。保存目录由用户选，同名先删后写（覆盖）。
  Future<void> _exportToFile() async {
    final rule = _rule.text.trim();
    if (rule.isEmpty) {
      setState(() => _result = '规则为空，无可导出内容');
      return;
    }
    String? dir;
    try {
      dir = await FilePicker.getDirectoryPath(dialogTitle: '选择保存目录');
    } catch (_) {
      dir = null;
    }
    if (!mounted) return;
    if (dir == null || dir.isEmpty) {
      setState(() => _result = '未选择目录，已取消导出');
      return;
    }
    final name = _name.text.trim().isEmpty ? 'rule' : _name.text.trim();
    final safe = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final path = '$dir${Platform.pathSeparator}$safe.json';
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
      f.writeAsStringSync(rule);
      setState(() => _result = '已导出：$path');
    } catch (e) {
      setState(() => _result = '导出失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('蜘蛛规则编辑器')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: '名称'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _base,
            decoration: const InputDecoration(
              labelText: '源网址',
              hintText: 'https://example.com',
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _kind,
            decoration: const InputDecoration(labelText: '源类型'),
            items: const [
              DropdownMenuItem(value: '', child: Text('自动识别')),
              DropdownMenuItem(value: 'web', child: Text('网页源')),
              DropdownMenuItem(value: 'json', child: Text('JSON 源')),
            ],
            onChanged: (value) => setState(() => _kind = value ?? ''),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _rule,
            maxLines: 12,
            decoration: const InputDecoration(
              labelText: 'XBPQ 规则 JSON',
              alignLabelWithHint: true,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _validate,
                icon: const Icon(Icons.check_rounded),
                label: const Text('校验'),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : _runPreview,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('本地试跑'),
              ),
              FilledButton.icon(
                onPressed: _busy ? null : _saveAsSite,
                icon: const Icon(Icons.save_rounded),
                label: const Text('保存为站点'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('rule-export-file'),
                onPressed: _busy ? null : _exportToFile,
                icon: const Icon(Icons.save_rounded),
                label: const Text('导出为文件'),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          if (_result != null)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: SelectableText(_result!),
            ),
          if (_preview.isNotEmpty) ...[
            const SizedBox(height: 8),
            for (final item in _preview)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  item['title'] ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if ((item['id'] ?? '').isNotEmpty) Text(item['id']!),
                    if ((item['cover'] ?? '').isNotEmpty)
                      Text(
                        item['cover']!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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
