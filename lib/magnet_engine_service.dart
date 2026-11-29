import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'net_resilience/github_mirror.dart';

/// P2P 磁力引擎的壳侧服务（2026-11-28 第一步）。
///
/// 引擎本体是按需下载的 Go .so（anacrolix/torrent，MPL-2.0），
/// 不走 .idjplugin 体系：市场里单开「引擎」类条目，一键直装
/// （下载 zip → 验包哈希 → 解压 → 逐文件验 sha256 → 落 App
/// 私有目录 engines/magnet/<版本>/），可开关、可卸载。
/// 运行时由 :magnet 独立进程承载（主进程已载 Go 核，两个 Go
/// 运行时不能同进程），壳只经本机回环 HTTP 与引擎说话。
/// 引擎未装/未开时磁力照旧只走 115（见 actress_magnet_play），
/// 本服务的一切失败都不许影响 115 链。

/// 开关偏好键（设计定版键名，独立于插件线）。
const String kMagnetEngineEnabledPrefsKey = 'magnetEngineEnabledV1';

/// 已装版本偏好键。
const String kMagnetEngineVersionPrefsKey = 'magnetEngineVersionV1';

/// 引擎索引地址偏好键（可在外部改，默认走 moytv 仓 engines 分支）。
const String kMagnetEngineIndexUrlPrefsKey = 'magnetEngineIndexUrlV1';

/// 默认引擎索引：与插件索引同仓不同分支（发布动作见
/// scripts/build_magnet_engine.py 的说明）。
const String kMagnetEngineDefaultIndexUrl =
    'https://raw.githubusercontent.com/hoyittvggfh45/moytv/engines/index.json';

/// 本步只出 arm64 包（与安装包 abi 口径一致）。
const String kMagnetEngineAbi = 'arm64-v8a';

/// 引擎包内单个文件的登记（engine.json 的 files 一项）。
class MagnetEnginePackFile {
  const MagnetEnginePackFile({
    required this.abi,
    required this.file,
    required this.sha256,
    required this.size,
  });

  factory MagnetEnginePackFile.fromJson(Map<String, dynamic> json) =>
      MagnetEnginePackFile(
        abi: (json['abi'] ?? '').toString(),
        file: (json['file'] ?? '').toString(),
        sha256: (json['sha256'] ?? '').toString().toLowerCase(),
        size: (json['size'] as num?)?.toInt() ?? 0,
      );

  final String abi;

  /// 包内相对路径，如 arm64-v8a/libmagnet_engine.so。
  final String file;
  final String sha256;
  final int size;
}

/// 引擎包清单（zip 根目录的 engine.json）。
class MagnetEnginePack {
  const MagnetEnginePack({
    required this.id,
    required this.name,
    required this.version,
    required this.minAppVersion,
    required this.files,
    this.description = '',
  });

  factory MagnetEnginePack.fromJson(Map<String, dynamic> json) =>
      MagnetEnginePack(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        version: (json['version'] ?? '').toString(),
        minAppVersion: (json['minAppVersion'] as num?)?.toInt() ?? 0,
        description: (json['description'] ?? '').toString(),
        files: [
          for (final item in (json['files'] as List? ?? const []))
            if (item is Map<String, dynamic>)
              MagnetEnginePackFile.fromJson(item),
        ],
      );

  final String id;
  final String name;
  final String version;

  /// 要求的最低 App 安装序号（versionCode）；高于当前不许装。
  final int minAppVersion;
  final String description;
  final List<MagnetEnginePackFile> files;

  MagnetEnginePackFile? fileForAbi(String abi) {
    for (final file in files) {
      if (file.abi == abi) return file;
    }
    return null;
  }

  bool get isValid =>
      id == 'magnet' && version.isNotEmpty && files.isNotEmpty;
}

/// 远程引擎索引里的一条（与插件索引分开，格式自有）。
class MagnetEngineCatalogEntry {
  const MagnetEngineCatalogEntry({
    required this.id,
    required this.name,
    required this.version,
    required this.url,
    this.sha256 = '',
    this.size = 0,
    this.description = '',
  });

  factory MagnetEngineCatalogEntry.fromJson(Map<String, dynamic> json) =>
      MagnetEngineCatalogEntry(
        id: (json['id'] ?? '').toString(),
        name: (json['name'] ?? '').toString(),
        version: (json['version'] ?? '').toString(),
        url: (json['url'] ?? '').toString(),
        sha256: (json['sha256'] ?? '').toString().toLowerCase(),
        size: (json['size'] as num?)?.toInt() ?? 0,
        description: (json['description'] ?? '').toString(),
      );

  final String id;
  final String name;
  final String version;

  /// 引擎包 zip 的下载地址。
  final String url;

  /// zip 整体的 sha256（下载后先验它，再验包内逐文件）。
  final String sha256;
  final int size;
  final String description;

  bool get isValid => id == 'magnet' && version.isNotEmpty && url.isNotEmpty;
}

/// 解析引擎索引 JSON：顶层 Map、`engines` 为 List，不合格跳过。
List<MagnetEngineCatalogEntry> parseMagnetEngineIndex(String raw) {
  dynamic decoded;
  try {
    decoded = jsonDecode(raw);
  } catch (_) {
    return const [];
  }
  if (decoded is! Map<String, dynamic>) return const [];
  final engines = decoded['engines'];
  if (engines is! List) return const [];
  return [
    for (final item in engines)
      if (item is Map<String, dynamic>)
        MagnetEngineCatalogEntry.fromJson(item),
  ].where((entry) => entry.isValid).toList();
}

/// 拉取引擎索引（30 秒超时，与插件市场同口径）。
/// 索引在 GitHub raw 上：直连失败自动改走 jsDelivr 镜像兜底
/// （网络兜底设置，默认开）。
Future<List<MagnetEngineCatalogEntry>> fetchMagnetEngineIndex(
  String url, {
  http.Client? client,
}) async {
  final response = await httpGetWithMirrorFallback(
    Uri.parse(url),
    client: client,
  );
  return parseMagnetEngineIndex(utf8.decode(response.bodyBytes));
}

/// 引擎安装结果：成功带版本号，失败带中文原因。
class MagnetEngineInstallResult {
  const MagnetEngineInstallResult._(this.ok, {this.version = '', this.message = ''});

  factory MagnetEngineInstallResult.success(String version) =>
      MagnetEngineInstallResult._(true, version: version);

  factory MagnetEngineInstallResult.failure(String message) =>
      MagnetEngineInstallResult._(false, message: message);

  final bool ok;
  final String version;
  final String message;
}

/// 引擎的落盘与登记：私有目录 engines/magnet/<版本>/，
/// 偏好里记已装版本与开关。目录与偏好可注入，方便单测。
class MagnetEngineStore {
  MagnetEngineStore({Future<Directory> Function()? rootDir})
    : _rootDir = rootDir ?? _defaultRootDir;

  final Future<Directory> Function() _rootDir;

  static Future<Directory> _defaultRootDir() async {
    final support = await getApplicationSupportDirectory();
    return Directory(path.join(support.path, 'engines', 'magnet'));
  }

  Future<Directory> versionDir(String version) async =>
      Directory(path.join((await _rootDir()).path, version));

  /// 已装版本：偏好有记录且引擎文件真在盘上才算（盘上没了
  /// 按没装走，自愈，不让登记骗过判定层）。
  Future<String?> installedVersion() async {
    final preferences = await SharedPreferences.getInstance();
    final version = preferences.getString(kMagnetEngineVersionPrefsKey);
    if (version == null || version.isEmpty) return null;
    final file = await engineSoFile(version);
    if (file == null || !await file.exists()) return null;
    return version;
  }

  /// 引擎 .so 在已装版本目录里的位置（包内相对路径是定版的
  /// arm64-v8a/libmagnet_engine.so，与打包脚本一致）。
  Future<File?> engineSoFile([String? version]) async {
    final v = version ?? await installedVersion();
    if (v == null) return null;
    return File(
      path.join(
        (await versionDir(v)).path,
        kMagnetEngineAbi,
        'libmagnet_engine.so',
      ),
    );
  }

  Future<bool> isEnabled() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getBool(kMagnetEngineEnabledPrefsKey) ?? false;
  }

  Future<void> setEnabled(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(kMagnetEngineEnabledPrefsKey, enabled);
  }

  /// 装一个引擎包（zip 字节）：验包哈希 → 解压 → 读 engine.json
  /// → 逐文件验 sha256 → 先落临时目录、全验过再换名就位 →
  /// 记版本、默认打开开关。任一步失败整单拒绝、不留半成品。
  Future<MagnetEngineInstallResult> installFromZipBytes(
    List<int> bytes, {
    String expectedZipSha256 = '',
    int currentAppVersion = 0,
  }) async {
    if (expectedZipSha256.isNotEmpty &&
        sha256.convert(bytes).toString() != expectedZipSha256) {
      return MagnetEngineInstallResult.failure('引擎包校验失败（包哈希对不上），已拒绝安装');
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      return MagnetEngineInstallResult.failure('引擎包解不开（不是有效的 zip 包）');
    }
    final manifestFile = archive.findFile('engine.json');
    if (manifestFile == null) {
      return MagnetEngineInstallResult.failure('引擎包里没有 engine.json，不是引擎包');
    }
    final MagnetEnginePack pack;
    try {
      pack = MagnetEnginePack.fromJson(
        jsonDecode(utf8.decode(manifestFile.content)) as Map<String, dynamic>,
      );
    } catch (_) {
      return MagnetEngineInstallResult.failure('引擎包清单读不懂，已拒绝安装');
    }
    if (!pack.isValid) {
      return MagnetEngineInstallResult.failure('引擎包清单不合格，已拒绝安装');
    }
    if (currentAppVersion > 0 && pack.minAppVersion > currentAppVersion) {
      return MagnetEngineInstallResult.failure(
        '这个引擎版本要求更新的 App（最低序号 ${pack.minAppVersion}），当前装不了',
      );
    }
    final root = await _rootDir();
    await root.create(recursive: true);
    final tmpDir = Directory(path.join(root.path, '.tmp-${pack.version}'));
    if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    await tmpDir.create(recursive: true);
    try {
      for (final packFile in pack.files) {
        final entry = archive.findFile(packFile.file);
        if (entry == null) {
          return MagnetEngineInstallResult.failure(
            '引擎包里缺文件 ${packFile.file}，已拒绝安装',
          );
        }
        final content = entry.content;
        if (packFile.size > 0 && content.length != packFile.size) {
          return MagnetEngineInstallResult.failure(
            '引擎文件大小对不上（${packFile.file}），已拒绝安装',
          );
        }
        if (packFile.sha256.isNotEmpty &&
            sha256.convert(content).toString() != packFile.sha256) {
          return MagnetEngineInstallResult.failure(
            '引擎文件校验失败（${packFile.file}），已拒绝安装',
          );
        }
        final target = File(path.join(tmpDir.path, packFile.file));
        await target.parent.create(recursive: true);
        await target.writeAsBytes(content, flush: true);
      }
      final licenses = archive.findFile('LICENSES.txt');
      if (licenses != null) {
        await File(
          path.join(tmpDir.path, 'LICENSES.txt'),
        ).writeAsBytes(licenses.content, flush: true);
      }
      final target = await versionDir(pack.version);
      if (await target.exists()) await target.delete(recursive: true);
      await tmpDir.rename(target.path);
    } finally {
      if (await tmpDir.exists()) await tmpDir.delete(recursive: true);
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(kMagnetEngineVersionPrefsKey, pack.version);
    await preferences.setBool(kMagnetEngineEnabledPrefsKey, true);
    return MagnetEngineInstallResult.success(pack.version);
  }

  /// 卸载：删引擎目录、清登记、关开关（停进程由服务层先做）。
  Future<void> uninstall() async {
    final root = await _rootDir();
    if (await root.exists()) await root.delete(recursive: true);
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(kMagnetEngineVersionPrefsKey);
    await preferences.setBool(kMagnetEngineEnabledPrefsKey, false);
  }
}

/// 引擎回环端点：:magnet 进程把启动结果写进
/// filesDir/magnet_engine/endpoint.json，壳读它找到服务。
class MagnetEngineEndpoint {
  const MagnetEngineEndpoint({
    required this.port,
    required this.token,
    this.pid = 0,
  });

  factory MagnetEngineEndpoint.fromJson(Map<String, dynamic> json) =>
      MagnetEngineEndpoint(
        port: (json['port'] as num?)?.toInt() ?? 0,
        token: (json['token'] ?? '').toString(),
        pid: (json['pid'] as num?)?.toInt() ?? 0,
      );

  final int port;
  final String token;
  final int pid;

  String get base => 'http://127.0.0.1:$port';

  bool get isValid => port > 0 && token.isNotEmpty;
}

/// 平台桥抽象（生产实现走 MethodChannel，测试可注入假实现）。
abstract class MagnetEnginePlatform {
  /// 主进程与 :magnet 进程共用的 filesDir 绝对路径。
  Future<String> filesDir();

  Future<void> startService({
    required String enginePath,
    required String configJson,
  });

  Future<void> stopService();
}

class MethodChannelMagnetEnginePlatform implements MagnetEnginePlatform {
  const MethodChannelMagnetEnginePlatform();

  static const MethodChannel _channel = MethodChannel('moyi/magnet_engine');

  @override
  Future<String> filesDir() async =>
      await _channel.invokeMethod<String>('filesDir') ?? '';

  @override
  Future<void> startService({
    required String enginePath,
    required String configJson,
  }) => _channel.invokeMethod<void>('startService', {
    'enginePath': enginePath,
    'configJson': configJson,
  });

  @override
  Future<void> stopService() => _channel.invokeMethod<void>('stopService');
}

/// 引擎任务状态（与引擎 /status 的 state 一一对应）。
enum MagnetEngineTaskState { parsing, buffering, ready, failed, unknown }

MagnetEngineTaskState magnetEngineTaskStateOf(String raw) => switch (raw) {
  'parsing' => MagnetEngineTaskState.parsing,
  'buffering' => MagnetEngineTaskState.buffering,
  'ready' => MagnetEngineTaskState.ready,
  'failed' => MagnetEngineTaskState.failed,
  _ => MagnetEngineTaskState.unknown,
};

class MagnetEngineTaskStatus {
  const MagnetEngineTaskStatus({
    required this.state,
    this.peers = 0,
    this.speedBps = 0,
    this.downloaded = 0,
    this.total = 0,
    this.fileName = '',
    this.fileSize = 0,
  });

  factory MagnetEngineTaskStatus.fromJson(Map<String, dynamic> json) =>
      MagnetEngineTaskStatus(
        state: magnetEngineTaskStateOf((json['state'] ?? '').toString()),
        peers: (json['peers'] as num?)?.toInt() ?? 0,
        speedBps: (json['speedBps'] as num?)?.toInt() ?? 0,
        downloaded: (json['downloaded'] as num?)?.toInt() ?? 0,
        total: (json['total'] as num?)?.toInt() ?? 0,
        fileName: (json['fileName'] ?? '').toString(),
        fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      );

  final MagnetEngineTaskState state;
  final int peers;
  final int speedBps;
  final int downloaded;
  final int total;
  final String fileName;
  final int fileSize;
}

/// 引擎回环客户端接口（判定层只依赖它，可注入假实现单测）。
abstract class MagnetEngineClient {
  Future<bool> health();

  /// 加一条磁力，返回任务 id（infohash 十六进制）；失败回 null。
  /// peers 只供本机联调/诊断，产品路径不传。
  Future<String?> addMagnet(String magnet, {List<String> peers = const []});

  Future<MagnetEngineTaskStatus?> status(String taskId);

  Future<void> stopTask(String taskId);

  /// 递给播放器的回环流地址（令牌走查询参数，播放器不用改头）。
  String playUrl(String taskId);
}

class HttpMagnetEngineClient implements MagnetEngineClient {
  HttpMagnetEngineClient(this.endpoint, {http.Client? client})
    : _client = client ?? http.Client();

  final MagnetEngineEndpoint endpoint;
  final http.Client _client;

  Map<String, String> get _headers => {'X-Engine-Token': endpoint.token};

  @override
  Future<bool> health() async {
    try {
      final response = await _client
          .get(Uri.parse('${endpoint.base}/health'), headers: _headers)
          .timeout(const Duration(seconds: 3));
      if (response.statusCode != 200) return false;
      final decoded = jsonDecode(response.body);
      return decoded is Map && decoded['ok'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> addMagnet(
    String magnet, {
    List<String> peers = const [],
  }) async {
    try {
      final response = await _client
          .post(
            Uri.parse('${endpoint.base}/add'),
            headers: {..._headers, 'Content-Type': 'application/json'},
            body: jsonEncode({'magnet': magnet, 'peers': peers}),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is Map && decoded['ok'] == true) {
        final task = (decoded['task'] ?? '').toString();
        return task.isEmpty ? null : task;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<MagnetEngineTaskStatus?> status(String taskId) async {
    try {
      final response = await _client
          .get(
            Uri.parse('${endpoint.base}/status?task=$taskId'),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) {
        return MagnetEngineTaskStatus.fromJson(decoded);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> stopTask(String taskId) async {
    try {
      await _client
          .post(
            Uri.parse('${endpoint.base}/stop'),
            headers: {..._headers, 'Content-Type': 'application/json'},
            body: jsonEncode({'task': taskId}),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // 停任务失败不拦任何事：进程停掉时任务自然全清。
    }
  }

  @override
  String playUrl(String taskId) =>
      '${endpoint.base}/play/$taskId?token=${endpoint.token}';
}

/// 引擎生命周期：拉起 :magnet 进程、等端点文件、健康检查；
/// 一切失败回 null 并把中文原因记在 lastError，不抛给上层。
class MagnetEngineService {
  MagnetEngineService({
    MagnetEngineStore? store,
    MagnetEnginePlatform? platform,
    Future<void> Function(Duration)? delay,
    http.Client? httpClient,
  }) : _store = store ?? MagnetEngineStore(),
       _platform = platform ?? const MethodChannelMagnetEnginePlatform(),
       _delay = delay ?? Future.delayed,
       _httpClient = httpClient;

  final MagnetEngineStore _store;
  final MagnetEnginePlatform _platform;
  final Future<void> Function(Duration) _delay;
  final http.Client? _httpClient;

  String lastError = '';
  String? _filesDirCache;

  MagnetEngineStore get store => _store;

  Future<String> _filesDir() async {
    final cached = _filesDirCache;
    if (cached != null && cached.isNotEmpty) return cached;
    final dir = await _platform.filesDir();
    _filesDirCache = dir;
    return dir;
  }

  File _endpointFile(String filesDir) =>
      File(path.join(filesDir, 'magnet_engine', 'endpoint.json'));

  File _errorFile(String filesDir) =>
      File(path.join(filesDir, 'magnet_engine', 'error.json'));

  Future<MagnetEngineEndpoint?> readEndpoint() async {
    try {
      final file = _endpointFile(await _filesDir());
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        final endpoint = MagnetEngineEndpoint.fromJson(decoded);
        return endpoint.isValid ? endpoint : null;
      }
    } catch (_) {
      // 端点文件读不通按没起来走。
    }
    return null;
  }

  Future<String?> readError() async {
    try {
      final file = _errorFile(await _filesDir());
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map && decoded['error'] != null) {
        return decoded['error'].toString();
      }
    } catch (_) {}
    return null;
  }

  MagnetEngineClient clientFor(MagnetEngineEndpoint endpoint) =>
      HttpMagnetEngineClient(endpoint, client: _httpClient);

  /// 进程级单飞的一趟「确保在跑」：预热与点击播放并发时共享
  /// 同一趟，startService 只发一次；这一趟完结即清，进程后续
  /// 死掉时下一趟重新走全程（内含健康快路，不重复拉进程）。
  static Future<MagnetEngineEndpoint?>? _ensureInflight;
  static MagnetEngineService? _ensureOwner;

  /// 确保引擎在跑：已装且开关开才动作；已有健康端点直接用；
  /// 否则拉起进程、轮询端点文件（约 10 秒）、再按尖刺兜底
  /// 条件 2 做 3 次健康检查（每次间隔 1 秒）。失败回 null。
  Future<MagnetEngineEndpoint?> ensureRunning() async {
    final inflight = _ensureInflight;
    if (inflight != null) {
      final owner = _ensureOwner;
      final endpoint = await inflight;
      if (endpoint == null && lastError.isEmpty) {
        final ownerError = owner?.lastError ?? '';
        if (ownerError.isNotEmpty) lastError = ownerError;
      }
      return endpoint;
    }
    final future = _ensureRunningImpl().then<MagnetEngineEndpoint?>(
      (endpoint) => endpoint,
      onError: (_) => null,
    );
    _ensureInflight = future;
    _ensureOwner = this;
    try {
      return await future;
    } finally {
      if (identical(_ensureInflight, future)) {
        _ensureInflight = null;
        _ensureOwner = null;
      }
    }
  }

  Future<MagnetEngineEndpoint?> _ensureRunningImpl() async {
    lastError = '';
    final soFile = await _store.engineSoFile();
    if (soFile == null) {
      lastError = 'P2P 引擎还没装';
      return null;
    }
    if (!await _store.isEnabled()) {
      lastError = 'P2P 引擎开关没开';
      return null;
    }
    final existing = await readEndpoint();
    if (existing != null && await clientFor(existing).health()) {
      return existing;
    }
    final filesDir = await _filesDir();
    if (filesDir.isEmpty) {
      lastError = '拿不到应用私有目录';
      return null;
    }
    // 先清旧端点/错误文件，避免轮询读到上一个进程的残留。
    try {
      await _endpointFile(filesDir).delete();
    } catch (_) {}
    try {
      await _errorFile(filesDir).delete();
    } catch (_) {}
    final dataDir = Directory(
      path.join(filesDir, 'magnet_engine', 'data'),
    );
    await dataDir.create(recursive: true);
    try {
      await _platform.startService(
        enginePath: soFile.path,
        configJson: jsonEncode({'dataDir': dataDir.path, 'uploadKBs': 512}),
      );
    } catch (error) {
      lastError = '引擎进程拉起失败：$error';
      return null;
    }
    MagnetEngineEndpoint? endpoint;
    for (var i = 0; i < 50; i++) {
      endpoint = await readEndpoint();
      if (endpoint != null) break;
      final error = await readError();
      if (error != null && error.isNotEmpty) {
        lastError = error;
        return null;
      }
      await _delay(const Duration(milliseconds: 200));
    }
    if (endpoint == null) {
      lastError = '引擎进程没起来（等端点超时）';
      return null;
    }
    final client = clientFor(endpoint);
    for (var i = 0; i < 3; i++) {
      if (await client.health()) return endpoint;
      await _delay(const Duration(seconds: 1));
    }
    lastError = '引擎回环服务无响应';
    return null;
  }

  /// 停引擎进程（开关关/卸载时调用）。
  Future<void> stop() async {
    try {
      await _platform.stopService();
    } catch (_) {
      // 停不掉不拦：进程随 App 退出自然清。
    }
  }
}

/// 播前预热（2026-11-30，Yumilo 回环预热吸收）：详情页已确认
/// 这部作品有磁力线、且引擎装好开着时，在用户点播放之前先把
/// :magnet 进程拉起来探活——点播时 ensureRunning 走「端点在
/// 且健康」的快路，跳过拉进程＋轮询端点＋多轮健康检查整段。
/// 只拉进程、不预下载任何内容；失败全程静默（点播时照常走
/// 原冷启路兜底）；与点播并发时经 ensureRunning 的进程级单
/// 飞共享同一趟，不重复拉进程。进程拉起后不随页面退出停
/// （stop 只在关开关/卸载时调），后续点播一直复用。
void prewarmMagnetEngine() {
  unawaited(_prewarmMagnetEngine());
}

Future<void> _prewarmMagnetEngine() async {
  try {
    final store = MagnetEngineStore();
    if (await store.engineSoFile() == null) return;
    if (!await store.isEnabled()) return;
    await MagnetEngineService(store: store).ensureRunning();
  } catch (_) {
    // 预热失败不拦任何事：点播路径自有冷启兜底。
  }
}
