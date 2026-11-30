// 截帧补剧照（2026-11-30 用户令）验收：
// 1. 取点：沿时长 5%..95% 均匀、帧数钳在 6..10、时长无效
//    回空。
// 2. 落盘缓存：按番号归一键存取（序号前缀形与正番号形同
//    组）、重存整组替换、超上限整组淘汰最旧作品。
// 3. 执行体：缓存已有帧不探不取（settled 不重截）；探不到
//    时长整路回空；部分点失败只落取到的；单点首取失败挪
//    点重试；单点抛错不拖死整组；空地址/空番号不跑。
// 4. 原生探时长封装：通道回毫秒转 Duration、回空/抛错/
//    非正数都回 null、空地址不调通道。
// 5. 挂载详情页：站点链没补上剧照时，打开从截帧缓存垫底
//    写覆盖层认已结、剧照区出本地帧图；第二次打开不再调
//    剧照补链、帧照常显示。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/mounted_library.dart';
import 'package:moyi/actress/mounted_library_detail_page.dart';
import 'package:moyi/frame_extractor.dart';
import 'package:moyi/frame_stills.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// 1x1 白图 JPEG（显示层解码用，字节真假不影响落盘断言）。
final _jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////2wBDAf//////////////////////////////////////////////////////////////////////////////////////wAARCAABAAEDASIAAhEBAxEB/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/xAAUAQEAAAAAAAAAAAAAAAAAAAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AvwH/2Q==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('frameStillPositions', () {
    test('100 分钟默认 8 点：首尾正好 5%/95%、单调递增', () {
      final points = frameStillPositions(const Duration(minutes: 100));
      expect(points.length, 8);
      expect(points.first, const Duration(minutes: 5));
      expect(points.last, const Duration(minutes: 95));
      for (var i = 1; i < points.length; i++) {
        expect(points[i] > points[i - 1], isTrue);
        expect(points[i] <= const Duration(minutes: 95), isTrue);
      }
    });

    test('帧数钳在 6..10', () {
      expect(
        frameStillPositions(const Duration(minutes: 60), count: 2).length,
        6,
      );
      expect(
        frameStillPositions(const Duration(minutes: 60), count: 99).length,
        10,
      );
    });

    test('时长无效回空', () {
      expect(frameStillPositions(Duration.zero), isEmpty);
      expect(frameStillPositions(const Duration(seconds: -5)), isEmpty);
    });
  });

  group('isFrameStillRef / stillsAreAllFrames', () {
    test('本地截帧路径认得出、网络图认不出', () {
      expect(isFrameStillRef('/data/cache/stills_frames/ab_0.jpg'), isTrue);
      expect(
        isFrameStillRef('https://c0.jdbstatic.com/stills/s1.jpg'),
        isFalse,
      );
      expect(isFrameStillRef('/data/cache/episode_frames/ab.jpg'), isFalse);
      expect(isFrameStillRef(''), isFalse);
    });

    test('全是截帧才 true：空组、混真图都 false', () {
      expect(stillsAreAllFrames(const []), isFalse);
      expect(
        stillsAreAllFrames(const ['/x/stills_frames/a_0.jpg']),
        isTrue,
      );
      expect(
        stillsAreAllFrames(const [
          '/x/stills_frames/a_0.jpg',
          'https://c0.jdbstatic.com/stills/s1.jpg',
        ]),
        isFalse,
      );
    });
  });

  group('frameStillsPrunePlan', () {
    FrameStillsWorkEntry work(String prefix, int bytes, int day) =>
        FrameStillsWorkEntry(
          prefix: prefix,
          files: ['${prefix}_0.jpg'],
          totalBytes: bytes,
          newest: DateTime.utc(2026, 1, day),
        );

    test('未超上限：一个不删', () {
      expect(
        frameStillsPrunePlan([work('a', 100, 1), work('b', 100, 2)]),
        isEmpty,
      );
    });

    test('超作品数：整组删最旧的', () {
      expect(
        frameStillsPrunePlan(
          [work('a', 10, 1), work('b', 10, 2), work('c', 10, 3)],
          maxWorks: 2,
          maxBytes: 1 << 30,
        ),
        ['a'],
      );
    });

    test('超字节：删到回落为止、按旧到新', () {
      expect(
        frameStillsPrunePlan(
          [work('a', 60, 1), work('b', 60, 2), work('c', 60, 3)],
          maxWorks: 99,
          maxBytes: 100,
        ),
        ['a', 'b'],
      );
    });
  });

  group('FrameStillsCache', () {
    late Directory temp;
    late Directory framesDir;
    late FrameStillsCache cache;

    setUp(() {
      temp = Directory.systemTemp.createTempSync();
      addTearDown(() => temp.deleteSync(recursive: true));
      framesDir = Directory('${temp.path}/stills_frames');
      cache = FrameStillsCache(directoryProvider: () async => framesDir);
    });

    test('存取按归一键：序号前缀形与正番号形是同一组', () async {
      final saved = await cache.saveFrames('003ABC-123', [_jpeg, _jpeg]);
      expect(saved.length, 2);
      for (final path in saved) {
        expect(File(path).existsSync(), isTrue);
        expect(isFrameStillRef(path), isTrue);
      }
      expect(await cache.pathsFor('ABC-123'), saved);
      expect(await cache.pathsFor('abc123'), saved);
      expect(await cache.hasFrames('ABC-123'), isTrue);
      expect(await cache.pathsFor('XYZ-999'), isEmpty);
    });

    test('重存整组替换：旧帧不残留', () async {
      await cache.saveFrames('ABC-123', [_jpeg, _jpeg, _jpeg]);
      final saved = await cache.saveFrames('ABC-123', [_jpeg]);
      expect(saved.length, 1);
      expect(await cache.pathsFor('ABC-123'), saved);
    });

    test('空帧组不落盘', () async {
      expect(await cache.saveFrames('ABC-123', const []), isEmpty);
      expect(await cache.saveFrames('ABC-123', [Uint8List(0)]), isEmpty);
      expect(await cache.hasFrames('ABC-123'), isFalse);
    });

    test('超作品数上限：最旧作品整组淘汰', () async {
      final small = FrameStillsCache(
        directoryProvider: () async => framesDir,
        maxWorks: 1,
      );
      final a = await small.saveFrames('AAA-111', [_jpeg]);
      // 把 A 的帧改成旧时间，免得与 B 的新帧同毫秒分不出先后。
      for (final path in a) {
        File(path).setLastModifiedSync(DateTime.utc(2026, 1, 1));
      }
      final b = await small.saveFrames('BBB-222', [_jpeg]);
      expect(await small.pathsFor('BBB-222'), b);
      expect(await small.pathsFor('AAA-111'), isEmpty);
    });
  });

  group('FrameStillsSupplement', () {
    late Directory temp;
    late Directory framesDir;
    late FrameStillsCache cache;

    const plan = PlaybackPlan(
      url: 'https://example.test/movie.mp4',
      headers: {'Referer': 'https://example.test/'},
    );

    setUp(() {
      temp = Directory.systemTemp.createTempSync();
      addTearDown(() => temp.deleteSync(recursive: true));
      framesDir = Directory('${temp.path}/stills_frames');
      cache = FrameStillsCache(directoryProvider: () async => framesDir);
    });

    test('缓存已有帧：不探时长不取帧，直接返回缓存（不重截）', () async {
      final saved = await cache.saveFrames('ABC-123', [_jpeg, _jpeg]);
      var probeCalls = 0;
      var extractCalls = 0;
      final supplement = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async {
          probeCalls++;
          return const Duration(minutes: 100);
        },
        extractFrame: (_, _) async {
          extractCalls++;
          return _jpeg;
        },
      );
      final got = await supplement.capture(code: 'ABC-123', plan: plan);
      expect(got, saved);
      expect(probeCalls, 0);
      expect(extractCalls, 0);
    });

    test('探不到时长：整路回空、不取帧', () async {
      var extractCalls = 0;
      final supplement = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async => null,
        extractFrame: (_, _) async {
          extractCalls++;
          return _jpeg;
        },
      );
      expect(await supplement.capture(code: 'ABC-123', plan: plan), isEmpty);
      expect(extractCalls, 0);
    });

    test('截成落盘后二次 capture 同组返回、不再探取', () async {
      var probeCalls = 0;
      var extractCalls = 0;
      final supplement = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async {
          probeCalls++;
          return const Duration(minutes: 100);
        },
        extractFrame: (_, _) async {
          extractCalls++;
          return _jpeg;
        },
      );
      final first = await supplement.capture(code: 'ABC-123', plan: plan);
      expect(first.length, 8);
      for (final path in first) {
        expect(File(path).existsSync(), isTrue);
      }
      final probeAfter = probeCalls;
      final extractAfter = extractCalls;
      final second = await supplement.capture(code: 'ABC-123', plan: plan);
      expect(second, first);
      expect(probeCalls, probeAfter);
      expect(extractCalls, extractAfter);
    });

    test('部分点取不到：只落取到的帧', () async {
      var calls = 0;
      final supplement = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async => const Duration(minutes: 100),
        extractFrame: (_, _) async {
          calls++;
          // 前 4 个点给帧，其余点（含挪点重试）全失败。
          return calls <= 4 ? _jpeg : null;
        },
      );
      final got = await supplement.capture(code: 'ABC-123', plan: plan);
      expect(got.length, 4);
    });

    test('单点首取失败：向后挪点重试能救回', () async {
      // 原取点位置一律回 null（黑场模拟），挪点后的位置给帧。
      final originals = frameStillPositions(
        const Duration(minutes: 100),
      ).map((d) => d.inMicroseconds).toSet();
      final supplement = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async => const Duration(minutes: 100),
        extractFrame: (_, at) async =>
            originals.contains(at.inMicroseconds) ? null : _jpeg,
      );
      final got = await supplement.capture(code: 'ABC-123', plan: plan);
      expect(got.length, 8);
    });

    test('单点抛错不拖死整组；全点抛错整路回空', () async {
      var calls = 0;
      final supplement = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async => const Duration(minutes: 100),
        extractFrame: (_, _) async {
          calls++;
          if (calls == 1) throw StateError('夹具抛错');
          return _jpeg;
        },
      );
      final got = await supplement.capture(code: 'ABC-123', plan: plan);
      expect(got.length, 8);

      final allThrow = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async => const Duration(minutes: 100),
        extractFrame: (_, _) async => throw StateError('夹具抛错'),
      );
      expect(
        await allThrow.capture(code: 'DEF-456', plan: plan),
        isEmpty,
      );
    });

    test('空地址/空番号：不探不取直接回空', () async {
      var probeCalls = 0;
      final supplement = FrameStillsSupplement(
        cache: cache,
        probeDuration: (_) async {
          probeCalls++;
          return const Duration(minutes: 100);
        },
        extractFrame: (_, _) async => _jpeg,
      );
      expect(
        await supplement.capture(
          code: 'ABC-123',
          plan: const PlaybackPlan(url: ''),
        ),
        isEmpty,
      );
      expect(await supplement.capture(code: ' ', plan: plan), isEmpty);
      expect(probeCalls, 0);
    });
  });

  group('FrameExtractor.probeDuration', () {
    const channel = MethodChannel('moyi/frame_extractor');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    Object? Function(MethodCall call)? handler;

    setUp(() {
      calls.clear();
      handler = null;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        final h = handler;
        if (h == null) return null;
        return h(call);
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
    });

    const plan = PlaybackPlan(
      url: 'https://example.test/movie.mp4',
      headers: {'Referer': 'https://example.test/'},
    );

    test('原生回毫秒：转 Duration，参数带地址与头', () async {
      handler = (_) => 3661000;
      final got = await FrameExtractor().probeDuration(plan);
      expect(got, const Duration(milliseconds: 3661000));
      expect(calls.single.method, 'probeDuration');
      final args = calls.single.arguments as Map;
      expect(args['url'], 'https://example.test/movie.mp4');
      expect(args['headers'], {'Referer': 'https://example.test/'});
    });

    test('回空/回非正数/抛错：都回 null 不抛', () async {
      handler = (_) => null;
      expect(await FrameExtractor().probeDuration(plan), isNull);
      handler = (_) => 0;
      expect(await FrameExtractor().probeDuration(plan), isNull);
      handler = (_) => throw PlatformException(code: 'frame_error');
      expect(await FrameExtractor().probeDuration(plan), isNull);
    });

    test('空地址：不调通道', () async {
      expect(
        await FrameExtractor().probeDuration(const PlaybackPlan(url: '')),
        isNull,
      );
      expect(calls, isEmpty);
    });
  });

  group('挂载详情页截帧垫底', () {
    late Directory temp;
    late LocalStore store;

    setUp(() async {
      temp = Directory.systemTemp.createTempSync();
      addTearDown(() => temp.deleteSync(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => temp.path,
          );
      SharedPreferences.setMockInitialValues({});
      store = LocalStore(await SharedPreferences.getInstance());
      addTearDown(store.dispose);
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 30));
      }
    }

    testWidgets('站点链没剧照：截帧缓存垫底写覆盖层认已结、二次打开不再查剧照链', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 起播时截好的帧（与页面同一个单例缓存、同一个临时目录）。
      // 平台通道+真文件 IO 必须走 runAsync 的真异步区：在
      // testWidgets 的假异步区里直接 await 会把自己挂死。
      final saved = await tester.runAsync(
        () => FrameStillsCache.instance.saveFrames('ABC-123', [_jpeg, _jpeg]),
      );
      expect(saved, isNotNull);
      expect(saved!.length, 2);

      final overlayStore = MountedOverlayStore(
        directoryResolver: () async => temp,
      );
      var stillsLoaderCalls = 0;

      Widget buildPage() => MaterialApp(
        home: MountedLibraryDetailPage(
          mountPath: '/mnt/test.db',
          mountName: '测试库.db',
          item: const MountedLibraryItem(
            rowKey: 'r1',
            title: 'ABC-123 某作品',
            cover: '',
            category: '有码',
            rawPlay: 'https://example.test/v.mp4',
            code: 'ABC-123',
          ),
          repository: FixtureRepository(),
          store: store,
          overlayStore: overlayStore,
          javdbClientFactory: () => _MissJavdb(),
          codeMetaLoader:
              ({required dramaId, required title, required sourceId}) async =>
              null,
          stillsLoader: ({required code, client}) async {
            stillsLoaderCalls++;
            return const [];
          },
          playProbe: (_) async => true,
          onPlay: (_, _) {},
        ),
      );

      await tester.pumpWidget(buildPage());
      await settle(tester);

      // 剧照区出现、两张都是本地文件图。
      expect(find.text('剧照'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is Image && w.image is FileImage,
        ),
        findsNWidgets(2),
      );
      // 覆盖层已认结：stills 是帧路径、settled 含 stills。
      final overlay = await tester.runAsync(
        () => overlayStore.read('/mnt/test.db', 'r1'),
      );
      expect(overlay, isNotNull);
      expect(overlay!.stills, saved);
      expect(overlay.settled, contains('stills'));
      final callsAfterFirstOpen = stillsLoaderCalls;
      expect(callsAfterFirstOpen, greaterThan(0));

      // 第二次打开：剧照补链不再被调（已结），帧照常显示。
      await tester.pumpWidget(buildPage());
      await settle(tester);
      expect(stillsLoaderCalls, callsAfterFirstOpen);
      expect(find.text('剧照'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image is FileImage),
        findsNWidgets(2),
      );
    });
  });
}

/// JavDB 夹具：什么都搜不到（模拟 JavDB 没有这个番号）。
class _MissJavdb extends JavdbApiClient {
  @override
  Future<List<JavdbMovie>> searchMovies(String query, {int page = 1}) async =>
      const [];

  @override
  Future<JavdbMovieExtra> movieExtra(String movieId) async =>
      const JavdbMovieExtra();
}
