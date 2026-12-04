import 'dart:convert';

import 'package:flutter/material.dart';

import '../core_bridge.dart' show AppRepository;
import '../local_store.dart';
import '../rule_editor_screen.dart';
import 'auto_source_v2.dart';
import '../auto_crawler_screen.dart';
import 'recorder_analyzer.dart';
import 'recorder_screen.dart';
import '../import_center.dart';
import '../element_picker_screen.dart';

/// 自动写源页 v2（方案B增强）：输入网址 → 深度分析（分类/详情/播放/JS）
/// → 预览 → 人工对照微调 → 规则编辑器试跑/导入。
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
  final _analyzer = AutoSourceAnalyzerV2();
  AutoSourceResultV2? _result;
  bool _busy = false;
  bool _deep = true;
  String? _error;
  RecordedPlan? _recordedPlan;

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
      final r = await _analyzer.analyze(url, deep: _deep);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = '分析失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 人工对照：WebView 打开网页，点选元素生成锚点并回填规则。
  void _openPicker() {
    final r = _result;
    final url = _url.text.trim();
    if (r == null || url.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ElementPickerScreen(
          url: url,
          onPicked: (role, anchor) {
            if (!mounted) return;
            setState(() {
              final rule = Map<String, String>.from(r.rule);
              rule[role] = anchor;
              // 重建 result 带更新后的规则
              _result = AutoSourceResultV2(
                kind: r.kind,
                rule: rule,
                notes: [...r.notes, '人工对照已设置「$role」=$anchor'],
                verifyOk: r.verifyOk,
                verifyMessage: r.verifyMessage,
                sourceUrl: r.sourceUrl,
                sourceName: r.sourceName,
                categories: r.categories,
                detailSample: r.detailSample,
                embeddedKeys: r.embeddedKeys,
                listCount: r.listCount,
              );
            });
          },
        ),
      ),
    );
  }

  /// 2026-12-04：自动爬虫——WebView 加载页面，遍历 DOM 分析列表容器。
  void _openCrawler() {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请先输入源网址');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AutoCrawlerScreen(
          url: url,
          onResult: (ruleJson, notes) {
            if (!mounted) return;
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => RuleEditorScreen(
                  repository: widget.repository,
                  store: widget.store,
                  initialRule: ruleJson,
                  initialBase: url,
                  initialName: Uri.parse(url).host,
                ),
              ),
            );
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(notes.join(' · ')), duration: const Duration(seconds: 6)),
            );
          },
        ),
      ),
    );
  }

  /// 打开取流录制器：WebView 打开网址，用户点播放，抓明文 m3u8。
  void _openRecorder() {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请先输入源网址');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RecorderScreen(
          url: url,
          onFinished: (requests, mediaUrls) {
            if (!mounted) return;
            final plan = const RecorderAnalyzer().analyze(url, requests, mediaUrls);
            setState(() => _recordedPlan = plan);
          },
        ),
      ),
    );
  }

  /// 把录制生成的 JS 蜘蛛脚本注册为自定义源。
  Future<void> _registerRecordedSource() async {
    final plan = _recordedPlan;
    if (plan == null || plan.script.isEmpty) return;
    if (!plan.validation.ok) {
      setState(() => _error = '脚本验证未通过，请修正后再导入：\n${plan.validation.message}');
      return;
    }
    final store = widget.store;
    if (store == null) {
      setState(() => _error = '缺少本地存储，无法导入源');
      return;
    }
    setState(() => _busy = true);
    try {
      // JS 蜘蛛源走文件导入通道（ImportEngine），不是 addCustomSource
      // （后者只认 XBPQ JSON，会报"需包含主页url"）。
      final engine = ImportEngine(store: store, repository: widget.repository);
      final report = await engine.importAll([
        ImportCandidate(
          name: plan.fileName,
          bytes: utf8.encode(plan.script),
          ext: 'js',
        ),
      ]);
      if (mounted) {
        final first = report.outcomes.isNotEmpty ? report.outcomes.first : null;
        final msg = first != null
            ? '${first.status.name}：${first.reason}'
            : report.summary;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入结果：$msg')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败：$e（可复制脚本手动导入）')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openInEditor() {
    final r = _result;
    if (r == null) return;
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
            '输入源网址，自动分析分类/列表/详情/播放结构并生成 XBPQ 规则；'
            '识别不准时可用「人工对照」在网页上直接点选元素。',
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
          const SizedBox(height: 8),
          SwitchListTile(
            title: const Text('深度分析（进详情页取样）'),
            value: _deep,
            onChanged: (v) => setState(() => _deep = v),
            dense: true,
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _analyze,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.analytics_outlined),
            label: Text(_busy ? '正在深度分析…' : '分析并生成规则'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('auto-source-recorder-top'),
            onPressed: _openRecorder,
            icon: const Icon(Icons.videocam),
            label: const Text('录制取流（任意网站，点播放抓真实地址）'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('auto-source-crawler'),
            onPressed: _openCrawler,
            icon: const Icon(Icons.check_rounded),
            label: const Text('自动爬虫分析（遍历 DOM 找列表容器）'),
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
                          '判型：${_result!.kindLabel} · 列表 ${_result!.listCount} 条',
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
                      Text('· $n',
                          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    ],
                    if (_result!.categories.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text('识别到的分类：',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        children: [
                          for (final c in _result!.categories.take(15))
                            Chip(label: Text(c.name), visualDensity: VisualDensity.compact),
                        ],
                      ),
                    ],
                    if (_result!.detailSample.name.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text('详情取样：${_result!.detailSample.name}',
                          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                      Text('播放入口 ${_result!.detailSample.playEntries.length} 个',
                          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    ],
                    const SizedBox(height: 12),
                    Text('生成的 XBPQ 规则：',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(maxHeight: 200),
                      padding: const EdgeInsets.all(10),
                      color: colors.surfaceContainerHighest,
                      child: SingleChildScrollView(
                        child: SelectableText(
                          _result!.ruleJson,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          key: const ValueKey('auto-source-picker'),
                          onPressed: _openPicker,
                          icon: const Icon(Icons.touch_app),
                          label: const Text('人工对照点选'),
                        ),
                        OutlinedButton.icon(
                          key: const ValueKey('auto-source-recorder'),
                          onPressed: _openRecorder,
                          icon: const Icon(Icons.videocam),
                          label: const Text('录制取流'),
                        ),
                        FilledButton.icon(
                          onPressed: _openInEditor,
                          icon: const Icon(Icons.edit),
                          label: const Text('规则编辑器/导入'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (_recordedPlan != null) ...[
            const SizedBox(height: 20),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.videocam, color: colors.primary, size: 18),
                        const SizedBox(width: 8),
                        const Text('录制取流结果',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_recordedPlan!.playUrl.isNotEmpty)
                      SelectableText(
                        '播放地址：${_recordedPlan!.playUrl}',
                        style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                      ),
                    for (final n in _recordedPlan!.notes) ...[
                      const SizedBox(height: 4),
                      Text('· $n',
                          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
                    ],
                    const SizedBox(height: 10),
                    // 验证结果：错误红/警告黄/通过绿，便于调试脚本
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _recordedPlan!.validation.ok
                            ? colors.primaryContainer.withValues(alpha: 0.4)
                            : colors.errorContainer.withValues(alpha: 0.4),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _recordedPlan!.validation.ok
                                    ? Icons.check_circle
                                    : Icons.error,
                                size: 16,
                                color: _recordedPlan!.validation.ok
                                    ? colors.primary
                                    : colors.error,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _recordedPlan!.validation.message,
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  color: _recordedPlan!.validation.ok
                                      ? colors.primary
                                      : colors.error,
                                ),
                              ),
                            ],
                          ),
                          for (final e in _recordedPlan!.validation.errors) ...[
                            const SizedBox(height: 4),
                            SelectableText('✗ $e',
                                style: TextStyle(fontSize: 11, color: colors.error)),
                          ],
                          for (final w in _recordedPlan!.validation.warnings) ...[
                            const SizedBox(height: 4),
                            Text('! $w',
                                style: TextStyle(fontSize: 11, color: colors.tertiary)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text('生成的取流脚本：',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      constraints: const BoxConstraints(maxHeight: 160),
                      padding: const EdgeInsets.all(10),
                      color: colors.surfaceContainerHighest,
                      child: SingleChildScrollView(
                        child: SelectableText(
                          _recordedPlan!.script,
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _busy ? null : _registerRecordedSource,
                      icon: const Icon(Icons.add),
                      label: const Text('注册为源'),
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
