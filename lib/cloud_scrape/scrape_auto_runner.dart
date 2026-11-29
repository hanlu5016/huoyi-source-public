/// 网盘刮削后台自动队列：进程级单例，登录/目录列取/回前台
/// 三路触发，刮削在后台跑完落共享缓存；界面（多媒体屏）与
/// 本队列共用同一份 [ScrapeStore]，打开目录直接读缓存呈现，
/// 新纪录经 [records] 广播回界面刷新行——不用手动点刮削，
/// 离开网盘屏队列也不灭。
///
/// 纪律：
/// - 增量：条目按指纹（网盘id|条目id|文件名）判重，指纹没
///   变且缓存新鲜就跳过；进程被杀后靠落盘记录＋指纹自然续
///   跑，不另造断点状态机。
/// - 失败静默退避：单条失败不堵队列，退避重试有上限；再失
///   败就靠负缓存 TTL 到期后的下一轮列取自然重试。
/// - 登出清该家待刮队列（在途的跑完只落缓存、无副作用）。
/// - **边界：本队列的服务不带归档执行器**——自动刮削只做识
///   别与信息补全落缓存，绝不自动移动/重命名/删除网盘文件。
library;

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'scrape_service.dart';
import 'scrape_settings.dart';
import 'scrape_store.dart';

/// 登录轮取数：给网盘 id 回其根目录条目（接线方用仓库目录口
/// 实现，与网盘站浏览同一条链）。
typedef ScrapeRootLister = Future<List<ScrapeItemRef>> Function(
  String providerId,
);

class _Pending {
  _Pending(this.ref, this.fingerprint);

  final ScrapeItemRef ref;
  final String fingerprint;

  /// 已失败次数（决定退避档与是否放弃）。
  var attempts = 0;

  /// 下次可跑时刻（毫秒；退避用）。
  var nextAtMs = 0;
}

class CloudScrapeAutoRunner with WidgetsBindingObserver {
  CloudScrapeAutoRunner._({
    CloudScrapeService? service,
    ScrapeStore? store,
    ScrapeRootLister? rootLister,
    List<Duration>? backoffs,
    int Function()? nowMs,
  }) : _service = service,
       _injectedStore = store,
       _rootLister = rootLister,
       _backoffs =
           backoffs ??
           const [
             Duration(seconds: 30),
             Duration(minutes: 2),
             Duration(minutes: 10),
           ],
       _nowMs = nowMs ?? _systemNowMs;

  static int _systemNowMs() => DateTime.now().millisecondsSinceEpoch;

  /// 进程级单例（应用正式入口）。
  static final CloudScrapeAutoRunner instance = CloudScrapeAutoRunner._();

  /// 测试注入：自带服务/落盘库/取数器/退避表/时钟，不走装配。
  factory CloudScrapeAutoRunner.forTest({
    required CloudScrapeService service,
    required ScrapeStore store,
    ScrapeRootLister? rootLister,
    List<Duration>? backoffs,
    int Function()? nowMs,
  }) => CloudScrapeAutoRunner._(
    service: service,
    store: store,
    rootLister: rootLister,
    backoffs: backoffs,
    nowMs: nowMs,
  );

  /// 单轮入队上限（登录轮/单次列取都受此界，防无休止）。
  static const maxBatch = 200;

  CloudScrapeService? _service;
  final ScrapeStore? _injectedStore;
  ScrapeRootLister? _rootLister;
  final List<Duration> _backoffs;
  final int Function() _nowMs;

  Future<ScrapeStore>? _storeFuture;
  Future<void>? _readyFuture;
  var _observerRegistered = false;

  final _pending = <_Pending>[];
  final _inFlight = <String>{};
  var _active = 0;
  Timer? _wakeTimer;

  /// 已知登录中的网盘（登录轮/登出清队的差分基准）。
  final _knownProviders = <String>{};

  /// 曾经登录过又退出的网盘（在途失败条目不再回队的依据；
  /// 从没被登录态带过的 providerId 不受影响）。
  final _loggedOutProviders = <String>{};

  /// 每家最近一轮喂过的条目（回前台补跑用，内存态；进程重
  /// 启后靠下次列取重新喂，不落盘）。
  final _lastOffer = <String, List<ScrapeItemRef>>{};

  final _records = StreamController<ScrapeRecord>.broadcast();

  /// 新刮成的记录广播（界面订阅后逐行刷新呈现）。
  Stream<ScrapeRecord> get records => _records.stream;

  /// 待刮条数（测试/诊断用）。
  int get pendingCount => _pending.length;

  /// 已知登录中的网盘（测试/诊断用）。
  Set<String> get knownProviders => Set.unmodifiable(_knownProviders);

  /// 共享落盘库：全应用只开一份，界面与本队列共用同一实例
  /// （两份实例同写一个文件会互相覆盖）。
  Future<ScrapeStore> sharedStore() {
    final injected = _injectedStore;
    if (injected != null) return Future.value(injected);
    return _storeFuture ??= ScrapeStore.open();
  }

  /// 接线：登录轮的根目录取数器（仓库就绪后由 main 注入）。
  void attachRootLister(ScrapeRootLister lister) => _rootLister = lister;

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
        // 不传 mover：自动刮削永不移动网盘文件（见文件头边界）。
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
  /// 新出现的网盘起一轮，消失的清队。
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

  /// 登录轮：取该家根目录条目入队（取数器没接/取数失败静默
  /// 跳过，靠后续列取触发补上）。
  Future<void> startRound(String providerId) async {
    await _ready();
    _knownProviders.add(providerId);
    final lister = _rootLister;
    if (lister == null) return;
    List<ScrapeItemRef> items;
    try {
      items = await lister(providerId);
    } catch (_) {
      return;
    }
    await offerDirectory(providerId, items);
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
      if (_inFlight.contains(ref.key)) continue;
      if (_pending.any((p) => p.ref.key == ref.key)) continue;
      final fingerprint = fingerprintOf(ref);
      final existing = await store.get(ref.key);
      if (existing != null) {
        // 指纹对得上（或老记录没指纹）才按新鲜度跳过；指纹
        // 变了＝文件改名/换片，照常重刮。
        if (existing.fingerprint.isEmpty ||
            existing.fingerprint == fingerprint) {
          if (existing.isFreshPositive(positiveTtl)) continue;
          if (existing.isFreshNegative(negativeTtl)) continue;
        }
      }
      _pending.add(_Pending(ref, fingerprint));
      added = true;
    }
    if (added) _pump();
  }

  /// 登出：清掉该家的待刮队列与最近批次（在途的跑完只落
  /// 缓存，不再重试）。
  void clearProvider(String providerId) {
    _knownProviders.remove(providerId);
    if (providerId.isNotEmpty) _loggedOutProviders.add(providerId);
    _lastOffer.remove(providerId);
    _pending.removeWhere((p) => p.ref.providerId == providerId);
  }

  /// 回前台补跑：退避全部提前到期，最近批次重新过一遍筛
  /// （已刮成的会被指纹/新鲜度挡下，开销很小），再泵一轮。
  void onAppResumed() {
    final now = _nowMs();
    for (final p in _pending) {
      if (p.nextAtMs > now) p.nextAtMs = now;
    }
    _wakeTimer?.cancel();
    for (final entry in _lastOffer.entries.toList()) {
      unawaited(offerDirectory(entry.key, entry.value));
    }
    _pump();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onAppResumed();
  }

  void _pump() {
    final service = _service;
    if (service == null) return;
    final concurrency = service.settings.concurrency;
    while (_active < concurrency) {
      final now = _nowMs();
      final idx = _pending.indexWhere((p) => p.nextAtMs <= now);
      if (idx < 0) break;
      final item = _pending.removeAt(idx);
      _active++;
      _inFlight.add(item.ref.key);
      unawaited(_run(item));
    }
    _scheduleWake();
  }

  Future<void> _run(_Pending item) async {
    ScrapeRecord? record;
    var threw = false;
    try {
      // 重试轮绕过负缓存强制跑链（首轮走缓存口径）。
      record = await _service!.scrapeOne(
        item.ref,
        force: item.attempts > 0,
      );
    } catch (_) {
      threw = true;
    }
    _active--;
    _inFlight.remove(item.ref.key);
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
      if (!out.scraped) _retryOrDrop(item);
    } else if (threw) {
      // 链上抛异常：当失败走退避重试。
      _retryOrDrop(item);
    }
    // record == null 且没抛异常是分型未识别：不刮不记、不重试。
    _pump();
  }

  void _retryOrDrop(_Pending item) {
    // 已登出的网盘：在途失败条目不再回队（登出清队口径）。
    if (_loggedOutProviders.contains(item.ref.providerId)) return;
    item.attempts++;
    if (item.attempts > _backoffs.length) {
      // 放弃本轮：负记录已落盘，TTL 到期后下轮列取自然重试。
      return;
    }
    item.nextAtMs =
        _nowMs() + _backoffs[item.attempts - 1].inMilliseconds;
    _pending.add(item);
    _scheduleWake();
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

  /// 测试用：等队列跑到静止（无在途、无到期可跑的待刮）。
  Future<void> drainForTest() async {
    for (var i = 0; i < 400; i++) {
      _pump();
      final now = _nowMs();
      final hasEligible = _pending.any((p) => p.nextAtMs <= now);
      if (_active == 0 && !hasEligible) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
}
