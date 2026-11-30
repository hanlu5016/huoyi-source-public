/// 网盘刮削服务：后台增量队列（不挡浏览/播放）、结果落盘、
/// 刮后归档规划、单条手动重刮。界面只跟它打交道。
library;

import 'dart:async';

import 'filename_type.dart';
import 'scrape_archive.dart';
import 'scrape_engine.dart';
import 'scrape_http.dart';
import 'scrape_models.dart';
import 'scrape_settings.dart';
import 'scrape_store.dart';

/// 一个待刮条目（界面条目的最小投影）。
class ScrapeItemRef {
  const ScrapeItemRef({
    required this.key,
    required this.fileName,
    required this.providerId,
    this.isFolder = false,
    this.folderId = '',
    this.folderName = '',
    this.folderPath = '',
  });

  /// 条目 id（与 Drama.id 对齐）。
  final String key;
  final String fileName;

  /// 网盘 provider id（pan115/quark/baidu/aliyun/yun139，可空）。
  final String providerId;

  /// 是文件夹行（文件夹不参与未识别广告处置）。
  final bool isFolder;

  /// 所在文件夹 id（发现环节按页带入；屏内喂入可空）。
  /// 只作移动日志的原位置记账用。
  final String folderId;

  /// 所在文件夹名与全路径（发现游走带入；屏内喂入可空）。
  /// 自动整理判「已在女优专辑内」与记录位置账用；全路径
  /// 形如 /媒体库/三上悠亚，根目录为 /。
  final String folderName;
  final String folderPath;
}

class CloudScrapeService {
  CloudScrapeService({
    required this.settings,
    required this.store,
    ScrapeEngine? engine,
    this.planner = const ArchivePlanner(),
    this.mover,
  }) : engine =
           engine ??
           ScrapeEngine(
             http: ScrapeHttp(
               minIntervals: {
                 for (final host in ['apidd.spthgb.com', 'api.thejavdb.net'])
                   host: Duration(milliseconds: settings.hostMinIntervalMs),
               },
             ),
             settings: settings,
           );

  final ScrapeSettings settings;
  final ScrapeStore store;
  final ScrapeEngine engine;
  final ArchivePlanner planner;
  final ArchiveMover? mover;

  /// 应用内正式入口：读设置档＋打开落盘库。[mover] 是归档的
  /// 真实移动执行器（网盘引擎在 AppRepository 那边，由界面层
  /// 转手进来）；不传则归档只走虚拟分类。
  static Future<CloudScrapeService> create({ArchiveMover? mover}) async {
    final settings = await ScrapeSettingsStore.load();
    final store = await ScrapeStore.open();
    return CloudScrapeService(settings: settings, store: store, mover: mover);
  }

  final _queue = <ScrapeItemRef>[];
  final _inFlight = <String>{};
  var _workers = 0;
  void Function(ScrapeRecord record)? _onRecord;

  /// 后台增量刮：一批条目入队，工人按设置并发慢慢跑；已在
  /// 队列/在途的同 id 条目不重复入队。结果逐条回调。
  void enqueue(
    Iterable<ScrapeItemRef> items, {
    required void Function(ScrapeRecord record) onRecord,
  }) {
    _onRecord = onRecord;
    for (final item in items) {
      if (_inFlight.contains(item.key)) continue;
      if (_queue.any((q) => q.key == item.key)) continue;
      _queue.add(item);
    }
    _pump();
  }

  void _pump() {
    while (_workers < settings.concurrency && _queue.isNotEmpty) {
      final item = _queue.removeAt(0);
      _workers++;
      _inFlight.add(item.key);
      unawaited(
        scrapeOne(item)
            .then((record) {
              if (record != null) _onRecord?.call(record);
            })
            .whenComplete(() {
              _workers--;
              _inFlight.remove(item.key);
              _pump();
            }),
      );
    }
  }

  /// 手动重刮：绕过缓存强制跑链。
  Future<ScrapeRecord?> rescrape(ScrapeItemRef item) =>
      scrapeOne(item, force: true);

  /// 刮一条：缓存新鲜直接回记录；否则分类→跑链→归档规划→
  /// 落盘。分型未识别不刮不记。
  Future<ScrapeRecord?> scrapeOne(
    ScrapeItemRef item, {
    bool force = false,
  }) async {
    final query = classifyFileName(item.fileName);
    if (query.kind == ScrapeKind.unknown) return null;

    if (!force) {
      final existing = await store.get(item.key);
      if (existing != null) {
        if (existing.isFreshPositive(
          Duration(hours: settings.positiveCacheTtlHours),
        )) {
          return existing;
        }
        if (existing.isFreshNegative(
          Duration(minutes: settings.negativeCacheTtlMinutes),
        )) {
          return existing;
        }
      }
      // 同番号复用：别的条目已刮成的同番号结果直接套用。
      if (query.hasCode) {
        final byCode = await store.findScrapedByCode(query.code);
        if (byCode != null &&
            byCode.isFreshPositive(
              Duration(hours: settings.positiveCacheTtlHours),
            )) {
          final record = ScrapeRecord(
            key: item.key,
            fileName: item.fileName,
            kind: query.kind,
            code: query.code,
            status: 'scraped',
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
            meta: byCode.meta,
            category: _planCategory(item, query.kind, byCode.meta),
            folderId: item.folderId,
            folderPath: item.folderPath,
          );
          await store.put(record);
          return record;
        }
      }
    }

    final meta = await engine.scrape(query);
    final record = ScrapeRecord(
      key: item.key,
      fileName: item.fileName,
      kind: query.kind,
      code: query.code,
      status: meta != null && meta.complete ? 'scraped' : 'failed',
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      meta: meta,
      category: _planCategory(item, query.kind, meta),
      folderId: item.folderId,
      folderPath: item.folderPath,
    );
    await _maybeRealArchive(item, query.kind, meta);
    await store.put(record);
    return record;
  }

  String _planCategory(
    ScrapeItemRef item,
    ScrapeKind kind,
    ScrapedMeta? meta,
  ) {
    final action = planner.plan(
      providerId: item.providerId,
      kind: kind,
      meta: meta,
      settings: settings,
    );
    return action.type == ArchiveActionType.none ? '' : action.category;
  }

  /// 真实归档执行：规划为 real 且有执行器才动网盘文件；执行
  /// 器缺失/失败都静默降级为虚拟分类（分类已记在记录里）。
  Future<void> _maybeRealArchive(
    ScrapeItemRef item,
    ScrapeKind kind,
    ScrapedMeta? meta,
  ) async {
    final action = planner.plan(
      providerId: item.providerId,
      kind: kind,
      meta: meta,
      settings: settings,
    );
    if (action.type != ArchiveActionType.real) return;
    final mover = this.mover;
    if (mover == null) return;
    try {
      await mover.moveToCategory(
        providerId: item.providerId,
        itemKey: item.key,
        category: action.category,
      );
    } catch (_) {
      // 移动失败：保留虚拟分类，不报错到界面。
    }
  }
}
