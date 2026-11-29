/// 网盘刮削后台自动队列：进程级单例，登录/目录列取/回前台
/// 三路触发，刮削在后台跑完落共享缓存；界面（多媒体屏）与
/// 本队列共用同一份 [ScrapeStore]，打开目录直接读缓存呈现，
/// 新纪录经 [records] 广播回界面刷新行——不用手动点刮削，
/// 离开网盘屏队列也不灭。
///
/// 两段分开记账：
/// - **发现**：登录后自己翻页——目录多页跟页码翻到底、子文
///   件夹递归进去，把整夹未刮过的新文件持续喂进队列（指纹
///   去重、已刮跳过）。翻页请求有节流与退避，登出即停，单
///   轮有保险上限（见 [maxPagesPerFolder] 等常量）。
/// - **刮削**：队列工人按设置并发跑识别链，结果落缓存；单
///   条失败不堵队列，退避重试有上限；进程被杀后靠落盘记
///   录＋指纹自然续跑，不另造断点状态机。
///
/// 进度经 [progress] 广播真计数（已完成/总数随发现增长），
/// 顶部进度条只读这份快照。
///
/// **边界：本队列的服务不带归档执行器**——自动刮削不做
/// 归档移动。唯一例外是 2026-11-29 21:29 用户令的未识别
/// 广告处置：终局未识别文件经本队列尾部的低优先处置队列
/// 移入同盘「广告·未识别」夹（移不动转虚拟集中），见
/// scrape_ad_disposal.dart 与本文件 _runAdJob。除此之外
/// 不移动/重命名/删除任何网盘文件。
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'filename_type.dart';
import 'scrape_ad_disposal.dart';
import 'scrape_service.dart';
import 'scrape_settings.dart';
import 'scrape_store.dart';

/// 广告真移执行器：把条目移进该家根目录的「广告·未识别」
/// 夹，true＝真移成功；false＝移不动（转虚拟集中）。接线
/// 方走仓库 moveCloudItemToCategoryFolder（引擎现成实现）。
typedef ScrapeAdMover = Future<bool> Function(
  String providerId,
  String itemKey,
);

/// 发现环节的一条目录项（文件或文件夹）。
class ScrapeDiscoverItem {
  const ScrapeDiscoverItem({
    required this.key,
    required this.fileName,
    required this.isFolder,
    this.folderId = '',
  });

  /// 条目 id（<网盘id>:<文件id>）。
  final String key;
  final String fileName;
  final bool isFolder;

  /// 文件夹的下钻 id（文件为空）。虚拟聚合夹的 id 与引擎的
  /// cloudDriveAllCategory 同值（'__all__'），队列侧认出后不
  /// 下钻（见 [CloudScrapeAutoRunner.aggregateFolderId]）。
  final String folderId;
}

/// 发现环节的一页目录。
class ScrapeFolderPage {
  const ScrapeFolderPage({required this.items, required this.hasMore});

  final List<ScrapeDiscoverItem> items;
  final bool hasMore;
}

/// 翻页列取器：给网盘 id＋文件夹 id（空＝根目录）＋页码回
/// 一页（接线方用仓库目录口实现，与网盘站浏览同一条链）。
typedef ScrapeFolderLister = Future<ScrapeFolderPage> Function(
  String providerId,
  String folderId,
  int page,
);

/// 进度阶段：发现（翻页查找）优先于刮削呈现。
enum ScrapePhase { idle, discovering, scraping }

/// 一家网盘的进度计数（真计数：总数＝已完成＋待刮＋在途，
/// 随发现推进会涨，属正常）。
class ScrapeProviderProgress {
  const ScrapeProviderProgress({
    required this.providerId,
    required this.phase,
    required this.done,
    required this.total,
    required this.discovered,
  });

  final String providerId;
  final ScrapePhase phase;

  /// 已跑完条数（刮成与失败都算处理完）。
  final int done;

  /// 总数（done＋待刮＋在途）。
  final int total;

  /// 发现环节本轮已找到的条目数。
  final int discovered;

  bool get active => phase != ScrapePhase.idle;
}

/// 全局进度快照（顶部进度条的数据源）。
class ScrapeProgressSnapshot {
  const ScrapeProgressSnapshot({
    required this.byProvider,
    required this.focusProviderId,
    required this.lastActivityMs,
  });

  final Map<String, ScrapeProviderProgress> byProvider;

  /// 界面当前聚焦的网盘（空＝全部网盘，看全局汇总）。
  final String focusProviderId;

  /// 最近一次计数变化时刻（毫秒；进度条「完成」短暂展示用）。
  final int lastActivityMs;

  bool get active => byProvider.values.any((p) => p.active);

  /// 顶部条该显示的那份：聚焦了具体网盘看那家；聚焦全部
  /// （空）或那家无计数时，有活动看活动最盛的一家、否则看
  /// 全局汇总（providerId 为空串）。
  ScrapeProviderProgress? get primary {
    if (focusProviderId.isNotEmpty) {
      final focused = byProvider[focusProviderId];
      if (focused != null) return focused;
    }
    ScrapeProviderProgress? busiest;
    for (final p in byProvider.values) {
      if (p.active && (busiest == null || p.total > busiest.total)) {
        busiest = p;
      }
    }
    if (busiest != null) return busiest;
    if (focusProviderId.isNotEmpty) return null;
    if (byProvider.isEmpty) return null;
    // 只有一家有计数时，汇总就是它本身：直接回那家（带
    // 它自己的 id/显示名）——否则同一轮刮削跑完的瞬间，
    // 条上的名字会从那家跳成「全部网盘」，与在跑时的呈现
    // 对不上。多家有计数才合成全局汇总。
    if (byProvider.length == 1) return byProvider.values.single;
    var done = 0, total = 0, discovered = 0;
    var phase = ScrapePhase.idle;
    for (final p in byProvider.values) {
      done += p.done;
      total += p.total;
      discovered += p.discovered;
    }
    return ScrapeProviderProgress(
      providerId: '',
      phase: phase,
      done: done,
      total: total,
      discovered: discovered,
    );
  }
}

class _Pending {
  _Pending(this.ref, this.fingerprint, {this.forceFirst = false});

  final ScrapeItemRef ref;
  final String fingerprint;

  /// 入队时发现同 id 的旧记录指纹对不上（改名/换片）：首跑
  /// 强制走链——否则服务会先按条目 id 命中旧记录、把旧结果
  /// 直接当新文件的刮削结果返回。
  final bool forceFirst;

  /// 已失败次数（决定退避档与是否放弃）。
  var attempts = 0;

  /// 下次可跑时刻（毫秒；退避用）。
  var nextAtMs = 0;
}

class _Discovery {
  var generation = 0;
  var running = false;
  var discovered = 0;

  /// 本轮是否撞了保险上限被截断（如实记账，不悄悄截断）。
  var capped = false;
}

class _Counters {
  var completed = 0;
}

class CloudScrapeAutoRunner with WidgetsBindingObserver {
  CloudScrapeAutoRunner._({
    CloudScrapeService? service,
    ScrapeStore? store,
    ScrapeFolderLister? folderLister,
    ScrapeAdMover? adMover,
    AdDisposalStore? adStore,
    List<Duration>? backoffs,
    int Function()? nowMs,
    Future<void> Function(Duration)? delayer,
    this.maxPagesPerFolder = 200,
    this.maxFoldersPerRound = 300,
    this.maxDiscoveredPerRound = 5000,
    this.pageDelay = const Duration(milliseconds: 300),
    this.pageRetryDelay = const Duration(seconds: 2),
  }) : _service = service,
       _injectedStore = store,
       _folderLister = folderLister,
       _adMover = adMover,
       _injectedAdStore = adStore,
       _backoffs =
           backoffs ??
           const [
             Duration(seconds: 30),
             Duration(minutes: 2),
             Duration(minutes: 10),
           ],
       _nowMs = nowMs ?? _systemNowMs,
       _delayer = delayer ?? Future.delayed;

  static int _systemNowMs() => DateTime.now().millisecondsSinceEpoch;

  /// 进程级单例（应用正式入口）。
  static final CloudScrapeAutoRunner instance = CloudScrapeAutoRunner._();

  /// 测试注入：自带服务/落盘库/列取器/退避表/时钟，不走装配。
  factory CloudScrapeAutoRunner.forTest({
    required CloudScrapeService service,
    required ScrapeStore store,
    ScrapeFolderLister? folderLister,
    ScrapeAdMover? adMover,
    AdDisposalStore? adStore,
    List<Duration>? backoffs,
    int Function()? nowMs,
    Future<void> Function(Duration)? delayer,
    int maxPagesPerFolder = 200,
    int maxFoldersPerRound = 300,
    int maxDiscoveredPerRound = 5000,
    Duration pageDelay = Duration.zero,
    Duration pageRetryDelay = Duration.zero,
  }) => CloudScrapeAutoRunner._(
    service: service,
    store: store,
    folderLister: folderLister,
    adMover: adMover,
    adStore: adStore,
    backoffs: backoffs,
    nowMs: nowMs,
    delayer: delayer,
    maxPagesPerFolder: maxPagesPerFolder,
    maxFoldersPerRound: maxFoldersPerRound,
    maxDiscoveredPerRound: maxDiscoveredPerRound,
    pageDelay: pageDelay,
    pageRetryDelay: pageRetryDelay,
  );

  /// 单夹翻页上限：各家页长 20–100，200 页＝单夹 4k–20k
  /// 条，远超真实单夹规模；撞上即停本夹本轮、下轮续。
  final int maxPagesPerFolder;

  /// 单轮文件夹上限：防深广目录一轮翻不完拖死后台。
  final int maxFoldersPerRound;

  /// 单轮发现条目上限：队列与落盘的单轮增量上限；指纹保
  /// 证下轮只补余量，不会重复劳动。
  final int maxDiscoveredPerRound;

  /// 翻页请求间隔（节流，防把网盘接口打爆）。
  final Duration pageDelay;

  /// 翻页失败退避（退避后只重试一次，再失败放弃本夹本轮）。
  final Duration pageRetryDelay;

  /// 虚拟聚合夹 id（与 cloud_drive_engine 的
  /// cloudDriveAllCategory 同值）：它是全家文件的虚拟视图，
  /// 不是真文件夹，发现不下钻它（会与各夹重复发现）。
  static const aggregateFolderId = '__all__';

  /// 单轮入队上限（单次列取喂入受此界，防无休止）。
  static const maxBatch = 200;

  CloudScrapeService? _service;
  final ScrapeStore? _injectedStore;
  ScrapeFolderLister? _folderLister;
  ScrapeAdMover? _adMover;
  final AdDisposalStore? _injectedAdStore;
  Future<AdDisposalStore>? _adStoreFuture;
  final List<Duration> _backoffs;
  final int Function() _nowMs;
  final Future<void> Function(Duration) _delayer;

  Future<ScrapeStore>? _storeFuture;
  Future<void>? _readyFuture;
  var _observerRegistered = false;

  final _pending = <_Pending>[];
  final _activeByKey = <String, _Pending>{};
  Timer? _wakeTimer;

  /// 已知登录中的网盘（登录轮/登出清队的差分基准）。
  final _knownProviders = <String>{};

  /// 曾经登录过又退出的网盘（在途失败条目不再回队的依据；
  /// 从没被登录态带过的 providerId 不受影响）。
  final _loggedOutProviders = <String>{};

  /// 每家最近一轮喂过的条目（回前台补跑用，内存态；进程重
  /// 启后靠下次列取重新喂，不落盘）。
  final _lastOffer = <String, List<ScrapeItemRef>>{};

  final _discovery = <String, _Discovery>{};
  final _counters = <String, _Counters>{};
  var _focusProviderId = '';
  var _lastActivityMs = 0;

  final _records = StreamController<ScrapeRecord>.broadcast();
  final _progress = StreamController<ScrapeProgressSnapshot>.broadcast();
  ScrapeProgressSnapshot _currentProgress = const ScrapeProgressSnapshot(
    byProvider: {},
    focusProviderId: '',
    lastActivityMs: 0,
  );

  /// 新刮成的记录广播（界面订阅后逐行刷新呈现）。
  Stream<ScrapeRecord> get records => _records.stream;

  /// 进度快照广播（顶部进度条订阅）。
  Stream<ScrapeProgressSnapshot> get progress => _progress.stream;

  /// 最近一份进度快照。
  ScrapeProgressSnapshot get currentProgress => _currentProgress;

  /// 待刮条数（测试/诊断用）。
  int get pendingCount => _pending.length;

  /// 已知登录中的网盘（测试/诊断用）。
  Set<String> get knownProviders => Set.unmodifiable(_knownProviders);

  /// 某家发现是否撞了保险上限（测试/诊断用）。
  bool discoveryCapped(String providerId) =>
      _discovery[providerId]?.capped ?? false;

  /// 共享落盘库：全应用只开一份，界面与本队列共用同一实例
  /// （两份实例同写一个文件会互相覆盖）。
  Future<ScrapeStore> sharedStore() {
    final injected = _injectedStore;
    if (injected != null) return Future.value(injected);
    return _storeFuture ??= ScrapeStore.open();
  }

  /// 接线：发现环节的翻页列取器（仓库就绪后由 main 注入）。
  void attachFolderLister(ScrapeFolderLister lister) =>
      _folderLister = lister;

  /// 接线：广告真移执行器（仓库就绪后由 main 注入）。
  void attachAdMover(ScrapeAdMover mover) => _adMover = mover;

  /// 广告处置账本（全应用一份，与界面共用：界面读虚拟集
  /// 中集合靠它）。
  Future<AdDisposalStore> adStore() {
    final injected = _injectedAdStore;
    if (injected != null) return Future.value(injected);
    return _adStoreFuture ??= AdDisposalStore.open();
  }

  /// 虚拟集中的条目 id 集（界面隐藏/集合显示用）。
  Future<Set<String>> virtualAdKeys() async =>
      (await adStore()).virtualKeys;

  final _adQueue = <(ScrapeItemRef, String)>[];
  final _adQueuedKeys = <String>{};
  var _adActive = false;
  var _adMovedCount = 0;
  var _adVirtualCount = 0;
  final _adChanges = StreamController<void>.broadcast();

  /// 番号夹外同类文件（exe/apk/html/txt）的观察账：按
  /// 21:33 令不扩判，只计数＋留样本等用户再定（进程内、
  /// 按条目 id 去重）。
  final _typeObservedKeys = <String>{};
  var _outsideTypeHitCount = 0;
  final _outsideTypeSamples = <String>[];

  /// 番号夹外同类文件观察计数（报告素材）。
  int get outsideTypeHitCount => _outsideTypeHitCount;

  /// 番号夹外同类文件观察样本（最多 20 条「夹名/文件名」）。
  List<String> get outsideTypeHitSamples =>
      List.unmodifiable(_outsideTypeSamples);

  /// 按类型直判的广告扩展名（21:33 令原话四类）。
  static const adFileExtensions = {'.exe', '.apk', '.html', '.txt'};

  static bool isAdFileType(String fileName) {
    final lower = fileName.toLowerCase();
    return adFileExtensions.any(lower.endsWith);
  }

  /// 处置账变化广播（界面订阅后刷新虚拟集中呈现）。
  Stream<void> get adChanges => _adChanges.stream;

  /// 本进程真移成功的广告数（报告/诊断用）。
  int get adMovedCount => _adMovedCount;

  /// 本进程转虚拟集中的广告数（报告/诊断用）。
  int get adVirtualCount => _adVirtualCount;

  /// 界面聚焦的网盘变了（顶部进度条跟着切）。
  void setFocusProvider(String providerId) {
    if (_focusProviderId == providerId) return;
    _focusProviderId = providerId;
    _emitProgress();
  }

  Future<void> _ready() {
    return _readyFuture ??= () async {
      if (!_observerRegistered) {
        _observerRegistered = true;
        try {
          WidgetsBinding.instance.addObserver(this);
        } catch (_) {
          // 无绑定环境（纯单测）：观察者注册失败不挡队列。
        }
      }
      if (_service == null) {
        final settings = await ScrapeSettingsStore.load();
        final store = await sharedStore();
        // 不传归档 mover：自动刮削不做归档移动（广告处置是
        // 队列尾部的独立机制，见文件头边界）。
        _service = CloudScrapeService(settings: settings, store: store);
      }
    }();
  }

  /// 设置变更后重读设置并换新服务快照（落盘库不变）。
  Future<void> reloadSettings() async {
    if (_injectedStore != null && _service != null) return;
    final settings = await ScrapeSettingsStore.load();
    final store = await sharedStore();
    _service = CloudScrapeService(settings: settings, store: store);
    _readyFuture = Future.value();
    _pump();
  }

  /// 条目指纹：网盘id|条目id|文件名（Drama 无大小字段，同 id
  /// 改名可检出、同 id 同名换内容检不出——口径如实如此）。
  static String fingerprintOf(ScrapeItemRef ref) =>
      '${ref.providerId}|${ref.key}|${ref.fileName}';

  /// 登录态变化（启动恢复/登录/退出后由接线方喂全量集合）：
  /// 新出现的网盘起一轮发现，消失的清队。
  Future<void> onStationsRefreshed(Iterable<String> loggedInIds) async {
    await _ready();
    final now = loggedInIds.toSet();
    for (final id in now.difference(_knownProviders)) {
      _knownProviders.add(id);
      _loggedOutProviders.remove(id);
      unawaited(startRound(id));
    }
    for (final id in _knownProviders.difference(now).toList()) {
      clearProvider(id);
    }
  }

  /// 起一轮发现：从根目录起翻页＋递归子夹（已在跑的不重
  /// 入；自动刮关时不起）。
  Future<void> startRound(String providerId) async {
    _knownProviders.add(providerId);
    _loggedOutProviders.remove(providerId);
    // 轮次先同步登记再等装配：调用方多是 unawaited 触发
    // （登录刷新/回前台），若把 running 置位推迟到 _ready
    // 之后，紧随其后的静止判定（drainForTest/进度快照）
    // 会在轮次落地前误判「没在跑」。
    final disc = _discovery.putIfAbsent(providerId, _Discovery.new);
    if (disc.running) return;
    disc.generation++;
    disc.discovered = 0;
    disc.capped = false;
    disc.running = true;
    final generation = disc.generation;
    _counters.putIfAbsent(providerId, _Counters.new).completed = 0;
    _emitProgress();
    await _ready();
    if (_folderLister == null ||
        _service!.settings.autoScrape == false ||
        !_walkCurrent(providerId, generation)) {
      // 没法真走（列取器未接/自动刮关/期间已登出）：撤下
      // 本轮登记，但只撤自己这代，别误伤后来的新轮。
      if (disc.generation == generation) {
        disc.running = false;
        _emitProgress();
      }
      return;
    }
    unawaited(_walkProvider(providerId, generation));
  }

  bool _walkCurrent(String providerId, int generation) {
    final disc = _discovery[providerId];
    return disc != null &&
        disc.generation == generation &&
        !_loggedOutProviders.contains(providerId);
  }

  /// 翻页发现主循环：广度优先逐夹翻到底，文件持续喂队列。
  Future<void> _walkProvider(String providerId, int generation) async {
    final disc = _discovery[providerId]!;
    final queue = <String>[''];
    final seenFolders = <String>{''};
    // 文件夹 id → 夹名（判「番号文件夹」用：夹名带番号的
    // 夹内非视频文件按类型直判广告，见 21:33 令）。
    final folderNames = <String, String>{'': ''};
    var foldersVisited = 0;
    try {
      while (queue.isNotEmpty) {
        if (!_walkCurrent(providerId, generation)) return;
        if (foldersVisited >= maxFoldersPerRound) {
          disc.capped = true;
          break;
        }
        final folderId = queue.removeAt(0);
        foldersVisited++;
        final parentName = folderNames[folderId] ?? '';
        final parentHasCode =
            parentName.isNotEmpty &&
            classifyFileName(parentName).code.isNotEmpty;
        var page = 1;
        while (true) {
          if (!_walkCurrent(providerId, generation)) return;
          if (page > maxPagesPerFolder) {
            disc.capped = true;
            break;
          }
          ScrapeFolderPage result;
          try {
            result = await _folderLister!(providerId, folderId, page);
          } catch (_) {
            // 退避后重试一次，再失败放弃本夹本轮（下轮续）。
            await _delayer(pageRetryDelay);
            if (!_walkCurrent(providerId, generation)) return;
            try {
              result = await _folderLister!(providerId, folderId, page);
            } catch (_) {
              break;
            }
          }
          if (pageDelay > Duration.zero) await _delayer(pageDelay);
          if (!_walkCurrent(providerId, generation)) return;
          final refs = <ScrapeItemRef>[];
          for (final item in result.items) {
            disc.discovered++;
            if (item.isFolder) {
              folderNames[item.folderId] = item.fileName;
              if (item.fileName != adCollectionName &&
                  item.folderId.isNotEmpty &&
                  item.folderId != aggregateFolderId &&
                  seenFolders.add(item.folderId)) {
                queue.add(item.folderId);
              }
            }
            final ref = ScrapeItemRef(
              key: item.key,
              fileName: item.fileName,
              providerId: providerId,
              isFolder: item.isFolder,
              folderId: folderId,
            );
            if (!item.isFolder && isAdFileType(item.fileName)) {
              if (parentHasCode) {
                // 番号文件夹内按类型直判广告（21:33 令）：
                // 不等识别结果、直接处置，不进刮削队列。
                _enqueueAdDisposal(ref, reason: 'type');
                continue;
              }
              // 夹外同类文件不扩判：只观察计数＋留样本，
              // 等用户再定（计数口径见报告第十节）。
              if (_typeObservedKeys.add(item.key)) {
                _outsideTypeHitCount++;
                if (_outsideTypeSamples.length < 20) {
                  _outsideTypeSamples.add(
                    '${parentName.isEmpty ? '根目录' : parentName}/${item.fileName}',
                  );
                }
              }
            }
            refs.add(ref);
          }
          if (disc.discovered >= maxDiscoveredPerRound) {
            disc.capped = true;
          }
          if (refs.isNotEmpty) {
            // 分块喂入：单页条数超过单批上限也不许悄悄截断。
            for (
              var i = 0;
              i < refs.length;
              i += CloudScrapeAutoRunner.maxBatch
            ) {
              final end = i + CloudScrapeAutoRunner.maxBatch > refs.length
                  ? refs.length
                  : i + CloudScrapeAutoRunner.maxBatch;
              await offerDirectory(providerId, refs.sublist(i, end));
              if (!_walkCurrent(providerId, generation)) return;
            }
          }
          _emitProgress();
          if (disc.capped || !result.hasMore) break;
          page++;
        }
      }
    } finally {
      if (disc.generation == generation) {
        disc.running = false;
        _emitProgress();
      }
    }
  }

  /// 目录列取/刷新触发：一批条目过指纹＋新鲜度筛后入队。
  /// 已刮过（指纹同＋正缓存新鲜）跳过；失败未过负缓存期的
  /// 也跳过（静默，界面不挡）。
  Future<void> offerDirectory(
    String providerId,
    Iterable<ScrapeItemRef> items,
  ) async {
    await _ready();
    final service = _service!;
    final settings = service.settings;
    if (!settings.autoScrape) return;
    final batch = items.take(maxBatch).toList();
    if (batch.isEmpty) return;
    _lastOffer[providerId] = batch;
    final store = await sharedStore();
    final positiveTtl = Duration(hours: settings.positiveCacheTtlHours);
    final negativeTtl = Duration(minutes: settings.negativeCacheTtlMinutes);
    var added = false;
    for (final ref in batch) {
      if (_activeByKey.containsKey(ref.key)) continue;
      if (_pending.any((p) => p.ref.key == ref.key)) continue;
      final fingerprint = fingerprintOf(ref);
      final existing = await store.get(ref.key);
      var forceFirst = false;
      if (existing != null) {
        // 指纹对得上（或老记录没指纹）才按新鲜度跳过；指纹
        // 变了＝文件改名/换片，照常重刮且首跑强制走链。
        if (existing.fingerprint.isEmpty ||
            existing.fingerprint == fingerprint) {
          if (existing.isFreshPositive(positiveTtl)) continue;
          if (existing.isFreshNegative(negativeTtl)) continue;
        } else {
          forceFirst = true;
        }
      }
      _pending.add(_Pending(ref, fingerprint, forceFirst: forceFirst));
      added = true;
    }
    if (added) {
      _emitProgress();
      _pump();
    }
  }

  /// 登出：清掉该家的待刮队列、最近批次与发现轮（在途的跑
  /// 完只落缓存，不再重试）。
  void clearProvider(String providerId) {
    _knownProviders.remove(providerId);
    if (providerId.isNotEmpty) _loggedOutProviders.add(providerId);
    _lastOffer.remove(providerId);
    _pending.removeWhere((p) => p.ref.providerId == providerId);
    final disc = _discovery[providerId];
    if (disc != null) {
      disc.generation++;
      disc.running = false;
    }
    _counters.remove(providerId);
    _emitProgress();
  }

  /// 回前台补跑：退避全部提前到期，最近批次重新过一遍筛
  /// （已刮成的会被指纹/新鲜度挡下，开销很小），已知网盘
  /// 的发现轮没在跑的重新起一轮，再泵一轮。
  void onAppResumed() {
    final now = _nowMs();
    for (final p in _pending) {
      if (p.nextAtMs > now) p.nextAtMs = now;
    }
    _wakeTimer?.cancel();
    for (final entry in _lastOffer.entries.toList()) {
      unawaited(offerDirectory(entry.key, entry.value));
    }
    for (final id in _knownProviders.toList()) {
      unawaited(startRound(id));
    }
    _pump();
    _pumpAd();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onAppResumed();
  }

  void _pump() {
    final service = _service;
    if (service == null) return;
    final concurrency = service.settings.concurrency;
    while (_activeByKey.length < concurrency) {
      final now = _nowMs();
      final idx = _pending.indexWhere((p) => p.nextAtMs <= now);
      if (idx < 0) break;
      final item = _pending.removeAt(idx);
      _activeByKey[item.ref.key] = item;
      unawaited(_run(item));
    }
    _scheduleWake();
  }

  Future<void> _run(_Pending item) async {
    ScrapeRecord? record;
    var threw = false;
    try {
      // 重试轮（及改名换片的首跑）绕过缓存强制跑链。
      record = await _service!.scrapeOne(
        item.ref,
        force: item.attempts > 0 || item.forceFirst,
      );
    } catch (_) {
      threw = true;
    }
    // 注意：这里先不摘在途标记——后面的指纹回写/广播/回队
    // 都还没做完，条目仍算「处理中」；提前摘掉会让静止判
    // 定（drainForTest、处置泵的开工条件）在空窗里误判本
    // 条已完。摘除统一放到 _run 末尾（见下方）。
    // 已完成只在条目真正离队时计一次（重试回队的别重复计，
    // 否则总数会被失败次数灌水）。
    var finished = false;
    var terminalUnidentified = false;
    if (record != null) {
      var out = record;
      if (item.fingerprint.isNotEmpty &&
          record.fingerprint != item.fingerprint) {
        out = record.withFingerprint(item.fingerprint);
        try {
          await (await sharedStore()).put(out);
        } catch (_) {
          // 落盘失败不挡队列（记录本体已由服务落过一次）。
        }
      }
      if (!_records.isClosed) _records.add(out);
      if (out.scraped) {
        finished = true;
      } else {
        finished = _retryOrDrop(item);
        // 失败记录＋重试用尽（不是登出丢弃）＝终局未识别，
        // 按 21:29 令判广告处置。链上抛异常不算「链走完」，
        // 不走处置（见 threw 分支）。
        terminalUnidentified =
            finished && !_loggedOutProviders.contains(item.ref.providerId);
      }
    } else if (threw) {
      // 链上抛异常：当失败走退避重试，不判未识别。
      finished = _retryOrDrop(item);
    } else {
      // 分型未识别：识别链无从跑起，本身就是终局未识别。
      finished = true;
      terminalUnidentified = true;
    }
    if (finished) {
      _counters.putIfAbsent(item.ref.providerId, _Counters.new).completed++;
    }
    if (terminalUnidentified) _enqueueAdDisposal(item.ref);
    // 后处理全部完成，此刻才算真正离队：摘在途标记后再发
    // 进度、泵下一条、开处置泵。
    _activeByKey.remove(item.ref.key);
    _emitProgress();
    _pump();
    _pumpAd();
  }

  /// 终局未识别（或番号夹内类型直判）→ 广告处置入队（低
  /// 优先，见 _pumpAd）。文件夹行、非网盘条目不处置；同
  /// 条目只入队一次，账本里已处置过的在执行时跳过（防
  /// 重复移/重复记账）。
  void _enqueueAdDisposal(ScrapeItemRef ref, {String reason = 'unidentified'}) {
    if (ref.providerId.isEmpty || ref.isFolder) return;
    if (!_adQueuedKeys.add(ref.key)) return;
    _adQueue.add((ref, reason));
    _pumpAd();
  }

  /// 处置泵：刮削主队列全空时才开工（低优先、不堵识别主
  /// 链），一次一件、串行。
  void _pumpAd() {
    if (_adActive || _adQueue.isEmpty) return;
    if (_pending.isNotEmpty || _activeByKey.isNotEmpty) return;
    final (ref, reason) = _adQueue.removeAt(0);
    _adActive = true;
    unawaited(_runAdJob(ref, reason));
  }

  Future<void> _runAdJob(ScrapeItemRef ref, String reason) async {
    try {
      final store = await adStore();
      if (!store.isDisposed(ref.key)) {
        var moved = false;
        final mover = _adMover;
        if (mover != null) {
          try {
            moved = await mover(ref.providerId, ref.key);
          } catch (_) {
            moved = false; // 移不动不硬移，转虚拟集中。
          }
        }
        await store.add(
          AdDisposalEntry(
            providerId: ref.providerId,
            key: ref.key,
            fileName: ref.fileName,
            fromFolderId: ref.folderId,
            mode: moved ? 'real' : 'virtual',
            atMs: _nowMs(),
            reason: reason,
          ),
        );
        if (moved) {
          _adMovedCount++;
        } else {
          _adVirtualCount++;
        }
        if (!_adChanges.isClosed) _adChanges.add(null);
      }
    } catch (_) {
      // 处置是队列尾巴的收尾活：账本/移动出任何问题都只
      // 放弃这一件，不重试风暴、不挡刮削主链。
    } finally {
      _adActive = false;
      _adQueuedKeys.remove(ref.key);
      _pumpAd();
    }
  }

  /// 失败回队：true＝已放弃（离队），false＝已排退避重试。
  bool _retryOrDrop(_Pending item) {
    // 已登出的网盘：在途失败条目不再回队（登出清队口径）。
    if (_loggedOutProviders.contains(item.ref.providerId)) return true;
    item.attempts++;
    if (item.attempts > _backoffs.length) {
      // 放弃本轮：负记录已落盘，TTL 到期后下轮列取自然重试。
      return true;
    }
    item.nextAtMs =
        _nowMs() + _backoffs[item.attempts - 1].inMilliseconds;
    _pending.add(item);
    _scheduleWake();
    return false;
  }

  void _scheduleWake() {
    _wakeTimer?.cancel();
    if (_pending.isEmpty) return;
    var earliest = _pending.first.nextAtMs;
    for (final p in _pending) {
      if (p.nextAtMs < earliest) earliest = p.nextAtMs;
    }
    final delayMs = earliest - _nowMs();
    if (delayMs <= 0) return;
    _wakeTimer = Timer(Duration(milliseconds: delayMs), _pump);
  }

  void _emitProgress() {
    _lastActivityMs = _nowMs();
    final byProvider = <String, ScrapeProviderProgress>{};
    final ids = <String>{
      ..._counters.keys,
      ..._discovery.keys,
      for (final p in _pending) p.ref.providerId,
      for (final p in _activeByKey.values) p.ref.providerId,
    };
    for (final id in ids) {
      final pending = _pending.where((p) => p.ref.providerId == id).length;
      final active = _activeByKey.values
          .where((p) => p.ref.providerId == id)
          .length;
      final done = _counters[id]?.completed ?? 0;
      final disc = _discovery[id];
      final discovering = disc?.running ?? false;
      byProvider[id] = ScrapeProviderProgress(
        providerId: id,
        phase: discovering
            ? ScrapePhase.discovering
            : (pending + active > 0
                  ? ScrapePhase.scraping
                  : ScrapePhase.idle),
        done: done,
        total: done + pending + active,
        discovered: disc?.discovered ?? 0,
      );
    }
    _currentProgress = ScrapeProgressSnapshot(
      byProvider: byProvider,
      focusProviderId: _focusProviderId,
      lastActivityMs: _lastActivityMs,
    );
    if (!_progress.isClosed) _progress.add(_currentProgress);
  }

  /// 测试用：等队列与发现都跑到静止（无在途、无到期可跑的
  /// 待刮、无发现轮在跑）。
  Future<void> drainForTest() async {
    // 先等装配落地：起轮是 unawaited 触发的，其续体可能还
    // 没跑到登记之后的那一步，先让微任务队列排空再判静止，
    // 防把「刚起轮」误判成「已静止」。
    await _ready();
    var quietStreak = 0;
    for (var i = 0; i < 600; i++) {
      _pump();
      final now = _nowMs();
      final hasEligible = _pending.any((p) => p.nextAtMs <= now);
      final walking = _discovery.values.any((d) => d.running);
      final adBusy = _adActive || _adQueue.isNotEmpty;
      if (_activeByKey.isEmpty && !hasEligible && !walking && !adBusy) {
        // 静止要连续成立 3 圈才算数：最后一条的记录广播投
        // 递比「在途清空」晚一拍微任务，只看一圈会赶在投递
        // 落地前返回，等待方读到少一条的广播列表。
        if (++quietStreak >= 3) return;
      } else {
        quietStreak = 0;
      }
      // 微任务让出而非真实延时：testWidgets 的假时钟区里
      // Future.delayed 永不触发会把等待方挂死；本队列的推
      // 进全靠微任务链，让出一次即可排空一轮续体。
      await Future<void>.microtask(() {});
    }
  }
}
