// 1wk.top 接入（2026-11-30）：磁力补位与剧照补位的解析/
// 全程/接线钉死例。夹具是本机实拉的 1wk.top 真页（搜索页
// 与 SSIS-123 / NNOD-001 搜索结果页、文章页）——只验解析
// 与接线，真网终验待装机。用例口径与 magnet_web_sources
// 既有钉死例一致：本地有则不查、补出带来源、全失败空区
// 无假数据、无番号零请求；剧照只补缺失不覆盖真图。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_online_detail.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/magnet_web_sources.dart';
import 'package:moyi/actress/onewk_web.dart';

String _fixture(String name) =>
    File('test/fixtures/$name').readAsStringSync();

String get _searchPageHtml => _fixture('onewk_search_page.html');
String get _searchSsisHtml => _fixture('onewk_search_ssis123.html');
String get _searchNnodHtml => _fixture('onewk_search_nnod001.html');
String get _articleSsisHtml => _fixture('onewk_article_ssis123.html');
String get _articleNnodHtml => _fixture('onewk_article_nnod001.html');

/// 假取数：按网址回实拉夹具，并记下所有请求网址。
class _FakeFetch {
  final requested = <String>[];

  Future<String> call(String url) async {
    requested.add(url);
    if (url == '$onewkBaseUrl/search.php') return _searchPageHtml;
    if (url.contains('/search.php')) {
      if (url.contains('NNOD-001')) return _searchNnodHtml;
      return _searchSsisHtml;
    }
    if (url.contains('/c/O23g718qGxNh69T0eMEo0A==')) {
      return _articleSsisHtml;
    }
    if (url.contains('/c/2RBSd69Oo0qmovsgcTIc1Q==')) {
      return _articleNnodHtml;
    }
    throw StateError('未预期的网址：$url');
  }
}

void main() {
  group('1wk 解析（实拉夹具）', () {
    test('搜索令牌：从搜索页表单抽出 code+hash，坏页回 null', () {
      final token = onewkSearchTokenOf(onewkDecodeBlocks(_searchPageHtml));
      expect(token, isNotNull);
      expect(token!.code, isNotEmpty);
      expect(token.hash, isNotEmpty);
      expect(onewkSearchTokenOf('<html><body>无</body></html>'), isNull);
    });

    test('搜索认亲：番号在卡片 span 里，按等价认出文章路径', () {
      expect(
        onewkArticlePathOf(onewkDecodeBlocks(_searchSsisHtml), 'SSIS-123'),
        '/c/O23g718qGxNh69T0eMEo0A==',
      );
      expect(
        onewkArticlePathOf(onewkDecodeBlocks(_searchNnodHtml), 'NNOD-001'),
        '/c/2RBSd69Oo0qmovsgcTIc1Q==',
      );
      expect(
        onewkArticlePathOf(onewkDecodeBlocks(_searchSsisHtml), 'IPX-999'),
        isNull,
      );
    });

    test('磁力表：SSIS-123 共 28 条、逐条验真', () {
      final links = onewkMagnetsOf(onewkDecodeBlocks(_articleSsisHtml));
      expect(links, hasLength(28));
      for (final link in links) {
        expect(link.url, startsWith('magnet:?xt=urn:btih:'));
        expect(
          RegExp(r'btih:[0-9A-Fa-f]{40}').hasMatch(link.url),
          isTrue,
          reason: link.url,
        );
      }
      expect(
        links.first.url,
        contains('7CEA8E75017C618461F4558B74C09BFC33D06E98'),
      );
      expect(links.first.sizeLabel, '5.43GB');
      expect(links.first.date, '20221231');
    });

    test('磁力表：NNOD-001 共 9 条', () {
      final links = onewkMagnetsOf(onewkDecodeBlocks(_articleNnodHtml));
      expect(links, hasLength(9));
      expect(links.every((l) => l.url.startsWith('magnet:?')), isTrue);
    });

    test('磁力表：没有磁力表的页回空、不编数据', () {
      expect(onewkMagnetsOf('<html><body>无</body></html>'), isEmpty);
      expect(onewkMagnetsOf(onewkDecodeBlocks(_searchSsisHtml)), isEmpty);
    });

    test('剧照：只收剧照区（#hiddenButton）内的图，SSIS-123 共 10 张', () {
      final stills = onewkStillsOf(onewkDecodeBlocks(_articleSsisHtml));
      expect(stills, hasLength(10));
      expect(
        stills.every((u) => u.contains('pics.dmm.co.jp')),
        isTrue,
      );
      expect(stills.first, contains('ssis00123jp-1'));
      expect(stills.last, contains('ssis00123jp-10'));
    });

    test('剧照：NNOD-001 共 20 张', () {
      final stills = onewkStillsOf(onewkDecodeBlocks(_articleNnodHtml));
      expect(stills, hasLength(20));
      expect(
        stills.every((u) => u.contains('awsimgsrc.dmm.co.jp')),
        isTrue,
      );
    });

    test('剧照：没有剧照区的页回空', () {
      expect(onewkStillsOf('<html><body>无</body></html>'), isEmpty);
      expect(onewkStillsOf(onewkDecodeBlocks(_searchSsisHtml)), isEmpty);
    });
  });

  group('1wk 全程（假取数+实拉夹具）', () {
    test('磁力：带令牌搜索→认亲→解出 28 条', () async {
      final fake = _FakeFetch();
      final links = await onewkMagnetsForCode(fake.call, 'SSIS-123');
      expect(links, hasLength(28));
      final searchUrl = fake.requested.firstWhere(
        (u) => u.startsWith(onewkBaseUrl) && u.contains('/search.php?s='),
      );
      expect(searchUrl, contains('code='));
      expect(searchUrl, contains('hash='));
    });

    test('磁力：NNOD-001 解出 9 条', () async {
      final fake = _FakeFetch();
      final links = await onewkMagnetsForCode(fake.call, 'NNOD-001');
      expect(links, hasLength(9));
    });

    test('剧照：NNOD-001 解出 20 张', () async {
      final fake = _FakeFetch();
      final stills = await onewkStillsForCode(fake.call, 'NNOD-001');
      expect(stills, hasLength(20));
    });

    test('名单全程：只跑 1wk 源时命中带来源标 1wk', () async {
      final fake = _FakeFetch();
      final onewkSource = magnetWebSources.firstWhere(
        (s) => s.id == 'onewk',
      );
      final client = MagnetWebClient(
        fetch: fake.call,
        sources: [onewkSource],
      );
      final hits = await client.searchAll('SSIS-123');
      expect(hits, hasLength(28));
      expect(hits.every((h) => h.sourceId == 'onewk'), isTrue);
      expect(hits.every((h) => h.sourceLabel == '1wk'), isTrue);
    });

    test('名单构成：最终序恰为 javpk → onewk 两家', () {
      // 2026-11-30 晚用户令撤 javgood、avgod（撤站小批落名单
      // 文件），名单最终只剩 javpk 与 1wk 两家、序不变。
      expect(
        magnetWebSources.map((s) => s.id).toList(),
        ['javpk', 'onewk'],
      );
    });
  });

  group('剧照补位链（1wk 档）', () {
    JavdbApiClient deadClient() => JavdbApiClient(
      fetch: (url) async => throw StateError('合成网络失败'),
    );

    test('JavDB 两路都空：落到 1wk 档补出', () async {
      var calls = 0;
      final stills = await actressJavdbStillsSupplement(
        current: const [],
        code: 'SSIS-123',
        client: deadClient(),
        onewkStillsLoader: (code) async {
          calls++;
          return ['https://pics.dmm.co.jp/sample1.jpg'];
        },
      );
      expect(stills, ['https://pics.dmm.co.jp/sample1.jpg']);
      expect(calls, 1);
    });

    test('本地已有真剧照：不查 1wk、原样返回', () async {
      var calls = 0;
      const existing = ['https://img.example.com/page-still.jpg'];
      final stills = await actressJavdbStillsSupplement(
        current: existing,
        code: 'SSIS-123',
        client: deadClient(),
        onewkStillsLoader: (code) async {
          calls++;
          return ['https://pics.dmm.co.jp/sample1.jpg'];
        },
      );
      expect(stills, existing);
      expect(calls, 0);
    });

    test('全链失败：回原空、无假数据', () async {
      final stills = await actressJavdbStillsSupplement(
        current: const [],
        code: 'SSIS-123',
        client: deadClient(),
        onewkStillsLoader: (_) async => const [],
      );
      expect(stills, isEmpty);
    });

    test('无番号：1wk 零请求', () async {
      var calls = 0;
      final stills = await actressJavdbStillsSupplement(
        current: const [],
        code: '---',
        client: deadClient(),
        onewkStillsLoader: (code) async {
          calls++;
          return ['https://pics.dmm.co.jp/sample1.jpg'];
        },
      );
      expect(stills, isEmpty);
      expect(calls, 0);
    });
  });
}
