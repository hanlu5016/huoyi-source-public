/// 刮削设置页：打开就是出厂预置值（主链全勾、冷门不勾、
/// 常用分类启用），用户勾选改动即落盘记住；底部「恢复默认」
/// 一键回到预置档。
library;

import 'package:flutter/material.dart';

import 'mdcx_checklist.dart';
import 'scrape_engine.dart' show buildAdapters;
import 'scrape_http.dart';
import 'scrape_settings.dart';
import 'site_declarations.dart';

class ScrapeSettingsPage extends StatefulWidget {
  const ScrapeSettingsPage({super.key, this.onSettingsChanged});

  /// 任一改动落盘后回调（网盘屏据此刷新它的刮削服务）。
  final VoidCallback? onSettingsChanged;

  @override
  State<ScrapeSettingsPage> createState() => _ScrapeSettingsPageState();
}

class _ScrapeSettingsPageState extends State<ScrapeSettingsPage> {
  ScrapeSettings? _settings;

  /// 站点自描述汇总（自动归组依据）：装配一次适配器表读声明，
  /// 不发任何请求。
  final Map<String, SiteDeclaration> _declarations =
      buildSiteDeclarations(buildAdapters(ScrapeHttp()));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final settings = await ScrapeSettingsStore.load();
    if (mounted) setState(() => _settings = settings);
  }

  Future<void> _mutate(void Function(ScrapeSettings s) change) async {
    final settings = _settings;
    if (settings == null) return;
    change(settings);
    await ScrapeSettingsStore.save(settings);
    if (mounted) setState(() {});
    widget.onSettingsChanged?.call();
  }

  Future<void> _restoreDefaults() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('恢复默认'),
        content: const Text('把全部刮削设置（站点勾选、归档分类、开关与参数）恢复到出厂预置值？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final defaults = await ScrapeSettingsStore.restoreDefaults();
    if (mounted) setState(() => _settings = defaults);
    widget.onSettingsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final settings = _settings;
    return Scaffold(
      appBar: AppBar(title: const Text('刮削设置')),
      body: settings == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              key: const ValueKey('scrape-settings-list'),
              children: [
                _sectionTitle('刮削开关'),
                SwitchListTile(
                  key: const ValueKey('scrape-setting-auto'),
                  title: const Text('自动刮削'),
                  subtitle: const Text('网盘列表出画后后台增量补封面与标题，不挡浏览与播放'),
                  value: settings.autoScrape,
                  onChanged: (v) => _mutate((s) => s.autoScrape = v),
                ),
                SwitchListTile(
                  key: const ValueKey('scrape-setting-adult'),
                  title: const Text('成人番号链'),
                  subtitle: const Text('有码/无码/FC2/素人/连写 cid 走番号链'),
                  value: settings.adultChainEnabled,
                  onChanged: (v) => _mutate((s) => s.adultChainEnabled = v),
                ),
                SwitchListTile(
                  key: const ValueKey('scrape-setting-guochan'),
                  title: const Text('国产成人链'),
                  subtitle: const Text('无番号国产成人按厂牌词识别、走中文标题检索链'),
                  value: settings.guochanChainEnabled,
                  onChanged: (v) => _mutate((s) => s.guochanChainEnabled = v),
                ),
                SwitchListTile(
                  key: const ValueKey('scrape-setting-cover-upgrade'),
                  title: const Text('封面高清升级'),
                  subtitle: const Text('有 cid 时把封面升级为 DMM 高清大图（宽小于 700 的图按占位过滤）'),
                  value: settings.coverUpgradeEnabled,
                  onChanged: (v) => _mutate((s) => s.coverUpgradeEnabled = v),
                ),
                SwitchListTile(
                  key: const ValueKey('scrape-setting-auto-organize'),
                  title: const Text('自动整理到媒体库'),
                  subtitle: const Text('识别成功的视频自动归入网盘根目录「媒体库」：按女优分专辑、专辑内一个番号一个文件夹；已在女优专辑里的只在专辑内归夹'),
                  value: settings.autoOrganize,
                  onChanged: (v) => _mutate((s) => s.autoOrganize = v),
                ),
                _sectionTitle('刮后归档'),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('关闭'),
                        selected: settings.archiveMode == ArchiveMode.off,
                        onSelected: (_) =>
                            _mutate((s) => s.archiveMode = ArchiveMode.off),
                      ),
                      ChoiceChip(
                        label: const Text('仅页内虚拟分类'),
                        selected:
                            settings.archiveMode == ArchiveMode.virtualOnly,
                        onSelected: (_) => _mutate(
                          (s) => s.archiveMode = ArchiveMode.virtualOnly,
                        ),
                      ),
                      ChoiceChip(
                        label: const Text('真实优先'),
                        selected:
                            settings.archiveMode == ArchiveMode.realFirst,
                        onSelected: (_) => _mutate(
                          (s) => s.archiveMode = ArchiveMode.realFirst,
                        ),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    '真实归档（选「真实优先」后）：五家网盘（115、夸克、百度、阿里、移动云盘）的建夹/移动接口都已接上，'
                    '会在网盘根目录建分类文件夹并把条目移过去（真账号实移待验）；'
                    '出厂默认只做页内虚拟分类，不搬动网盘文件；'
                    '真实归档也只移已刮成且分类明确的条目，未识别永不移动。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                _sectionTitle('归档分类（勾选启用）'),
                for (final name in archiveCategoryNames)
                  CheckboxListTile(
                    key: ValueKey('scrape-category-$name'),
                    title: Text(name),
                    value: settings.archiveCategories.contains(name),
                    onChanged: (v) => _mutate((s) {
                      if (v == true) {
                        s.archiveCategories.add(name);
                      } else {
                        s.archiveCategories.remove(name);
                      }
                    }),
                  ),
                _sectionTitle('站点（按适配器自述自动归组）'),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(
                    '每站按主类型自动归组，跨型的标「兼」；组开关关掉整组停用，'
                    '组内仍可单站勾选。新接入的站点会按其声明自动进组。',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
                for (final group in ScrapeSiteGroup.values)
                  ..._groupSection(settings, group),
                _sectionTitle('参数（出厂预置）'),
                _paramRow('单站最小间隔', '${settings.hostMinIntervalMs} 毫秒'),
                _paramRow('单站超时', '${settings.requestTimeoutSeconds} 秒'),
                _paramRow('单条总预算', '${settings.totalBudgetSeconds} 秒'),
                _paramRow('单条最多试站', '${settings.maxAdaptersPerScrape} 家'),
                _paramRow('后台并发', '${settings.concurrency} 条'),
                _paramRow('正缓存', '${settings.positiveCacheTtlHours} 小时'),
                _paramRow('负缓存', '${settings.negativeCacheTtlMinutes} 分钟'),
                _paramRow('占位图过滤', '宽小于 ${settings.placeholderMinWidth} 拒收'),
                _paramRow('TMDB 语言', settings.tmdbLanguage),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: OutlinedButton.icon(
                    key: const ValueKey('scrape-settings-restore'),
                    icon: const Icon(Icons.restore),
                    label: const Text('恢复默认'),
                    onPressed: _restoreDefaults,
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }

  /// 一组：组头（组名＋数量＋整组开关）＋组内站点（已接入在
  /// 前，同状态按名序——顺序由声明与名字决定，不靠人工排）。
  List<Widget> _groupSection(ScrapeSettings settings, ScrapeSiteGroup group) {
    final entries =
        siteRegistry
            .where((e) => groupOfSite(e.id, _declarations) == group)
            .toList()
          ..sort((a, b) {
            if (a.implemented != b.implemented) {
              return a.implemented ? -1 : 1;
            }
            return a.name.compareTo(b.name);
          });
    if (entries.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${group.label}（${entries.length}）',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const Text('整组', style: TextStyle(fontSize: 12)),
            Switch(
              key: ValueKey('scrape-group-${group.name}'),
              value: settings.groupOn(group),
              onChanged: (v) =>
                  _mutate((s) => s.groupEnabled[group.name] = v),
            ),
          ],
        ),
      ),
      for (final entry in entries) _siteTile(settings, entry),
    ];
  }

  Widget _siteTile(ScrapeSettings settings, SiteEntry entry) {
    final declaration = _declarations[entry.id];
    final subtitleParts = <String>[
      if (declaration != null && declaration.alsoKinds.isNotEmpty)
        '兼：${declaration.alsoKinds.map(kindLabel).join('/')}',
      if (declaration != null && declaration.fieldsCovered.isNotEmpty)
        '字段：${declaration.fieldsCovered.take(6).join('/')}',
      if (!entry.implemented) '未接入${entry.note.isNotEmpty ? '：${entry.note}' : ''}',
      if (entry.implemented && !entry.liveVerified) '未验（本机出口未实证）',
      if (entry.implemented && entry.liveVerified) '已实证',
      if (entry.implemented && entry.note.isNotEmpty) entry.note,
    ];
    return CheckboxListTile(
      key: ValueKey('scrape-site-${entry.id}'),
      title: Text(entry.name),
      subtitle: subtitleParts.isEmpty
          ? null
          : Text(subtitleParts.join(' · ')),
      value: entry.implemented && (settings.siteEnabled[entry.id] ?? false),
      onChanged: entry.implemented
          ? (v) => _mutate((s) => s.siteEnabled[entry.id] = v ?? false)
          : null,
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  Widget _paramRow(String name, String value) {
    return ListTile(
      dense: true,
      title: Text(name),
      trailing: Text(value),
    );
  }
}
