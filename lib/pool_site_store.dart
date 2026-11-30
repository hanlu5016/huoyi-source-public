import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// 共池站点段镜像库（站点共享·出池侧地基，2026-11-29 H6）。
///
/// 合并库导入时，站点段（seg_site_*）先整段吸收进本镜像，再由
/// 导入器按原口径从女优库里丢弃（站点数据不进女优工作库）；
/// 落位（[PoolSiteLanding]）只读本镜像，不再碰原始导入文件。
/// 镜像是「最近一次见到的段」的全量快照：段本身就是整段重写
/// 的事实源（方案 §六），吸收即整表替换；已落位账本
/// （pool_landed）跨吸收保留，缺行不按删除处理（§6.4 规则 4，
/// 删除只认墓碑行）。
///
/// 后端抽成接口只为可测：生产是 sqflite 文件
/// （documents/pool_site_library.db），测试可换内存实现，
/// 落位链本身不打折。

/// 段查询函数（导入执行器的 query 直传，避免本文件依赖导入器）。
typedef PoolSegmentQuery =
    Future<List<Map<String, Object?>>> Function(String sql);

String _s(Object? v) => v == null ? '' : '$v';

int _i(Object? v) {
  if (v is num) return v.toInt();
  return int.tryParse('${v ?? ''}') ?? 0;
}

/// 段内一行站点定义（seg_site_stations 的原样镜像＋行哈希）。
class PoolStationRow {
  const PoolStationRow({
    required this.siteId,
    required this.canonId,
    required this.name,
    required this.kind,
    required this.zone,
    required this.contentType,
    required this.isAdult,
    required this.sortOrder,
    required this.homeUrl,
    required this.verifyNote,
    required this.enabledDefault,
    required this.rowHash,
    this.landStatus = '',
    this.landNote = '',
  });

  final String siteId;
  final String canonId;
  final String name;
  final String kind;
  final String zone;
  final String contentType;
  final int isAdult;
  final int sortOrder;
  final String homeUrl;
  final String verifyNote;
  final int enabledDefault;

  /// 定义字段＋代码指纹的哈希：落位差分只认它（变了才重落）。
  final String rowHash;

  /// 落位状态（PoolSiteLanding 写回）：landed / missing_body_hash /
  /// missing_class / skipped_native / conflict_bundled 等。
  final String landStatus;
  final String landNote;

  bool get isTombstone => kind == 'tombstone';

  factory PoolStationRow.fromSegment(
    Map<String, Object?> row, {
    required String rowHash,
  }) => PoolStationRow(
    siteId: _s(row['site_id']),
    canonId: _s(row['canon_id']),
    name: _s(row['name']),
    kind: _s(row['kind']),
    zone: _s(row['zone']),
    contentType: _s(row['content_type']),
    isAdult: _i(row['is_adult']),
    sortOrder: _i(row['sort_order']),
    homeUrl: _s(row['home_url']),
    verifyNote: _s(row['verify_note']),
    enabledDefault: row['enabled_default'] == null
        ? 1
        : _i(row['enabled_default']),
    rowHash: rowHash,
  );

  Map<String, Object?> toDb() => {
    'site_id': siteId,
    'canon_id': canonId,
    'name': name,
    'kind': kind,
    'zone': zone,
    'content_type': contentType,
    'is_adult': isAdult,
    'sort_order': sortOrder,
    'home_url': homeUrl,
    'verify_note': verifyNote,
    'enabled_default': enabledDefault,
    'row_hash': rowHash,
    'land_status': landStatus,
    'land_note': landNote,
  };

  factory PoolStationRow.fromDb(Map<String, Object?> row) => PoolStationRow(
    siteId: _s(row['site_id']),
    canonId: _s(row['canon_id']),
    name: _s(row['name']),
    kind: _s(row['kind']),
    zone: _s(row['zone']),
    contentType: _s(row['content_type']),
    isAdult: _i(row['is_adult']),
    sortOrder: _i(row['sort_order']),
    homeUrl: _s(row['home_url']),
    verifyNote: _s(row['verify_note']),
    enabledDefault: _i(row['enabled_default']),
    rowHash: _s(row['row_hash']),
    landStatus: _s(row['land_status']),
    landNote: _s(row['land_note']),
  );
}

/// 段内一行代码（seg_site_station_code 镜像）。
class PoolCodeRow {
  const PoolCodeRow({
    required this.siteId,
    required this.fileName,
    required this.codeText,
    required this.codeSha256,
    required this.ext,
    required this.className,
    required this.jarAssetId,
    required this.codeSize,
  });

  final String siteId;
  final String fileName;
  final String codeText;
  final String codeSha256;
  final String ext;
  final String className;

  /// 段内写法是裸 id（zakatv / youtube / one），资产表主键带
  /// jar: 前缀，匹配时两边都剥前缀（见 PoolSiteLanding）。
  final String jarAssetId;
  final int codeSize;

  factory PoolCodeRow.fromSegment(Map<String, Object?> row) => PoolCodeRow(
    siteId: _s(row['site_id']),
    fileName: _s(row['file_name']),
    codeText: _s(row['code_text']),
    codeSha256: _s(row['code_sha256']),
    ext: _s(row['ext']),
    className: _s(row['class_name']),
    jarAssetId: _s(row['jar_asset_id']),
    codeSize: _i(row['code_size']),
  );

  Map<String, Object?> toDb() => {
    'site_id': siteId,
    'file_name': fileName,
    'code_text': codeText,
    'code_sha256': codeSha256,
    'ext': ext,
    'class_name': className,
    'jar_asset_id': jarAssetId,
    'code_size': codeSize,
  };

  factory PoolCodeRow.fromDb(Map<String, Object?> row) => PoolCodeRow(
    siteId: _s(row['site_id']),
    fileName: _s(row['file_name']),
    codeText: _s(row['code_text']),
    codeSha256: _s(row['code_sha256']),
    ext: _s(row['ext']),
    className: _s(row['class_name']),
    jarAssetId: _s(row['jar_asset_id']),
    codeSize: _i(row['code_size']),
  );
}

/// 段内一行资产登记（seg_site_station_assets 镜像）：jar 本体
/// 的同一性指纹只认这里的 md5/sha256（方案 v2 §1.3 硬规矩）。
class PoolAssetRow {
  const PoolAssetRow({
    required this.assetId,
    required this.kind,
    required this.fileName,
    required this.md5,
    required this.sha256,
    required this.sizeBytes,
    required this.fsRef,
  });

  /// 段内主键形态 jar:zakatv；归一键剥 jar: 前缀。
  final String assetId;
  final String kind;
  final String fileName;
  final String md5;
  final String sha256;
  final int sizeBytes;

  /// 只留痕、永不作同一性依据（v2 §1.3：不认路径）。
  final String fsRef;

  String get bareId =>
      assetId.startsWith('jar:') ? assetId.substring(4) : assetId;

  factory PoolAssetRow.fromSegment(Map<String, Object?> row) => PoolAssetRow(
    assetId: _s(row['asset_id']),
    kind: _s(row['kind']),
    fileName: _s(row['file_name']),
    md5: _s(row['md5']),
    sha256: _s(row['sha256']),
    sizeBytes: _i(row['size_bytes']),
    fsRef: _s(row['fs_ref']),
  );

  Map<String, Object?> toDb() => {
    'asset_id': assetId,
    'kind': kind,
    'file_name': fileName,
    'md5': md5,
    'sha256': sha256,
    'size_bytes': sizeBytes,
    'fs_ref': fsRef,
  };

  factory PoolAssetRow.fromDb(Map<String, Object?> row) => PoolAssetRow(
    assetId: _s(row['asset_id']),
    kind: _s(row['kind']),
    fileName: _s(row['file_name']),
    md5: _s(row['md5']),
    sha256: _s(row['sha256']),
    sizeBytes: _i(row['size_bytes']),
    fsRef: _s(row['fs_ref']),
  );
}

/// 一次吸收进来的整段快照（清单＋三表）。
class PoolSegmentSnapshot {
  const PoolSegmentSnapshot({
    required this.stamp,
    required this.libraryVersion,
    required this.coreVersion,
    required this.rowCount,
    required this.stations,
    required this.codes,
    required this.assets,
    this.extraTables = const {},
  });

  /// 段清单的 payload_sha256：段戳（§6.3 增量同步的比对键）。
  final String stamp;
  final String libraryVersion;
  final String coreVersion;
  final int rowCount;
  final List<PoolStationRow> stations;
  final List<PoolCodeRow> codes;
  final List<PoolAssetRow> assets;

  /// 段内其余 seg_site_* 表（表名 → 行数，-1 = 计数没取到）：
  /// 适配器扩展表（adapter_id/最低版本/参数 schema，站行只带
  /// adapter_id＋参数）随段自带就走这里——本批不消费它落位，
  /// 但必须如实计数上报，不许当未知段报错或静默吞掉
  /// （2026-11-29 裁决 3）。
  final Map<String, int> extraTables;
}

/// 已落位账本一行：跨段吸收保留，墓碑/冲突/重落位都查它认
/// 「这行是不是池落的」。重登记所需材料全在这里，段里缺行
/// （旧段文件）时靠它把登记重建出来。
class PoolLandedRow {
  const PoolLandedRow({
    required this.siteId,
    required this.localId,
    required this.kind,
    required this.rowHash,
    required this.name,
    required this.zone,
    required this.isAdult,
    this.fileName = '',
    this.className = '',
    this.jarAssetId = '',
    this.ext = '',
    this.extra = '',
  });

  final String siteId;

  /// 本机登记 id（py/legado/直播 = canon，jar = 段 site_id）。
  final String localId;
  final String kind;
  final String rowHash;
  final String name;
  final String zone;
  final int isAdult;

  /// py/js/legado 在 imported_spiders 的文件名、直播在
  /// m3u_subscriptions 的文件名；jar 无文件（本体是包内资产）。
  final String fileName;
  final String className;
  final String jarAssetId;
  final String ext;

  /// kind 私有补充（JSON）：legado 的 sourceType 等。
  final String extra;

  Map<String, Object?> toDb() => {
    'site_id': siteId,
    'local_id': localId,
    'kind': kind,
    'row_hash': rowHash,
    'name': name,
    'zone': zone,
    'is_adult': isAdult,
    'file_name': fileName,
    'class_name': className,
    'jar_asset_id': jarAssetId,
    'ext': ext,
    'extra': extra,
  };

  factory PoolLandedRow.fromDb(Map<String, Object?> row) => PoolLandedRow(
    siteId: _s(row['site_id']),
    localId: _s(row['local_id']),
    kind: _s(row['kind']),
    rowHash: _s(row['row_hash']),
    name: _s(row['name']),
    zone: _s(row['zone']),
    isAdult: _i(row['is_adult']),
    fileName: _s(row['file_name']),
    className: _s(row['class_name']),
    jarAssetId: _s(row['jar_asset_id']),
    ext: _s(row['ext']),
    extra: _s(row['extra']),
  );
}

/// 行哈希：定义字段＋代码指纹（code_sha256 优先，缺了现算
/// code_text）。墓碑行没有代码行，就只算定义字段本身。
String poolRowHash(
  Map<String, Object?> station,
  Map<String, Object?>? code,
) {
  final parts = <String>[
    _s(station['site_id']),
    _s(station['canon_id']),
    _s(station['name']),
    _s(station['kind']),
    _s(station['zone']),
    _s(station['content_type']),
    '${_i(station['is_adult'])}',
    '${_i(station['sort_order'])}',
    _s(station['home_url']),
    _s(station['verify_note']),
    '${station['enabled_default'] == null ? 1 : _i(station['enabled_default'])}',
  ];
  if (code != null) {
    final declared = _s(code['code_sha256']);
    parts.add(
      declared.isNotEmpty
          ? declared
          : sha256.convert(utf8.encode(_s(code['code_text']))).toString(),
    );
    parts.add(_s(code['ext']));
    parts.add(_s(code['class_name']));
    parts.add(_s(code['jar_asset_id']));
    parts.add(_s(code['file_name']));
  }
  return sha256.convert(utf8.encode(parts.join(''))).toString();
}

/// 池镜像后端接口（生产 sqflite / 测试内存）。
abstract class PoolStoreBackend {
  /// 整段替换镜像（段是全量快照）＋记段戳等 meta。
  Future<void> replaceSegment(PoolSegmentSnapshot snapshot);

  /// 最近一次吸收的段快照；从没吸收过返回 null。
  Future<PoolSegmentSnapshot?> readSegment();

  Future<List<PoolLandedRow>> readLanded();
  Future<void> upsertLanded(PoolLandedRow row);
  Future<void> removeLanded(String siteId);
  Future<void> setStationStatus(String siteId, String status, String note);
  Future<String?> meta(String key);
  Future<void> setMeta(String key, String value);
  Future<void> close();
}

/// 池镜像门面：吸收入口＋后端工厂。
class PoolSiteStore {
  PoolSiteStore._();

  static const metaSegmentStamp = 'segment_stamp';
  static const metaSegmentLibraryVersion = 'segment_library_version';
  static const metaSegmentCoreVersion = 'segment_core_version';
  static const metaSegmentExtraTables = 'segment_extra_tables';
  static const metaLandedStamp = 'landed_stamp';
  static const metaLandedLibraryVersion = 'landed_library_version';
  static const metaLandedCoreVersion = 'landed_core_version';
  static const metaLastReport = 'last_report';

  /// 测试注入口：给了就用它当后端（内存实现），生产恒 null。
  static PoolStoreBackend? debugBackendOverride;

  /// 测试注入口：池库目录（生产走应用文档目录）。
  static Directory? debugDirectoryOverride;

  static Future<PoolStoreBackend> openBackend() async {
    final override = debugBackendOverride;
    if (override != null) return override;
    final dir =
        debugDirectoryOverride ?? await getApplicationDocumentsDirectory();
    return SqflitePoolStoreBackend.open(
      File(p.join(dir.path, 'pool_site_library.db')),
    );
  }

  /// 从导入执行器吸收站点段：读 seg_site 四表 → 整段替换镜像。
  /// 没有站点段（老包/非整份文件）返回 null、什么都不动；
  /// 吸收本身的成败由调用方隔离（不许拦女优库导入）。
  static Future<PoolSegmentSnapshot?> absorbSegmentFrom(
    PoolSegmentQuery query, {
    PoolStoreBackend? backend,
  }) async {
    List<Map<String, Object?>> stationRows;
    try {
      stationRows = await query('SELECT * FROM seg_site_stations');
    } catch (_) {
      return null;
    }
    if (stationRows.isEmpty) return null;
    Future<List<Map<String, Object?>>> optional(String sql) async {
      try {
        return await query(sql);
      } catch (_) {
        return const [];
      }
    }

    final manifestRows = await optional('SELECT * FROM seg_site_manifest');
    final codeRows = await optional('SELECT * FROM seg_site_station_code');
    final assetRows = await optional(
      'SELECT * FROM seg_site_station_assets',
    );
    // 段内其余 seg_site_* 表逐表计数（含适配器扩展表）：本批
    // 不消费、不落位，但如实带回上报（裁决 3）。探测失败整段
    // 跳过、不影响四表吸收。
    final extraTables = <String, int>{};
    try {
      final tableRows = await query(
        "SELECT name FROM sqlite_master WHERE type='table' "
        "AND name LIKE 'seg_site%'",
      );
      const knownTables = {
        'seg_site_manifest',
        'seg_site_stations',
        'seg_site_station_code',
        'seg_site_station_assets',
      };
      for (final row in tableRows) {
        final name = _s(row['name']);
        if (name.isEmpty || knownTables.contains(name)) continue;
        var count = -1;
        try {
          final countRows = await query(
            'SELECT COUNT(*) AS c FROM "$name"',
          );
          if (countRows.isNotEmpty) {
            count = _i(countRows.first['c']);
          }
        } catch (_) {
          // 计数没取到记 -1，表名本身不许丢。
        }
        extraTables[name] = count;
      }
    } catch (_) {
      // 枚举没成不拦吸收，见上。
    }
    final manifest = manifestRows.isEmpty ? const {} : manifestRows.first;
    final codes = [for (final row in codeRows) PoolCodeRow.fromSegment(row)];
    final rawCodeBySite = {
      for (final row in codeRows) _s(row['site_id']): row,
    };
    final snapshot = PoolSegmentSnapshot(
      stamp: _s(manifest['payload_sha256']),
      libraryVersion: _s(manifest['library_version']),
      coreVersion: _s(manifest['core_version']),
      rowCount: _i(manifest['row_count']),
      stations: [
        for (final row in stationRows)
          PoolStationRow.fromSegment(
            row,
            rowHash: poolRowHash(row, rawCodeBySite[_s(row['site_id'])]),
          ),
      ],
      codes: codes,
      assets: [for (final row in assetRows) PoolAssetRow.fromSegment(row)],
      extraTables: extraTables,
    );
    final store = backend ?? await openBackend();
    try {
      await store.replaceSegment(snapshot);
    } finally {
      if (backend == null) await store.close();
    }
    return snapshot;
  }
}

/// sqflite 生产后端。瞬时打开者纪律：singleInstance:false、
/// 用完即关（与女优库主连接互不干扰，防 database_closed）。
class SqflitePoolStoreBackend implements PoolStoreBackend {
  SqflitePoolStoreBackend._(this._db);

  final Database _db;

  static Future<SqflitePoolStoreBackend> open(File file) async {
    final db = await openDatabase(
      file.path,
      version: 1,
      singleInstance: false,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE pool_stations(
            site_id TEXT PRIMARY KEY, canon_id TEXT, name TEXT,
            kind TEXT, zone TEXT, content_type TEXT,
            is_adult INTEGER, sort_order INTEGER, home_url TEXT,
            verify_note TEXT, enabled_default INTEGER,
            row_hash TEXT, land_status TEXT, land_note TEXT)
        ''');
        await db.execute('''
          CREATE TABLE pool_code(
            site_id TEXT PRIMARY KEY, file_name TEXT, code_text TEXT,
            code_sha256 TEXT, ext TEXT, class_name TEXT,
            jar_asset_id TEXT, code_size INTEGER)
        ''');
        await db.execute('''
          CREATE TABLE pool_assets(
            asset_id TEXT PRIMARY KEY, kind TEXT, file_name TEXT,
            md5 TEXT, sha256 TEXT, size_bytes INTEGER, fs_ref TEXT)
        ''');
        await db.execute('''
          CREATE TABLE pool_landed(
            site_id TEXT PRIMARY KEY, local_id TEXT, kind TEXT,
            row_hash TEXT, name TEXT, zone TEXT, is_adult INTEGER,
            file_name TEXT, class_name TEXT, jar_asset_id TEXT,
            ext TEXT, extra TEXT)
        ''');
        await db.execute(
          'CREATE TABLE pool_meta(key TEXT PRIMARY KEY, value TEXT)',
        );
      },
    );
    return SqflitePoolStoreBackend._(db);
  }

  @override
  Future<void> replaceSegment(PoolSegmentSnapshot snapshot) async {
    await _db.transaction((txn) async {
      await txn.delete('pool_stations');
      await txn.delete('pool_code');
      await txn.delete('pool_assets');
      for (final station in snapshot.stations) {
        await txn.insert('pool_stations', station.toDb());
      }
      for (final code in snapshot.codes) {
        await txn.insert('pool_code', code.toDb());
      }
      for (final asset in snapshot.assets) {
        await txn.insert('pool_assets', asset.toDb());
      }
      await _setMetaTxn(txn, PoolSiteStore.metaSegmentStamp, snapshot.stamp);
      await _setMetaTxn(
        txn,
        PoolSiteStore.metaSegmentLibraryVersion,
        snapshot.libraryVersion,
      );
      await _setMetaTxn(
        txn,
        PoolSiteStore.metaSegmentCoreVersion,
        snapshot.coreVersion,
      );
      await _setMetaTxn(
        txn,
        PoolSiteStore.metaSegmentExtraTables,
        jsonEncode(snapshot.extraTables),
      );
    });
  }

  Future<void> _setMetaTxn(Transaction txn, String key, String value) async {
    await txn.insert('pool_meta', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<PoolSegmentSnapshot?> readSegment() async {
    final stamp = await meta(PoolSiteStore.metaSegmentStamp);
    if (stamp == null) return null;
    final stationRows = await _db.query('pool_stations');
    if (stationRows.isEmpty) return null;
    final codeRows = await _db.query('pool_code');
    final assetRows = await _db.query('pool_assets');
    var extraTables = <String, int>{};
    final extraRaw = await meta(PoolSiteStore.metaSegmentExtraTables);
    if (extraRaw != null && extraRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(extraRaw);
        if (decoded is Map) {
          extraTables = {
            for (final entry in decoded.entries)
              '${entry.key}': (entry.value as num?)?.toInt() ?? -1,
          };
        }
      } catch (_) {
        // 计数账读不回不拦落位。
      }
    }
    return PoolSegmentSnapshot(
      stamp: stamp,
      libraryVersion:
          await meta(PoolSiteStore.metaSegmentLibraryVersion) ?? '',
      coreVersion: await meta(PoolSiteStore.metaSegmentCoreVersion) ?? '',
      rowCount: 0,
      stations: [for (final row in stationRows) PoolStationRow.fromDb(row)],
      codes: [for (final row in codeRows) PoolCodeRow.fromDb(row)],
      assets: [for (final row in assetRows) PoolAssetRow.fromDb(row)],
      extraTables: extraTables,
    );
  }

  @override
  Future<List<PoolLandedRow>> readLanded() async {
    final rows = await _db.query('pool_landed');
    return [for (final row in rows) PoolLandedRow.fromDb(row)];
  }

  @override
  Future<void> upsertLanded(PoolLandedRow row) async {
    await _db.insert(
      'pool_landed',
      row.toDb(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> removeLanded(String siteId) async {
    await _db.delete('pool_landed', where: 'site_id = ?', whereArgs: [siteId]);
  }

  @override
  Future<void> setStationStatus(
    String siteId,
    String status,
    String note,
  ) async {
    await _db.update(
      'pool_stations',
      {'land_status': status, 'land_note': note},
      where: 'site_id = ?',
      whereArgs: [siteId],
    );
  }

  @override
  Future<String?> meta(String key) async {
    final rows = await _db.query(
      'pool_meta',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  @override
  Future<void> setMeta(String key, String value) async {
    await _db.insert('pool_meta', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<void> close() async {
    try {
      await _db.close();
    } catch (_) {}
  }
}

/// 内存后端（测试用；落位链、差分、墓碑逻辑全真跑，只换存储）。
class MemoryPoolStoreBackend implements PoolStoreBackend {
  PoolSegmentSnapshot? _segment;
  final _landed = <String, PoolLandedRow>{};
  final _meta = <String, String>{};
  final _statuses = <String, (String, String)>{};

  /// 测试观察口：落位状态写回记录。
  Map<String, (String, String)> get statuses => Map.unmodifiable(_statuses);

  @override
  Future<void> replaceSegment(PoolSegmentSnapshot snapshot) async {
    _segment = snapshot;
    _statuses.clear();
    await setMeta(PoolSiteStore.metaSegmentStamp, snapshot.stamp);
    await setMeta(
      PoolSiteStore.metaSegmentLibraryVersion,
      snapshot.libraryVersion,
    );
    await setMeta(PoolSiteStore.metaSegmentCoreVersion, snapshot.coreVersion);
  }

  @override
  Future<PoolSegmentSnapshot?> readSegment() async => _segment;

  @override
  Future<List<PoolLandedRow>> readLanded() async =>
      List.of(_landed.values);

  @override
  Future<void> upsertLanded(PoolLandedRow row) async {
    _landed[row.siteId] = row;
  }

  @override
  Future<void> removeLanded(String siteId) async {
    _landed.remove(siteId);
  }

  @override
  Future<void> setStationStatus(
    String siteId,
    String status,
    String note,
  ) async {
    _statuses[siteId] = (status, note);
  }

  @override
  Future<String?> meta(String key) async => _meta[key];

  @override
  Future<void> setMeta(String key, String value) async {
    _meta[key] = value;
  }

  @override
  Future<void> close() async {}
}
