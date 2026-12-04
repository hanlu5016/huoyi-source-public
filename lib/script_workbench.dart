import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import '../core_bridge.dart' show AppRepository, AppFailure;
import '../py_bridge.dart' show PyBridge;

/// 脚本工作台：管理任意文件夹里的 .js/.py 源脚本，
/// 支持编辑、分步执行、结果导出（供 AI 读取）。
/// 2026-12-03 完整版。

enum ScriptType { js, py }

class SourceFile {
  SourceFile({required this.path, required this.type, required this.name});
  final String path;
  final ScriptType type;
  final String name;

  String get ext => type == ScriptType.js ? '.js' : '.py';
}

class StepResult {
  StepResult({
    required this.step,
    required this.ok,
    required this.raw,
    required this.parsed,
    required this.error,
    required this.elapsedMs,
  });
  final String step;
  final bool ok;
  final String raw;
  final List<Map<String, String>> parsed;
  final String error;
  final int elapsedMs;

  Map<String, dynamic> toJson() => {
    'step': step,
    'ok': ok,
    'raw': raw,
    'parsed': parsed,
    'error': error,
    'elapsedMs': elapsedMs,
  };
}

/// 工作台控制器：文件浏览/读写、分步执行、结果导出。
class WorkbenchController {
  WorkbenchController({required this.repository});
  final AppRepository repository;

  String? folder;

  /// 选择本地源文件夹（目录选择器可能返回 URI，需校验）
  Future<String?> pickFolder() async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: '选择源文件夹');
    if (dir != null && dir.isNotEmpty) folder = dir;
    return folder;
  }

  /// 直接选脚本文件（多选）——绕开目录选择返回 URI 的问题。
  /// 返回加入的文件列表（复制路径到内部记录，folder 设为文件所在目录）。
  Future<List<SourceFile>> pickFiles() async {
    // SAF 选择器在部分 ROM 上可能卡住不弹——加超时防"点了没反应"。
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['js', 'py'],
    ).timeout(const Duration(seconds: 15), onTimeout: () => const <PlatformFile>[]);
    if (files == null || files.isEmpty) return const [];
    final out = <SourceFile>[];
    for (final f in files) {
      final p = f.path;
      if (p == null || p.isEmpty) continue;
      if (!File(p).existsSync()) continue; // URI 不是真实路径则跳过
      final lower = p.toLowerCase();
      out.add(SourceFile(
        path: p,
        type: lower.endsWith('.py') ? ScriptType.py : ScriptType.js,
        name: f.name,
      ));
    }
    _pickedFiles = out;
    if (out.isNotEmpty) {
      final idx = out.first.path.lastIndexOf(Platform.pathSeparator);
      if (idx > 0) folder = out.first.path.substring(0, idx);
    }
    return out;
  }

  List<SourceFile> _pickedFiles = const [];

  /// 用户选择的导出目录（独立，不跟随源文件夹）。
  String? _exportDir;
  String? get exportDir => _exportDir;

  /// 弹出目录选择器，设置导出目录。
  /// 返回 null 表示用户取消；选择器抛错时也返回 null（调用方回退固定目录）。
  Future<String?> pickExportDir() async {
    try {
      final dir = await FilePicker.getDirectoryPath(dialogTitle: '选择结果导出目录');
      if (dir != null && dir.isNotEmpty) _exportDir = dir;
      return _exportDir;
    } catch (_) {
      // 目录选择器不可用（部分 ROM/定制 file_picker 会静默失败）
      return null;
    }
  }

  /// 列出文件夹里的 .js/.py 文件
  List<SourceFile> listFiles() {
    // 优先用「选文件」模式加入的文件（可靠拿到真实路径）
    if (_pickedFiles.isNotEmpty) return _pickedFiles;
    if (folder == null) return const [];
    final dir = Directory(folder!);
    if (!dir.existsSync()) return const [];
    final out = <SourceFile>[];
    try {
      for (final f in dir.listSync()) {
        if (f is! File) continue;
        final lower = f.path.toLowerCase();
        if (lower.endsWith('.js')) {
          out.add(SourceFile(path: f.path, type: ScriptType.js,
              name: f.uri.pathSegments.last));
        } else if (lower.endsWith('.py')) {
          out.add(SourceFile(path: f.path, type: ScriptType.py,
              name: f.uri.pathSegments.last));
        }
      }
    } catch (_) {
      return const [];
    }
    out.sort((a, b) => a.name.compareTo(b.name));
    return out;
  }

  String read(SourceFile f) => File(f.path).readAsStringSync();
  void write(SourceFile f, String content) => File(f.path).writeAsStringSync(content);

  /// 分步执行：JS 走 jsSpiderRunScript，PY 走 PyBridge.call（直接传文件路径）。
  Future<StepResult> runStep({
    required SourceFile file,
    required String script,
    required String step, // home/category/search/detail/play
    String category = '',
    int page = 1,
    String query = '',
    String vodId = '',
    String flag = '',
    String playId = '',
  }) async {
    final sw = DateTime.now();
    try {
      Map<String, dynamic> result;
      if (file.type == ScriptType.js) {
        final op = switch (step) {
          'play' => 'player',
          'category' => 'category',
          _ => step,
        };
        result = await repository.jsSpiderRunScript(
          script, op,
          category: category, page: page, query: query,
          vodId: vodId, flag: flag, playId: playId,
        );
      } else {
        // PY：PyBridge.call 直接跑文件路径
        final pyAction = switch (step) {
          'category' => 'categories',
          'play' => 'resolve',
          _ => step,
        };
        final req = <String, dynamic>{
          'action': pyAction,
          if (pyAction == 'category' || pyAction == 'categories') ...{
            'id': category, 'page': page,
          },
          if (pyAction == 'search') ...{'keyword': query, 'page': page},
          if (pyAction == 'detail') 'ids': vodId,
          if (pyAction == 'resolve') ...{'flag': flag, 'id': playId},
        };
        result = await PyBridge.call(file.path, req);
      }
      final elapsed = DateTime.now().difference(sw).inMilliseconds;
      final parsed = _parseResult(result);
      return StepResult(
        step: step, ok: true,
        raw: jsonEncode(result),
        parsed: parsed,
        error: '', elapsedMs: elapsed,
      );
    } on AppFailure catch (e) {
      return StepResult(
        step: step, ok: false, raw: '',
        parsed: const [], error: '${e.message}（${e.code}）',
        elapsedMs: DateTime.now().difference(sw).inMilliseconds,
      );
    } catch (e) {
      return StepResult(
        step: step, ok: false, raw: '',
        parsed: const [], error: e.toString(),
        elapsedMs: DateTime.now().difference(sw).inMilliseconds,
      );
    }
  }

  /// 解析结果为可展示的条目列表（list 数组）。
  List<Map<String, String>> _parseResult(Map<String, dynamic> r) {
    final out = <Map<String, String>>[];
    Object? data = r['list'] ?? r['data'] ?? r['result'];
    if (data is String) {
      try { data = jsonDecode(data); } catch (_) {}
    }
    if (data is Map) {
      data = data['list'] ?? data['data'] ?? data;
    }
    if (data is List) {
      for (final item in data.take(50)) {
        if (item is Map) {
          out.add({
            for (final e in item.entries)
              e.key.toString(): e.value.toString(),
          });
        }
      }
    } else if (r.isNotEmpty) {
      out.add({for (final e in r.entries) e.key: e.value.toString()});
    }
    return out;
  }

  /// 校验脚本：JS 用工作台静态校验，PY 用 PyBridge.validate。
  Future<({bool ok, String message})> validate(SourceFile file, String script) async {
    if (file.type == ScriptType.py) {
      try {
        final v = await PyBridge.validate(script);
        if (v == null) {
          return (ok: true, message: 'Python 运行时不可用，跳过宿主校验（仅编辑保存）');
        }
        final msg = v.error.isNotEmpty
            ? v.error
            : (v.missing.isNotEmpty ? '缺少方法：${v.missing.join(", ")}' : '语法错误');
        return (ok: v.ok, message: v.ok ? 'Python 语法校验通过' : msg);
      } catch (e) {
        return (ok: false, message: e.toString());
      }
    }
    // JS 静态校验
    final errors = <String>[];
    for (final fn in ['playerContent', 'detailContent', 'homeContent']) {
      if (!RegExp(r'\b' + fn + r'\b').hasMatch(script)) {
        errors.add('缺少必需函数 $fn()');
      }
    }
    if (script.split('{').length != script.split('}').length) {
      errors.add('大括号不配对');
    }
    if (script.split('(').length != script.split(')').length) {
      errors.add('小括号不配对');
    }
    return (ok: errors.isEmpty, message: errors.isEmpty ? 'JS 静态校验通过' : errors.join('\n'));
  }

  /// 导出运行结果到文件（供 AI 读取）。用户可自行选择导出目录。
  Future<String> exportResults({
    required SourceFile file,
    required String script,
    required List<StepResult> results,
    required String exportDir,
  }) async {
    final dir = Directory(exportDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final safeName = file.name.replaceAll(RegExp(r'[^a-zA-Z0-9_\.]'), '_');
    // 2026-12-04：固定文件名 + 先删旧文件——SAF 授权目录对"覆盖
    // 已存在文件"报 errno 13，但删除通常放行；删掉旧的再写等于新建。
    final outPath = '${dir.path}${Platform.pathSeparator}$safeName.result.json';
    final target = File(outPath);
    if (target.existsSync()) {
      try {
        target.deleteSync();
      } catch (_) {
        // 删除也被拒（极少见）：降级用时间戳文件名，保证导出成功。
        final ts = DateTime.now().millisecondsSinceEpoch;
        final altPath =
            '${dir.path}${Platform.pathSeparator}$safeName.$ts.result.json';
        return _writePayload(altPath, file, script, results);
      }
    }
    return _writePayload(outPath, file, script, results);
  }

  String _writePayload(
    String outPath,
    SourceFile file,
    String script,
    List<StepResult> results,
  ) {
    final payload = {
      'sourceFile': file.path,
      'sourceName': file.name,
      'type': file.type.name,
      'script': script,
      'exportedAt': DateTime.now().toIso8601String(),
      'results': [for (final r in results) r.toJson()],
    };
    File(outPath).writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    return outPath;
  }
}
