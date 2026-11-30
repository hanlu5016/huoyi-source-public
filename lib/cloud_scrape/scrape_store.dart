/// 刮削结果落盘：按条目 id 存记录（元数据＋归档分类＋状态），
/// 正/负缓存按设置 TTL 判新鲜。文件放应用文档目录；测试可
/// 注入内存版或指定路径。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'scrape_models.dart';

class ScrapeRecord {
  const ScrapeRecord({
    required this.key,
    required this.fileName,
    required this.kind,
    required this.code,
    required this.status,
    required this.updatedAtMs,
    this.meta,
    this.category = '',
    this.fingerprint = '',
    this.folderId = '',
    this.folderPath = '',
  });

  /// 条目 id（网盘条目在源内的 id）。
  final String key;
  final String fileName;
  final ScrapeKind kind;
  final String code;

  /// 'scraped'（刮成）/ 'failed'（链跑完没刮成）。
  final String status;
  final int updatedAtMs;
  final ScrapedMeta? meta;

  /// 归档分类名（空＝未归类）。
  final String category;

  /// 文件指纹（后台自动队列写入：网盘id|条目id|文件名）。
  /// 指纹没变的条目增量跳过；老记录无指纹（空串）按新鲜度判。
  final String fingerprint;

  /// 文件当前所在文件夹 id 与全路径（自动整理的位置账：
  /// 刮成时按发现位置写、整理移动后按新位置改写）。老记录
  /// 无此二字段（空串）。移动不改文件 id 与文件名、指纹仍
  /// 有效，海报墙点卡凭 key 直达不依赖位置；位置只供「同
  /// 番号几份、各自在哪」的呈现与整理幂等判定。
  final String folderId;
  final String folderPath;

  ScrapeRecord withFingerprint(String value) => ScrapeRecord(
    key: key,
    fileName: fileName,
    kind: kind,
    code: code,
    status: status,
    updatedAtMs: updatedAtMs,
    meta: meta,
    category: category,
    fingerprint: value,
    folderId: folderId,
    folderPath: folderPath,
  );

  ScrapeRecord withLocation(String folderId, String folderPath) =>
      ScrapeRecord(
        key: key,
        fileName: fileName,
        kind: kind,
        code: code,
        status: status,
        updatedAtMs: updatedAtMs,
        meta: meta,
        category: category,
        fingerprint: fingerprint,
        folderId: folderId,
        folderPath: folderPath,
      );

  bool get scraped => status == 'scraped';

  bool isFreshPositive(Duration ttl) =>
      scraped &&
      DateTime.now().millisecondsSinceEpoch - updatedAtMs <
          ttl.inMilliseconds;

  bool isFreshNegative(Duration ttl) =>
      !scraped &&
      DateTime.now().millisecondsSinceEpoch - updatedAtMs <
          ttl.inMilliseconds;

  Map<String, dynamic> toJson() => {
    'key': key,
    'fileName': fileName,
    'kind': kind.name,
    'code': code,
    'status': status,
    'updatedAtMs': updatedAtMs,
    'meta': meta?.toJson(),
    'category': category,
    'fp': fingerprint,
    'fid': folderId,
    'fpath': folderPath,
  };

  factory ScrapeRecord.fromJson(Map<String, dynamic> json) {
    final meta = json['meta'];
    return ScrapeRecord(
      key: json['key']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? '',
      kind:
          ScrapeKind.values.asNameMap()[json['kind']?.toString()] ??
          ScrapeKind.unknown,
      code: json['code']?.toString() ?? '',
      status: json['status']?.toString() ?? 'failed',
      updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      meta: meta is Map<String, dynamic> ? ScrapedMeta.fromJson(meta) : null,
      category: json['category']?.toString() ?? '',
      fingerprint: json['fp']?.toString() ?? '',
      folderId: json['fid']?.toString() ?? '',
      folderPath: json['fpath']?.toString() ?? '',
    );
  }
}

class ScrapeStore {
  ScrapeStore._(this._file);

  final File? _file;
  final _records = <String, ScrapeRecord>{};
  bool _loaded = false;

  /// 内存版（测试用）。
  factory ScrapeStore.inMemory() => ScrapeStore._(null).._loaded = true;

  /// 指定文件路径（测试用）。
  factory ScrapeStore.atPath(String path) => ScrapeStore._(File(path));

  /// 应用内正式入口：文档目录 cloud_scrape_store.json。
  static Future<ScrapeStore> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final store = ScrapeStore._(File('${dir.path}/cloud_scrape_store.json'));
    await store._load();
    return store;
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    final file = _file;
    if (file == null) return;
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          for (final e in decoded.entries) {
            if (e.value is Map<String, dynamic>) {
              final record = ScrapeRecord.fromJson(
                e.value as Map<String, dynamic>,
              );
              if (record.key.isNotEmpty) _records[record.key] = record;
            }
          }
        }
      }
    } catch (_) {
      // 存档损坏：当空库重跑，不挡刮削。
      _records.clear();
    }
  }

  Future<ScrapeRecord?> get(String key) async {
    await _load();
    return _records[key];
  }

  /// 同番号已刮成的记录（跨文件夹复用，省一整条链）。
  Future<ScrapeRecord?> findScrapedByCode(String code) async {
    await _load();
    if (code.isEmpty) return null;
    final wanted = code.toUpperCase();
    for (final record in _records.values) {
      if (record.scraped && record.code.toUpperCase() == wanted) {
        return record;
      }
    }
    return null;
  }

  Future<void> put(ScrapeRecord record) async {
    await _load();
    _records[record.key] = record;
    await _save();
  }

  Future<void> _save() async {
    final file = _file;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({for (final e in _records.entries) e.key: e.value.toJson()}),
      );
    } catch (_) {
      // 落盘失败不挡界面（下次重刮）。
    }
  }

  /// 全部记录（设置页/筛选行用）。
  Future<Map<String, ScrapeRecord>> all() async {
    await _load();
    return Map.unmodifiable(_records);
  }
}
