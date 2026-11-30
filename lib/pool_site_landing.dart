import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'builtin_py_sites.dart';
import 'content_legado.dart';
import 'content_models.dart';
import 'content_registry.dart';
import 'import_file_store.dart';
import 'imported_site_record.dart';
import 'jar_bridge.dart';
import 'jar_import.dart';
import 'live_sources.dart';
import 'm3u_subscriptions.dart';
import 'models.dart';
import 'novel_source_store.dart';
import 'pool_site_store.dart';
import 'whos_live_bridge.dart';
import 'whos_local_library.dart';
import 'zakatv_builtin.dart';

/// 共池出池落位（站点共享·火蚁侧 H6，2026-11-29）。
///
/// 读 [PoolSiteStore] 的段镜像，把站点行落位进本机现行登记
/// 体系（全是复用现成通路，不新造平行体系）：
/// - pyImport/jsImport：code_text 落 imported_spiders 文件，
///   按用户导入蜘蛛同一套登记（SourceSite.importedSites +
///   importedPyFiles/importedJsFiles）；
/// - legadoImport：JSON 落文件，JsonContentSource 经
///   ContentRegistry 的池来源口进阅读区（与用户导入书源同一
///   引擎、同一文件读法）；
/// - liveM3u：清单落 m3u_subscriptions 文件组，LiveSource
///   (protocol=list, file:// 端点）进 LiveSource.importedValues，
///   与用户导入 m3u 同一路解析；
/// - jarImport：**同一性只认 md5/sha256**（方案 v2 §1.3 硬规
///   矩）——段内资产行的指纹与本机 jar 本体指纹一致、且类存
///   在，才经 JarBridge 登记；指纹不一致（哪怕类名同名）一律
///   标「缺本体不可用」，绝不按路径/类名绑到另一份 jar 上
///   （双边 zakatv 同名不同份正是此坑）。本批段内不附带 jar
///   本体，embedded 交付到位后另行接通；
/// - nativeGate / livePlatform：本批不落位（等适配器注册表），
///   跳过并计数留痕；xbpqImport 暂不支持，同样跳过留痕。
///
/// 冲突与增量按方案 §六：行哈希变了才重落；段里缺行不算删除
/// （只认墓碑行 kind='tombstone'，且墓碑只删池镜像，不动本机
/// 自有/内置登记）；包内站优先、自有行不被池覆盖；段版本回退
/// 时整段不落位（§6.4 规则 3 的接收侧落地）。

/// 本机一份 jar 的实测指纹＋类清单（落位核验用）。
class PoolJarInfo {
  const PoolJarInfo({
    required this.md5,
    required this.sha256,
    required this.classNames,
  });

  final String md5;
  final String sha256;
  final Set<String> classNames;
}

/// jar 本体检查注入口（测试可换假实现）。
typedef PoolJarInspector = Future<PoolJarInfo?> Function(String jarAssetId);

/// jar 本体路径解析注入口：把包内 jar 资产交给 JarBridge
/// 装载并返回其内部路径（测试可换假实现）。
typedef PoolJarPathResolver =
    Future<String?> Function(String jarAssetId, PoolJarInfo info);

/// 本地女优库存在性探针注入口（F-6 whos_lib 依赖判定）：
/// 真＝本机有可用的本地女优库，频道可由本地库组装。
typedef PoolActressLibraryProbe = Future<bool> Function();

/// 一次落位同步的计数账（验收与报告都看它，三段计数对平）。
class PoolLandingReport {
  int segmentStations = 0;
  int segmentCodeRows = 0;
  int segmentAssets = 0;
  int landedPy = 0;
  int landedJs = 0;
  int landedLegado = 0;
  int landedLive = 0;
  int landedPlatform = 0;
  int landedJar = 0;
  int unavailableDependency = 0;
  int updated = 0;
  int kept = 0;
  int jarUnavailableHash = 0;
  int jarUnavailableClass = 0;
  int jarLoadFailed = 0;
  int jarPlatformUnavailable = 0;
  int skippedNative = 0;
  int skippedPlatform = 0;
  int skippedUnsupported = 0;
  int conflictsBundled = 0;
  int conflictsOwn = 0;
  int tombstoned = 0;
  int keptMissing = 0;
  int invalid = 0;
  int missingCode = 0;
  /// 来段留痕经（生成时间、段戳）联合判定较已落位更旧
  /// （§七 F-8）：只留痕、不拦落位（落位不设门）。
  bool versionGuarded = false;
  bool noSegment = false;

  /// 段内其余 seg_site_* 表的计数（表名 → 行数）：适配器扩展
  /// 表随段自带时在这里如实上报（裁决 3），本批不消费。
  Map<String, int> extraSegmentTables = const {};

  /// 适配器扩展表（表名含 adapter 的那些）的总行数。
  int get adapterTableRows => extraSegmentTables.entries
      .where((entry) => entry.key.contains('adapter'))
      .fold(0, (sum, entry) => sum + (entry.value < 0 ? 0 : entry.value));

  final List<String> notes = [];

  int get landedTotal =>
      landedPy +
      landedJs +
      landedLegado +
      landedLive +
      landedPlatform +
      landedJar;

  void note(String text) {
    if (notes.length < 60) notes.add(text);
  }

  String get summary =>
      '站点段 $segmentStations 行（代码 $segmentCodeRows、资产 $segmentAssets）：'
      '落位 $landedTotal（py $landedPy、js $landedJs、legado $landedLegado、'
      '直播 $landedLive、平台 $landedPlatform、jar $landedJar），更新 $updated、未变 $kept、'
      '缺行保留 $keptMissing；jar 缺本体（指纹）$jarUnavailableHash、'
      '缺类 $jarUnavailableClass；依赖本地库不可用 $unavailableDependency；原生跳过 $skippedNative、'
      '平台直播跳过 $skippedPlatform；冲突 内置 $conflictsBundled、'
      '自有 $conflictsOwn；墓碑 $tombstoned'
      '${extraSegmentTables.isEmpty ? '' : '；段内附带表 $extraSegmentTables（适配器表共 $adapterTableRows 行，本批只计数不落位）'}';
}

class PoolSiteLanding {
  PoolSiteLanding._();

  /// 池落站的登记描述前缀：来源标记（§6.5 的火蚁等价呈现，
  /// 管理页与冲突判定都认它区分池行/自有行）。
  static const descriptionPrefix = '共享池 · ';

  static Future<PoolLandingReport>? _inFlight;

  /// 落位同步总入口：导入成功后与每次启动各调一次，幂等。
  /// 并发调用共用同一次运行。
  static Future<PoolLandingReport> synchronize({
    PoolStoreBackend? backend,
    PoolJarInspector? jarInspector,
    PoolJarPathResolver? jarPathResolver,
    bool? jarSupportedOverride,
    PoolActressLibraryProbe? actressLibraryProbe,
  }) {
    final running = _inFlight;
    if (running != null) return running;
    final future = _run(
      backend: backend,
      jarInspector: jarInspector,
      jarPathResolver: jarPathResolver,
      jarSupportedOverride: jarSupportedOverride,
      actressLibraryProbe: actressLibraryProbe,
    );
    _inFlight = future;
    future.whenComplete(() {
      if (identical(_inFlight, future)) _inFlight = null;
    }).ignore();
    return future;
  }

  /// 本机包内 jar 的实测指纹＋类清单（同一性核验口，管理页
  /// 日后展示「缺本体」原因也走它）：只认 md5/sha256，路径与
  /// fs_ref 永不作依据（v2 §1.3）。
  static Future<PoolJarInfo?> inspectBundledJar(String jarAssetId) =>
      _defaultJarInspector(jarAssetId);

  static Future<PoolLandingReport> _run({
    PoolStoreBackend? backend,
    PoolJarInspector? jarInspector,
    PoolJarPathResolver? jarPathResolver,
    bool? jarSupportedOverride,
    PoolActressLibraryProbe? actressLibraryProbe,
  }) async {
    final report = PoolLandingReport();
    final store = backend ?? await PoolSiteStore.openBackend();
    try {
      final snapshot = await store.readSegment();
      if (snapshot == null || snapshot.stations.isEmpty) {
        report.noSegment = true;
        return report;
      }
      report.segmentStations = snapshot.stations.length;
      report.segmentCodeRows = snapshot.codes.length;
      report.segmentAssets = snapshot.assets.length;
      report.extraSegmentTables = snapshot.extraTables;
      if (snapshot.extraTables.isNotEmpty) {
        report.note(
          '段内附带表计数 ${snapshot.extraTables}：含适配器扩展表时'
          '本批只计数上报、不落位（等适配器注册表）',
        );
      }
      final run = _LandingRun(
        store: store,
        report: report,
        snapshot: snapshot,
        jarInspector: jarInspector ?? _defaultJarInspector,
        jarPathResolver: jarPathResolver ?? _defaultJarPathResolver,
        jarSupported: jarSupportedOverride ?? JarBridge.supported,
        actressLibraryProbe:
            actressLibraryProbe ?? _defaultActressLibraryProbe,
      );
      await run.execute();
      return report;
    } finally {
      if (backend == null) await store.close();
    }
  }

  /// 本地女优库探针默认实现：who's 本地库能装载即算有库
  /// （装载结果按进程缓存，重复探不重读）。
  static Future<bool> _defaultActressLibraryProbe() =>
      WhosLocalLibrary.shared.ensureLoaded();

  // -------------------------------------------------------------------
  // jar 本体核验（默认实现）：只认指纹，fs_ref/路径永不作依据。
  // -------------------------------------------------------------------

  static const _jarAssetPaths = {
    'zakatv': zakatvJarAsset,
    'youtube': youtubeJarAsset,
    'one': oneJarAsset,
    'missav30': missav30JarAsset,
  };

  static const _jarConfigIds = {
    'zakatv': zakatvJarId,
    'youtube': 'youtube',
    'one': oneJarId,
    'missav30': missav30JarId,
  };

  static final _jarInfoCache = <String, PoolJarInfo?>{};

  static Future<PoolJarInfo?> _defaultJarInspector(String jarAssetId) async {
    if (_jarInfoCache.containsKey(jarAssetId)) {
      return _jarInfoCache[jarAssetId];
    }
    PoolJarInfo? info;
    final assetPath = _jarAssetPaths[jarAssetId];
    if (assetPath != null) {
      try {
        final data = await rootBundle.load(assetPath);
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final classes = <String>{};
        for (final file in ZipDecoder().decodeBytes(bytes).files) {
          final name = file.name;
          if (name.endsWith('.class')) {
            classes.add(
              name.substring(0, name.length - 6).replaceAll('/', '.'),
            );
          } else if (RegExp(r'^classes\d*\.dex$').hasMatch(name)) {
            // 安卓 jar 的本体是 dex、没有 .class 条目：类存在性
            // 按 dex 的 class_defs 定义表取（只收真定义、不收
            // 仅被引用的类型）。
            classes.addAll(_dexDefinedClasses(Uint8List.fromList(file.content)));
          }
        }
        info = PoolJarInfo(
          md5: md5.convert(bytes).toString(),
          sha256: sha256.convert(bytes).toString(),
          classNames: classes,
        );
      } catch (_) {
        info = null;
      }
    }
    _jarInfoCache[jarAssetId] = info;
    return info;
  }

  /// 从一份 dex 字节里取「定义类」全名集：解析头部 string_ids /
  /// type_ids / class_defs 三表，class_defs 里登记的才是这份
  /// dex 真定义的类。表越界或魔数不对返回空集（核验侧按缺类
  /// 处理，不抛错）。
  static Set<String> _dexDefinedClasses(Uint8List bytes) {
    final result = <String>{};
    if (bytes.length < 0x70 || bytes[0] != 0x64 /* d */) return result;
    final data = ByteData.sublistView(bytes);
    int u32(int offset) => data.getUint32(offset, Endian.little);
    final stringCount = u32(0x38);
    final stringOff = u32(0x3C);
    final typeOff = u32(0x44);
    final classDefCount = u32(0x60);
    final classDefOff = u32(0x64);
    String? stringAt(int index) {
      if (index < 0 || index >= stringCount) return null;
      final entryOff = stringOff + index * 4;
      if (entryOff + 4 > bytes.length) return null;
      var p = u32(entryOff);
      // string_data_item：uleb128 长度前缀后是 MUTF-8 字节、0 结尾。
      while (p < bytes.length && (bytes[p] & 0x80) != 0) {
        p++;
      }
      p++;
      final start = p;
      while (p < bytes.length && bytes[p] != 0) {
        p++;
      }
      if (p <= start) return null;
      return utf8.decode(bytes.sublist(start, p), allowMalformed: true);
    }

    for (var i = 0; i < classDefCount; i++) {
      final defOff = classDefOff + i * 32;
      if (defOff + 4 > bytes.length) break;
      final typeIndex = u32(defOff);
      final typeEntryOff = typeOff + typeIndex * 4;
      if (typeEntryOff + 4 > bytes.length) continue;
      final descriptor = stringAt(u32(typeEntryOff));
      if (descriptor != null &&
          descriptor.length > 2 &&
          descriptor.startsWith('L') &&
          descriptor.endsWith(';')) {
        result.add(
          descriptor.substring(1, descriptor.length - 1).replaceAll('/', '.'),
        );
      }
    }
    return result;
  }

  static Future<String?> _defaultJarPathResolver(
    String jarAssetId,
    PoolJarInfo info,
  ) async {
    final assetPath = _jarAssetPaths[jarAssetId];
    if (assetPath == null) return null;
    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final dir = await Directory.systemTemp.createTemp('moyi_pool_jar_');
    final file = File(p.join(dir.path, p.basename(assetPath)));
    await file.writeAsBytes(bytes, flush: true);
    return JarBridge.ensureJarPath(
      configId: _jarConfigIds[jarAssetId] ?? jarAssetId,
      url: file.path,
      md5: info.md5,
    );
  }
}

/// 一次落位运行的内部状态（计数、冲突集、待重建的池内容源）。
class _LandingRun {
  _LandingRun({
    required this.store,
    required this.report,
    required this.snapshot,
    required this.jarInspector,
    required this.jarPathResolver,
    required this.jarSupported,
    required this.actressLibraryProbe,
  });

  final PoolStoreBackend store;
  final PoolLandingReport report;
  final PoolSegmentSnapshot snapshot;
  final PoolJarInspector jarInspector;
  final PoolJarPathResolver jarPathResolver;
  final bool jarSupported;
  final PoolActressLibraryProbe actressLibraryProbe;

  final _poolContentSources = <ContentSource>[];
  late final Map<String, PoolCodeRow> _codeBySite;
  late final Map<String, PoolAssetRow> _assetByBareId;
  late final Map<String, PoolLandedRow> _landedBySite;
  late final Set<String> _bundledIds;
  late final Set<String> _bundledJarClasses;
  late final Set<String> _occupiedIds;
  late final Set<String> _occupiedLiveIds;

  /// 本地登记 id 占位表（localId → 行 id）：身份认行 id
  /// （裁决 2）——同一 canon 多形态多行并存时，各行靠它分开
  /// 占位，不许当重复互相覆盖。
  late final Map<String, String> _claimedLocalIds;

  Future<void> execute() async {
    _codeBySite = {for (final code in snapshot.codes) code.siteId: code};
    _assetByBareId = {
      for (final asset in snapshot.assets) asset.bareId: asset,
    };
    final landedRows = await store.readLanded();
    _landedBySite = {for (final row in landedRows) row.siteId: row};
    _claimedLocalIds = {
      for (final row in landedRows) row.localId: row.siteId,
    };
    _bundledIds = _collectBundledIds();
    _bundledJarClasses = _collectBundledJarClasses();
    final poolLocalIds = {for (final row in landedRows) row.localId};
    _occupiedIds = await _collectOccupiedIds(poolLocalIds);
    _occupiedLiveIds = _collectOccupiedLiveIds(poolLocalIds);

    // 段戳双留痕、落位不设门（§七 F-8）：library_version 是
    // 来源级留痕、不是全池单一版本；池文件新旧胜负在写回侧
    // 按（生成时间、段戳）联合判定，落位侧照旧不设门——这里
    // 只做联合判定留痕：来段的生成时间与段版本都不新于已
    // 落位留痕且段戳不同，记一笔「来段较旧」供对账，落位
    // 仍按行哈希增量照常进行，不许整段拦下。生成时间留痕
    // 现行段格式以清单 core_version（日期串）充当，冻结的
    // 来源清单字段定死后换真字段。
    final landedVersion =
        await store.meta(PoolSiteStore.metaLandedLibraryVersion) ?? '';
    final landedStamp = await store.meta(PoolSiteStore.metaLandedStamp) ?? '';
    final landedGen =
        await store.meta(PoolSiteStore.metaLandedCoreVersion) ?? '';
    if (snapshot.stamp.isNotEmpty &&
        snapshot.stamp != landedStamp &&
        landedVersion.isNotEmpty &&
        snapshot.libraryVersion.compareTo(landedVersion) < 0 &&
        landedGen.isNotEmpty &&
        snapshot.coreVersion.compareTo(landedGen) <= 0) {
      report.versionGuarded = true;
      report.note(
        '来段留痕较旧（生成时间 ${snapshot.coreVersion}／版本 '
        '${snapshot.libraryVersion}，已落位 $landedGen／$landedVersion）：'
        '按 F-8 只留痕，落位照常',
      );
    }

    final stations = List.of(snapshot.stations)
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    final seen = <String>{};
    for (final station in stations) {
      seen.add(station.siteId);
      await _processStation(station);
    }
    // 段里缺行的已落位站：不按删除处理（§6.4 规则 4），登记
    // 靠账本材料重建、原样保留。
    for (final landed in landedRows) {
      if (seen.contains(landed.siteId)) continue;
      await _reregister(landed, code: null);
      report.keptMissing++;
      report.note('${landed.siteId}：段内缺行，已落位登记保留（不按删除处理）');
    }
    ContentRegistry.setPoolSources(_poolContentSources);
    await store.setMeta(PoolSiteStore.metaLandedStamp, snapshot.stamp);
    await store.setMeta(
      PoolSiteStore.metaLandedLibraryVersion,
      snapshot.libraryVersion,
    );
    await store.setMeta(
      PoolSiteStore.metaLandedCoreVersion,
      snapshot.coreVersion,
    );
    await store.setMeta(PoolSiteStore.metaLastReport, report.summary);
  }

  // -------------------------------------------------------------------
  // 冲突集
  // -------------------------------------------------------------------

  Set<String> _collectBundledIds() => {
    for (final site in SourceSite.values) site.id,
    for (final entry in BuiltinPySites.entries) entry.siteId,
    for (final site in zakatvBuiltinSites)
      JarSiteSpec.siteIdFor(zakatvJarId, site.key),
    for (final site in oneBuiltinSites)
      JarSiteSpec.siteIdFor(oneJarId, site.key),
    for (final source in ContentRegistry.novelJsonBuiltins) source.id,
    for (final source in ContentRegistry.allSources) source.id,
    for (final source in LiveSource.values) source.id,
  };

  Set<String> _collectBundledJarClasses() => {
    for (final site in zakatvBuiltinSites) site.className,
    for (final site in oneBuiltinSites) site.className,
    youtubeSpiderClass,
  };

  /// 本机已占用的登记 id（自有/配置/运行时注册，非池行）：
  /// prefs 里的用户导入记录＋当前登记表里非池描述的条目＋
  /// JarBridge 已注册的独立 jar 站（含用户直导 jar）。
  Future<Set<String>> _collectOccupiedIds(Set<String> poolLocalIds) async {
    final ids = <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawImported = prefs.getString('importedSites');
      if (rawImported != null && rawImported.isNotEmpty) {
        final decoded = jsonDecode(rawImported);
        if (decoded is List) {
          for (final row in decoded) {
            if (row is Map) {
              final record = ImportedSiteRecord.fromJson(
                Map<String, dynamic>.from(row),
              );
              if (record.id.isNotEmpty) ids.add(record.id);
            }
          }
        }
      }
      final rawNovel = prefs.getString(NovelSourceStore.prefsKey);
      if (rawNovel != null && rawNovel.isNotEmpty) {
        final decoded = jsonDecode(rawNovel);
        if (decoded is List) {
          for (final row in decoded) {
            if (row is Map) {
              final record = NovelImportRecord.fromJson(
                Map<String, dynamic>.from(row),
              );
              if (record != null) ids.add(record.id);
            }
          }
        }
      }
    } catch (_) {
      // 读不到 prefs 不拦落位：运行时登记表一线仍在下面兜底。
    }
    for (final entry in SourceSite.importedSites.entries) {
      if (poolLocalIds.contains(entry.key)) continue;
      if (entry.value.description.startsWith(
        PoolSiteLanding.descriptionPrefix,
      )) {
        continue;
      }
      ids.add(entry.key);
    }
    for (final site in JarImport.builtinSites) {
      if (!poolLocalIds.contains(site.siteId)) ids.add(site.siteId);
    }
    return ids;
  }

  Set<String> _collectOccupiedLiveIds(Set<String> poolLocalIds) {
    final ids = <String>{};
    for (final source in LiveSource.importedValues) {
      if (poolLocalIds.contains(source.id)) continue;
      if (source.description.startsWith(PoolSiteLanding.descriptionPrefix)) {
        continue;
      }
      ids.add(source.id);
    }
    for (final id in LiveSource.importedSources.keys) {
      if (!poolLocalIds.contains(id)) ids.add(id);
    }
    return ids;
  }

  // -------------------------------------------------------------------
  // 逐行处理
  // -------------------------------------------------------------------

  Future<void> _processStation(PoolStationRow station) async {
    final prev = _landedBySite[station.siteId];
    if (station.isTombstone) {
      await _processTombstone(station, prev);
      return;
    }
    switch (station.kind) {
      case 'nativeGate':
        report.skippedNative++;
        final localId = _localIdFor(station);
        final note = _bundledIds.contains(localId) ||
                _occupiedIds.contains(localId)
            ? '本机已有同名原生站，按本机分区呈现（段 zone=${station.zone} 不串区）；适配器注册表未到，本批不落位'
            : '原生站待适配器注册表，本批不落位';
        await _status(station, 'skipped_native', note);
        return;
      case 'pyImport':
      case 'jsImport':
      case 'legadoImport':
      case 'liveM3u':
      case 'livePlatform':
      case 'jarImport':
        break;
      default:
        report.skippedUnsupported++;
        await _status(station, 'skipped_unsupported', 'kind=${station.kind} 暂不支持');
        return;
    }

    // 冲突判定用临时 id（已落位认账本 id、新行认基准 id）；
    // 正式占位只在落位方法里、校验通过后才认领——冲突行与
    // 无效行不占位，同 canon 的后续行不会被它们挤去后缀、
    // 也不会靠后缀绕过冲突判定。
    final localId = prev?.localId ?? _localIdFor(station);
    // 未变化：靠账本＋现文件重登记，不重写文件。
    if (prev != null && prev.rowHash == station.rowHash) {
      await _reregister(prev, code: _codeBySite[station.siteId]);
      await _status(station, 'landed', '未变化');
      report.kept++;
      return;
    }
    // 冲突判定只对非池行：池行自己更新自己不算冲突。
    if (prev == null) {
      final conflict = _conflictFor(station, localId);
      if (conflict != null) {
        if (conflict == 'bundled') {
          report.conflictsBundled++;
        } else {
          report.conflictsOwn++;
        }
        await _status(
          station,
          'conflict_$conflict',
          conflict == 'bundled' ? '本机内置已有同站，池行未采用' : '本机自有同站，池行未采用',
        );
        return;
      }
    } else if (_bundledIds.contains(localId)) {
      // 池行落位过、如今本机内置也有了同站（升级新增）：内置
      // 优先，撤池登记让位。
      await _unland(prev);
      await store.removeLanded(station.siteId);
      report.conflictsBundled++;
      await _status(station, 'conflict_bundled', '本机内置已有同站，池登记已让位');
      return;
    }

    final code = _codeBySite[station.siteId];
    final (status, note) = switch (station.kind) {
      'pyImport' => await _landSpider(station, code, isJs: false),
      'jsImport' => await _landSpider(station, code, isJs: true),
      'legadoImport' => await _landLegado(station, code),
      'liveM3u' => await _landLive(station, code),
      'livePlatform' => await _landLivePlatform(station, code),
      'jarImport' => await _landJar(station, code),
      _ => ('skipped_unsupported', ''),
    };
    await _status(station, status, note);
    if (status == 'landed') {
      if (prev != null) report.updated++;
      switch (station.kind) {
        case 'pyImport':
          report.landedPy++;
        case 'jsImport':
          report.landedJs++;
        case 'legadoImport':
          report.landedLegado++;
        case 'liveM3u':
          report.landedLive++;
        case 'livePlatform':
          report.landedPlatform++;
        case 'jarImport':
          report.landedJar++;
      }
    } else if (status == 'skipped_platform') {
      report.skippedPlatform++;
    } else if (status == 'unavailable_dependency') {
      report.unavailableDependency++;
    } else if (status == 'missing_code') {
      report.missingCode++;
    } else if (status == 'invalid') {
      report.invalid++;
    } else if (status == 'missing_body_hash') {
      report.jarUnavailableHash++;
    } else if (status == 'missing_class') {
      report.jarUnavailableClass++;
    } else if (status == 'load_failed') {
      report.jarLoadFailed++;
    } else if (status == 'platform_unavailable') {
      report.jarPlatformUnavailable++;
    }
  }

  String? _conflictFor(PoolStationRow station, String localId) {
    if (station.kind == 'liveM3u' || station.kind == 'livePlatform') {
      if (_bundledIds.contains(localId)) return 'bundled';
      if (_occupiedLiveIds.contains(localId)) return 'own';
      return null;
    }
    if (_bundledIds.contains(localId)) return 'bundled';
    if (station.kind == 'jarImport') {
      final code = _codeBySite[station.siteId];
      if (code != null &&
          code.className.isNotEmpty &&
          _bundledJarClasses.contains(code.className)) {
        return 'bundled';
      }
      if (_occupiedIds.contains(station.siteId)) return 'own';
    }
    if (_occupiedIds.contains(localId)) return 'own';
    return null;
  }

  Future<void> _processTombstone(
    PoolStationRow station,
    PoolLandedRow? prev,
  ) async {
    if (prev != null) {
      await _unland(prev);
      await store.removeLanded(station.siteId);
      _landedBySite.remove(station.siteId);
      report.tombstoned++;
      await _status(station, 'tombstone', '已按墓碑删除本机池镜像');
      return;
    }
    // 墓碑只删池镜像：指向本机自有/内置登记时不动它，只留痕。
    final localId = _localIdFor(station);
    final hitsLocal =
        _bundledIds.contains(localId) ||
        _occupiedIds.contains(localId) ||
        _occupiedIds.contains(station.siteId);
    await _status(
      station,
      'tombstone',
      hitsLocal ? '墓碑指向本机自有/内置站，未删（只删池镜像）' : '本机无此池站，无需删除',
    );
  }

  Future<void> _status(PoolStationRow station, String status, String note) {
    if (note.isNotEmpty) report.note('${station.siteId}：$note');
    return store.setStationStatus(station.siteId, status, note);
  }

  String _localIdFor(PoolStationRow station) {
    if (station.kind == 'jarImport') return station.siteId;
    if (station.canonId.isNotEmpty) return station.canonId;
    var id = station.siteId;
    if (id.startsWith('seed_')) id = id.substring(5);
    return id;
  }

  /// 认领本地登记 id：已落位行认账本里的 id（稳定不变）；
  /// 新行认 canon 派生的基准 id，但基准 id 已被**另一行**
  /// 占住时（同 canon 多形态并存，裁决 2：身份认行 id、
  /// canon 只作归组），按行 id 派生后缀另占一位——两行
  /// 并存、谁也不覆盖谁。派生只认行 id 哈希，跨次同步稳定。
  String _claimLocalId(PoolStationRow station) {
    final prev = _landedBySite[station.siteId];
    if (prev != null) return prev.localId;
    var localId = _localIdFor(station);
    final claimedBy = _claimedLocalIds[localId];
    if (claimedBy != null && claimedBy != station.siteId) {
      final suffix = sha256
          .convert(utf8.encode(station.siteId))
          .toString()
          .substring(0, 6);
      localId = '${localId}__$suffix';
    }
    _claimedLocalIds[localId] = station.siteId;
    return localId;
  }

  String _sectionFor(PoolStationRow station) =>
      station.zone == 'drama'
      ? SourceSite.sectionDrama
      : SourceSite.sectionVideo;

  // -------------------------------------------------------------------
  // 各类落位
  // -------------------------------------------------------------------

  Future<(String, String)> _landSpider(
    PoolStationRow station,
    PoolCodeRow? code, {
    required bool isJs,
  }) async {
    if (code == null || code.codeText.trim().isEmpty) {
      return ('missing_code', '段内无代码全文');
    }
    final localId = _claimLocalId(station);
    final fileName = await ImportFileStore.save(
      'pool_$localId',
      isJs ? 'js' : 'py',
      utf8.encode(code.codeText),
    );
    _registerSpider(
      localId: localId,
      name: station.name,
      section: _sectionFor(station),
      fileName: fileName,
      isJs: isJs,
    );
    await store.upsertLanded(
      PoolLandedRow(
        siteId: station.siteId,
        localId: localId,
        kind: station.kind,
        rowHash: station.rowHash,
        name: station.name,
        zone: station.zone,
        isAdult: station.isAdult,
        fileName: fileName,
      ),
    );
    return ('landed', '');
  }

  void _registerSpider({
    required String localId,
    required String name,
    required String section,
    required String fileName,
    required bool isJs,
  }) {
    SourceSite.importedSites[localId] = SourceSite(
      localId,
      name,
      '${PoolSiteLanding.descriptionPrefix}${isJs ? 'JS 蜘蛛站' : 'Python 蜘蛛站'}',
      section: section,
      origin: SourceSite.originImport,
      importType: isJs ? 'js' : 'py',
    );
    if (isJs) {
      SourceSite.importedJsFiles[localId] = fileName;
    } else {
      SourceSite.importedPyFiles[localId] = fileName;
    }
  }

  Future<(String, String)> _landLegado(
    PoolStationRow station,
    PoolCodeRow? code,
  ) async {
    if (code == null || code.codeText.trim().isEmpty) {
      return ('missing_code', '段内无代码全文');
    }
    final LegadoJsonInfo info;
    try {
      info = validateLegadoJson(code.codeText);
    } catch (e) {
      return ('invalid', '书源 JSON 校验不过：${e.toString().split('\n').first}');
    }
    final localId = _claimLocalId(station);
    final fileName = await ImportFileStore.save(
      'pool_$localId',
      'json',
      utf8.encode(code.codeText),
    );
    _poolContentSources.add(
      JsonContentSource(
        id: localId,
        name: station.name,
        importedFileName: fileName,
        section: station.zone == 'audio'
            ? ContentSection.audio
            : ContentSection.novel,
        sourceType: info.type,
      ),
    );
    await store.upsertLanded(
      PoolLandedRow(
        siteId: station.siteId,
        localId: localId,
        kind: station.kind,
        rowHash: station.rowHash,
        name: station.name,
        zone: station.zone,
        isAdult: station.isAdult,
        fileName: fileName,
        extra: jsonEncode({'sourceType': info.type}),
      ),
    );
    return ('landed', '');
  }

  Future<(String, String)> _landLive(
    PoolStationRow station,
    PoolCodeRow? code,
  ) async {
    if (code == null || code.codeText.trim().isEmpty) {
      return ('missing_code', '段内无代码全文');
    }
    final M3uParseReport parsed;
    try {
      parsed = analyzeM3u(code.codeText, source: station.siteId);
    } catch (e) {
      return ('invalid', '清单解析不过：${e.toString().split('\n').first}');
    }
    final localId = _claimLocalId(station);
    final fileName = await M3uFileStore.save(
      'pool_$localId',
      utf8.encode(code.codeText),
    );
    await _registerLive(
      localId: localId,
      name: station.name,
      isAdult: station.isAdult,
      fileName: fileName,
      channelCount: parsed.channelCount,
    );
    await store.upsertLanded(
      PoolLandedRow(
        siteId: station.siteId,
        localId: localId,
        kind: station.kind,
        rowHash: station.rowHash,
        name: station.name,
        zone: station.zone,
        isAdult: station.isAdult,
        fileName: fileName,
      ),
    );
    return ('landed', '');
  }

  /// 平台型直播落位（§七 F-6）：唯一可移植形态是代码行 ext
  /// 里的平台 JSON（键集 protocol/endpoints/script/headers/
  /// epg/proxies/group/adult，§1.3 定死）——本机自备解释口
  /// 把它解成 LiveSource 进直播总表。摘不出 ext（无代码行、
  /// ext 空、不是 JSON、无 endpoints）按原生口径处理：本批
  /// 不落位、计数上报。带 dependency="local_actress_library"
  /// 标记的行（whos_lib）：本机有女优库才落位（频道由本地
  /// 库经 whoslib:// 桥组装），无库标不可用、不计入可播。
  Future<(String, String)> _landLivePlatform(
    PoolStationRow station,
    PoolCodeRow? code,
  ) async {
    final ext = _platformExtOf(code?.ext);
    if (ext == null) {
      return ('skipped_platform', '摘不出 ext 平台 JSON，按原生口径不落位（F-6）');
    }
    final dependsOnLibrary = ext['dependency'] == 'local_actress_library';
    if (dependsOnLibrary) {
      bool hasLibrary;
      try {
        hasLibrary = await actressLibraryProbe();
      } catch (_) {
        hasLibrary = false;
      }
      if (!hasLibrary) {
        return (
          'unavailable_dependency',
          '依赖本地女优库，本机无库：标不可用、不计入可播（F-6）',
        );
      }
    }
    if (!dependsOnLibrary &&
        (ext['endpoints'] is! List ||
            (ext['endpoints'] as List).where((e) => '$e'.isNotEmpty).isEmpty)) {
      return ('skipped_platform', 'ext 无 endpoints，按原生口径不落位（F-6）');
    }
    final localId = _claimLocalId(station);
    _registerLiveSource(
      _platformSource(
        localId: localId,
        name: station.name,
        isAdult: station.isAdult,
        ext: ext,
        dependsOnLibrary: dependsOnLibrary,
      )!,
    );
    await store.upsertLanded(
      PoolLandedRow(
        siteId: station.siteId,
        localId: localId,
        kind: station.kind,
        rowHash: station.rowHash,
        name: station.name,
        zone: station.zone,
        isAdult: station.isAdult,
        fileName: '',
        // ext 原文随账本走（F-4 原样搬运）：重登记靠它重建，
        // 不许以本机空值覆盖。
        extra: code!.ext,
      ),
    );
    return ('landed', '');
  }

  /// ext 原文 → 平台 JSON；摘不出（空/坏 JSON/不是对象）
  /// 返回 null。
  Map<String, dynamic>? _platformExtOf(String? extText) {
    final text = extText?.trim() ?? '';
    if (text.isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 坏 JSON 同摘不出处理。
    }
    return null;
  }

  /// 平台 JSON → LiveSource（三协议同解）：protocol 对
  /// pingtai/list/api，endpoints/script/headers/epg/group/
  /// adult 按 §1.3 键集取；依赖本地库的行端点换成
  /// whoslib:// 桥（频道由本地女优库组装）。endpoints 为空
  /// 且不依赖本地库时返回 null（摘不出）。
  LiveSource? _platformSource({
    required String localId,
    required String name,
    required int isAdult,
    required Map<String, dynamic> ext,
    required bool dependsOnLibrary,
  }) {
    final endpoints = dependsOnLibrary
        ? const [whosLibScheme]
        : [
            for (final endpoint in (ext['endpoints'] as List? ?? const []))
              if ('$endpoint'.isNotEmpty) '$endpoint',
          ];
    if (endpoints.isEmpty) return null;
    final headers = <String, String>{};
    final rawHeaders = ext['headers'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headers['${entry.key}'] = '${entry.value}';
      }
    }
    final adultRaw = ext['adult'];
    return LiveSource(
      id: localId,
      name: name,
      description:
          '${PoolSiteLanding.descriptionPrefix}平台直播'
          '${dependsOnLibrary ? ' · 依赖本地女优库' : ''}',
      protocol: switch ('${ext['protocol'] ?? 'list'}') {
        'pingtai' => LiveProtocol.pingtai,
        'api' => LiveProtocol.api,
        _ => LiveProtocol.list,
      },
      endpoints: endpoints,
      script: '${ext['script'] ?? ''}',
      headers: headers,
      epg: '${ext['epg'] ?? ''}',
      group: '${ext['group'] ?? ''}'.isEmpty ? name : '${ext['group']}',
      adult: adultRaw is bool ? adultRaw : isAdult == 1,
      builtin: false,
    );
  }

  void _registerLiveSource(LiveSource source) {
    LiveSource.importedValues.removeWhere((s) => s.id == source.id);
    LiveSource.importedValues.add(source);
  }

  Future<void> _registerLive({
    required String localId,
    required String name,
    required int isAdult,
    required String fileName,
    int? channelCount,
  }) async {
    final dir = await M3uFileStore.directory();
    final endpoint = Uri.file(p.join(dir.path, fileName)).toString();
    LiveSource.importedValues.removeWhere((source) => source.id == localId);
    LiveSource.importedValues.add(
      LiveSource(
        id: localId,
        name: name,
        description:
            '${PoolSiteLanding.descriptionPrefix}m3u 清单'
            '${channelCount == null ? '' : ' · $channelCount 个频道'}',
        protocol: LiveProtocol.list,
        endpoints: [endpoint],
        group: name,
        adult: isAdult == 1,
        builtin: false,
      ),
    );
  }

  Future<(String, String)> _landJar(
    PoolStationRow station,
    PoolCodeRow? code,
  ) async {
    if (!jarSupported) {
      return ('platform_unavailable', '本平台无 jar 桥（仅安卓可用）');
    }
    if (code == null || code.className.isEmpty) {
      return ('missing_code', '段内无类名登记');
    }
    final assetKey = code.jarAssetId.startsWith('jar:')
        ? code.jarAssetId.substring(4)
        : code.jarAssetId;
    final asset = _assetByBareId[assetKey];
    if (asset == null) {
      return ('missing_body_hash', '段内无 jar 资产登记行（$assetKey），无法核验本体');
    }
    final info = await jarInspector(assetKey);
    if (info == null) {
      return ('missing_body_hash', '本机无此 jar 本体（$assetKey），缺本体不可用');
    }
    // 同一性只认指纹：段内登记指纹与本机本体实测指纹必须一致，
    // 不一致哪怕类名同名也按缺本体处理，绝不绑到另一份 jar。
    if (!_hashMatches(asset, info)) {
      return (
        'missing_body_hash',
        'jar 本体指纹不一致：段内 md5 ${asset.md5}、本机 md5 ${info.md5}，缺本体不可用',
      );
    }
    if (!info.classNames.contains(code.className)) {
      return ('missing_class', '同指纹 jar 内无类 ${code.className}，缺本体不可用');
    }
    final jarPath = await jarPathResolver(assetKey, info);
    if (jarPath == null || jarPath.isEmpty) {
      return ('load_failed', 'jar 装载失败（指纹与类均已核对通过）');
    }
    JarBridge.register(
      JarSiteSpec(
        siteId: station.siteId,
        configId: PoolSiteLanding._jarConfigIds[assetKey] ?? assetKey,
        name: station.name,
        className: code.className,
        jarUrl: jarPath,
        jarMd5: info.md5,
        ext: code.ext,
      ),
    );
    if (station.zone != 'audio') {
      SourceSite.importedSites[station.siteId] = SourceSite(
        station.siteId,
        station.name,
        '${PoolSiteLanding.descriptionPrefix}jar 站',
        section: _sectionFor(station),
        origin: SourceSite.originImport,
        importType: 'jar',
      );
    }
    await store.upsertLanded(
      PoolLandedRow(
        siteId: station.siteId,
        localId: station.siteId,
        kind: station.kind,
        rowHash: station.rowHash,
        name: station.name,
        zone: station.zone,
        isAdult: station.isAdult,
        className: code.className,
        jarAssetId: assetKey,
        ext: code.ext,
      ),
    );
    return ('landed', '');
  }

  bool _hashMatches(PoolAssetRow asset, PoolJarInfo info) {
    final segmentMd5 = asset.md5.trim().toLowerCase();
    final localMd5 = info.md5.trim().toLowerCase();
    if (segmentMd5.isNotEmpty && localMd5.isNotEmpty) {
      return segmentMd5 == localMd5;
    }
    final segmentSha = asset.sha256.trim().toLowerCase();
    final localSha = info.sha256.trim().toLowerCase();
    if (segmentSha.isNotEmpty && localSha.isNotEmpty) {
      return segmentSha == localSha;
    }
    return false;
  }

  // -------------------------------------------------------------------
  // 重登记（未变化/缺行保留）与撤登记（墓碑/让位）
  // -------------------------------------------------------------------

  Future<void> _reregister(PoolLandedRow landed, {PoolCodeRow? code}) async {
    switch (landed.kind) {
      case 'pyImport':
      case 'jsImport':
        final isJs = landed.kind == 'jsImport';
        var fileName = landed.fileName;
        final path = await ImportFileStore.pathOf(fileName);
        if (!await File(path).exists() && code != null) {
          // 登记在、文件丢了：段里还有全文就补写回来。
          fileName = await ImportFileStore.save(
            'pool_${landed.localId}',
            isJs ? 'js' : 'py',
            utf8.encode(code.codeText),
          );
        }
        _registerSpider(
          localId: landed.localId,
          name: landed.name,
          section: landed.zone == 'drama'
              ? SourceSite.sectionDrama
              : SourceSite.sectionVideo,
          fileName: fileName,
          isJs: isJs,
        );
      case 'legadoImport':
        var sourceType = 0;
        try {
          final extra = jsonDecode(landed.extra);
          if (extra is Map) sourceType = (extra['sourceType'] as num?)?.toInt() ?? 0;
        } catch (_) {}
        _poolContentSources.add(
          JsonContentSource(
            id: landed.localId,
            name: landed.name,
            importedFileName: landed.fileName,
            section: landed.zone == 'audio'
                ? ContentSection.audio
                : ContentSection.novel,
            sourceType: sourceType,
          ),
        );
      case 'liveM3u':
        await _registerLive(
          localId: landed.localId,
          name: landed.name,
          isAdult: landed.isAdult,
          fileName: landed.fileName,
        );
      case 'livePlatform':
        final ext = _platformExtOf(landed.extra);
        if (ext == null) return;
        final dependsOnLibrary =
            ext['dependency'] == 'local_actress_library';
        if (dependsOnLibrary) {
          var hasLibrary = false;
          try {
            hasLibrary = await actressLibraryProbe();
          } catch (_) {
            // 探针失败按无库处理，不假装能播。
          }
          if (!hasLibrary) {
            // 库没了：撤掉登记（账本保留，下次同步有库再回来），
            // 不计入可播（F-6）。
            LiveSource.importedValues.removeWhere(
              (source) =>
                  source.id == landed.localId &&
                  source.description.startsWith(
                    PoolSiteLanding.descriptionPrefix,
                  ),
            );
            report.unavailableDependency++;
            return;
          }
        }
        final source = _platformSource(
          localId: landed.localId,
          name: landed.name,
          isAdult: landed.isAdult,
          ext: ext,
          dependsOnLibrary: dependsOnLibrary,
        );
        if (source != null) _registerLiveSource(source);
      case 'jarImport':
        if (!jarSupported) return;
        final info = await jarInspector(landed.jarAssetId);
        if (info == null) return;
        final jarPath = await jarPathResolver(landed.jarAssetId, info);
        if (jarPath == null || jarPath.isEmpty) return;
        JarBridge.register(
          JarSiteSpec(
            siteId: landed.siteId,
            configId:
                PoolSiteLanding._jarConfigIds[landed.jarAssetId] ??
                landed.jarAssetId,
            name: landed.name,
            className: landed.className,
            jarUrl: jarPath,
            jarMd5: info.md5,
            ext: landed.ext,
          ),
        );
        if (landed.zone != 'audio') {
          SourceSite.importedSites[landed.siteId] = SourceSite(
            landed.siteId,
            landed.name,
            '${PoolSiteLanding.descriptionPrefix}jar 站',
            section: landed.zone == 'drama'
                ? SourceSite.sectionDrama
                : SourceSite.sectionVideo,
            origin: SourceSite.originImport,
            importType: 'jar',
          );
        }
    }
  }

  Future<void> _unland(PoolLandedRow landed) async {
    switch (landed.kind) {
      case 'pyImport':
      case 'jsImport':
        final isJs = landed.kind == 'jsImport';
        final files = isJs
            ? SourceSite.importedJsFiles
            : SourceSite.importedPyFiles;
        if (files[landed.localId] == landed.fileName) {
          files.remove(landed.localId);
        }
        final site = SourceSite.importedSites[landed.localId];
        if (site != null &&
            site.description.startsWith(PoolSiteLanding.descriptionPrefix)) {
          SourceSite.importedSites.remove(landed.localId);
        }
        await ImportFileStore.delete(landed.fileName);
      case 'legadoImport':
        // 池内容源整表在运行收尾按账本重建，撤登记只需删文件；
        // 本行已从账本移除，重建时自然不再出现。
        await ImportFileStore.delete(landed.fileName);
      case 'liveM3u':
        LiveSource.importedValues.removeWhere(
          (source) =>
              source.id == landed.localId &&
              source.description.startsWith(
                PoolSiteLanding.descriptionPrefix,
              ),
        );
        await M3uFileStore.delete(landed.fileName);
      case 'livePlatform':
        LiveSource.importedValues.removeWhere(
          (source) =>
              source.id == landed.localId &&
              source.description.startsWith(
                PoolSiteLanding.descriptionPrefix,
              ),
        );
      case 'jarImport':
        final spec = JarBridge.specFor(landed.siteId);
        if (spec != null && spec.className == landed.className) {
          JarBridge.unregister(landed.siteId);
        }
        final site = SourceSite.importedSites[landed.siteId];
        if (site != null &&
            site.description.startsWith(PoolSiteLanding.descriptionPrefix)) {
          SourceSite.importedSites.remove(landed.siteId);
        }
    }
  }
}
