// 在线磁力补位（2026-11-30）：本地库没磁力时按番号去磁
// 力站补磁力。夹具是本机实拉的 javpk.com 真页（SSIS-123
// 与 NNOD-001 的搜索页/文章页，2026-11-30 20:5x）——只验
// 解析/合并/接线，真网终验待装机。用例口径：本地无磁力
// →在线补出且带来源；多站结果按哈希去重；全失败→空区
// 照常、无假数据；无番号→零请求；本地有磁力→不查在线。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/magnet_web_sources.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

String _fixture(String name) =>
    File('test/fixtures/$name').readAsStringSync();

String get _javpkHomeHtml => _fixture('javpk_search_ssis123.html');
String get _javpkSearchSsisHtml => _fixture('javpk_search_ssis123.html');
String get _javpkSearchNnodHtml => _fixture('javpk_search_nnod001.html');
String get _javpkArticleSsisHtml => _fixture('javpk_article_ssis123.html');
String get _javpkArticleNnodHtml => _fixture('javpk_article_nnod001.html');

/// 假取数：按网址回实拉夹具，并记下所有请求网址（验令牌
/// 确实被带上、验无番号零请求）。
class _FakeFetch {
  final requested = <String>[];

  Future<String> call(String url) async {
    requested.add(url);
    if (url == '$javpkBaseUrl/') return _javpkHomeHtml;
    if (url.contains('/search.php')) {
      if (url.contains('NNOD-001')) return _javpkSearchNnodHtml;
      return _javpkSearchSsisHtml;
    }
    if (url.contains('/article/jQNM0S7q38Ju4VbxUKnOLQ')) {
      return _javpkArticleSsisHtml;
    }
    if (url.contains('/article/')) return _javpkArticleNnodHtml;
    throw StateError('未预期的网址：$url');
  }
}

class _SiteDetailRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(drama, [
    Episode({'id': 'e1', 'title': '正片', 'currentEpisode': 1}, 1),
  ]);
}

const _ssisDrama = Drama(
  id: 'json:chaoliu:ssis-123',
  source: 'chaoliu',
  title: 'SSIS-123 无自觉的诱惑沙龙',
  cover: 'https://example.test/cover.jpg',
  description: '站方简介原文',
  episodes: 1,
);

const _fakeHit = MagnetWebHit(
  sourceId: 'javpk',
  sourceLabel: 'JavPK',
  link: MagnetLink(
    name: 'SSIS-123 测试磁力',
    url: 'magnet:?xt=urn:btih:7CEA8E75017C618461F4558B74C09BFC33D06E98',
    sizeLabel: '5.43GB',
    date: '20221231',
  ),
);

void main() {
  group('javpk 解析（实拉夹具）', () {
    test('搜索令牌：从页面表单抽出 code+hash，坏页回 null', () {
      final token = javpkSearchTokenOf(_javpkHomeHtml);
      expect(token, isNotNull);
      expect(token!.code, isNotEmpty);
      expect(token.hash, isNotEmpty);
      expect(javpkSearchTokenOf('<html><body>无</body></html>'), isNull);
    });

    test('搜索认亲：SSIS-123 命中其实证文章，别的番号不认', () {
      expect(
        javpkArticlePathOf(_javpkSearchSsisHtml, 'SSIS-123'),
        '/article/jQNM0S7q38Ju4VbxUKnOLQ==.html',
      );
      expect(javpkArticlePathOf(_javpkSearchSsisHtml, 'IPX-999'), isNull);
    });

    test('磁力表：SSIS-123 共 28 条、全是完整真磁力', () {
      final links = javpkMagnetsOf(_javpkArticleSsisHtml);
      expect(links, hasLength(28));
      for (final link in links) {
        expect(link.url, startsWith('magnet:?xt=urn:btih:'));
        expect(
          RegExp(r'btih:[0-9A-Fa-f]{40}').hasMatch(link.url),
          isTrue,
          reason: link.url,
        );
      }
      final first = links.first;
      expect(
        first.url,
        contains('7CEA8E75017C618461F4558B74C09BFC33D06E98'),
      );
      expect(first.sizeLabel, '5.43GB');
      expect(first.date, '20221231');
      expect(first.tags, containsAll(['字幕', '高清']));
      // 大小/日期已拆进字段，名字里不再重复挂着。
      expect(first.name, isNot(contains('[5.43GB]')));
      expect(first.name, isNot(contains('[2022-12-31]')));
    });

    test('磁力表：NNOD-001 共 9 条、GiB 大小照样拆出', () {
      final links = javpkMagnetsOf(_javpkArticleNnodHtml);
      expect(links, hasLength(9));
      expect(links.any((l) => l.sizeLabel == '4.5GiB'), isTrue);
      expect(links.every((l) => l.url.startsWith('magnet:?')), isTrue);
    });

    test('磁力表：没有磁力表的页回空、不编数据', () {
      expect(javpkMagnetsOf('<html><body>无</body></html>'), isEmpty);
      expect(javpkMagnetsOf(_javpkSearchSsisHtml), isEmpty);
    });
  });

  group('MagnetWebClient（假取数+实拉夹具）', () {
    test('全程：带令牌搜索→认亲→解出 28 条、来源标 JavPK', () async {
      final fake = _FakeFetch();
      final client = MagnetWebClient(fetch: fake.call);
      final hits = await client.searchAll('SSIS-123');
      expect(hits, hasLength(28));
      expect(hits.every((h) => h.sourceId == 'javpk'), isTrue);
      expect(hits.every((h) => h.sourceLabel == 'JavPK'), isTrue);
      // 只认 JavPK 自家域名的搜索请求：名单里 onewk 同模板也走
      // /search.php 取令牌，按路径找会先命中它的裸令牌页请求。
      final searchUrl = fake.requested.firstWhere(
        (u) => u.startsWith(javpkBaseUrl) && u.contains('/search.php'),
      );
      expect(searchUrl, contains('code='));
      expect(searchUrl, contains('hash='));
    });

    test('NNOD-001：解出 9 条', () async {
      final fake = _FakeFetch();
      final client = MagnetWebClient(fetch: fake.call);
      final hits = await client.searchAll('NNOD-001');
      expect(hits, hasLength(9));
    });

    test('多站合并按哈希去重：同哈希（大小写不同）只留先到站', () async {
      final fake = _FakeFetch();
      final stub = MagnetWebSource(
        id: 'stub',
        label: 'Stub',
        run: (fetch, code) async => const [
          // 与 JavPK 第一条同哈希、小写写法：必须被去重。
          MagnetLink(
            name: '重复条目',
            url: 'magnet:?xt=urn:btih:7cea8e75017c618461f4558b74c09bfc33d06e98',
          ),
          MagnetLink(
            name: '独有条目',
            url: 'magnet:?xt=urn:btih:FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF',
          ),
        ],
      );
      final client = MagnetWebClient(
        fetch: fake.call,
        sources: [...magnetWebSources, stub],
      );
      final hits = await client.searchAll('SSIS-123');
      expect(hits, hasLength(29));
      final firstHash = hits
          .where(
            (h) =>
                h.link.url.toLowerCase().contains(
                  '7cea8e75017c618461f4558b74c09bfc33d06e98',
                ),
          )
          .toList();
      expect(firstHash, hasLength(1));
      expect(firstHash.single.sourceId, 'javpk');
      expect(hits.where((h) => h.sourceId == 'stub'), hasLength(1));
    });

    test('全站失败：回空、失败记日志、不抛错', () async {
      final logs = <String>[];
      magnetWebLogSink = logs.add;
      addTearDown(() => magnetWebLogSink = null);
      final client = MagnetWebClient(
        fetch: (url) async => throw StateError('合成网络失败'),
      );
      final hits = await client.searchAll('SSIS-123');
      expect(hits, isEmpty);
      expect(logs.where((l) => l.contains('javpk')), isNotEmpty);
    });

    test('空番号：零请求回空', () async {
      final fake = _FakeFetch();
      final client = MagnetWebClient(fetch: fake.call);
      expect(await client.searchAll('   '), isEmpty);
      expect(fake.requested, isEmpty);
    });
  });

  group('WebMagnetSupplement（落盘复用与失败下限）', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('查到落盘复用：第二次打开同番号不再发请求', () async {
      final fake = _FakeFetch();
      final supplement = WebMagnetSupplement(
        client: MagnetWebClient(fetch: fake.call),
      );
      final first = await supplement.resolveOnOpen('SSIS-123');
      expect(first, hasLength(28));
      final requestCount = fake.requested.length;
      expect(requestCount, greaterThan(0));
      final second = await supplement.resolveOnOpen('SSIS-123');
      expect(second, hasLength(28));
      expect(fake.requested.length, requestCount);
    });

    test('落空设重试下限：窗口内第二次打开不重查', () async {
      var calls = 0;
      final supplement = WebMagnetSupplement(
        client: MagnetWebClient(
          fetch: (url) async {
            calls++;
            throw StateError('合成网络失败');
          },
        ),
      );
      expect(await supplement.resolveOnOpen('SSIS-123'), isEmpty);
      final afterFirst = calls;
      expect(afterFirst, greaterThan(0));
      expect(await supplement.resolveOnOpen('SSIS-123'), isEmpty);
      expect(calls, afterFirst);
    });

    test('无番号：零请求回空', () async {
      var calls = 0;
      final supplement = WebMagnetSupplement(
        client: MagnetWebClient(
          fetch: (url) async {
            calls++;
            return '';
          },
        ),
      );
      expect(await supplement.resolveOnOpen(''), isEmpty);
      expect(calls, 0);
    });
  });

  group('DetailScreen 在线磁力补位接线', () {
    const frameChannel = MethodChannel('moyi/frame_extractor');
    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(frameChannel, (_) async => null);
    });

    Future<void> pumpDetail(
      WidgetTester tester, {
      required Drama drama,
      required Future<List<String>> Function(String code) localLoader,
      required Future<List<MagnetWebHit>> Function(String code) webLoader,
    }) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = LocalStore(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        MaterialApp(
          home: DetailScreen(
            drama: drama,
            repository: _SiteDetailRepository(),
            store: store,
            localMagnetLoader: localLoader,
            webMagnetLoader: webLoader,
          ),
        ),
      );
    }

    Future<bool> waitFor(WidgetTester tester, Finder finder) async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (finder.evaluate().isNotEmpty) return true;
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
        await tester.pump(const Duration(milliseconds: 100));
      }
      return false;
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('本地无磁力→在线补出磁力区、逐条带来源 JavPK', (tester) async {
      final webCalls = <String>[];
      await pumpDetail(
        tester,
        drama: _ssisDrama,
        localLoader: (code) async => const [],
        webLoader: (code) async {
          webCalls.add(code);
          return const [_fakeHit];
        },
      );
      expect(
        await waitFor(tester, find.byKey(const ValueKey('web-magnets-section'))),
        isTrue,
      );
      expect(webCalls, ['SSIS-123']);
      expect(find.textContaining('JavPK'), findsWidgets);
      expect(
        find.byKey(ValueKey('web-magnet-${_fakeHit.link.url}')),
        findsOneWidget,
      );
    });

    testWidgets('在线也查不到：空区照常、页面无假磁力', (tester) async {
      await pumpDetail(
        tester,
        drama: _ssisDrama,
        localLoader: (code) async => const [],
        webLoader: (code) async => const [],
      );
      expect(await waitFor(tester, find.textContaining('SSIS-123')), isTrue);
      await settle(tester);
      expect(find.byKey(const ValueKey('web-magnets-section')), findsNothing);
      expect(find.textContaining('JavPK'), findsNothing);
    });

    testWidgets('本地有磁力：不查在线、走本地磁力行', (tester) async {
      var webCalls = 0;
      await pumpDetail(
        tester,
        drama: _ssisDrama,
        localLoader: (code) async =>
            const ['magnet:?xt=urn:btih:1663f760dd9aabbccddeeff0011223344556677'],
        webLoader: (code) async {
          webCalls++;
          return const [_fakeHit];
        },
      );
      expect(
        await waitFor(
          tester,
          find.byKey(const ValueKey('actress-local-magnet-section')),
        ),
        isTrue,
      );
      await settle(tester);
      expect(webCalls, 0);
      expect(find.byKey(const ValueKey('web-magnets-section')), findsNothing);
    });

    testWidgets('无番号：本地与在线都零请求', (tester) async {
      var localCalls = 0;
      var webCalls = 0;
      await pumpDetail(
        tester,
        drama: const Drama(
          id: 'json:chaoliu:plain-1',
          source: 'chaoliu',
          title: '普通电影没有番号',
          cover: 'https://example.test/cover.jpg',
          description: '站方简介原文',
          episodes: 1,
        ),
        localLoader: (code) async {
          localCalls++;
          return const [];
        },
        webLoader: (code) async {
          webCalls++;
          return const [_fakeHit];
        },
      );
      expect(await waitFor(tester, find.textContaining('普通电影没有番号')), isTrue);
      await settle(tester);
      expect(localCalls, 0);
      expect(webCalls, 0);
    });
  });
}
