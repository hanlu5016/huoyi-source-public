import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 测试注入口：非空时日志行改递给它，不落盘。
void Function(String line)? altCoreDebugLogSink;

/// 软解核（VLC/IJK）播放诊断日志：原生错误事件、起播超时判
/// 失败、请求头预判跳过都记一行到应用文档目录的
/// alt_core_debug.log（与 javdb_enrich_debug.log 同规格：带
/// 时间戳、追加写、写失败静默）。真机出问题时回收这个文件
/// 就能定性，不用再靠猜。
Future<void> altCoreDebugLog(String line) async {
  final sink = altCoreDebugLogSink;
  if (sink != null) {
    sink(line);
    return;
  }
  try {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/alt_core_debug.log');
    await file.writeAsString(
      '${DateTime.now().toIso8601String()} $line\n',
      mode: FileMode.append,
    );
  } catch (_) {
    // 日志写不了不挡播放。
  }
}
