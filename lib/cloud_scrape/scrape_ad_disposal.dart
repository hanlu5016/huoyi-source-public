/// 未识别广告处置（2026-11-29 21:29 用户令）：刮削跑完仍
/// 最终未识别的文件判为广告类，自动移走集中——同一家网盘
/// 根目录建专用夹 [adCollectionName] 真移进去；移不动的
/// （分享/转存等动不了、接口不支持、引擎缓存里找不到）
/// 改虚拟集中：本地登记后正常目录不再露出、只在未识别
/// 集合里可见。
///
/// 本文件只管处置的账：移动日志（原文件夹→集中夹、时间、
/// 真移/虚拟）与虚拟集中登记的落盘。移动的执行在队列侧
/// （scrape_auto_runner 的低优先处置队列），真移能力走仓
/// 库的 moveCloudItemToCategoryFolder（引擎现成实现：按名
/// 建夹、幂等、不支持返回 false)。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 集中夹名（五家统一，根目录下建夹；也是界面上未识别
/// 集合的筛选名）。
const adCollectionName = '广告·未识别';

/// 一条处置日志。
class AdDisposalEntry {
  const AdDisposalEntry({
    required this.providerId,
    required this.key,
    required this.fileName,
    required this.fromFolderId,
    required this.mode,
    required this.atMs,
    this.reason = 'unidentified',
  });

  final String providerId;

  /// 条目 id（<网盘id>:<文件id>）。
  final String key;
  final String fileName;

  /// 原所在文件夹 id（空＝根目录或未知）。
  final String fromFolderId;

  /// 'real'＝真移进集中夹；'virtual'＝移不动、虚拟集中。
  final String mode;

  /// 处置时刻（毫秒）。
  final int atMs;

  /// 判定来源：'unidentified'＝刮削终局未识别；
  /// 'type'＝番号文件夹内按文件类型直判（exe/apk/html/txt)。
  final String reason;

  bool get isVirtual => mode == 'virtual';

  Map<String, dynamic> toJson() => {
    'p': providerId,
    'k': key,
    'n': fileName,
    'f': fromFolderId,
    'm': mode,
    't': atMs,
    'r': reason,
  };

  factory AdDisposalEntry.fromJson(Map<String, dynamic> json) =>
      AdDisposalEntry(
        providerId: json['p'] as String? ?? '',
        key: json['k'] as String? ?? '',
        fileName: json['n'] as String? ?? '',
        fromFolderId: json['f'] as String? ?? '',
        mode: json['m'] as String? ?? 'virtual',
        atMs: (json['t'] as num?)?.toInt() ?? 0,
        reason: json['r'] as String? ?? 'unidentified',
      );
}

/// 处置账本：全量日志＋按条目 id 的处置索引（防重复处置）
/// ＋虚拟集中集合。文件版落应用文档目录，测试用内存版。
class AdDisposalStore {
  AdDisposalStore._(this._file);

  factory AdDisposalStore.inMemory() => AdDisposalStore._(null);

  static Future<AdDisposalStore> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final store = AdDisposalStore._(
      File('${dir.path}/cloud_scrape_ad_disposal.json'),
    );
    await store._load();
    return store;
  }

  final File? _file;
  final _entries = <AdDisposalEntry>[];
  final _byKey = <String, AdDisposalEntry>{};
  var _loaded = false;

  List<AdDisposalEntry> get entries => List.unmodifiable(_entries);

  /// 虚拟集中的条目 id 集（界面据此在正常目录隐藏、在未
  /// 识别集合显示）。
  Set<String> get virtualKeys => {
    for (final e in _entries)
      if (e.isVirtual) e.key,
  };

  bool isDisposed(String key) => _byKey.containsKey(key);

  AdDisposalEntry? entryOf(String key) => _byKey[key];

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
              final entry = AdDisposalEntry.fromJson(raw);
              _entries.add(entry);
              _byKey[entry.key] = entry;
            }
          }
        }
      }
    } catch (_) {
      // 账本损坏不挡刮削：当空账本起，处置仍可继续追加。
    }
  }

  Future<void> add(AdDisposalEntry entry) async {
    await _load();
    _entries.add(entry);
    _byKey[entry.key] = entry;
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
