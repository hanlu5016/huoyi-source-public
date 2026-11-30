import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moyi/magnet_engine_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// 播前预热批（2026-11-30）：磁力引擎冷启定性与预热行为。
/// 假平台按脚本写端点文件、假 delay 只记账不真等——delay
/// 累计即代码路径上的等待下限（不含进程真实拉起耗时）。
class _FakePlatform implements MagnetEnginePlatform {
  _FakePlatform(this.dir);

  final Directory dir;
  var startCalls = 0;
  Future<void> Function(_FakePlatform platform)? onStart;

  @override
  Future<String> filesDir() async => dir.path;

  @override
  Future<void> startService({
    required String enginePath,
    required String configJson,
  }) async {
    startCalls++;
    await onStart?.call(this);
  }

  @override
  Future<void> stopService() async {}

  Future<void> writeEndpoint(int port) async {
    final engineDir = Directory(p.join(dir.path, 'magnet_engine'));
    await engineDir.create(recursive: true);
    await File(
      p.join(engineDir.path, 'endpoint.json'),
    ).writeAsString(
      jsonEncode({'port': port, 'token': 'tok', 'version': '1.0.0'}),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late MagnetEngineStore store;
  late Directory filesDir;
  var healthCalls = 0;

  http.Client healthOkClient() => MockClient((request) async {
    if (request.url.path == '/health') {
      healthCalls++;
      return http.Response('{"ok":true}', 200);
    }
    return http.Response('{"ok":false}', 404);
  });

  Future<void> installFakeEngine() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(kMagnetEngineVersionPrefsKey, '1.0.0');
    await preferences.setBool(kMagnetEngineEnabledPrefsKey, true);
    // 传显式版本取路径：无参版会先经 installedVersion 查
    // 「文件已存在」，造夹具时文件还没落盘会回 null。
    final soFile = await store.engineSoFile('1.0.0');
    expect(soFile, isNotNull);
    await soFile!.parent.create(recursive: true);
    await soFile.writeAsString('FAKE-SO');
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    healthCalls = 0;
    tempDir = await Directory.systemTemp.createTemp('magnet_prewarm_');
    store = MagnetEngineStore(
      rootDir: () async => Directory(p.join(tempDir.path, 'engines', 'magnet')),
    );
    filesDir = Directory(p.join(tempDir.path, 'files'));
    await filesDir.create(recursive: true);
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('冷启一趟：端点第 3 次轮询才出现，等待账＝3×200ms 轮询', () async {
    await installFakeEngine();
    final delays = <Duration>[];
    final platform = _FakePlatform(filesDir);
    final service = MagnetEngineService(
      store: store,
      platform: platform,
      httpClient: healthOkClient(),
      delay: (duration) async {
        delays.add(duration);
        if (delays.length == 3) await platform.writeEndpoint(34567);
      },
    );
    final endpoint = await service.ensureRunning();
    expect(endpoint, isNotNull);
    expect(endpoint!.port, 34567);
    expect(platform.startCalls, 1);
    // 代码路径等待下限：3 次端点轮询间隔；进程真实拉起耗时
    // 不在此账内（真机未验）。
    expect(delays, const [
      Duration(milliseconds: 200),
      Duration(milliseconds: 200),
      Duration(milliseconds: 200),
    ]);
  });

  test('预热后点播走快路：不再拉进程、不再轮询、只 1 次健康检查', () async {
    await installFakeEngine();
    final delays = <Duration>[];
    final platform = _FakePlatform(filesDir)
      ..onStart = (platform) => platform.writeEndpoint(34567);
    Future<void> recordingDelay(Duration duration) async {
      delays.add(duration);
    }

    // 预热趟（详情页触发，服务实例 A）。
    final prewarmService = MagnetEngineService(
      store: store,
      platform: platform,
      httpClient: healthOkClient(),
      delay: recordingDelay,
    );
    expect(await prewarmService.ensureRunning(), isNotNull);
    expect(platform.startCalls, 1);
    final delaysAfterPrewarm = List<Duration>.of(delays);
    final healthAfterPrewarm = healthCalls;

    // 点播趟（播放路新建服务实例 B，同生产口径）。
    final playService = MagnetEngineService(
      store: store,
      platform: platform,
      httpClient: healthOkClient(),
      delay: recordingDelay,
    );
    final endpoint = await playService.ensureRunning();
    expect(endpoint, isNotNull);
    expect(endpoint!.port, 34567);
    expect(platform.startCalls, 1, reason: '快路不许再拉进程');
    expect(delays, delaysAfterPrewarm, reason: '快路不许再付轮询/健康等待');
    expect(healthCalls, healthAfterPrewarm + 1, reason: '快路只做 1 次健康检查');
  });

  test('单飞：预热与点播并发共享一趟，startService 只发一次', () async {
    await installFakeEngine();
    final delays = <Duration>[];
    final platform = _FakePlatform(filesDir);
    Future<void> scriptedDelay(Duration duration) async {
      delays.add(duration);
      if (delays.where((d) => d.inMilliseconds == 200).length == 2) {
        await platform.writeEndpoint(34567);
      }
    }

    final serviceA = MagnetEngineService(
      store: store,
      platform: platform,
      httpClient: healthOkClient(),
      delay: scriptedDelay,
    );
    final serviceB = MagnetEngineService(
      store: store,
      platform: platform,
      httpClient: healthOkClient(),
      delay: scriptedDelay,
    );
    final results = await Future.wait([
      serviceA.ensureRunning(),
      serviceB.ensureRunning(),
    ]);
    expect(results[0], isNotNull);
    expect(results[1], isNotNull);
    expect(results[0]!.port, 34567);
    expect(results[1]!.port, 34567);
    expect(platform.startCalls, 1);
  });

  test('预热失败静默回落：点播时照常走冷启路并成功', () async {
    await installFakeEngine();
    final platform = _FakePlatform(filesDir);
    var startAttempts = 0;
    platform.onStart = (platform) async {
      startAttempts++;
      if (startAttempts == 1) {
        throw StateError('测试用拉起失败');
      }
      await platform.writeEndpoint(34567);
    };
    final prewarmService = MagnetEngineService(
      store: store,
      platform: platform,
      httpClient: healthOkClient(),
      delay: (_) async {},
    );
    // 预热趟失败回 null、不抛（静默）。
    expect(await prewarmService.ensureRunning(), isNull);
    expect(prewarmService.lastError, contains('拉起失败'));

    // 点播趟：单飞已清，重新走冷启全程并成功。
    final playService = MagnetEngineService(
      store: store,
      platform: platform,
      httpClient: healthOkClient(),
      delay: (_) async {},
    );
    final endpoint = await playService.ensureRunning();
    expect(endpoint, isNotNull);
    expect(endpoint!.port, 34567);
    expect(platform.startCalls, 2);
  });

  group('真预热入口 prewarmMagnetEngine（生产接线）', () {
    late HttpServer healthServer;
    late Directory supportDir;
    late Directory engineFilesDir;
    var channelStartCalls = 0;

    setUp(() async {
      // flutter_test 默认假 HttpClient 会拦真回环请求，先撤。
      HttpOverrides.global = null;
      healthServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      healthServer.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"ok":true}');
        await request.response.close();
      });
      supportDir = Directory(p.join(tempDir.path, 'support'));
      engineFilesDir = Directory(p.join(tempDir.path, 'engine_files'));
      await engineFilesDir.create(recursive: true);
      channelStartCalls = 0;

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => supportDir.path,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('moyi/magnet_engine'),
        (call) async {
          switch (call.method) {
            case 'filesDir':
              return engineFilesDir.path;
            case 'startService':
              channelStartCalls++;
              final engineDir = Directory(
                p.join(engineFilesDir.path, 'magnet_engine'),
              );
              await engineDir.create(recursive: true);
              await File(p.join(engineDir.path, 'endpoint.json')).writeAsString(
                jsonEncode({
                  'port': healthServer.port,
                  'token': 'tok',
                  'version': '1.0.0',
                }),
              );
              return null;
            case 'stopService':
              return null;
          }
          return null;
        },
      );

      // 在默认支持目录里布一个「已装」引擎。
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(kMagnetEngineVersionPrefsKey, '1.0.0');
      await preferences.setBool(kMagnetEngineEnabledPrefsKey, true);
      final soFile = File(
        p.join(
          supportDir.path,
          'engines',
          'magnet',
          '1.0.0',
          kMagnetEngineAbi,
          'libmagnet_engine.so',
        ),
      );
      await soFile.parent.create(recursive: true);
      await soFile.writeAsString('FAKE-SO');
    });

    tearDown(() async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('moyi/magnet_engine'),
        null,
      );
      await healthServer.close(force: true);
    });

    test('已装已开：预热真拉起进程，随后点播走快路不再拉', () async {
      prewarmMagnetEngine();
      // 预热是放手触发的，等它把进程拉起来。
      final watch = Stopwatch()..start();
      while (channelStartCalls == 0 && watch.elapsed < const Duration(seconds: 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(channelStartCalls, 1);

      // 点播口径的生产服务（默认平台＋默认存储）：应走快路。
      final playService = MagnetEngineService();
      final endpoint = await playService.ensureRunning();
      expect(endpoint, isNotNull);
      expect(endpoint!.port, healthServer.port);
      expect(channelStartCalls, 1, reason: '快路不许再拉进程');
    });

    test('开关没开：预热静默不动，不拉进程', () async {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool(kMagnetEngineEnabledPrefsKey, false);
      prewarmMagnetEngine();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(channelStartCalls, 0);
    });
  });
}
