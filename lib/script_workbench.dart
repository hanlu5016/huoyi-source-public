import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';

import '../core_bridge.dart' show AppRepository, AppFailure;
import '../py_bridge.dart' show PyBridge;

/// 脚本工作台：管理任意文件夹里的 .js/.py 源脚本，
/// 支持编辑、分步执行、结果导出（供 AI 读取）。
/// 2026-12-03 完整版。

enum ScriptType { js, py, xbpq }

class SourceFile {
  SourceFile({required this.path, required this.type, required this.name});
  final String path;
  final ScriptType type;
  final String name;

  String get ext => switch (type) {
    ScriptType.js => '.js',
    ScriptType.py => '.py',
    ScriptType.xbpq => '.json',
  };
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
      allowedExtensions: ['js', 'py', 'json'],
    ).timeout(const Duration(seconds: 15), onTimeout: () => const <PlatformFile>[]);
    if (files == null || files.isEmpty) return const [];
    final out = <SourceFile>[];
    for (final f in files) {
      final p = f.path;
      if (p == null || p.isEmpty) continue;
      if (!File(p).existsSync()) continue; // URI 不是真实路径则跳过
      final lower = p.toLowerCase();
      final t2 = lower.endsWith('.py')
          ? ScriptType.py
          : (lower.endsWith('.json') ? ScriptType.xbpq : ScriptType.js);
      out.add(SourceFile(path: p, type: t2, name: f.name));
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
        } else if (lower.endsWith('.json')) {
          out.add(SourceFile(path: f.path, type: ScriptType.xbpq,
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
      if (file.type == ScriptType.xbpq) {
        // XBPQ 规则：用规则引擎试跑（previewCustomRule 抓一页列表）
        final items = await repository.previewCustomRule(
          name: file.name.replaceAll(RegExp(r'\.json$'), ''),
          base: '',
          rule: script,
          kind: '',
        );
        final elapsed = DateTime.now().difference(sw).inMilliseconds;
        return StepResult(
          step: step,
          ok: items.isNotEmpty,
          raw: const JsonEncoder.withIndent('  ').convert(items),
          parsed: items,
          error: items.isEmpty ? '规则试跑未取到条目（检查分类url/数组锚点）' : '',
          elapsedMs: elapsed,
        );
      }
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
    if (file.type == ScriptType.xbpq) {
      try {
        final r = await repository.validateCustomRule(
          name: file.name.replaceAll(RegExp(r'\.json$'), ''),
          base: '',
          rule: script,
          kind: '',
        );
        return (ok: true, message: 'XBPQ 规则校验通过：${r['name'] ?? ''}');
      } catch (e) {
        return (ok: false, message: '规则校验失败：$e');
      }
    }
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

  /// 2026-12-04：新建脚本——在导出目录（或指定目录）生成模板文件。
  /// 返回新建的文件；目录不可写时抛异常由 UI 提示。
  SourceFile createScript({
    required ScriptType type,
    required String name,
    required String baseUrl,
    String? dir,
  }) {
    final targetDir = dir ?? _exportDir ?? folder;
    if (targetDir == null || targetDir.isEmpty) {
      throw StateError('请先选择保存目录');
    }
    final d = Directory(targetDir);
    if (!d.existsSync()) d.createSync(recursive: true);
    var safe = name.trim().isEmpty ? '新源' : name.trim();
    safe = safe.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final ext = switch (type) {
      ScriptType.js => '.js',
      ScriptType.py => '.py',
      ScriptType.xbpq => '.json',
    };
    if (!safe.toLowerCase().endsWith(ext)) safe += ext;
    final f = File('${d.path}${Platform.pathSeparator}$safe');
    if (f.existsSync()) {
      throw StateError('文件已存在：$safe');
    }
    final content = switch (type) {
      ScriptType.js => jsSpiderTemplate(baseUrl),
      ScriptType.py => pySpiderTemplate(baseUrl),
      ScriptType.xbpq => xbpqRuleTemplate(baseUrl),
    };
    f.writeAsStringSync(content);
    final sf = SourceFile(path: f.path, type: type,
        name: f.uri.pathSegments.last);
    _pickedFiles = [..._pickedFiles, sf];
    return sf;
  }

  /// JS 蜘蛛模板（TVBox 协议骨架，含 home/category/detail/search/play）。
  static String jsSpiderTemplate(String baseUrl) {
    final base = baseUrl.trim().isEmpty ? 'https://example.com' : baseUrl.trim();
    return '''// JS 蜘蛛模板（自动生成，2026-12-04）
// 改 BASE 和注释里的选择器即可；工作台可分步测试。
var X = {};
X.MV = 'myspider';
X.BASE = '$base';
X.UA = 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36';

X._headers = function () {
  return {'User-Agent': X.UA, 'Referer': X.BASE + '/'};
};

X._get = function (url) {
  try {
    var r = req(url, {headers: X._headers()});
    if (!r || r.code !== 200) return '';
    return r.content || '';
  } catch (e) { return ''; }
};

// 首页分类（按站点实际改）
X.homeContent = function () {
  return JSON.stringify({
    class: [
      {type_id: '1', type_name: '电影'},
      {type_id: '2', type_name: '电视剧'}
    ],
    list: []
  });
};

X.homeVodContent = function () { return JSON.stringify({list: []}); };

// 分类列表：按站点 HTML 结构改正则
X.categoryContent = function (tid, pg, filter, extend) {
  var url = X.BASE + '/list/' + tid + '/' + pg + '.html';
  var html = X._get(url);
  var list = [];
  // 示例正则：<a href="/detail/123.html" title="片名">
  var re = /<a\\s[^>]*href="(\\/detail\\/\\d+\\.html)"[^>]*title="([^"]+)"/gi, m;
  while ((m = re.exec(html))) {
    list.push({vod_id: m[1], vod_name: m[2], vod_pic: ''});
  }
  return JSON.stringify({list: list, page: pg, pagecount: 999});
};

X.searchContent = function (kw, quick, pg) {
  var html = X._get(X.BASE + '/search?wd=' + encodeURIComponent(kw));
  var list = [];
  var re = /<a\\s[^>]*href="(\\/detail\\/\\d+\\.html)"[^>]*title="([^"]+)"/gi, m;
  while ((m = re.exec(html))) list.push({vod_id: m[1], vod_name: m[2]});
  return JSON.stringify({list: list});
};

// 详情：返回剧集列表（vod_play_url 格式：标题\$链接#标题\$链接）
X.detailContent = function (ids) {
  var id = ids && ids[0] ? String(ids[0]) : String(ids || '');
  var html = X._get(id.indexOf('http') === 0 ? id : X.BASE + id);
  var name = '';
  var nm = /<h1[^>]*>([^<]+)<\\/h1>/i.exec(html);
  if (nm) name = nm[1].trim();
  var eps = [];
  var re = /<a\\s[^>]*href="([^"]*play[^"]*)"[^>]*>([^<]+)<\\/a>/gi, m;
  while ((m = re.exec(html))) {
    eps.push((m[2] || '').trim() + '\$' + m[1]);
  }
  return JSON.stringify({
    list: [{
      vod_id: id, vod_name: name, vod_pic: '',
      vod_play_from: 'web', vod_play_url: eps.join('#')
    }]
  });
};

// 播放：返回直链或让播放器嗅探
X.playerContent = function (flag, id, flags) {
  return JSON.stringify({parse: 0, playUrl: id, url: id});
};

if (typeof module !== 'undefined' && module.exports) module.exports = X;
else globalThis.spider = X;
''';
  }

  /// PY 蜘蛛模板（CatVod 协议骨架）。
  static String pySpiderTemplate(String baseUrl) {
    final base = baseUrl.trim().isEmpty ? 'https://example.com' : baseUrl.trim();
    return '''# PY 蜘蛛模板（自动生成，2026-12-04）
# 改 BASE 和解析逻辑即可；工作台可分步测试。
import json
import re
import urllib.parse
import urllib.request

try:
    from base.spider import BaseSpider
except Exception:
    try:
        from spider import BaseSpider
    except Exception:
        class BaseSpider:
            pass


class Spider(BaseSpider):
    BASE = '$base'
    UA = ('Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
          'Chrome/120.0 Mobile Safari/537.36')

    def getName(self):
        return "MySpider"

    def getDependence(self):
        return []

    def init(self, extend=""):
        pass

    def _get(self, url, headers=None):
        h = {'User-Agent': self.UA, 'Referer': self.BASE + '/'}
        if headers:
            h.update(headers)
        try:
            req = urllib.request.Request(url, headers=h)
            with urllib.request.urlopen(req, timeout=15) as r:
                raw = r.read()
                try:
                    return raw.decode('utf-8')
                except Exception:
                    return raw.decode('gbk', 'ignore')
        except Exception:
            return ''

    def homeContent(self, filter=False):
        return {'class': [
            {'type_id': '1', 'type_name': '电影'},
            {'type_id': '2', 'type_name': '电视剧'},
        ], 'list': []}

    def homeVideoContent(self):
        return {'list': []}

    def categoryContent(self, tid, pg, filter, extend):
        url = self.BASE + '/list/%s/%s.html' % (tid, pg)
        html = self._get(url)
        items = []
        for m in re.finditer(r'<a\\s[^>]*href="(/detail/\\d+\\.html)"[^>]*title="([^"]+)"', html):
            items.append({
                'vod_id': m.group(1),
                'vod_name': m.group(2),
                'vod_pic': '',
            })
        return {'list': items, 'page': pg, 'pagecount': 999}

    def searchContent(self, key, quick=False, pg='1'):
        html = self._get(self.BASE + '/search?wd=' + urllib.parse.quote(key))
        items = []
        for m in re.finditer(r'<a\\s[^>]*href="(/detail/\\d+\\.html)"[^>]*title="([^"]+)"', html):
            items.append({'vod_id': m.group(1), 'vod_name': m.group(2)})
        return {'list': items}

    def detailContent(self, ids):
        vid = ids[0] if isinstance(ids, list) and ids else str(ids)
        url = vid if vid.startswith('http') else self.BASE + vid
        html = self._get(url)
        name = ''
        nm = re.search(r'<h1[^>]*>([^<]+)</h1>', html)
        if nm:
            name = nm.group(1).strip()
        eps = []
        for m in re.finditer(r'<a\\s[^>]*href="([^"]*play[^"]*)"[^>]*>([^<]+)</a>', html):
            eps.append('%s\$%s' % ((m.group(2) or '').strip(), m.group(1)))
        return {'list': [{
            'vod_id': vid, 'vod_name': name, 'vod_pic': '',
            'vod_play_from': 'web', 'vod_play_url': '#'.join(eps),
        }]}

    def playerContent(self, flag, vid, vipFlags=None):
        return {'parse': 0, 'url': vid, 'header': ''}
''';

  /// XBPQ 规则模板（JSON）。改主页url/分类/数组即可；工作台可校验试跑。
  static String xbpqRuleTemplate(String baseUrl) {
    final base = baseUrl.trim().isEmpty ? 'https://example.com/' : baseUrl.trim();
    final withSlash = base.endsWith('/') ? base : '$base/';
    return const JsonEncoder.withIndent('  ').convert({
      '主页url': withSlash,
      '分类': r'全部$1',
      '分类url': '${withSlash}list/{cateId}/{catePg}.html',
      '数组': r'class="item"&&</a>||<li&&</li>',
      '标题': r'title="&&"',
      '链接': r'href="&&"',
      '图片': r'data-original="&&"||data-src="&&"||src="&&"',
      '副标题': r'class="note">&&</div>',
      '详情url': '${withSlash}detail/{id}.html',
      '播放数组': r"mac_url='&&'||<li&&</li>",
      '播放列表': '#',
      '播放标题': r'&&$',
      '播放链接': r'$&&',
    });
  }
  }
}
