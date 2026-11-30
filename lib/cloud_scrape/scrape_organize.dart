/// 网盘自动整理（2026-11-30 10:22 用户连环令定版）：刮削
/// 识别成功的视频自动归入「媒体库」结构——每家网盘根目录
/// 建 [mediaLibraryFolderName] 夹，内按女优分专辑（一名
/// 女优一个专辑夹），专辑内一个番号一个夹（夹名「番号
/// 女优名」）；多女优取主女优（元数据第一位）；没有女优
/// 信息的按「番号＋标题」建夹直接放媒体库下。
///
/// 例外：文件本来就在现成女优专辑夹里的不往外搬，只在专
/// 辑内部归番号夹。判定口径：父夹名等于该条目元数据女优
/// 名单中任意一位，或父夹是媒体库的直属子夹（媒体库内专
/// 辑），即算已在专辑内（锚定父夹 id 在其内部建番号夹）。
///
/// 只移动归夹、不改文件名；同番号多份同夹并存。认不出的
/// 维持广告规矩（见 scrape_ad_disposal），其他类型文件不
/// 动。本文件只管规划（纯函数）与账本（移动日志：原位置
/// →新位置，可回退）；执行在运行器的整理队列（刮削与广
/// 告处置之后低优先、串行），真移能力走仓库的按路径移动
/// （引擎 moveFileIntoFolderPath：逐级找夹/建夹＋移动）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'scrape_service.dart';
import 'scrape_settings.dart';
import 'scrape_store.dart';

/// 媒体库根夹名（每家网盘根目录下建夹，五家统一）。
const mediaLibraryFolderName = '媒体库';

enum OrganizeAction { none, move }

/// 一条整理规划。
class OrganizePlan {
  const OrganizePlan.none(this.reason)
    : action = OrganizeAction.none,
      segments = const [],
      anchorFolderId = '',
      targetPath = '';

  const OrganizePlan.move({
    required this.segments,
    required this.anchorFolderId,
    required this.targetPath,
  }) : action = OrganizeAction.move,
       reason = '';

  final OrganizeAction action;

  /// 不动的理由（action 为 none 时有效，记账/诊断用，不落
  /// 账本——只有真尝试过的移动才进账本）。
  final String reason;

  /// 自锚点起的目标夹路径段（逐级找夹/建夹）。
  final List<String> segments;

  /// 锚点夹 id：空＝网盘根目录；在专辑内归夹时＝专辑夹 id。
  final String anchorFolderId;

  /// 目标夹全路径（记录/账本展示用，如 /媒体库/三上悠亚/
  /// SSIS-001 三上悠亚）。
  final String targetPath;
}

/// 夹名清洗：路径分隔符与控制字符换成空格、多空格压一、
/// 去首尾空白；整体限长（番号在最前，截断只伤尾部标题）。
String sanitizeFolderName(String raw) {
  var out = raw
      .replaceAll(RegExp(r'[/\\\u0000-\u001f]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (out.length > 90) out = out.substring(0, 90).trim();
  return out;
}

String _joinPath(String parentPath, String name) {
  final base = parentPath.endsWith('/')
      ? parentPath.substring(0, parentPath.length - 1)
      : parentPath;
  return '$base/$name';
}

/// 整理规划（纯函数）：据记录（番号/女优/标题）＋条目当前
/// 位置（父夹名/父路径/父夹 id）＋设置与账本既成位置判。
/// [organizedToFolderId] 是账本里该条目已整理到的目标夹
/// id（空＝没整理过）：条目还待在那个夹里就不再动。
OrganizePlan planOrganize({
  required ScrapeRecord record,
  required ScrapeItemRef ref,
  required ScrapeSettings settings,
  String organizedToFolderId = '',
}) {
  if (!settings.autoOrganize) {
    return const OrganizePlan.none('自动整理已关闭');
  }
  if (!record.scraped) return const OrganizePlan.none('未刮成');
  final code = record.code.trim();
  if (code.isEmpty) return const OrganizePlan.none('无番号');
  final meta = record.meta;
  if (meta == null) return const OrganizePlan.none('无元数据');
  final actresses = [
    for (final a in meta.actresses)
      if (a.trim().isNotEmpty) a.trim(),
  ];
  final mainActress = actresses.isEmpty ? '' : actresses.first;
  final title = meta.title.trim();
  final codeFolder = sanitizeFolderName(
    mainActress.isNotEmpty
        ? '$code $mainActress'
        : title.isNotEmpty
        ? '$code $title'
        : code,
  );
  if (codeFolder.isEmpty) return const OrganizePlan.none('夹名为空');
  if (organizedToFolderId.isNotEmpty &&
      ref.folderId.isNotEmpty &&
      ref.folderId == organizedToFolderId) {
    return const OrganizePlan.none('已整理');
  }
  final parentName = ref.folderName.trim();
  if (parentName == codeFolder) {
    return const OrganizePlan.none('已在番号夹内');
  }
  // 已在专辑内：父夹名是本片女优之一，或父夹就是媒体库的
  // 直属子夹（媒体库内专辑）。锚定父夹、在其内部归番号夹，
  // 绝不往外搬。父夹 id 不明（非发现路径喂入）时锚不住，
  // 本轮不动。
  final parentPath = ref.folderPath.trim();
  final inLibraryAlbum =
      parentPath.isNotEmpty &&
      parentName.isNotEmpty &&
      parentPath == '/$mediaLibraryFolderName/$parentName';
  if (parentName.isNotEmpty &&
      (actresses.contains(parentName) || inLibraryAlbum)) {
    if (ref.folderId.isEmpty) {
      return const OrganizePlan.none('专辑位置不明');
    }
    return OrganizePlan.move(
      segments: [codeFolder],
      anchorFolderId: ref.folderId,
      targetPath: _joinPath(
        parentPath.isEmpty ? '/$parentName' : parentPath,
        codeFolder,
      ),
    );
  }
  final segments = mainActress.isNotEmpty
      ? [
          mediaLibraryFolderName,
          sanitizeFolderName(mainActress),
          codeFolder,
        ]
      : [mediaLibraryFolderName, codeFolder];
  return OrganizePlan.move(
    segments: segments,
    anchorFolderId: '',
    targetPath: '/${segments.join('/')}',
  );
}

/// 移动执行结果（引擎按路径移动的回执）。
class OrganizeMoveOutcome {
  const OrganizeMoveOutcome({required this.folderId, required this.path});

  /// 目标夹 id（移动后文件所在夹）。
  final String folderId;

  /// 目标夹全路径。
  final String path;
}

/// 一条整理日志（原位置→新位置，可回退）。
class OrganizeEntry {
  const OrganizeEntry({
    required this.providerId,
    required this.key,
    required this.fileName,
    required this.fromFolderId,
    required this.fromPath,
    required this.toFolderId,
    required this.toPath,
    required this.status,
    required this.atMs,
    this.note = '',
  });

  final String providerId;

  /// 条目 id（<网盘id>:<文件id>）。
  final String key;
  final String fileName;

  /// 原所在文件夹 id 与全路径（路径未知时为 '/<父夹名>' 或
  /// 空串，如实记）。
  final String fromFolderId;
  final String fromPath;

  /// 目标文件夹 id 与全路径（跳过时目标 id 可空）。
  final String toFolderId;
  final String toPath;

  /// 'moved'＝已真移；'skipped'＝动不了跳过（分享/转存等
  /// 动不了、接口不支持、引擎缓存里找不到、移动报错）。
  final String status;

  /// 处置时刻（毫秒）。
  final int atMs;

  /// 跳过原因（中文短句，诊断用）。
  final String note;

  bool get moved => status == 'moved';

  Map<String, dynamic> toJson() => {
    'p': providerId,
    'k': key,
    'n': fileName,
    'ff': fromFolderId,
    'fp': fromPath,
    'tf': toFolderId,
    'tp': toPath,
    's': status,
    't': atMs,
    'note': note,
  };

  factory OrganizeEntry.fromJson(Map<String, dynamic> json) => OrganizeEntry(
    providerId: json['p'] as String? ?? '',
    key: json['k'] as String? ?? '',
    fileName: json['n'] as String? ?? '',
    fromFolderId: json['ff'] as String? ?? '',
    fromPath: json['fp'] as String? ?? '',
    toFolderId: json['tf'] as String? ?? '',
    toPath: json['tp'] as String? ?? '',
    status: json['s'] as String? ?? 'skipped',
    atMs: (json['t'] as num?)?.toInt() ?? 0,
    note: json['note'] as String? ?? '',
  );
}

/// 整理账本：全量移动日志＋按条目 id 的已整理目标索引
/// （防重复整理）。回退依据：条目的 fromFolderId/fromPath
/// 就是原位置，凭引擎按路径移动即可移回。文件版落应用文
/// 档目录，测试用内存版/指定路径版（照广告账本同款写法）。
class OrganizeStore {
  OrganizeStore._(this._file);

  factory OrganizeStore.inMemory() => OrganizeStore._(null);

  factory OrganizeStore.atPath(String path) => OrganizeStore._(File(path));

  static Future<OrganizeStore> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final store = OrganizeStore._(
      File('${dir.path}/cloud_scrape_organize.json'),
    );
    await store._load();
    return store;
  }

  final File? _file;
  final _entries = <OrganizeEntry>[];
  final _movedToByKey = <String, String>{};
  var _loaded = false;

  List<OrganizeEntry> get entries => List.unmodifiable(_entries);

  /// 确保落盘账本已读入（open() 已自带；指定路径版在同步
  /// 读索引前先调它）。
  Future<void> ensureLoaded() => _load();

  /// 该条目已整理到的目标夹 id（没整理过/只跳过过回空）。
  String movedToFolderId(String key) => _movedToByKey[key] ?? '';

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    final file = _file;
    if (file == null) return;
    try {
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          for (final raw in decoded) {
            if (raw is Map<String, dynamic>) {
              final entry = OrganizeEntry.fromJson(raw);
              _entries.add(entry);
              if (entry.moved) _movedToByKey[entry.key] = entry.toFolderId;
            }
          }
        }
      }
    } catch (_) {
      // 账本损坏不挡整理：当空账本起，仍可继续追加。
    }
  }

  Future<void> add(OrganizeEntry entry) async {
    await _load();
    _entries.add(entry);
    if (entry.moved) _movedToByKey[entry.key] = entry.toFolderId;
    final file = _file;
    if (file == null) return;
    try {
      await file.writeAsString(
        jsonEncode([for (final e in _entries) e.toJson()]),
      );
    } catch (_) {
      // 落盘失败不挡队列（内存账本本轮仍有效）。
    }
  }
}
