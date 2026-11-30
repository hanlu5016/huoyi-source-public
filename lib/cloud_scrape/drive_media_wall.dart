/// 网盘媒体库海报墙（呈现层）：把刮削记录（[ScrapeStore]）组织
/// 成媒体库式墙面——顶部大图轮播、「媒体库」分型分组卡、「最
/// 近更新」海报流。只呈现记录里真有的字段：评分 0（没刮到）
/// 不显角标、没封面不上海报，绝不编造。
///
/// 点卡分发不在本文件：墙面只把 [WallEntry] 交回宿主屏，由宿
/// 主按文件夹点卡同一条路分发（见 multimedia_screen）。
library;

import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../core_bridge.dart';
import '../models.dart';
import '../resume_playback.dart';
import '../widgets.dart';
import 'scrape_ad_disposal.dart' show adCollectionName;
import 'scrape_models.dart';
import 'scrape_store.dart';
import 'site_declarations.dart' show kindLabel;

/// 墙面一条：一条刮成记录的展示投影，字段全部来自记录本身。
class WallEntry {
  WallEntry(this.record);

  final ScrapeRecord record;

  ScrapedMeta get meta => record.meta!;

  ScrapeKind get kind => record.kind;

  /// 所属网盘 id：指纹首段（网盘id|条目id|文件名）最准，老记录
  /// 无指纹时按条目 id 的 `<网盘>:` 前缀还原。
  String get providerId {
    final fingerprint = record.fingerprint;
    if (fingerprint.isNotEmpty) {
      final first = fingerprint.split('|').first;
      if (first.isNotEmpty) return first;
    }
    final key = record.key;
    final idx = key.indexOf(':');
    return idx < 0 ? '' : key.substring(0, idx);
  }

  String get title => meta.title;

  String get cover => meta.coverUrl;

  /// 大图：有 fanart 用 fanart，否则用封面。
  String get backdrop =>
      meta.fanartUrl.isNotEmpty ? meta.fanartUrl : meta.coverUrl;

  /// 评分（0＝没刮到，界面不显角标）。
  double get rating => meta.rating;

  String get year {
    if (meta.year.isNotEmpty) return meta.year;
    final date = meta.releaseDate;
    return date.length >= 4 ? date.substring(0, 4) : '';
  }

  /// 类型词：普通影视用媒体类型，其余用分型中文名（现行口径）。
  String get typeLabel {
    if (meta.mediaType == 'tv') return '剧集';
    if (meta.mediaType == 'movie') return '电影';
    return kindLabel(kind);
  }

  /// 大图下方的「年份 · 类型 · 类别」行（空段自动略过）。
  String get heroLine => [
    if (year.isNotEmpty) year,
    typeLabel,
    ...meta.genres.take(2),
  ].join(' · ');

  /// 海报卡展示用 Drama（只供渲染；分发不走这个对象）。
  Drama displayDrama() => Drama(
    id: record.key,
    source: 'cloud:$providerId',
    title: title,
    description: meta.overview,
    cover: cover,
    kind: 'video',
  );

  /// 海报卡副标题：年份 · 类型。
  String get subtitle =>
      [if (year.isNotEmpty) year, typeLabel].join(' · ');
}

/// 一条记录能不能上墙：已刮成＋元数据齐（封面＋标题），且不在
/// 隐藏集合（虚拟集中的广告）里。
bool wallRecordEligible(ScrapeRecord record, {required Set<String> hiddenKeys}) {
  final meta = record.meta;
  return record.scraped &&
      meta != null &&
      meta.complete &&
      !hiddenKeys.contains(record.key);
}

/// 从记录集投影墙面条目：只收能上的、只收在册网盘的、选中了
/// 某家时只收那家；按更新时间倒序（最近更新在前）。
List<WallEntry> buildWallEntries(
  Iterable<ScrapeRecord> records, {
  required Set<String> providers,
  required Set<String> hiddenKeys,
  String onlyProvider = '',
}) {
  final entries = <WallEntry>[
    for (final record in records)
      if (wallRecordEligible(record, hiddenKeys: hiddenKeys))
        WallEntry(record),
  ]..removeWhere(
    (entry) =>
        !providers.contains(entry.providerId) ||
        (onlyProvider.isNotEmpty && entry.providerId != onlyProvider),
  );
  entries.sort(
    (a, b) => b.record.updatedAtMs.compareTo(a.record.updatedAtMs),
  );
  return entries;
}

/// 按分型分组：组序走现行分型主类型优先序（国产/FC2/素人/
/// 有码/连写/无码/欧美/影视），组内保持更新倒序。
List<(ScrapeKind, List<WallEntry>)> groupWallEntries(List<WallEntry> entries) {
  final byKind = <ScrapeKind, List<WallEntry>>{};
  for (final entry in entries) {
    byKind.putIfAbsent(entry.kind, () => []).add(entry);
  }
  return [
    for (final kind in [...primaryKindPrecedence, ScrapeKind.unknown])
      if (byKind[kind] != null) (kind, byKind[kind]!),
  ];
}

/// 大图轮播选条：有大图的按评分降序（同分按更新倒序），上限 8。
List<WallEntry> heroWallEntries(List<WallEntry> entries) {
  final withArt = entries.where((e) => e.backdrop.isNotEmpty).toList()
    ..sort((a, b) {
      final byRating = b.rating.compareTo(a.rating);
      if (byRating != 0) return byRating;
      return b.record.updatedAtMs.compareTo(a.record.updatedAtMs);
    });
  return withArt.take(8).toList();
}

/// 继续观看一条：墙面条目＋它最晚的一条真断点（统一断点层
/// resumePoints，呈现层只读快照）。
class WallContinueEntry {
  const WallContinueEntry({required this.entry, required this.point});

  final WallEntry entry;
  final ResumePointSnapshot point;

  /// 已看占比（0–1）。
  double get progress => point.progress;

  /// 「第N集 · 已看 xx%」副行。
  String get label =>
      '第${point.episodeNumber}集 · 已看 ${(progress * 100).round()}%';
}

/// 继续观看选条：断点只认网盘作品（来源 cloud: 开头）、且必须
/// 对得上墙面条目（有刮削封面才呈现，没封面不编造）；同一作品
/// 多集断点只取最晚更新的一条；按断点更新倒序，上限 12。
List<WallContinueEntry> buildContinueEntries(
  List<WallEntry> entries,
  List<ResumePointSnapshot> points,
) {
  final byKey = {for (final entry in entries) entry.record.key: entry};
  final latest = <String, ResumePointSnapshot>{};
  for (final point in points) {
    if (!point.source.startsWith('cloud:')) continue;
    if (!byKey.containsKey(point.workId)) continue;
    final prev = latest[point.workId];
    if (prev == null || point.updatedAtMs > prev.updatedAtMs) {
      latest[point.workId] = point;
    }
  }
  final result = [
    for (final e in latest.entries)
      WallContinueEntry(entry: byKey[e.key]!, point: e.value),
  ]..sort((a, b) => b.point.updatedAtMs.compareTo(a.point.updatedAtMs));
  return result.take(12).toList();
}

/// 按库（网盘）分组：组序按宿主给的网盘顺序（driveOrder），
/// 不在顺序表里的网盘殿后；组内保持更新倒序。
List<(String, List<WallEntry>)> groupWallEntriesByDrive(
  List<WallEntry> entries,
  List<String> driveOrder,
) {
  final byDrive = <String, List<WallEntry>>{};
  for (final entry in entries) {
    byDrive.putIfAbsent(entry.providerId, () => []).add(entry);
  }
  final ordered = <(String, List<WallEntry>)>[];
  for (final id in driveOrder) {
    final list = byDrive.remove(id);
    if (list != null) ordered.add((id, list));
  }
  for (final e in byDrive.entries) {
    ordered.add((e.key, e.value));
  }
  return ordered;
}

/// 虚拟集中的广告在当前筛选下有几条（墙面广告入口计数）。
int countWallAds(
  Set<String> adKeys, {
  required Set<String> providers,
  String onlyProvider = '',
}) {
  var count = 0;
  for (final key in adKeys) {
    final idx = key.indexOf(':');
    final provider = idx < 0 ? '' : key.substring(0, idx);
    if (!providers.contains(provider)) continue;
    if (onlyProvider.isNotEmpty && provider != onlyProvider) continue;
    count++;
  }
  return count;
}

/// 封面图（加载失败/为空回占位，不抛错不编图）。
class _WallImage extends StatelessWidget {
  const _WallImage(this.url);

  final String url;

  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.image_outlined, size: 32)),
    );
    if (url.isEmpty) return placeholder;
    return Image.network(
      url,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => placeholder,
      loadingBuilder: (_, child, progress) =>
          progress == null ? child : placeholder,
    );
  }
}

/// 媒体库海报墙主体（可滚动）。区块顺序照媒体库式首页三段
/// 式：大图轮播 → 继续观看 → 最近更新 → 媒体库（按网盘分库
/// 横滑）→ 分型（分组卡横滑，含广告集中入口）。
class DriveMediaWall extends StatefulWidget {
  const DriveMediaWall({
    super.key,
    required this.entries,
    required this.repository,
    required this.onOpenEntry,
    required this.onOpenList,
    this.continueEntries = const [],
    this.driveNames = const {},
    this.driveOrder = const [],
    this.adCount = 0,
    this.onOpenAds,
  });

  /// 全部墙面条目（已按更新倒序）。
  final List<WallEntry> entries;

  /// 继续观看条目（真断点＋有刮削封面才有；空则整段不显）。
  final List<WallContinueEntry> continueEntries;

  /// 网盘 id → 显示名（分库标题用）。
  final Map<String, String> driveNames;

  /// 网盘呈现顺序（宿主站序）。
  final List<String> driveOrder;
  final AppRepository repository;
  final ValueChanged<WallEntry> onOpenEntry;

  /// 打开一整组（分型组/某个库）的整页海报流。
  final void Function(String title, List<WallEntry> entries) onOpenList;

  /// 虚拟集中的广告条数（当前筛选下）；0 时不显广告入口。
  final int adCount;
  final VoidCallback? onOpenAds;

  @override
  State<DriveMediaWall> createState() => _DriveMediaWallState();
}

class _DriveMediaWallState extends State<DriveMediaWall> {
  final _heroController = PageController();
  Timer? _heroTimer;
  var _heroPage = 0;

  List<WallEntry> get _heroes => heroWallEntries(widget.entries);

  @override
  void initState() {
    super.initState();
    _heroTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      final heroes = _heroes;
      if (!mounted || heroes.length < 2 || !_heroController.hasClients) {
        return;
      }
      final next = (_heroPage + 1) % heroes.length;
      _heroController.animateToPage(
        next,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _heroTimer?.cancel();
    _heroController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final heroes = _heroes;
    final drives = groupWallEntriesByDrive(widget.entries, widget.driveOrder);
    final kinds = groupWallEntries(widget.entries);
    final recent = widget.entries.take(18).toList();
    return ListView(
      key: const ValueKey('drive-media-wall'),
      padding: const EdgeInsets.only(bottom: 16),
      children: [
        if (heroes.isNotEmpty) _heroCarousel(heroes),
        if (widget.continueEntries.isNotEmpty) ...[
          _sectionHeader('继续观看', ''),
          SizedBox(
            height: 216,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: widget.continueEntries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) =>
                  _continueCard(widget.continueEntries[index]),
            ),
          ),
        ],
        _sectionHeader('最近更新', ''),
        LayoutBuilder(
          builder: (context, constraints) {
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              gridDelegate: dramaGridDelegate(
                context,
                constraints.maxWidth - 24,
              ),
              itemCount: recent.length,
              itemBuilder: (context, index) {
                final entry = recent[index];
                return DramaTile(
                  key: ValueKey('wall-recent-${entry.record.key}'),
                  drama: entry.displayDrama(),
                  repository: widget.repository,
                  subtitle: entry.subtitle,
                  onTap: () => widget.onOpenEntry(entry),
                );
              },
            );
          },
        ),
        _sectionHeader('媒体库', '${drives.length}'),
        for (final (providerId, driveEntries) in drives) ...[
          _driveHeader(providerId, driveEntries),
          SizedBox(
            height: 216,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: driveEntries.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) =>
                  _posterCard(driveEntries[index]),
            ),
          ),
        ],
        _sectionHeader('分型', '${kinds.length}'),
        SizedBox(
          height: 144,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: kinds.length + (widget.adCount > 0 ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              if (index >= kinds.length) return _adGroupCard();
              final (kind, entries) = kinds[index];
              return _groupCard(kind, entries);
            },
          ),
        ),
      ],
    );
  }

  /// 库标题行：网盘名＋条数，点整行进该库整页海报流。
  Widget _driveHeader(String providerId, List<WallEntry> entries) {
    final name = widget.driveNames[providerId] ?? providerId;
    return InkWell(
      key: ValueKey('wall-drive-$providerId'),
      onTap: () => widget.onOpenList(name, entries),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Row(
          children: [
            Text(
              name,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            Text(
              '${entries.length} 部',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Icon(
              Icons.chevron_right,
              size: 18,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  /// 横滑海报卡（继续观看/分库行共用）：竖封面＋标题＋副行。
  Widget _posterCard(
    WallEntry entry, {
    String? sublabel,
    double? progress,
    String? keyPrefix,
  }) {
    return GestureDetector(
      key: ValueKey(
        '${keyPrefix ?? 'wall-poster'}-${entry.record.key}',
      ),
      onTap: () => widget.onOpenEntry(entry),
      child: SizedBox(
        width: 104,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 104,
                height: 156,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _WallImage(entry.cover),
                    if (progress != null)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 4,
                          backgroundColor: Colors.black45,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              entry.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            if (sublabel != null)
              Text(
                sublabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _continueCard(WallContinueEntry item) {
    return _posterCard(
      item.entry,
      sublabel: item.label,
      progress: item.progress,
      keyPrefix: 'wall-continue',
    );
  }

  Widget _sectionHeader(String title, String trailing) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          if (trailing.isNotEmpty)
            Text(
              trailing,
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }

  Widget _heroCarousel(List<WallEntry> heroes) {
    return Column(
      children: [
        AspectRatio(
          aspectRatio: 1.35,
          child: PageView.builder(
            controller: _heroController,
            itemCount: heroes.length,
            onPageChanged: (page) => setState(() => _heroPage = page),
            itemBuilder: (context, index) {
              final entry = heroes[index];
              // 有横版图（fanart）直接铺满；只有竖封面时按媒体
              // 库通行的降级：竖封面放大模糊垫底＋前景立海报，
              // 不把竖图生拉成横图。
              final hasFanart = entry.meta.fanartUrl.isNotEmpty;
              return GestureDetector(
                key: ValueKey('wall-hero-${entry.record.key}'),
                onTap: () => widget.onOpenEntry(entry),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasFanart)
                      _WallImage(entry.backdrop)
                    else ...[
                      ImageFiltered(
                        imageFilter: ImageFilter.blur(
                          sigmaX: 24,
                          sigmaY: 24,
                        ),
                        child: Transform.scale(
                          scale: 1.4,
                          child: _WallImage(entry.cover),
                        ),
                      ),
                      const ColoredBox(color: Colors.black38),
                    ],
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Colors.black87],
                          stops: [0.45, 1],
                        ),
                      ),
                    ),
                    if (!hasFanart)
                      Positioned(
                        right: 16,
                        bottom: 44,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 74,
                            height: 111,
                            child: _WallImage(entry.cover),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 16,
                      right: hasFanart ? 16 : 106,
                      bottom: 14,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            entry.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              // 评分角标：有真评分才显，0 不编造。
                              if (entry.rating > 0) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.amber.shade700,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '★ ${entry.rating.toStringAsFixed(1)}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              Expanded(
                                child: Text(
                                  entry.heroLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (heroes.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < heroes.length; i++)
                  Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: i == _heroPage
                          ? Theme.of(context).colorScheme.primary
                          : Theme.of(
                              context,
                            ).colorScheme.onSurface.withValues(alpha: 0.3),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  /// 分组卡：组内前几张封面拼贴＋分型名＋条数（照截图宽卡形）。
  Widget _groupCard(ScrapeKind kind, List<WallEntry> entries) {
    final strips = entries.take(3).toList();
    return GestureDetector(
      key: ValueKey('wall-group-${kind.name}'),
      onTap: () => widget.onOpenList(kindLabel(kind), entries),
      child: SizedBox(
        width: 168,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 92,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final entry in strips)
                      Expanded(child: _WallImage(entry.cover)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              kindLabel(kind),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            Text(
              '${entries.length} 部',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 广告集中入口卡：与分组卡同位，点进去还是「广告·未识别」
  /// 那个集合（宿主切文件夹视图筛选呈现）。
  Widget _adGroupCard() {
    return GestureDetector(
      key: const ValueKey('wall-group-ads'),
      onTap: widget.onOpenAds,
      child: SizedBox(
        width: 168,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Container(
                height: 92,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Center(
                  child: Icon(Icons.block_outlined, size: 36),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              adCollectionName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            Text(
              '${widget.adCount} 条',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 分组/最近更新的整页海报流（点分组卡进来）：海报网格，点卡
/// 回宿主同一条分发。
class DriveMediaGroupPage extends StatelessWidget {
  const DriveMediaGroupPage({
    super.key,
    required this.title,
    required this.entries,
    required this.repository,
    required this.onOpenEntry,
  });

  final String title;
  final List<WallEntry> entries;
  final AppRepository repository;
  final ValueChanged<WallEntry> onOpenEntry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: LayoutBuilder(
        builder: (context, constraints) {
          return GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            gridDelegate: dramaGridDelegate(
              context,
              constraints.maxWidth - 24,
            ),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];
              return DramaTile(
                key: ValueKey('wall-group-item-${entry.record.key}'),
                drama: entry.displayDrama(),
                repository: repository,
                subtitle: entry.subtitle,
                onTap: () => onOpenEntry(entry),
              );
            },
          );
        },
      ),
    );
  }
}
