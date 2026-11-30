import 'dart:async';

import 'package:flutter/material.dart';

import '../core_bridge.dart';
import '../local_store.dart';
import '../models.dart';
import '../py_bridge.dart';
import 'actress_av_style.dart';
import 'actress_database.dart';
import 'actress_models.dart';
import 'actress_mounted_merge.dart';
import 'javdb_api.dart';
import 'javdb_view.dart';
import 'missav_categories.dart';
import 'mounted_library.dart';
import 'mounted_library_detail_page.dart';

/// 女优 × 分类关联页（2026-11-30 三修批，用户定版语义）：
/// 名单页选了内容分类后点某位女优，进的是本页——她在该
/// 分类下的作品列表，而不是旧的「按人物属性筛人」。
///
/// 取数三路混排、番号归一去重，页头标总数与分路数：
/// - 本地（导入库，先行）：按关联谓词从她名下作品里筛——
///   作品分类命中映射主分类名、或作品带该分类的作品标签
///   （瘦身库的关联数据主要在标签里：如「中文字幕」分类
///   名下 4,539 部作品一部演员关联都没有，而带「中文字
///   幕」标签的作品有 21,078 部、关联 4,011 位女优——只
///   走分类一条路必然筛空，本批真库实证）、或番号厂牌命
///   中、或作品分类名本身能映射回该分类；
/// - 挂载（2026-11-30 13:05 追加令，算本地来源之一）：
///   同番号命中挂载库的作播放线路并存（挂到本地行上），
///   标题含她名字的挂载行按模糊关联补进列表；
/// - 在线（模糊关联补齐）：MJV 按女优名搜（2026-11-30
///   MJV 新源批起，替原 MissAV 腿）、JavDB 按女优名搜，
///   番号没在前面出现过的补进列表尾部。
///
/// 点卡：本地行进统一作品详情、挂载行进挂载详情页、在
/// 线行按番号进统一作品详情——与作品页同一套落点。
class ActressCategoryWorksPage extends StatefulWidget {
  const ActressCategoryWorksPage({
    super.key,
    required this.person,
    required this.category,
    required this.mapping,
    required this.database,
    required this.repository,
    required this.store,
    this.javdbClient,
    this.mountedMerge,
  });

  final ActressPerson person;
  final MissavCategory category;

  /// 当前库的 MissAV 映射（名单页现算的那份）：本地关联
  /// 谓词的主分类名/厂牌键从这里取。
  final MissavMapping mapping;

  final ActressDatabase database;
  final AppRepository repository;
  final LocalStore store;

  /// 测试注入：不传时现建真客户端。
  final JavdbApiClient? javdbClient;

  /// 测试注入：不传时用全局单例。
  final ActressMountedMergeService? mountedMerge;

  @override
  State<ActressCategoryWorksPage> createState() =>
      _ActressCategoryWorksPageState();
}

/// 一行关联作品：来源决定点卡落点与页头分路计数。
class _AssocRow {
  const _AssocRow.local(this.work)
    : drama = null,
      mountedItem = null,
      mountedEntry = null,
      source = '本地';
  const _AssocRow.online(this.drama)
    : work = null,
      mountedItem = null,
      mountedEntry = null,
      source = '在线';
  const _AssocRow.mounted(this.mountedItem, this.mountedEntry, this.drama)
    : work = null,
      source = '挂载';

  final ActressWork? work;
  final Drama? drama;
  final MountedLibraryItem? mountedItem;
  final MountedLibraryEntry? mountedEntry;
  final String source;

  String get title =>
      work?.displayTitle ?? drama?.title ?? mountedItem?.displayTitle ?? '';
  String get cover => work?.coverUrl ?? drama?.cover ?? '';
  String get code {
    final workCode = work?.codeDisplay;
    if (workCode != null && workCode.isNotEmpty) return workCode;
    final tags = drama?.tags ?? const <String>[];
    return tags.isNotEmpty ? tags.first : '';
  }
  String get date => work?.date ?? drama?.onlineDate ?? '';
}

class _ActressCategoryWorksPageState
    extends State<ActressCategoryWorksPage> {
  late final JavdbApiClient _javdbClient =
      widget.javdbClient ?? JavdbApiClient();
  ActressMountedMergeService get _mountedMerge =>
      widget.mountedMerge ?? ActressMountedMergeService.instance;

  var _rows = <_AssocRow>[];
  var _loading = true;
  String? _error;
  var _localCount = 0;
  var _mountedCount = 0;
  var _onlineCount = 0;

  /// 在线段失败过（列表非空时只在尾部提示，不整页报错）。
  var _onlineFailed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  /// 本地关联谓词（分类名/标签名/厂牌/分类名直映射回该
  /// tid，四条任一命中）：分类名与厂牌靠作品行自带字段
  /// 在 Dart 侧判；标签通道作品行不带标签字段，走数据库
  /// 的 videoTag 查询单独取（见 _loadLocal）。
  bool _localPredicate(ActressWork work) {
    final tid = widget.category.tid;
    final mains = widget.mapping.mainsFor(tid);
    if (work.category.isNotEmpty) {
      if (mains.contains(work.category)) return true;
      if (missavTidForDbName(work.category) == tid) return true;
    }
    final brands = widget.mapping.brandsFor(tid);
    if (brands.isNotEmpty) {
      final code = work.codeDisplay.trim().toLowerCase();
      final dash = code.indexOf('-');
      final brand = dash > 0 ? code.substring(0, dash) : code;
      if (brands.contains(brand)) return true;
    }
    return false;
  }

  Future<List<ActressWork>> _pageWorks({
    String? category,
    String? videoTag,
    required int offset,
    required int limit,
  }) {
    return widget.database.worksForPerson(
      widget.person.localId,
      offset: offset,
      limit: limit,
      category: category,
      videoTag: videoTag,
    );
  }

  /// 本地关联作品：分类通道（按映射主分类名逐个查）＋标
  /// 签通道（按分类显示名查作品标签）＋全量通道（厂牌与
  /// 分类名直映射靠它在 Dart 侧筛）。三路按番号归一去
  /// 重，通道序就是优先级序。
  Future<List<ActressWork>> _loadLocal() async {
    final tid = widget.category.tid;
    final isIndexTid = tid == 'genres' || tid == 'makers';
    final collected = <ActressWork>[];
    final seenKeys = <String>{};
    void absorb(List<ActressWork> rows) {
      for (final work in rows) {
        final key = work.codeKey.isNotEmpty
            ? 'c:${work.codeKey}'
            : 'i:${work.id}:${work.site}';
        if (seenKeys.add(key)) collected.add(work);
      }
    }

    Future<void> drain({
      String? category,
      String? videoTag,
      bool Function(ActressWork)? keep,
    }) async {
      var offset = 0;
      for (var page = 0; page < 5; page++) {
        final rows = await _pageWorks(
          category: category,
          videoTag: videoTag,
          offset: offset,
          limit: 100,
        );
        if (rows.isEmpty) break;
        offset += rows.length;
        absorb(keep == null ? rows : rows.where(keep).toList());
        if (rows.length < 100) break;
      }
    }

    if (!isIndexTid) {
      for (final name in widget.mapping.mainsFor(tid)) {
        await drain(category: name);
      }
      // 标签通道：分类显示名就是标签名（中文字幕等）。索
      // 引类（类型/发行商）的显示名不是标签，不走这条。
      await drain(videoTag: widget.category.name);
    }
    // 全量通道：厂牌/直映射筛（索引类时整批都是她的本地
    // 作品——本地没有类型粒度，如实全出、由在线段补分
    // 类精度）。
    await drain(keep: isIndexTid ? null : _localPredicate);
    return collected;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _onlineFailed = false;
    });
    try {
      final local = await _loadLocal();
      if (!mounted) return;
      final rows = <_AssocRow>[for (final work in local) _AssocRow.local(work)];
      final shownKeys = <String>{
        for (final work in local)
          if (work.codeKey.isNotEmpty) ...avCodeMatchKeys(work.codeDisplay),
      };
      var mountedAdded = 0;
      // 挂载段：同番号命中先行登记（点本地行时线路并存靠
      // 详情页按番号续查，这里只把「挂载也有」标出来）；
      // 标题含她名字的挂载行作独立行补入。
      try {
        final codeKeys = <String>{
          for (final work in local)
            if (work.codeKey.isNotEmpty) work.codeKey,
        };
        if (codeKeys.isNotEmpty) {
          await _mountedMerge.findByCodes(codeKeys);
        }
        final session = await _mountedMerge.startSession(
          actressName: widget.person.displayName,
          categoryTid: widget.category.tid,
          categoryNames: widget.mapping.mainsFor(widget.category.tid),
          brandPrefixes: widget.mapping.brandsFor(widget.category.tid),
        );
        try {
          while (!session.done) {
            final batch = await session.nextBatch(
              isShown: (drama) {
                final code = drama.tags.isNotEmpty ? drama.tags.first : '';
                return code.isNotEmpty &&
                    avCodeMatchKeys(code).any(shownKeys.contains);
              },
            );
            if (batch.isEmpty) break;
            for (final drama in batch) {
              final item = _mountedMerge.itemFor(drama.id);
              final entry = _mountedMerge.entryFor(drama.id);
              if (item == null || entry == null) continue;
              rows.add(_AssocRow.mounted(item, entry, drama));
              mountedAdded++;
              final code = drama.tags.isNotEmpty ? drama.tags.first : '';
              if (code.isNotEmpty) shownKeys.addAll(avCodeMatchKeys(code));
            }
          }
        } finally {
          await session.close();
        }
      } catch (_) {
        // 挂载段读不到不挡本地与在线（挂载库自身的问题在
        // 挂载页报，这里不冒充）。
      }
      // 在线段（模糊关联）：MJV 按名搜 + JavDB 按名搜，
      // 番号没出现过的才补。两路任一成功就不算失败。
      // （2026-11-30 MJV 新源批：py 腿由 MissAV 换 MJV——
      // MJV 站内搜按标题全文匹配、女优名就在标题里，实拉
      // 按名搜出真结果；MissAV 名搜路就此退出本页。）
      var onlineAdded = 0;
      var onlineOk = false;
      try {
        final result = await PyBridge.withStepTimeout(
          const Duration(seconds: 150),
          () => widget.repository.catalog(
            'chaoliu',
            page: 1,
            query: widget.person.displayName,
          ),
        );
        onlineOk = true;
        for (final drama in result.items) {
          if (drama.isFolder) continue;
          final code = actressCodeOfDrama(drama);
          if (code != null &&
              code.isNotEmpty &&
              avCodeMatchKeys(code).any(shownKeys.contains)) {
            continue;
          }
          if (code != null && code.isNotEmpty) {
            shownKeys.addAll(avCodeMatchKeys(code));
          }
          rows.add(_AssocRow.online(drama));
          onlineAdded++;
        }
      } catch (_) {
        // MJV 搜不到不挡 JavDB 路。
      }
      try {
        final movies = await _javdbClient.searchMovies(
          widget.person.displayName,
          page: 1,
        );
        onlineOk = true;
        for (final movie in movies) {
          if (movie.number.isNotEmpty &&
              avCodeMatchKeys(movie.number).any(shownKeys.contains)) {
            continue;
          }
          if (movie.number.isNotEmpty) {
            shownKeys.addAll(avCodeMatchKeys(movie.number));
          }
          rows.add(_AssocRow.online(javdbMovieToDrama(movie)));
          onlineAdded++;
        }
      } catch (_) {
        // JavDB 搜不到不挡已到手的行。
      }
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _localCount = local.length;
        _mountedCount = mountedAdded;
        _onlineCount = onlineAdded;
        _onlineFailed = !onlineOk;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '关联作品这次没查出来，请点重试';
      });
    }
  }

  Future<void> _openRow(_AssocRow row) async {
    final item = row.mountedItem;
    final entry = row.mountedEntry;
    if (item != null && entry != null) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => MountedLibraryDetailPage(
            mountPath: entry.path,
            mountName: entry.name,
            item: item,
            repository: widget.repository,
            store: widget.store,
            overlayStore: MountedOverlayStore.instance,
          ),
        ),
      );
      return;
    }
    final work = row.work;
    if (work != null) {
      await openLocalActressWork(
        context,
        work: work,
        database: widget.database,
        repository: widget.repository,
        store: widget.store,
      );
      return;
    }
    final drama = row.drama;
    if (drama != null) {
      final opened = await openActressWorkDrama(
        context,
        drama: drama,
        database: widget.database,
        repository: widget.repository,
        store: widget.store,
      );
      if (!opened && mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('这条暂时没有可播地址')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.person.displayName;
    final categoryName = widget.category.name;
    return Scaffold(
      backgroundColor: AvStyle.bg,
      appBar: AppBar(
        backgroundColor: AvStyle.bg,
        foregroundColor: AvStyle.text,
        title: Text('$name · $categoryName'),
      ),
      body: _buildBody(name, categoryName),
    );
  }

  Widget _buildBody(String name, String categoryName) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: AvStyle.accent),
      );
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: const TextStyle(color: AvStyle.dim)),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => unawaited(_load()),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_rows.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '「$name」在「$categoryName」下暂时没有查到作品（本地、挂载与在线都查过了）',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AvStyle.dim),
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Text(
            '共 ${_rows.length} 部（本地 $_localCount · 挂载 $_mountedCount · 在线 $_onlineCount）',
            key: const ValueKey('assoc-count-line'),
            style: const TextStyle(color: AvStyle.dim, fontSize: 12.5),
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            itemCount: _rows.length + (_onlineFailed ? 1 : 0),
            gridDelegate: avWorkGridDelegate,
            itemBuilder: (context, index) {
              if (index >= _rows.length) {
                return const Center(
                  child: Text(
                    '在线补充这次没取到',
                    style: TextStyle(color: AvStyle.dim, fontSize: 12),
                  ),
                );
              }
              final row = _rows[index];
              return AvWorkCard(
                key: ValueKey('assoc-work-${row.code}-$index'),
                cover: row.cover,
                title: row.title,
                code: row.code,
                date: row.date,
                hasResource: row.source != '在线',
                onTap: () => unawaited(_openRow(row)),
              );
            },
          ),
        ),
      ],
    );
  }
}
