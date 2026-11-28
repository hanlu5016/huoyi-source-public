import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyi/magnet_engine_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

/// 现场造一个引擎包：engine.json 的逐文件哈希按真实内容算。
List<int> _buildPackZip({
  String version = '1.0.0',
  int minAppVersion = 0,
  List<int>? soBytes,
  bool tamperSoHash = false,
  bool includeManifest = true,
}) {
  final so = soBytes ?? utf8.encode('FAKE-SO-BYTES');
  final licenses = utf8.encode('FAKE LICENSES');
  final manifest = <String, dynamic>{
    'id': 'magnet',
    'version': version,
    'minAppVersion': minAppVersion,
    'files': [
      {
        'abi': 'arm64-v8a',
        'file': 'arm64-v8a/libmagnet_engine.so',
        'size': so.length,
        'sha256': tamperSoHash ? _sha([1, 2, 3]) : _sha(so),
      },
      {
        'abi': '',
        'file': 'LICENSES.txt',
        'size': licenses.length,
        'sha256': _sha(licenses),
      },
    ],
  };
  final manifestBytes = utf8.encode(jsonEncode(manifest));
  final archive = Archive();
  if (includeManifest) {
    archive.addFile(
      ArchiveFile('engine.json', manifestBytes.length, manifestBytes),
    );
  }
  archive.addFile(
    ArchiveFile('arm64-v8a/libmagnet_engine.so', so.length, so),
  );
  archive.addFile(ArchiveFile('LICENSES.txt', licenses.length, licenses));
  return ZipEncoder().encode(archive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MagnetEngineStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('magnet_engine_test_');
    store = MagnetEngineStore(
      rootDir: () async =>
          Directory(p.join(tempDir.path, 'engines', 'magnet')),
    );
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('MagnetEngineStore 装包链', () {
    test('装包成功：逐文件落盘、登记版本、默认开启', () async {
      final zip = _buildPackZip();
      final result = await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha(zip),
        currentAppVersion: 42,
      );
      expect(result.ok, isTrue, reason: result.message);
      expect(result.version, '1.0.0');
      expect(await store.installedVersion(), '1.0.0');
      expect(await store.isEnabled(), isTrue);
      final soFile = await store.engineSoFile();
      expect(soFile, isNotNull);
      expect(await soFile!.readAsString(), 'FAKE-SO-BYTES');
    });

    test('包整体哈希不对 → 整单拒绝、不留半成品', () async {
      final zip = _buildPackZip();
      final result = await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha([9, 9, 9]),
        currentAppVersion: 42,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('包哈希对不上'));
      expect(await store.installedVersion(), isNull);
    });

    test('包内文件哈希被改 → 整单拒绝', () async {
      final zip = _buildPackZip(tamperSoHash: true);
      final result = await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha(zip),
        currentAppVersion: 42,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('校验失败'));
      expect(await store.installedVersion(), isNull);
    });

    test('缺 engine.json → 拒绝', () async {
      final zip = _buildPackZip(includeManifest: false);
      final result = await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha(zip),
        currentAppVersion: 42,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('engine.json'));
    });

    test('App 版本低于引擎要求 → 拒绝并说明', () async {
      final zip = _buildPackZip(minAppVersion: 99);
      final result = await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha(zip),
        currentAppVersion: 42,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('要求更新的 App'));
    });

    test('卸载：目录删净、登记清掉、开关关掉', () async {
      final zip = _buildPackZip();
      await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha(zip),
        currentAppVersion: 42,
      );
      await store.uninstall();
      expect(await store.installedVersion(), isNull);
      expect(await store.isEnabled(), isFalse);
      expect(await store.engineSoFile(), isNull);
    });

    test('登记在但文件没了 → 自愈为未安装', () async {
      final zip = _buildPackZip();
      await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha(zip),
        currentAppVersion: 42,
      );
      final root = Directory(p.join(tempDir.path, 'engines', 'magnet'));
      await root.delete(recursive: true);
      expect(await store.installedVersion(), isNull);
    });
  });

  group('索引与清单解析', () {
    test('parseMagnetEngineIndex 只收合法条目', () {
      final entries = parseMagnetEngineIndex(
        jsonEncode({
          'engines': [
            {
              'id': 'magnet',
              'version': '1.0.0',
              'url': 'https://example.com/e.zip',
              'sha256': 'ab',
              'size': 10,
            },
            {'id': 'magnet', 'version': '2.0.0'},
            'junk',
          ],
        }),
      );
      expect(entries, hasLength(1));
      expect(entries.single.version, '1.0.0');
    });

    test('坏索引文本 → 空表', () {
      expect(parseMagnetEngineIndex('not json'), isEmpty);
      expect(parseMagnetEngineIndex('{}'), isEmpty);
    });

    test('MagnetEnginePack.fromJson 缺字段不合法', () {
      expect(MagnetEnginePack.fromJson({'id': 'magnet'}).isValid, isFalse);
      expect(
        MagnetEnginePack.fromJson({
          'id': 'other',
          'version': '1',
          'files': [
            {'abi': 'arm64-v8a', 'file': 'a', 'size': 1, 'sha256': 'x'},
          ],
        }).isValid,
        isFalse,
      );
    });
  });

  group('MagnetEngineService 起引擎（假平台＋真回环服务）', () {
    late HttpServer server;
    late int serverPort;

    setUp(() async {
      // flutter_test 默认把 HttpClient 换成全 400 的假实现，
      // 本组要真回环请求，须先撤掉。
      HttpOverrides.global = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      serverPort = server.port;
      server.listen((request) async {
        final path = request.uri.path;
        request.response.headers.contentType = ContentType.json;
        if (path == '/health') {
          request.response.write('{"ok":true}');
        } else if (path == '/add') {
          request.response.write('{"ok":true,"task":"t-1"}');
        } else if (path == '/status') {
          request.response.write(
            '{"ok":true,"state":"ready","peers":5,"speedBps":1048576,'
            '"bufferedBytes":4194304,"fileSize":100,"total":100}',
          );
        } else if (path == '/stop') {
          request.response.write('{"ok":true}');
        } else {
          request.response.statusCode = 404;
          request.response.write('{"ok":false}');
        }
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Future<MagnetEngineStore> installedStore() async {
      final zip = _buildPackZip();
      final result = await store.installFromZipBytes(
        zip,
        expectedZipSha256: _sha(zip),
        currentAppVersion: 42,
      );
      expect(result.ok, isTrue, reason: result.message);
      return store;
    }

    test('没装引擎 → ensureRunning 给空且留中文原因', () async {
      final service = MagnetEngineService(store: store);
      expect(await service.ensureRunning(), isNull);
      expect(service.lastError, contains('还没装'));
    });

    test('装了但开关关 → ensureRunning 给空', () async {
      final installed = await installedStore();
      await installed.setEnabled(false);
      final service = MagnetEngineService(store: installed);
      expect(await service.ensureRunning(), isNull);
      expect(service.lastError, contains('开关没开'));
    });

    test('端点已在且健康 → 直接复用；客户端全链可用', () async {
      final installed = await installedStore();
      final filesDir = Directory(p.join(tempDir.path, 'files'));
      await Directory(
        p.join(filesDir.path, 'magnet_engine'),
      ).create(recursive: true);
      await File(
        p.join(filesDir.path, 'magnet_engine', 'endpoint.json'),
      ).writeAsString(
        jsonEncode({'port': serverPort, 'token': 'tok', 'version': '1.0.0'}),
      );
      final service = MagnetEngineService(
        store: installed,
        platform: _FakePlatform(filesDir),
        httpClient: MockClient((request) async {
          // 把回环请求转发给真测试服务器。
          final real = await http.get(
            Uri.parse(
              'http://127.0.0.1:$serverPort${request.url.path}'
              '${request.url.hasQuery ? '?${request.url.query}' : ''}',
            ),
            headers: request.headers,
          );
          return http.Response(real.body, real.statusCode);
        }),
      );
      final endpoint = await service.ensureRunning();
      expect(endpoint, isNotNull);
      expect(endpoint!.port, serverPort);
      final client = service.clientFor(endpoint);
      expect(await client.health(), isTrue);
      final taskId = await client.addMagnet('magnet:?xt=urn:btih:z');
      expect(taskId, 't-1');
      final status = await client.status(taskId!);
      expect(status?.state, MagnetEngineTaskState.ready);
      expect(status?.peers, 5);
      expect(
        client.playUrl(taskId),
        'http://127.0.0.1:$serverPort/play/t-1?token=tok',
      );
    });

    test('服务写了 error.json → ensureRunning 给空并带出原因', () async {
      final installed = await installedStore();
      final filesDir = Directory(p.join(tempDir.path, 'files'));
      final platform = _FakePlatform(filesDir)
        ..onStart = () async {
          final dir = Directory(p.join(filesDir.path, 'magnet_engine'));
          await dir.create(recursive: true);
          await File(
            p.join(dir.path, 'error.json'),
          ).writeAsString('{"error":"引擎启动失败：测试"}');
        };
      final service = MagnetEngineService(store: installed, platform: platform);
      expect(await service.ensureRunning(), isNull);
      expect(service.lastError, contains('测试'));
      expect(platform.startCalls, 1);
    });
  });
}

class _FakePlatform implements MagnetEnginePlatform {
  _FakePlatform(this.dir);

  final Directory dir;
  void Function()? onStart;
  var startCalls = 0;

  @override
  Future<String> filesDir() async => dir.path;

  @override
  Future<void> startService({
    required String enginePath,
    required String configJson,
  }) async {
    startCalls++;
    onStart?.call();
  }

  @override
  Future<void> stopService() async {}
}
