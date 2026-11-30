import 'dart:convert';
import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../crosssite_probe.dart';
import '../models.dart';
import 'actress_generic_db.dart';
import 'actress_list_disk_cache.dart';
import 'actress_models.dart';
import 'missav_categories.dart';
import 'mounted_library.dart';

/// 挂载库作品在演员库里的站源 id（Drama.source）：点卡靠它
/// 分流回挂载详情页，不走作品形态详情（2026-11-30 13:05
/// 用户令「挂载的数据库也汇总到演员库混淆方便查找」后，
/// 挂载作品点开仍走既有挂载详情路、按需从站点补全）。
const kMountedActressSourceId = 'mounted';

/// 挂载作品的 Drama id：源内身份（挂载路径＋行键）JSON 编
/// 码，进程内外稳定，收藏/去重/缓存重建都认它。
String mountedDramaId(String mountPath, String rowKey) =>
    '$kMountedActressSourceId:${jsonEncode([mountPath, rowKey])}';

bool isMountedDrama(Drama drama) => drama.source == kMountedActressSourceId;

/// 挂载读取器的窄接口（生产实现包 [MountedLibraryReader]，
/// 测试注入假件）：汇总层只用分类清单与分页读行两件事。
abstract class MountedReaderHandle {
  Future<List<({String name, int count})>> categories();
  Future<List<MountedLibraryItem>> items({
    String? category,
    int offset = 0,
    int limit = 60,
  });
  Future<void> close();
}

class _ReaderHandle implements MountedReaderHandle {
  _ReaderHandle(this._reader);

  final MountedLibraryReader _reader;

  @override
  Future<List<({String name, int count})>> categories() =>
      _reader.categories();

  @override
  Future<List<MountedLibraryItem>> items({
    String? category,
    int offset = 0,
    int limit = 60,
  }) => _reader.items(category: category, offset: offset, limit: limit);

  @override
  Future<void> close() => _reader.close();
}

/// 挂载库内按词搜索的一行（搜索执行器产出，与分页读行同
/// 形，方便会话统一组装）。
typedef MountedSearchRows = List<MountedLibraryItem>;

/// 挂载汇总服务（2026-11-30 13:05 追加令）：把已挂载各库
/// 的作品（分类/标题/封面/播放链接四样）按会话喂给演员库
/// ——作品总流/分类流插在导入库之后、在线尾段之前；搜索
/// 混排同序；女优×分类关联按番号/标题命中挂载份。名单不
/// 用挂载数据（四样里没有可靠人物数据，用户令名单仍只认
/// 导入库）。
///
/// 挂载集合指纹：挂载登记（路径＋大小＋挂载时间）拼串哈
/// 希，任一库挂载/取消挂载都会变——演员库列表缓存的 key
/// 含它，集合一变旧缓存自然落空（不许陈列已取消挂载的作
/// 品）。
class ActressMountedMergeService {
  ActressMountedMergeService({
    MountedLibraryStore? store,
    MountedOverlayStore? overlayStore,
    Future<MountedReaderHandle?> Function(String path)? readerOpener,
    Future<MountedSearchRows> Function(
      MountedLibraryEntry entry,
      String query, {
      int offset,
      int limit,
    })?
    searcher,
  }) : _store = store ?? MountedLibraryStore.instance,
       _overlayStore = overlayStore ?? MountedOverlayStore.instance,
       _readerOpener = readerOpener ?? _defaultReaderOpener,
       _searcher = searcher ?? _defaultSearcher;

  static final ActressMountedMergeService instance =
      ActressMountedMergeService();

  final MountedLibraryStore _store;
  final MountedOverlayStore _overlayStore;
  final Future<MountedReaderHandle?> Function(String path) _readerOpener;
  final Future<MountedSearchRows> Function(
    MountedLibraryEntry entry,
    String query, {
    int offset,
    int limit,
  })
  _searcher;

  static Future<MountedReaderHandle?> _defaultReaderOpener(
    String path,
  ) async {
    final result = await MountedLibraryReader.open(path);
    final reader = result.reader;
    return reader == null ? null : _ReaderHandle(reader);
  }

  /// 点卡重建注册表：会话发出的每个挂载 Drama 按 id 记下
  /// 原始行与挂载条目，点开时据此进挂载详情页。落盘缓存
  /// 恢复的行不在表里时由页面用 [refFor] 的资料补登记
  /// （见 [registerRef]）。
  final _itemsByDramaId = <String, MountedLibraryItem>{};
  final _entriesByDramaId = <String, MountedLibraryEntry>{};

  Future<List<MountedLibraryEntry>> mounts() => _store.load();

  Future<bool> get hasMounts async => (await mounts()).isNotEmpty;

  /// 挂载集合指纹（见类注释）：无挂载时回空串。
  Future<String> mountsFingerprint() async {
    final entries = await mounts();
    if (entries.isEmpty) return '';
    final parts = [
      for (final e in entries) '${e.path}|${e.sizeBytes}|${e.mountedAtMs}',
    ]..sort();
    var hash = 0x811c9dc5;
    for (final unit in parts.join(';').codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'm${hash.toRadixString(16)}';
  }

  MountedLibraryItem? itemFor(String dramaId) => _itemsByDramaId[dramaId];

  MountedLibraryEntry? entryFor(String dramaId) => _entriesByDramaId[dramaId];

  /// 落盘缓存恢复时把挂载行资料补进注册表（原料是缓存里
  /// 存的 [MountedWorkRef]），点卡即可重建挂载详情入参。
  void registerRef(MountedWorkRef ref) {
    final id = mountedDramaId(ref.mountPath, ref.rowKey);
    _itemsByDramaId[id] = MountedLibraryItem(
      rowKey: ref.rowKey,
      title: ref.title,
      cover: ref.cover,
      category: ref.category,
      rawPlay: ref.rawPlay,
      code: ref.code,
    );
    _entriesByDramaId[id] = MountedLibraryEntry(
      path: ref.mountPath,
      name: ref.mountName,
      sizeBytes: 0,
      mountedAtMs: 0,
    );
  }

  MountedWorkRef refOf(String dramaId) {
    final item = _itemsByDramaId[dramaId];
    final entry = _entriesByDramaId[dramaId];
    if (item == null || entry == null) {
      return MountedWorkRef(
        mountPath: '',
        mountName: '',
        rowKey: '',
        title: '',
        cover: '',
        category: '',
        rawPlay: '',
      );
    }
    return MountedWorkRef(
      mountPath: entry.path,
      mountName: entry.name,
      rowKey: item.rowKey,
      title: item.title,
      cover: item.cover,
      category: item.category,
      rawPlay: item.rawPlay,
      code: item.code,
    );
  }

  void _register(MountedLibraryEntry entry, MountedLibraryItem item) {
    final id = mountedDramaId(entry.path, item.rowKey);
    _itemsByDramaId[id] = item;
    _entriesByDramaId[id] = entry;
  }

  /// 开一个汇总会话：模式三选一——
  /// - [query] 非空：搜索会话（各库按标题/番号检索）；
  /// - [categoryTid] 非空：分类会话（各库里映射到该 MissAV
  ///   分类的分类名逐个翻页；[categoryNames]/[brandPrefixes]
  ///   是导入库映射出的同义名/厂牌前缀，一并认）；
  /// - 都空：总流会话（各库全量按序翻页）。
  /// [actressName] 非空时是关联会话：只收标题含该名字或番
  /// 号命中的行（挂载四样没有人物字段，靠标题模糊关联，
  /// 与在线模糊关联同一口径）。
  Future<MountedMergeSession> startSession({
    String? categoryTid,
    List<String> categoryNames = const [],
    List<String> brandPrefixes = const [],
    String? query,
    String? actressName,
  }) async {
    final entries = await mounts();
    return MountedMergeSession._(
      service: this,
      entries: entries,
      categoryTid: categoryTid,
      categoryNames: categoryNames,
      brandPrefixes: brandPrefixes,
      query: query ?? '',
      actressName: actressName ?? '',
    );
  }

  /// 关联取数（女优×分类页用）：按番号集合在各挂载库里找
  /// 同番号作品（算「本地」来源之一）。逐库用检索路按番
  /// 号查（番号在标题/番号列里），命中后按归一键对账，只
  /// 回真命中的行。
  Future<List<MountedLibraryItem>> findByCodes(
    Set<String> codeKeys,
  ) async {
    if (codeKeys.isEmpty) return const [];
    final entries = await mounts();
    final found = <MountedLibraryItem>[];
    final seen = <String>{};
    for (final entry in entries) {
      for (final key in codeKeys) {
        final rows = await _searcher(entry, key, offset: 0, limit: 10);
        for (final row in rows) {
          final rowCode = mountedItemCode(row);
          if (rowCode.isEmpty) continue;
          if (!avCodeMatchKeys(rowCode).any(codeKeys.contains)) continue;
          final id = mountedDramaId(entry.path, row.rowKey);
          if (!seen.add(id)) continue;
          _register(entry, row);
          found.add(row);
        }
      }
    }
    return found;
  }
}

/// 挂载行对外露出的番号：番号列优先，没有就从标题提（与
/// 挂载详情页同一提法）；提不出回空（该行只按标题参与显
/// 示，不参与番号去重）。
String mountedItemCode(MountedLibraryItem item) {
  final code = item.code.trim();
  if (code.isNotEmpty) return code;
  return extractAvId(title: item.displayTitle, id: '') ?? '';
}

/// 一轮汇总会话：跨库按「库序 → 库内分类序 → 页序」顺序
/// 拉行，组装成 Drama 批次回给页面。页面负责番号去重登
/// 记（它握着全流的已摆集合）；会话内按 Drama id 自去重
/// （同一行不重复发）。
class MountedMergeSession {
  MountedMergeSession._({
    required this._service,
    required this._entries,
    required this.categoryTid,
    required this.categoryNames,
    required this.brandPrefixes,
    required this.query,
    required this.actressName,
  });

  final ActressMountedMergeService _service;
  final List<MountedLibraryEntry> _entries;
  final String? categoryTid;
  final List<String> categoryNames;
  final List<String> brandPrefixes;
  final String query;
  final String actressName;

  bool get isSearch => query.isNotEmpty;
  bool get hasMounts => _entries.isNotEmpty;

  /// 流队列：（挂载条目, 分类名）——分类会话一个库可有多
  /// 条流（多个映射命中的分类名）；其余模式每库一条流
  /// （分类名为 null = 全量/检索）。
  List<({MountedLibraryEntry entry, String? category})>? _streams;
  var _streamIndex = 0;
  var _streamOffset = 0;
  final _handles = <String, MountedReaderHandle>{};
  final _overlays = <String, Map<String, MountedRowOverlay>>{};
  final _emittedIds = <String>{};
  var _done = false;
  bool get done => _done;

  Future<void> _ensureStreams() async {
    if (_streams != null) return;
    final streams = <({MountedLibraryEntry entry, String? category})>[];
    for (final entry in _entries) {
      if (isSearch || actressName.isNotEmpty || categoryTid == null) {
        streams.add((entry: entry, category: null));
        continue;
      }
      // 分类会话：先问该库的分类清单，挑映射命中的名字。
      final handle = await _handleFor(entry);
      if (handle == null) continue;
      List<({String name, int count})> cats;
      try {
        cats = await handle.categories();
      } catch (_) {
        cats = const [];
      }
      for (final cat in cats) {
        if (_categoryMatches(cat.name)) {
          streams.add((entry: entry, category: cat.name));
        }
      }
    }
    _streams = streams;
    if (streams.isEmpty) _done = true;
  }

  bool _categoryMatches(String mountedCategoryName) {
    final name = mountedCategoryName.trim();
    if (name.isEmpty) return false;
    if (categoryNames.contains(name)) return true;
    final tid = categoryTid;
    if (tid != null && missavTidForDbName(name) == tid) return true;
    return false;
  }

  Future<MountedReaderHandle?> _handleFor(MountedLibraryEntry entry) async {
    final cached = _handles[entry.path];
    if (cached != null) return cached;
    final handle = await _service._readerOpener(entry.path);
    if (handle != null) _handles[entry.path] = handle;
    return handle;
  }

  Future<Map<String, MountedRowOverlay>> _overlaysFor(
    MountedLibraryEntry entry,
  ) async {
    final cached = _overlays[entry.path];
    if (cached != null) return cached;
    Map<String, MountedRowOverlay> overlays;
    try {
      overlays = await _service._overlayStore.forMount(entry.path);
    } catch (_) {
      overlays = const {};
    }
    _overlays[entry.path] = overlays;
    return overlays;
  }

  /// 取下一批（最多 [batchSize] 行新行）：跨流顺序拉，单
  /// 流拉空自动进下一条流；全部流尽置 [done]。取数失败的
  /// 流按拉空处理（挂载库读不出不许把演员库整段拖死，挂
  /// 载页自己会报它的问题）。
  Future<List<Drama>> nextBatch({
    int batchSize = 24,
    required bool Function(Drama drama) isShown,
  }) async {
    if (_done) return const [];
    await _ensureStreams();
    final streams = _streams!;
    final collected = <Drama>[];
    var guard = 0;
    while (collected.length < batchSize && _streamIndex < streams.length) {
      if (++guard > 40) break;
      final stream = streams[_streamIndex];
      List<MountedLibraryItem> rows;
      try {
        if (isSearch || actressName.isNotEmpty) {
          rows = await _service._searcher(
            stream.entry,
            isSearch ? query : actressName,
            offset: _streamOffset,
            limit: 60,
          );
        } else {
          final handle = await _handleFor(stream.entry);
          if (handle == null) {
            _streamIndex++;
            _streamOffset = 0;
            continue;
          }
          rows = await handle.items(
            category: stream.category,
            offset: _streamOffset,
            limit: 60,
          );
        }
      } catch (_) {
        rows = const [];
      }
      if (rows.isEmpty) {
        _streamIndex++;
        _streamOffset = 0;
        continue;
      }
      _streamOffset += rows.length;
      final overlays = await _overlaysFor(stream.entry);
      for (final raw in rows) {
        final item = raw.withOverlay(overlays[raw.rowKey]);
        if (actressName.isNotEmpty && !isSearch) {
          // 关联会话：检索已按名字粗筛，这里再卡一道——标
          // 题含名字或番号非空（番号命中由 findByCodes 另
          // 走，这里只收标题真含名的）。
          if (!item.displayTitle.contains(actressName)) continue;
        }
        final drama = _toDrama(stream.entry, item);
        if (!_emittedIds.add(drama.id)) continue;
        if (isShown(drama)) continue;
        _service._register(stream.entry, item);
        collected.add(drama);
        if (collected.length >= batchSize) break;
      }
      if (rows.length < 60) {
        _streamIndex++;
        _streamOffset = 0;
      }
    }
    if (_streamIndex >= streams.length) _done = true;
    return collected;
  }

  Drama _toDrama(MountedLibraryEntry entry, MountedLibraryItem item) {
    final code = mountedItemCode(item);
    return Drama(
      id: mountedDramaId(entry.path, item.rowKey),
      source: kMountedActressSourceId,
      sourceId: jsonEncode([entry.path, item.rowKey]),
      title: item.displayTitle,
      cover: item.displayCover,
      category: item.category,
      tags: [if (code.isNotEmpty) code],
    );
  }

  Future<void> close() async {
    for (final handle in _handles.values) {
      try {
        await handle.close();
      } catch (_) {
        // 关不掉不挡页面。
      }
    }
    _handles.clear();
  }
}

/// 默认检索执行器：在挂载库里按标题/番号列做 LIKE 检索
/// （挂载读取器只给分页读行、没有检索口；这里用同一套通
/// 用结构探查自己开只读连接查，不动读取器本体）。查不出
/// /结构认不出回空，不抛错。
Future<MountedSearchRows> _defaultSearcher(
  MountedLibraryEntry entry,
  String query, {
  int offset = 0,
  int limit = 60,
}) async {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return const [];
  final file = File(entry.path);
  if (!file.existsSync()) return const [];
  Database? db;
  try {
    db = await openDatabase(entry.path, readOnly: true, singleInstance: false);
    final schema = await probeGenericDbSchema(db);
    final works = schema.worksTable;
    if (works == null) return const [];
    final titleCol = works.columnFor(GenericDbRole.title);
    final playCol = works.columnFor(GenericDbRole.playUrl);
    if (titleCol == null || playCol == null) return const [];
    final coverCol = works.columnFor(GenericDbRole.cover);
    final codeCol = works.columnFor(GenericDbRole.code);
    final categoryCol = works.columnFor(GenericDbRole.category);
    final idCol = works.idColumn;
    final like =
        '%${trimmed.replaceAll('\\', '\\\\').replaceAll('%', '\\%').replaceAll('_', '\\_')}%';
    final conditions = <String>["${_q(titleCol)} LIKE ? ESCAPE '\\'"];
    final args = <Object?>[like];
    if (codeCol != null) {
      conditions.add("${_q(codeCol)} LIKE ? ESCAPE '\\'");
      args.add(like);
    }
    final select = <String>[
      if (idCol != null) '${_q(idCol)} AS __mk',
      if (idCol == null) 'rowid AS __mk',
      '${_q(titleCol)} AS __title',
      if (coverCol != null) '${_q(coverCol)} AS __cover',
      if (categoryCol != null) '${_q(categoryCol)} AS __cat',
      if (codeCol != null) '${_q(codeCol)} AS __code',
      '${_q(playCol)} AS __play',
    ];
    final rows = await db.rawQuery(
      'SELECT ${select.join(', ')} FROM ${_q(works.table)} '
      'WHERE ${conditions.join(' OR ')} '
      'ORDER BY ${idCol != null ? _q(idCol) : 'rowid'} ASC LIMIT ? OFFSET ?',
      [...args, limit, offset],
    );
    return [
      for (final row in rows)
        MountedLibraryItem(
          rowKey: row['__mk'] != null ? 'id:${row['__mk']}' : 'h:0',
          title: (row['__title']?.toString() ?? '').trim(),
          cover: resolveCoverUrl(row['__cover']),
          category: (row['__cat']?.toString() ?? '').trim(),
          rawPlay: row['__play']?.toString() ?? '',
          code: (row['__code']?.toString() ?? '').trim(),
        ),
    ];
  } catch (_) {
    return const [];
  } finally {
    try {
      await db?.close();
    } catch (_) {
      // 关不掉不挡功能。
    }
  }
}

String _q(String ident) => '"${ident.replaceAll('"', '""')}"';
