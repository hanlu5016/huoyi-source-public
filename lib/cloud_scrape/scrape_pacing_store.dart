/// 刮削封控节奏的休息账本（2026-11-30 用户令）：自动刮削
/// 刮完一页要停 5 分钟防网盘封控，休息截止时刻落这本账——
/// 进程被杀/重启后新一轮发现取第一页前先把没休完的休息
/// 休完，不许靠重启绕过封控时钟。
///
/// 只存「网盘 id → 休息截止时刻（毫秒）」一张小表；文件版
/// 落应用文档目录，测试用内存版。账本损坏/落盘失败一律不
/// 挡刮削（大不了这轮少休一次，进程内状态仍在）。
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class ScrapePacingStore {
  ScrapePacingStore._(this._file);

  factory ScrapePacingStore.inMemory() => ScrapePacingStore._(null);

  /// 指定文件路径（测试用）。
  factory ScrapePacingStore.atPath(String path) =>
      ScrapePacingStore._(File(path));

  static Future<ScrapePacingStore> open() async {
    final dir = await getApplicationDocumentsDirectory();
    final store = ScrapePacingStore._(
      File('${dir.path}/cloud_scrape_pacing.json'),
    );
    await store._load();
    return store;
  }

  final File? _file;
  final _restUntilByProvider = <String, int>{};
  var _loaded = false;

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
            final value = (e.value as num?)?.toInt() ?? 0;
            if (value > 0) _restUntilByProvider[e.key] = value;
          }
        }
      }
    } catch (_) {
      // 账本损坏不挡刮削：当空账本起。
      _restUntilByProvider.clear();
    }
  }

  /// 某家当前登记的休息截止时刻（毫秒；0＝没在休息）。
  Future<int> restUntilMs(String providerId) async {
    await _load();
    return _restUntilByProvider[providerId] ?? 0;
  }

  /// 记/清一家网盘的休息截止时刻（0＝清除）。
  Future<void> setRestUntilMs(String providerId, int untilMs) async {
    await _load();
    if (untilMs <= 0) {
      _restUntilByProvider.remove(providerId);
    } else {
      _restUntilByProvider[providerId] = untilMs;
    }
    final file = _file;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode(_restUntilByProvider));
    } catch (_) {
      // 落盘失败不挡队列（进程内账本本轮仍有效）。
    }
  }
}
