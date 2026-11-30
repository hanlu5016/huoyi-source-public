/// 网盘屏：网盘数据的媒体库浏览（飞牛 NAS 影视式的海报墙组织，
/// 只借通用样式与组织方式，不碰其品牌与素材）。
///
/// 数据走网盘引擎的现有目录/详情/播放链（[AppRepository] 的
/// cloud: 站源）：文件夹=分类下钻、视频=卡片、点卡进详情/播放，
/// 与站源同一套链路；疑似广告视频的默认隐藏由引擎侧执行，这里
/// 只呈现引擎返回的结果与 warning。
/// 卡片刮削复用 TMDB 刮削链（[TmdbService]，无 key 也能用）：
/// 文件名解析出标题后后台补海报/标题/简介，刮不到的显示原文件
/// 名 + 原封面/占位，绝不编假数据；刮削失败/无网不阻塞列表。
/// 番号封面另走一条（[PanCoverScrapeService]）：网盘目录接口不
/// 回封面，文件名/文件夹名带番号的条目（含文件夹）按番号先查
/// 本地女优库、再 JavDB 兜底补真封面，查不到保持占位。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'adult_scrape_service.dart';
import 'cloud_drive/cloud_cover_scrape.dart';
import 'cloud_drive/cloud_drive_engine.dart'
    show CloudDriveEngine, cloudDriveAllCategory;
import 'cloud_drive/cloud_filename.dart';
import 'cloud_scrape/scrape_archive.dart';
import 'cloud_scrape/drive_media_wall.dart';
import 'cloud_scrape/scrape_auto_runner.dart';
import 'cloud_scrape/scrape_models.dart';
import 'cloud_scrape/scrape_ad_disposal.dart';
import 'cloud_scrape/scrape_progress_bar.dart';
import 'cloud_scrape/scrape_service.dart';
import 'cloud_scrape/scrape_settings.dart';
import 'cloud_scrape/scrape_settings_page.dart';
import 'cloud_scrape/scrape_store.dart';
import 'core_bridge.dart';
import 'local_store.dart';
import 'models.dart';
import 'resume_playback.dart';
import 'tmdb/tmdb_config.dart';
import 'tmdb/tmdb_metadata.dart';
import 'tmdb/tmdb_service.dart';
import 'widgets.dart';

/// 刮削取数函数（测试注入假取数；为空时用 [TmdbService] 真链）。
typedef MultimediaMetadataFetcher =
    Future<TmdbMetadata?> Function({
      required String title,
      String? year,
      String? typeHint,
    });

/// 番号封面取数函数（测试注入假取数；为空时用
/// [PanCoverScrapeService] 真链：本地女优库 → JavDB）。
typedef PanCoverFetcher = Future<String> Function(String code);

/// 网盘视图模式：auto＝有刮成记录默认上海报墙、没有回文件夹
/// 视图；wall/folder＝用户用切换钮钉住的模式。
enum _DriveViewMode { auto, wall, folder }

/// 刮削归档的真实移动执行器：转手 AppRepository（网盘引擎在
/// 那边）。只认云盘条目——itemKey 就是卡片 id（<网盘>:<文件
/// id>）；查不到文件/不支持/失败一律 false，服务保留虚拟分类。
class _CloudArchiveMover implements ArchiveMover {
  const _CloudArchiveMover(this.repository);

  final AppRepository repository;

  @override
  Future<bool> moveToCategory({
    required String providerId,
    required String itemKey,
    required String category,
  }) => repository.moveCloudItemToCategoryFolder(
    providerId: providerId,
    dramaId: itemKey,
    category: category,
  );
}

class MultimediaScreen extends StatefulWidget {
  const MultimediaScreen({
    super.key,
    required this.repository,
    required this.store,
    required this.driveSites,
    required this.onOpenDrama,
    this.onOpenCloudLogin,
    this.metadataFetcher,
    this.coverFetcher,
    this.scrapeStoreLoader,
  });

  final AppRepository repository;
  final LocalStore store;

  /// 已登录且显示中的网盘站（`cloud:<网盘>`）；为空时显示未登录提示。
  final List<SourceSite> driveSites;
  final ValueChanged<Drama> onOpenDrama;

  /// 未登录提示里的“去网盘登录”跳转；为空时不显示跳转按钮。
  final VoidCallback? onOpenCloudLogin;
  final MultimediaMetadataFetcher? metadataFetcher;
  final PanCoverFetcher? coverFetcher;

  /// 刮削记录库取数（测试注入内存库；为空时用后台自动队列的
  /// 共享库——屏与队列必须同一份，另开实例会同写一文件互覆）。
  final Future<ScrapeStore> Function()? scrapeStoreLoader;

  @override
  State<MultimediaScreen> createState() => _MultimediaScreenState();
}

class _MultimediaScreenState extends State<MultimediaScreen> {
  /// 每页最多刮削的条目数（海报墙首屏 + 滚动缓冲；超出部分保持
  /// 文件名条目，避免一次取数几百条拖垮界面与刮削源）。
  static const _enrichCap = 100;

  /// 刮削并发上限与单条超时（与推荐流验播同一口径：收紧超时、
  /// 并发有上限、失败不卡列表）。
  static const _enrichConcurrency = 4;
  static const _enrichTimeout = Duration(seconds: 10);

  final _searchController = TextEditingController();
  String _selectedSource = '';
  final _drillStack = <({String source, String category, String title})>[];
  var _items = const <Drama>[];
  var _loading = false;
  var _error = '';

  /// _error 是不是限流（封控）类提示：是则用平和色呈现、
  /// 不当故障红字吓人（节奏控制不是故障，2026-11-30 令）。
  var _errorCalm = false;
  var _warning = '';

  /// 刮削后的卡片副本（id → 副本），原条目 id/source 不变。
  final _enriched = <String, Drama>{};

  /// 刮削结果（id → 元数据），供副标题（年份/类型）显示用。
  final _enrichedMeta = <String, TmdbMetadata>{};

  /// 会话内刮削缓存（搜索标题 + 年份 → 结果，含 null），同一标题
  /// 在本会话里只刮一次。
  final _enrichCache = <String, TmdbMetadata?>{};

  /// 会话内番号封面缓存（番号 → 封面地址，空串 = 查不到），同一
  /// 番号在本会话里只查一次，滚动重挂/翻页回来不重复请求。
  final _coverCache = <String, String>{};

  /// 整套刮削（cloud_scrape）：服务＋设置快照＋刮后分类
  /// （条目 id → 分类名）与刮后元数据（副标题用）。与 TMDB/
  /// 番号封面两趟并行，合并都以当前已补条目为底，不互相冲掉。
  CloudScrapeService? _scrapeService;
  ScrapeSettings? _scrapeSettings;

  /// 后台自动队列的新纪录订阅：队列在屏外刮成的也逐行补上。
  StreamSubscription<ScrapeRecord>? _runnerSub;
  StreamSubscription<void>? _adSub;

  /// 虚拟集中的广告条目 id（正常目录隐藏、只在「广告·未
  /// 识别」集合里显示；真移走的条目盘里已不在原处、不靠它）。
  var _adVirtualKeys = <String>{};
  final _scrapeCats = <String, String>{};
  final _scrapeMeta = <String, ScrapedMeta>{};
  var _scrapeFilter = '';

  /// 刮削记录全量（条目 id → 记录）：海报墙的数据源。进屏时从
  /// 共享库整表读入，之后靠后台队列订阅与本屏刮削逐条更新。
  final _recordsByKey = <String, ScrapeRecord>{};

  /// 视图模式（海报墙/文件夹）：默认 auto——有刮成记录上海报
  /// 墙、没有回文件夹视图；切换钮钉住后按钉住的走。
  var _viewMode = _DriveViewMode.auto;

  /// 统一断点层快照（继续观看段数据源）：进屏与每次目录加载
  /// 后刷新；只读，不在本屏落点。
  var _resumePoints = const <ResumePointSnapshot>[];

  void _refreshResumePoints() {
    _resumePoints = widget.store.resumePointsSnapshot();
  }

  /// 文件夹列表内存缓存（视图键 → 目录页）：进过的文件夹返回
  /// 再进直接出画、不重拉网络；数据新鲜度照现行口径——只有
  /// 手动刷新才绕过缓存现拉并回写。上限 FIFO 淘汰防长逛攒满。
  final _pageCache = <String, CatalogPage>{};
  static const _pageCacheCap = 32;
  var _generation = 0;

  PanCoverFetcher get _coverFetch =>
      widget.coverFetcher ?? PanCoverScrapeService.instance.coverForCode;
  var _tmdbConfig = const TmdbConfig();

  MultimediaMetadataFetcher get _fetcher {
    final fallback =
        widget.metadataFetcher ??
        (({required String title, String? year, String? typeHint}) =>
            TmdbService.instance.fetchMetadata(
              title: title,
              year: year,
              typeHint: typeHint,
            ));
    // 成人刮削优先：刮削标题里带番号先走大站链，刮到直接转
    // TMDB 元数据；刮不到/无番号落回原取数。无番号时新链零请求，
    // 普通影片的原刮削不受影响。
    return ({required String title, String? year, String? typeHint}) async {
      final enriched = await AdultScrapeService(
        repository: widget.repository,
      ).enrichFileName(
        title,
        candidateSites: widget.store.visibleSources,
        siteVisible: widget.store.siteVisible,
      );
      if (enriched != null) return adultDramaToTmdbMetadata(enriched);
      return fallback(title: title, year: year, typeHint: typeHint);
    };
  }

  @override
  void initState() {
    super.initState();
    _refreshResumePoints();
    unawaited(_loadTmdbConfig());
    unawaited(_initScrape());
    if (widget.driveSites.isNotEmpty) {
      unawaited(_load());
    }
  }

  /// 刮削服务装配：读预置/用户设置档、与后台自动队列共用同
  /// 一份落盘库（两份实例同写一个文件会互相覆盖），把已有
  /// 记录的分类先填上（筛选行不必等新刮）。
  /// 重读广告虚拟集中集合（账本读不到时保持现状，宁可露
  /// 出不误藏）。
  Future<void> _reloadAdVirtualKeys() async {
    try {
      final keys = await CloudScrapeAutoRunner.instance.virtualAdKeys();
      if (!mounted) return;
      if (keys.length != _adVirtualKeys.length ||
          !keys.containsAll(_adVirtualKeys)) {
        setState(() => _adVirtualKeys = keys);
      }
    } catch (_) {
      // 账本异常不挡浏览。
    }
  }

  Future<void> _initScrape() async {
    try {
      final store = widget.scrapeStoreLoader != null
          ? await widget.scrapeStoreLoader!()
          : await CloudScrapeAutoRunner.instance.sharedStore();
      final settings = await ScrapeSettingsStore.load();
      final service = CloudScrapeService(
        settings: settings,
        store: store,
        mover: _CloudArchiveMover(widget.repository),
      );
      final records = await service.store.all();
      if (!mounted) return;
      // 后台自动队列刮成的记录也逐行补上（离开屏又回来时，
      // 队列在屏外跑完的结果靠这条订阅＋共享库双保险）。
      _runnerSub ??= CloudScrapeAutoRunner.instance.records.listen((record) {
        if (!mounted) return;
        // 海报墙数据源逐条跟新（不在当前页的记录也要收）。
        setState(() => _recordsByKey[record.key] = record);
        if (_items.isEmpty) return;
        _applyScrapeRecord(record, {
          for (final d in _items) d.id: d,
        }, _generation);
      });
      // 广告处置账变化（新虚拟集中条目）→ 重读虚拟集合刷呈现。
      _adSub ??= CloudScrapeAutoRunner.instance.adChanges.listen((_) {
        unawaited(_reloadAdVirtualKeys());
      });
      unawaited(_reloadAdVirtualKeys());
      if (!mounted) return;
      setState(() {
        _scrapeService = service;
        _scrapeSettings = service.settings;
        _recordsByKey.addAll(records);
        for (final record in records.values) {
          if (record.category.isNotEmpty) {
            _scrapeCats[record.key] = record.category;
          }
          final meta = record.meta;
          if (meta != null && meta.complete) _scrapeMeta[record.key] = meta;
        }
      });
      // 服务晚到时把当前页再喂一趟（首屏可能先于服务就绪）。
      if (_items.isNotEmpty) {
        unawaited(_enrichScrape(_items, _generation));
      }
    } catch (_) {
      // 刮削装配失败不挡网盘浏览。
    }
  }

  /// 设置页改完回来：重读设置档、换新服务快照（后台自动
  /// 队列同步换新设置）。
  Future<void> _reloadScrapeSettings() async {
    final service = _scrapeService;
    if (service == null) return;
    final settings = await ScrapeSettingsStore.load();
    unawaited(CloudScrapeAutoRunner.instance.reloadSettings());
    if (!mounted) return;
    setState(() {
      _scrapeSettings = settings;
      _scrapeService = CloudScrapeService(
        settings: settings,
        store: service.store,
        mover: _CloudArchiveMover(widget.repository),
      );
    });
    if (_items.isNotEmpty) {
      unawaited(_enrichScrape(_items, _generation));
    }
  }

  Future<void> _loadTmdbConfig() async {
    final config = await TmdbConfig.load();
    if (mounted) setState(() => _tmdbConfig = config);
  }

  @override
  void didUpdateWidget(MultimediaScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIds = oldWidget.driveSites.map((s) => s.id).join(',');
    final newIds = widget.driveSites.map((s) => s.id).join(',');
    if (oldIds != newIds || oldWidget.repository != widget.repository) {
      _drillStack.clear();
      _selectedSource = '';
      _enriched.clear();
      _enrichedMeta.clear();
      _scrapeMeta.clear();
      _scrapeFilter = '';
      _pageCache.clear();
      if (widget.driveSites.isNotEmpty) {
        unawaited(_load());
      } else {
        setState(() {
          _items = const [];
          _loading = false;
          _error = '';
          _errorCalm = false;
          _warning = '';
        });
      }
    }
  }

  @override
  void dispose() {
    _generation++;
    _runnerSub?.cancel();
    _adSub?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// 当前视图的缓存键：下钻位置/选中网盘/搜索词任一不同就是
  /// 另一页，互不串用。
  String _pageKey(String query) {
    if (_drillStack.isNotEmpty) {
      final top = _drillStack.last;
      return 'drill|${top.source}|${top.category}|$query';
    }
    return 'root|$_selectedSource|$query';
  }

  void _cachePage(String key, CatalogPage page) {
    _pageCache.remove(key);
    _pageCache[key] = page;
    while (_pageCache.length > _pageCacheCap) {
      _pageCache.remove(_pageCache.keys.first);
    }
  }

  /// 取当前视图一页。[clearFirst] 是导航类加载（点文件夹/返回/
  /// 切网盘）：先清旧页，列表立刻换成加载态，不再对着上一层的
  /// 内容干等网络（点文件夹像打不开的主因）；命中 [_pageCache]
  /// 时整页直接换上，连加载态都不用出。[forceRefresh] 是手动
  /// 刷新：绕过缓存现拉并回写。
  Future<void> _load({
    bool forceRefresh = false,
    bool clearFirst = false,
  }) async {
    _refreshResumePoints();
    final query = _searchController.text.trim();
    final key = _pageKey(query);
    if (!forceRefresh) {
      final cached = _pageCache[key];
      if (cached != null) {
        final generation = ++_generation;
        setState(() {
          _items = cached.items;
          _warning = cached.warning;
          _loading = false;
          _error = '';
          _errorCalm = false;
        });
        unawaited(_enrich(cached.items, generation));
        unawaited(_enrichCovers(cached.items, generation));
        unawaited(_enrichScrape(cached.items, generation));
        // 命中先出画之外再静默刷新一遍（2026-11-27 问题 6）：
        // 此前命中就直接返回、数据永远停在第一次拉到的样子。
        unawaited(_refreshInBackground(key, query, generation));
        return;
      }
    }
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _error = '';
      _errorCalm = false;
      if (clearFirst) _items = const [];
    });
    try {
      final page = await _fetchPage(query, force: forceRefresh);
      if (!mounted || generation != _generation) return;
      _cachePage(key, page);
      setState(() {
        _items = page.items;
        _warning = page.warning;
        _loading = false;
      });
      unawaited(_enrich(page.items, generation));
      unawaited(_enrichCovers(page.items, generation));
      unawaited(_enrichScrape(page.items, generation));
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _errorCalm = isScrapeRateLimitError(error);
        _error = _loadErrorText(error);
      });
    }
  }

  /// 列表加载失败的人话：限流（网盘封控）不是故障——改说
  /// 已自动放慢、稍后继续，配 _errorCalm 走平和色；其余失
  /// 败维持原文口径不动。
  String _loadErrorText(Object error) {
    if (isScrapeRateLimitError(error)) {
      return '${_selectedDriveName()} 请求太频繁，已自动放慢，稍后继续';
    }
    return error.toString();
  }

  /// 某家网盘的显示名（查不到作「网盘」）。
  String _driveNameOf(String source) {
    for (final site in widget.driveSites) {
      if (site.id == source) return site.name;
    }
    return '网盘';
  }

  /// 当前选中的网盘显示名（没选中具体一家时：只有一家就
  /// 用那家、多家作「网盘」）。
  String _selectedDriveName() {
    if (_selectedSource.isNotEmpty) return _driveNameOf(_selectedSource);
    if (widget.driveSites.length == 1) return widget.driveSites.single.name;
    return '网盘';
  }

  /// 缓存命中后的静默刷新：现拉一页与缓存比对，有变化才换上
  /// 并回写缓存；没变化/失败都不动界面（问题 6）。
  Future<void> _refreshInBackground(
    String key,
    String query,
    int generation,
  ) async {
    try {
      final page = await _fetchPage(query);
      if (!mounted || generation != _generation) return;
      final cached = _pageCache[key];
      if (cached == null || _samePage(cached, page)) return;
      _cachePage(key, page);
      setState(() {
        _items = page.items;
        _warning = page.warning;
      });
      unawaited(_enrich(page.items, generation));
      unawaited(_enrichCovers(page.items, generation));
      unawaited(_enrichScrape(page.items, generation));
    } catch (_) {
      // 静默刷新失败：继续显示缓存页。
    }
  }

  bool _samePage(CatalogPage a, CatalogPage b) {
    if (a.items.length != b.items.length) return false;
    for (var i = 0; i < a.items.length; i++) {
      final x = a.items[i];
      final y = b.items[i];
      if (x.id != y.id ||
          x.title != y.title ||
          x.cover != y.cover ||
          x.kind != y.kind ||
          x.folderId != y.folderId) {
        return false;
      }
    }
    return true;
  }

  /// 取一页：下钻中只取所在夹；否则按选中网盘取，或聚合全部网盘。
  /// [force] 是手动刷新：透传到引擎，绕过目录页缓存现拉（问题 6
  /// 的“refresh 强刷”口径，此前 force 到不了引擎、刷新也吃缓存）。
  Future<CatalogPage> _fetchPage(String query, {bool force = false}) async {
    if (_drillStack.isNotEmpty) {
      final top = _drillStack.last;
      return widget.repository.catalog(
        top.source,
        category: top.category,
        query: query,
        force: force,
      );
    }
    final targets = _selectedSource.isEmpty
        ? widget.driveSites.map((s) => s.id).toList()
        : [_selectedSource];
    if (targets.length == 1) {
      return widget.repository.catalog(
        targets.first,
        query: query,
        force: force,
      );
    }
    final items = <Drama>[];
    final seen = <String>{};
    final warnings = <String>[];
    for (final source in targets) {
      try {
        final page = await widget.repository.catalog(
          source,
          query: query,
          force: force,
        );
        for (final item in page.items) {
          if (seen.add(item.id)) items.add(item);
        }
        if (page.warning.isNotEmpty) warnings.add(page.warning);
      } catch (error) {
        // 限流（封控）不算故障：与单家直拉的失败落点同口
        // 径改平和文案，别把原始限流文案糊到界面上。
        warnings.add(
          isScrapeRateLimitError(error)
              ? '${_driveNameOf(source)} 请求太频繁，已自动放慢，稍后继续'
              : '$source 加载失败：$error',
        );
      }
    }
    return CatalogPage(items, warning: warnings.join(' '));
  }

  /// 后台刮削：先出文件名条目，再逐条补海报/标题/简介；任何失败
  /// 都静默回落（保留原条目），绝不阻塞列表、不抛错。文件夹同样
  /// 参与（2026-11-27 问题 4b）：文件夹名常是片名/番号，标题刮削
  /// （成人链 → TMDB）此前把文件夹排除在外，文件夹只剩番号链一
  /// 条腿；补上后与文件同一套优先级。虚拟“全部”夹不刮（点了是
  /// 聚合视图，刮个封面没意义且名字必误命中）。
  Future<void> _enrich(List<Drama> items, int generation) async {
    final candidates = items
        .where(
          (drama) =>
              !drama.isFolder || drama.folderId != cloudDriveAllCategory,
        )
        .take(_enrichCap)
        .toList();
    if (candidates.isEmpty) return;
    var next = 0;
    Future<void> worker() async {
      while (mounted && generation == _generation) {
        if (next >= candidates.length) return;
        final drama = candidates[next++];
        final parsed = parseCloudFileName(drama.title);
        final cacheKey = '${parsed.searchTitle}|${parsed.year ?? ''}';
        TmdbMetadata? meta;
        if (_enrichCache.containsKey(cacheKey)) {
          meta = _enrichCache[cacheKey];
        } else {
          try {
            meta = await _fetcher(
              title: parsed.searchTitle,
              year: parsed.year,
            ).timeout(_enrichTimeout);
          } catch (_) {
            meta = null;
          }
          _enrichCache[cacheKey] = meta;
        }
        if (!mounted || generation != _generation) return;
        if (meta == null) continue;
        final poster = meta.posterUrl(_tmdbConfig);
        // 以当前已补条目为底合并：番号封面那条可能已先补上封面，
        // 这里没刮到海报时不许把它的封面冲掉。
        final base = _enriched[drama.id] ?? drama;
        final enriched = Drama(
          id: drama.id,
          source: drama.source,
          sourceId: drama.sourceId,
          title: meta.title.isNotEmpty ? meta.title : drama.title,
          description: meta.overview.isNotEmpty
              ? meta.overview
              : drama.description,
          cover: poster.isNotEmpty ? poster : base.cover,
          episodes: drama.episodes,
          category: drama.category,
          vip: drama.vipStatus,
          heat: drama.heat,
          views: drama.views,
          onlineDate: drama.onlineDate,
          tags: drama.tags,
          releaseStatus: drama.releaseStatus,
          kind: drama.kind,
          folderId: drama.folderId,
          peers: drama.peers,
        );
        setState(() {
          _enriched[drama.id] = enriched;
          _enrichedMeta[drama.id] = meta!;
        });
      }
    }

    await Future.wait([for (var i = 0; i < _enrichConcurrency; i++) worker()]);
  }

  /// 只换封面的条目副本（身份字段一字不动，点卡/下钻行为不变）。
  Drama _withCover(Drama drama, String cover) => Drama(
    id: drama.id,
    source: drama.source,
    sourceId: drama.sourceId,
    title: drama.title,
    description: drama.description,
    cover: cover,
    episodes: drama.episodes,
    category: drama.category,
    vip: drama.vipStatus,
    heat: drama.heat,
    views: drama.views,
    onlineDate: drama.onlineDate,
    tags: drama.tags,
    releaseStatus: drama.releaseStatus,
    kind: drama.kind,
    folderId: drama.folderId,
    peers: drama.peers,
  );

  /// 番号封面补刮：文件名/文件夹名带番号且自身没封面的条目（文件
  /// 与文件夹都含——网盘里文件夹常以番号命名），后台按番号查真
  /// 封面补上；提不出番号的不发查询、查不到的保持占位。与 TMDB
  /// 那条并行跑，写入都以当前已补条目为底合并，不互相冲掉。
  Future<void> _enrichCovers(List<Drama> items, int generation) async {
    // 先按番号分组：同番号多条（HJMO-652 与 HJMO-652-C）只查
    // 一次，结果分发给同组每条；不分组的话并发 worker 会在
    // 缓存写入前对同番号重复发请求。
    final groups = <String, List<Drama>>{};
    for (final drama in items) {
      if (drama.cover.isNotEmpty) continue;
      final code = panCoverExtractCode(drama.title);
      if (code == null || code.isEmpty) continue;
      groups.putIfAbsent(code, () => []).add(drama);
      if (groups.length >= _enrichCap) break;
    }
    if (groups.isEmpty) return;
    final codes = groups.keys.toList();
    var next = 0;
    Future<void> worker() async {
      while (mounted && generation == _generation) {
        if (next >= codes.length) return;
        final code = codes[next++];
        String cover;
        final cached = _coverCache[code];
        if (cached != null) {
          cover = cached;
        } else {
          try {
            cover = await _coverFetch(code).timeout(_enrichTimeout);
          } catch (_) {
            cover = '';
          }
          _coverCache[code] = cover;
        }
        if (!mounted || generation != _generation) return;
        if (cover.isEmpty) continue;
        setState(() {
          for (final drama in groups[code]!) {
            final base = _enriched[drama.id] ?? drama;
            if (base.cover.isNotEmpty) continue;
            _enriched[drama.id] = _withCover(base, cover);
          }
        });
      }
    }

    await Future.wait([for (var i = 0; i < _enrichConcurrency; i++) worker()]);
  }

  /// 整套刮削一趟：条目入后台队列（并发/限速在服务里），结果
  /// 逐条回来补标题/封面/简介并记分类。自动刮关时只读已有记录
  /// 的分类，不发新刮。虚拟“全部”夹不刮（同 _enrich 口径）。
  Future<void> _enrichScrape(List<Drama> items, int generation) async {
    final service = _scrapeService;
    if (service == null) return;
    final byId = {for (final d in items) d.id: d};
    final autoScrape =
        (_scrapeSettings ?? service.settings).autoScrape;
    if (!autoScrape) {
      // 自动刮关：把落盘记录里现成的分类/元数据贴上即可。
      for (final drama in items) {
        final record = await service.store.get(drama.id);
        if (record != null) _applyScrapeRecord(record, byId, generation);
      }
      return;
    }
    final refs = [
      for (final drama in items)
        if (!drama.isFolder || drama.folderId != cloudDriveAllCategory)
          ScrapeItemRef(
            key: drama.id,
            fileName: drama.title,
            providerId: providerIdOf(drama.sourceId),
            isFolder: drama.isFolder,
          ),
    ];
    if (refs.isEmpty) return;
    // 同批条目喂给后台自动队列：离开本屏后队列继续跑完落
    // 缓存，回前台/下次进目录按指纹跳过已刮成的。
    final byProvider = <String, List<ScrapeItemRef>>{};
    for (final ref in refs) {
      byProvider.putIfAbsent(ref.providerId, () => []).add(ref);
    }
    for (final entry in byProvider.entries) {
      unawaited(
        CloudScrapeAutoRunner.instance.offerDirectory(
          entry.key,
          entry.value,
        ),
      );
    }
    service.enqueue(
      refs.take(_enrichCap),
      onRecord: (record) => _applyScrapeRecord(record, byId, generation),
    );
  }

  /// 一条刮削记录落到界面：分类记下；刮成的把标题/简介换上、
  /// 封面只在现封面为空时补（不冲番号封面/TMDB 已补的）。
  void _applyScrapeRecord(
    ScrapeRecord record,
    Map<String, Drama> byId,
    int generation,
  ) {
    if (!mounted || generation != _generation) return;
    final drama = byId[record.key];
    // 记录先入全量表（海报墙数据源），当前页没有这张卡也收。
    setState(() => _recordsByKey[record.key] = record);
    if (drama == null) return;
    setState(() {
      if (record.category.isNotEmpty) {
        _scrapeCats[record.key] = record.category;
      }
      final meta = record.meta;
      if (meta == null || !meta.complete) return;
      _scrapeMeta[record.key] = meta;
      final base = _enriched[drama.id] ?? drama;
      _enriched[drama.id] = Drama(
        id: drama.id,
        source: drama.source,
        sourceId: drama.sourceId,
        title: meta.title.isNotEmpty ? meta.title : base.title,
        description: meta.overview.isNotEmpty
            ? meta.overview
            : base.description,
        cover: base.cover.isNotEmpty ? base.cover : meta.coverUrl,
        episodes: drama.episodes,
        category: drama.category,
        vip: drama.vipStatus,
        heat: drama.heat,
        views: drama.views,
        onlineDate: drama.onlineDate,
        tags: drama.tags,
        releaseStatus: drama.releaseStatus,
        kind: drama.kind,
        folderId: drama.folderId,
        peers: drama.peers,
      );
    });
  }

  /// 长按条目：看刮削状态/分类，并可手动重刮这一条。
  void _showScrapeSheet(Drama drama) {
    final service = _scrapeService;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  drama.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                FutureBuilder<ScrapeRecord?>(
                  future: service?.store.get(drama.id),
                  builder: (context, snapshot) {
                    final record = snapshot.data;
                    final category = _scrapeCats[drama.id] ?? '';
                    final text = record == null
                        ? '尚未刮削'
                        : record.scraped
                        ? '已刮成${category.isNotEmpty ? ' · 分类：$category' : ''}'
                              '${record.meta != null && record.meta!.fieldSources['cover'] != null ? ' · 封面来自 ${record.meta!.fieldSources['cover']}' : ''}'
                        : '上次未刮成（链上站点都没取到）';
                    return Text(text);
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('multimedia-rescrape'),
                      icon: const Icon(Icons.refresh),
                      label: const Text('重新刮削'),
                      onPressed: service == null
                          ? null
                          : () async {
                              final navigator = Navigator.of(sheetContext);
                              final messenger = ScaffoldMessenger.of(context);
                              final record = await service.rescrape(
                                ScrapeItemRef(
                                  key: drama.id,
                                  fileName: drama.title,
                                  providerId: providerIdOf(drama.sourceId),
                                ),
                              );
                              navigator.pop();
                              if (record != null) {
                                _applyScrapeRecord(record, {
                                  drama.id: drama,
                                }, _generation);
                              }
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    record != null && record.scraped
                                        ? '已刮成：${record.meta?.title ?? ''}'
                                        : '这条没刮到数据（站点都没取到）',
                                  ),
                                ),
                              );
                            },
                    ),
                    const SizedBox(width: 12),
                    TextButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _onTapDrama(Drama drama) {
    if (drama.isFolder) {
      setState(() {
        _drillStack.add((
          source: drama.source,
          category: drama.folderId,
          title: drama.title,
        ));
        _searchController.clear();
      });
      unawaited(_load(clearFirst: true));
      return;
    }
    widget.onOpenDrama(_enriched[drama.id] ?? drama);
  }

  void _onBack() {
    if (_drillStack.isEmpty) return;
    setState(() {
      _drillStack.removeLast();
      _searchController.clear();
    });
    unawaited(_load(clearFirst: true));
  }

  void _onSelectDrive(String sourceId) {
    if (_selectedSource == sourceId) return;
    // 顶部进度条跟着切到这家的进度（空＝全部网盘看汇总）。
    CloudScrapeAutoRunner.instance.setFocusProvider(
      providerIdOf(sourceId),
    );
    setState(() {
      _selectedSource = sourceId;
      _drillStack.clear();
      _searchController.clear();
    });
    unawaited(_load(clearFirst: true));
  }

  String? _subtitleFor(Drama drama) {
    final meta = _enrichedMeta[drama.id];
    if (meta == null) {
      // TMDB 没补上时用整套刮削的结果（年份＋归档分类）兜底。
      final scraped = _scrapeMeta[drama.id];
      final category = _scrapeCats[drama.id];
      final parts = <String>[
        if (scraped != null && scraped.year.isNotEmpty) scraped.year,
        if (category != null && category.isNotEmpty) category,
      ];
      return parts.isEmpty ? null : parts.join(' · ');
    }
    final parts = <String>[
      if (meta.year.isNotEmpty) meta.year,
      if (meta.mediaType == 'tv') '剧集' else if (meta.mediaType == 'movie') '电影',
    ];
    if (parts.isEmpty) return null;
    return parts.join(' · ');
  }

  /// 当前筛选（选中网盘）下的墙面条目。
  List<WallEntry> _wallEntries() {
    final providers = {
      for (final site in widget.driveSites) providerIdOf(site.id),
    }..remove('');
    return buildWallEntries(
      _recordsByKey.values,
      providers: providers,
      hiddenKeys: _adVirtualKeys,
      onlyProvider: _selectedSource.isEmpty
          ? ''
          : providerIdOf(_selectedSource),
    );
  }

  /// 是否正显示海报墙：下钻中/搜索中有结果列表要看，一律回
  /// 文件夹视图；auto 模式下有墙面条目才上墙。
  bool _showingWall(List<WallEntry> entries) {
    if (_drillStack.isNotEmpty) return false;
    if (_searchController.text.trim().isNotEmpty) return false;
    return switch (_viewMode) {
      _DriveViewMode.wall => true,
      _DriveViewMode.folder => false,
      _DriveViewMode.auto => entries.isNotEmpty,
    };
  }

  void _toggleViewMode(bool showingWall) {
    setState(() {
      _viewMode = showingWall
          ? _DriveViewMode.folder
          : _DriveViewMode.wall;
      if (!showingWall) _searchController.clear();
    });
    // 切回文件夹视图时若列表还没数，补一趟加载（墙面模式下
    // 首屏加载可能已被搜索清空等情形）。
    if (showingWall && _items.isEmpty && !_loading) {
      unawaited(_load());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.driveSites.isEmpty) {
      return _loggedOutView();
    }
    final wallEntries = _wallEntries();
    final showingWall = _showingWall(wallEntries);
    return Column(
      key: const ValueKey('multimedia-screen'),
      children: [
        // 顶部细进度条：后台刮削（含翻页发现）在跑时才出现，
        // 跑完自动收起；数据源是自动队列的真计数快照。
        ScrapeProgressBar(
          runner: CloudScrapeAutoRunner.instance,
          displayNames: {
            for (final site in widget.driveSites)
              providerIdOf(site.id): site.name,
          },
        ),
        _driveRow(),
        _searchRow(showingWall),
        if (!showingWall &&
            (_scrapeCats.isNotEmpty || _adVirtualKeys.isNotEmpty))
          _scrapeCategoryRow(),
        if (_drillStack.isNotEmpty) _breadcrumbRow(),
        // 列表还在时（如刷新失败）也要把失败说清楚，不假死无声。
        if (_error.isNotEmpty && _items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Text(
              _error,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: _errorCalm
                    ? Theme.of(context).colorScheme.onSurfaceVariant
                    : Theme.of(context).colorScheme.error,
              ),
            ),
          ),
        if (_warning.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Text(
              _warning,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        Expanded(child: showingWall ? _wallBody(wallEntries) : _body()),
      ],
    );
  }

  /// 海报墙主体：有条目出墙；钉住墙面模式但没条目时出空态
  /// （引导去文件夹视图），不拿假数据充数。
  Widget _wallBody(List<WallEntry> entries) {
    if (entries.isEmpty) {
      // 空态分明：选中了某家网盘而这家没刮成内容，是「这个库
      // 为空」；没选时是全墙无记录。文案各自说清，不留白屏。
      final selectedName = _selectedSource.isEmpty
          ? ''
          : widget.driveSites
                    .where((site) => site.id == _selectedSource)
                    .firstOrNull
                    ?.name ??
                '';
      return Center(
        key: const ValueKey('multimedia-wall-empty'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.photo_library_outlined, size: 48),
              const SizedBox(height: 12),
              Text(
                selectedName.isNotEmpty
                    ? '$selectedName 还没有刮削好的内容'
                    : '还没有刮削好的内容',
                style: const TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 8),
              Text(
                selectedName.isNotEmpty
                    ? '这个网盘的文件刮削完成后会自动排进海报墙；'
                          '现在可以先去文件夹视图看原文件'
                    : '网盘文件刮削完成后会自动排进这面海报墙；'
                          '没刮到的文件在文件夹视图里原样都在',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('multimedia-wall-to-folders'),
                onPressed: () => _toggleViewMode(true),
                child: const Text('去文件夹视图'),
              ),
            ],
          ),
        ),
      );
    }
    final providers = {
      for (final site in widget.driveSites) providerIdOf(site.id),
    }..remove('');
    return DriveMediaWall(
      entries: entries,
      continueEntries: buildContinueEntries(entries, _resumePoints),
      driveNames: {
        for (final site in widget.driveSites)
          providerIdOf(site.id): site.name,
      },
      driveOrder: [
        for (final site in widget.driveSites) providerIdOf(site.id),
      ],
      repository: widget.repository,
      onOpenEntry: (entry) => unawaited(_openWallRecord(entry.record)),
      onOpenList: _openWallList,
      adCount: countWallAds(
        _adVirtualKeys,
        providers: providers,
        onlyProvider: _selectedSource.isEmpty
            ? ''
            : providerIdOf(_selectedSource),
      ),
      onOpenAds: _openWallAds,
    );
  }

  /// 点墙面海报：与文件夹点卡完全同一条分发——当前页有这
  /// 张卡就直接走 [_onTapDrama]；没有（分组整页/进程重启
  /// 后的冷开）凭刮削记录自带标识（网盘 id＋文件 id＋文件
  /// 名）把文件预置进引擎缓存、再凭记录拼卡同路分发。五
  /// 家取链只凭文件 id 就够（115 自补 pickcode、百度自补
  /// 路径），不许再为了点一张卡去拉整盘聚合目录回填——
  /// 那条路请求量最大、正撞网盘限流，是真机点卡频频被弹
  /// 去文件夹视图的根子（2026-11-30 用户实报）。标识残
  /// 缺/对应网盘没登录时留在墙面给中文原因，文件夹视图
  /// 只留给用户主动切换，不再是点卡的落点。
  Future<void> _openWallRecord(ScrapeRecord record) async {
    for (final drama in _items) {
      if (drama.id == record.key) {
        _onTapDrama(drama);
        return;
      }
    }
    final entry = WallEntry(record);
    final provider = entry.providerId;
    final fileId = CloudDriveEngine.fileIdOf(record.key);
    if (provider.isEmpty || fileId.isEmpty || record.fileName.isEmpty) {
      _wallOpenHint('这条内容的信息不全，暂时打不开');
      return;
    }
    final source = 'cloud:$provider';
    if (!widget.driveSites.any((site) => site.id == source)) {
      _wallOpenHint('对应的网盘还没登录，暂时打不开这条内容');
      return;
    }
    final primed = await widget.repository.primeCloudFileEntry(
      providerId: provider,
      fileId: fileId,
      fileName: record.fileName,
    );
    if (!mounted) return;
    if (!primed) {
      _wallOpenHint('这条内容的信息不全，暂时打不开');
      return;
    }
    _onTapDrama(entry.displayDrama());
  }

  /// 墙面点卡打不开时的人话提示：留在墙面把原因说清，不
  /// 跳文件夹视图。
  void _wallOpenHint(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 点分组卡/库标题：整页海报流（该组全部条目），点卡回同
  /// 一条分发。
  void _openWallList(String title, List<WallEntry> entries) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DriveMediaGroupPage(
          title: title,
          entries: entries,
          repository: widget.repository,
          onOpenEntry: (entry) =>
              unawaited(_openWallRecord(entry.record)),
        ),
      ),
    );
  }

  /// 点墙面广告入口：切文件夹视图并选中「广告·未识别」集合
  /// 筛选——与文件夹视图里点该筛选 chip 是同一个集合呈现。
  void _openWallAds() {
    setState(() {
      _viewMode = _DriveViewMode.folder;
      _scrapeFilter = adCollectionName;
    });
  }

  Widget _loggedOutView() {
    return Center(
      key: const ValueKey('multimedia-empty'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_outlined, size: 48),
            const SizedBox(height: 12),
            const Text('还没有登录任何网盘', style: TextStyle(fontSize: 16)),
            const SizedBox(height: 8),
            const Text(
              '去设置 → 网盘登录扫码登录后，这里的网盘视频会显示出来',
              textAlign: TextAlign.center,
            ),
            if (widget.onOpenCloudLogin != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                key: const ValueKey('multimedia-login-button'),
                onPressed: widget.onOpenCloudLogin,
                child: const Text('去网盘登录'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _driveRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: Row(
        children: [
          ChoiceChip(
            key: const ValueKey('multimedia-drive-chip-all'),
            label: const Text('全部网盘'),
            selected: _selectedSource.isEmpty,
            onSelected: (_) => _onSelectDrive(''),
          ),
          const SizedBox(width: 8),
          for (final site in widget.driveSites) ...[
            ChoiceChip(
              key: ValueKey('multimedia-drive-chip-${site.id}'),
              label: Text(site.name),
              selected: _selectedSource == site.id,
              onSelected: (_) => _onSelectDrive(site.id),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _searchRow(bool showingWall) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('multimedia-search'),
              controller: _searchController,
              decoration: const InputDecoration(
                hintText: '搜索网盘视频',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
                isDense: true,
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) {
                // 搜索结果走文件夹视图列表（现行网盘搜索）。
                setState(() => _viewMode = _DriveViewMode.folder);
                _load();
              },
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            key: const ValueKey('multimedia-view-toggle'),
            icon: Icon(
              showingWall ? Icons.folder_open_outlined : Icons.grid_view,
            ),
            tooltip: showingWall ? '文件夹视图' : '海报墙视图',
            onPressed: () => _toggleViewMode(showingWall),
          ),
          IconButton(
            key: const ValueKey('multimedia-refresh'),
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: () => unawaited(_load(forceRefresh: true)),
          ),
          IconButton(
            key: const ValueKey('multimedia-scrape-settings'),
            icon: const Icon(Icons.tune),
            tooltip: '刮削设置',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => ScrapeSettingsPage(
                  onSettingsChanged: () =>
                      unawaited(_reloadScrapeSettings()),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 刮后虚拟分类筛选行：只列当前页真有条目的分类（按预置
  /// 分类顺序），点选后海报墙只显该类；「全部」回全量。
  Widget _scrapeCategoryRow() {
    final present = <String>{
      for (final drama in _items)
        if (_scrapeCats[drama.id] != null) _scrapeCats[drama.id]!,
    };
    final ordered = [
      for (final name in archiveCategoryNames)
        if (present.contains(name)) name,
    ];
    // 虚拟集中的广告：当前页有这类条目时多一个集合入口。
    final hasVirtual = _items.any((d) => _adVirtualKeys.contains(d.id));
    if (ordered.isEmpty && !hasVirtual) return const SizedBox.shrink();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: Row(
        children: [
          ChoiceChip(
            key: const ValueKey('multimedia-scrape-filter-all'),
            label: const Text('全部'),
            selected: _scrapeFilter.isEmpty,
            onSelected: (_) => setState(() => _scrapeFilter = ''),
          ),
          const SizedBox(width: 8),
          for (final name in ordered) ...[
            ChoiceChip(
              key: ValueKey('multimedia-scrape-filter-$name'),
              label: Text(name),
              selected: _scrapeFilter == name,
              onSelected: (_) => setState(() => _scrapeFilter = name),
            ),
            const SizedBox(width: 8),
          ],
          if (hasVirtual) ...[
            ChoiceChip(
              key: const ValueKey('multimedia-scrape-filter-ad'),
              label: const Text(adCollectionName),
              selected: _scrapeFilter == adCollectionName,
              onSelected: (_) =>
                  setState(() => _scrapeFilter = adCollectionName),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _breadcrumbRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 12, 0),
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('multimedia-back'),
            icon: const Icon(Icons.arrow_back),
            tooltip: '返回上一级',
            onPressed: _onBack,
          ),
          Expanded(
            child: Text(
              _drillStack.map((e) => e.title).join(' / '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading && _items.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error.isNotEmpty && _items.isEmpty) {
      return Center(
        key: const ValueKey('multimedia-error'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error,
                textAlign: TextAlign.center,
                style: _errorCalm
                    ? TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      )
                    : null,
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return const Center(child: Text('这里空空如也'));
    }
    // 虚拟集中的广告：正常视图（含「全部」）不露出，只在
    // 「广告·未识别」集合里看得到；真移走的已不在原目录。
    final List<Drama> visible;
    if (_scrapeFilter == adCollectionName) {
      visible = _items.where((d) => _adVirtualKeys.contains(d.id)).toList();
    } else if (_scrapeFilter.isEmpty) {
      visible = _items.where((d) => !_adVirtualKeys.contains(d.id)).toList();
    } else {
      visible = _items.where((d) => _scrapeCats[d.id] == _scrapeFilter).toList();
    }
    if (visible.isEmpty) {
      return const Center(child: Text('该分类下暂无条目'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          gridDelegate: dramaGridDelegate(context, constraints.maxWidth - 24),
          itemCount: visible.length,
          itemBuilder: (context, index) {
            final drama = visible[index];
            final display = _enriched[drama.id] ?? drama;
            return DramaTile(
              key: ValueKey(display.id),
              drama: display,
              repository: widget.repository,
              subtitle: _subtitleFor(drama),
              badge: drama.isFolder ? '文件夹' : null,
              onTap: () => _onTapDrama(drama),
              onLongPress: () => _showScrapeSheet(drama),
            );
          },
        );
      },
    );
  }
}
