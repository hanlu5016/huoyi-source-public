import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_py_lines.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/models.dart';
import 'package:moyi/py_bridge.dart';

/// py 探活搜索腿修复批（2026-11-29）的应用内全链测试：
/// NativeRepository.searchProgress → catalog 单站通道 →
/// _pyCall → PyBridge →（宿主通道夹具）蜘蛛。
///
/// 夹具宿主模拟一个 py 蜘蛛：catalog 带 query 时按
/// [catalogDelay] 睡眠后回一条 SSIS-001 命中（模拟
/// javmenu/memojav 单次 searchContent 实测 91–124 秒的
/// 慢端），detail/resolve 即时回真形状数据。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pyChannel = MethodChannel('moyi/pybridge');
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const sourceId = 'slowprobe';
  late NativeRepository repository;
  late Duration catalogDelay;
  late int catalogCalls;
  late List<String> disposedPaths;

  Map<String, dynamic> okData(Object? data) => {'ok': true, 'data': data};

  setUp(() {
    catalogDelay = Duration.zero;
    catalogCalls = 0;
    disposedPaths = [];
    repository = NativeRepository();
    PyBridge.clearTestStatus();
    PyBridge.setTestProbe(
      () async => const PyRuntimeStatus(available: true),
    );
    SourceSite.importedSites[sourceId] = SourceSite(
      sourceId,
      '慢探夹具站',
      '',
      section: SourceSite.sectionVideo,
      origin: SourceSite.originImport,
      importType: 'py',
    );
    SourceSite.importedPyFiles[sourceId] = 'slowprobe.py';
    messenger.setMockMethodCallHandler(pathChannel, (call) async {
      return '/tmp/moyi_py_probe_docs';
    });
    messenger.setMockMethodCallHandler(pyChannel, (call) async {
      if (call.method == 'dispose') {
        final args = Map<String, dynamic>.from(call.arguments as Map);
        disposedPaths.add(args['path'] as String? ?? '');
        return null;
      }
      if (call.method != 'call') return null;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      final request =
          jsonDecode(args['request'] as String) as Map<String, dynamic>;
      final action = request['action'] as String? ?? '';
      switch (action) {
        case 'catalog':
          final query = (request['query'] as String? ?? '').trim();
          if (query.isEmpty) {
            return jsonEncode(
              okData({'list': const [], 'page': 1, 'pagecount': 1}),
            );
          }
          catalogCalls++;
          if (catalogDelay > Duration.zero) {
            await Future<void>.delayed(catalogDelay);
          }
          return jsonEncode(
            okData({
              'list': [
                {
                  'vod_id': 'SSIS-001',
                  'vod_name': 'SSIS-001 夹具作品',
                  'vod_pic': '',
                },
              ],
              'page': 1,
              'pagecount': 1,
            }),
          );
        case 'detail':
          return jsonEncode(
            okData({
              'list': [
                {
                  'vod_id': 'SSIS-001',
                  'vod_name': 'SSIS-001 夹具作品',
                  'vod_play_from': '正片',
                  'vod_play_url': '正片\$ssis001-ep1',
                },
              ],
            }),
          );
        case 'resolve':
          return jsonEncode(
            okData({
              'parse': 0,
              'url': 'https://example.com/ssis-001.m3u8',
              'header': {'Referer': 'https://example.com/'},
            }),
          );
        default:
          return jsonEncode(okData({}));
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(pyChannel, null);
    messenger.setMockMethodCallHandler(pathChannel, null);
    SourceSite.importedSites.remove(sourceId);
    SourceSite.importedPyFiles.remove(sourceId);
    PyBridge.setTestProbe(null);
    PyBridge.setTestTimeout(null);
    PyBridge.clearTestStatus();
  });

  group('searchProgress 真实现', () {
    test('按站搜回真结果（修前基类默认回空页、探活瞬间判未找到）', () async {
      final page = await repository.searchProgress(sourceId, 'SSIS-001');
      expect(page.items, hasLength(1));
      expect(page.items.single.title, contains('SSIS-001'));
      expect(catalogCalls, 1);
    });

    test('同站同词在途合并＋完成后 5 秒内复用（西瓜 700ms 轮询不重打全量搜索）', () async {
      catalogDelay = const Duration(milliseconds: 300);
      final results = await Future.wait([
        repository.searchProgress(sourceId, 'SSIS-001'),
        repository.searchProgress(sourceId, 'SSIS-001'),
        repository.searchProgress(sourceId, 'SSIS-001'),
      ]);
      expect(catalogCalls, 1);
      for (final page in results) {
        expect(page.items, hasLength(1));
      }
      final again = await repository.searchProgress(sourceId, 'SSIS-001');
      expect(again.items, hasLength(1));
      expect(catalogCalls, 1);
    });
  });

  group('桥单步时限', () {
    test('默认硬顶仍是 70 秒，未放长的 3 秒调用照常通过', () async {
      expect(PyBridge.stepTimeout, const Duration(seconds: 70));
      catalogDelay = const Duration(seconds: 3);
      final data = await PyBridge.call('fixture.py', {
        'action': 'catalog',
        'query': 'SSIS-001',
      });
      expect(data, isA<Map<String, dynamic>>());
    });

    test('显式短时限：超时按新值报错并 dispose 蜘蛛', () async {
      catalogDelay = const Duration(seconds: 3);
      await expectLater(
        PyBridge.callRaw(
          'fixture.py',
          {'action': 'catalog', 'query': 'SSIS-001'},
          stepTimeout: const Duration(seconds: 1),
        ),
        throwsA(
          isA<AppFailure>().having(
            (error) => error.toString(),
            'message',
            contains('超时（1 秒'),
          ),
        ),
      );
      expect(disposedPaths, contains('fixture.py'));
    });

    test('区时限向下同样生效：区内 1 秒硬顶掐断 3 秒调用（链外默认不受影响）', () async {
      catalogDelay = const Duration(seconds: 3);
      await expectLater(
        PyBridge.withStepTimeout(
          const Duration(seconds: 1),
          () => PyBridge.callRaw('fixture.py', {
            'action': 'catalog',
            'query': 'SSIS-001',
          }),
        ),
        throwsA(
          isA<AppFailure>().having(
            (error) => error.toString(),
            'message',
            contains('超时（1 秒'),
          ),
        ),
      );
    });
  });

  group('应用内探活全链', () {
    test('默认路径行为不变：不传 timeout、快蜘蛛照常命中', () async {
      final (status, hit) = await actressPyLineProbe(
        repository: repository,
        sourceId: sourceId,
        code: 'SSIS-001',
      );
      expect(status, ActressPyLineProbeStatus.found);
      expect(hit?.plan.url, 'https://example.com/ssis-001.m3u8');
    });

    test(
      '硬验收：蜘蛛搜索睡 95 秒，长时限探活拿到命中（不被桥 70 秒掐断、不是瞬间回空）',
      () async {
        catalogDelay = const Duration(seconds: 95);
        final watch = Stopwatch()..start();
        final (status, hit) = await actressPyLineProbe(
          repository: repository,
          sourceId: sourceId,
          code: 'SSIS-001',
          timeout: kActressSlowPyLineTimeout,
        );
        watch.stop();
        expect(status, ActressPyLineProbeStatus.found);
        expect(hit?.plan.url, 'https://example.com/ssis-001.m3u8');
        expect(hit?.detail.episodes, isNotEmpty);
        // 真等满了蜘蛛的 95 秒（不是空桩瞬间回空），且在
        // 150 秒总时限内收口（桥单步没在 70 秒先掐断）。
        expect(watch.elapsed, greaterThan(const Duration(seconds: 90)));
        expect(watch.elapsed, lessThan(const Duration(seconds: 150)));
      },
      timeout: const Timeout(Duration(minutes: 4)),
    );
  });
}
