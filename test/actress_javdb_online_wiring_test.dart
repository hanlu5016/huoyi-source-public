import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_online_lines.dart';
import 'package:moyi/actress/actress_online_parse.dart';
import 'package:moyi/actress/actress_online_sources.dart';
import 'package:moyi/actress/actress_py_lines.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/models.dart';

import 'fixtures.dart';

/// 本批（详情页 JavDB 在线播放接法核查＋补接，2026-11-28）
/// 的针对性夹具：
/// - AV01 搜索改走 AvPlay 接口路（POST /api/v1/videos/
///   search）：请求形、回包解析、命中页地址；
/// - AV01 取流：主清单规范地址直验是清单才用，验不过退
///   详情页解析；
/// - PH 搜索 404 判「未找到」不判失败；
/// - py 线路三态探活：失败与真没有分开；
/// - 线路区行序对齐 AvPlay（六源在前、123AV/PH 在后）。

const _av01ApiFixture = '''
{"videos":[
 {"id":219798,"dvd_id":"SNOS-444","title":"Japanese title",
  "seo_titles":{"cn":"中文标题 SNOS-444"},
  "title_translations":{"cn":"中文标题 SNOS-444"}},
 {"id":111,"dvd_id":"SNOS-445","title":"Another",
  "seo_titles":{"cn":"别的片"},
  "title_translations":{"cn":"别的片"}},
 {"id":222,"dvd_id":"SSIS-001","title":"Other code",
  "seo_titles":{"cn":"另一个番号"},
  "title_translations":{"cn":"另一个番号"}}
]}''';

class _PyProbeRepository extends FixtureRepository {
  _PyProbeRepository({this.mode = 'empty'});

  /// empty=搜不到 / fail=搜索抛错 / hit=命中且能解析。
  final String mode;

  @override
  Future<CatalogPage> searchProgress(String source, String query) async {
    if (mode == 'fail') throw AppFailure('蜘蛛异常');
    if (mode == 'hit') {
      return CatalogPage([
        Drama(id: 'hit-1', source: source, title: 'SNOS-444 命中标题'),
      ]);
    }
    return CatalogPage(const []);
  }

  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(drama, [
    Episode({'id': 'ep-1', 'title': '正片'}, 1),
  ]);

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    bool adBlock = true,
    int quality = 0,
    int route = 0,
  }) async => const PlaybackPlan(url: 'https://media.test/line.m3u8');
}

void main() {
  group('AV01 接口搜索', () {
    test('请求体与地址是 AvPlay 的接口形', () {
      expect(
        av01SearchApiUrl(),
        'https://www.av01.media/api/v1/videos/search'
        '?lang=cn&include_facets=true',
      );
      expect(av01SearchRequestBody(' SNOS-444 '), {
        'query': 'SNOS-444',
        'pagination': {'page': 1, 'limit': 10},
      });
      expect(
        av01ManifestUrl(219798),
        'https://www.av01.media/api/v1/videos/219798/manifest/master.m3u8',
      );
      expect(
        av01DetailUrl(219798, 'SNOS-444'),
        'https://www.av01.media/cn/video/219798/snos-444',
      );
    });

    test('回包解析只留番号命中、页地址与中文标题对', () {
      final cards = parseAv01ApiSearchCards(_av01ApiFixture, 'SNOS-444');
      expect(cards, hasLength(1));
      expect(
        cards.single.pageUrl,
        'https://www.av01.media/cn/video/219798/snos-444',
      );
      expect(cards.single.title, '中文标题 SNOS-444');
    });

    test('fetchCards 走 POST 接口路并带对请求体', () async {
      String? seenUrl;
      Map<String, dynamic>? seenBody;
      final cards = await const Av01ActressSource().fetchCards(
        primaryId: 'search',
        secondaryId: '',
        query: 'SNOS-444',
        page: 1,
        fetch: (url, headers) async => '',
        postJsonFetch: (url, headers, body) async {
          seenUrl = url;
          seenBody = body;
          return _av01ApiFixture;
        },
      );
      expect(seenUrl, av01SearchApiUrl());
      expect(seenBody?['query'], 'SNOS-444');
      expect(cards, hasLength(1));
      expect(cards.single.pageUrl, contains('/video/219798/snos-444'));
    });

    test('接口回非 JSON 时按失败抛，不装成未找到', () async {
      await expectLater(
        const Av01ActressSource().fetchCards(
          primaryId: 'search',
          secondaryId: '',
          query: 'SNOS-444',
          page: 1,
          fetch: (url, headers) async => '',
          postJsonFetch: (url, headers, body) async => '<html>shell</html>',
        ),
        throwsA(isA<AppFailure>()),
      );
    });
  });

  group('AV01 取流', () {
    test('主清单直验是清单就用规范地址', () async {
      final play = await const Av01ActressSource().resolvePlay(
        OnlineVideoCard(
          pageUrl: 'https://www.av01.media/cn/video/219798/snos-444',
          title: 'SNOS-444',
        ),
        fetch: (url, headers) async {
          if (url.contains('geo')) return '{"ttl":300}';
          if (url.contains('/manifest/')) {
            return '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nx.m3u8';
          }
          return '';
        },
      );
      expect(play.streamUrl, av01ManifestUrl(219798));
    });

    test('主清单验不过退详情页解析路', () async {
      const pageUrl = 'https://www.av01.media/cn/video/219798/snos-444';
      final play = await const Av01ActressSource().resolvePlay(
        OnlineVideoCard(pageUrl: pageUrl, title: 'SNOS-444'),
        fetch: (url, headers) async {
          if (url.contains('geo')) return '{"ttl":300}';
          if (url.contains('/manifest/')) return 'not a playlist';
          return '''
<html><head><link rel="canonical" href="$pageUrl"></head>
<body><h1>SNOS-444 Title</h1>
<video><source src="${av01ManifestUrl(219798)}"></video>
</body></html>''';
        },
      );
      expect(play.streamUrl, av01ManifestUrl(219798));
      expect(play.detail.title, 'SNOS-444 Title');
    });
  });

  group('PH 搜索 404', () {
    test('搜索 404 判未找到（回空表不抛）', () async {
      final cards = await const PhActressSource().fetchCards(
        primaryId: 'hot',
        secondaryId: 'all',
        query: 'SNOS-444',
        page: 1,
        fetch: (url, headers) async => throw AppFailure('内容源返回 404'),
      );
      expect(cards, isEmpty);
    });

    test('搜索非 404 失败照旧抛（标搜索失败）', () async {
      await expectLater(
        const PhActressSource().fetchCards(
          primaryId: 'hot',
          secondaryId: 'all',
          query: 'SNOS-444',
          page: 1,
          fetch: (url, headers) async => throw AppFailure('内容源连接超时'),
        ),
        throwsA(isA<AppFailure>()),
      );
    });

    test('浏览（无 query）404 照旧抛，不吞', () async {
      await expectLater(
        const PhActressSource().fetchCards(
          primaryId: 'hot',
          secondaryId: 'all',
          query: '',
          page: 1,
          fetch: (url, headers) async => throw AppFailure('内容源返回 404'),
        ),
        throwsA(isA<AppFailure>()),
      );
    });
  });

  group('py 线路三态探活', () {
    test('搜索抛错回 failed，不装成没有', () async {
      final (status, hit) = await actressPyLineProbe(
        repository: _PyProbeRepository(mode: 'fail'),
        sourceId: 'avdb',
        code: 'SNOS-444',
      );
      expect(status, ActressPyLineProbeStatus.failed);
      expect(hit, isNull);
    });

    test('搜不到回 empty', () async {
      final (status, hit) = await actressPyLineProbe(
        repository: _PyProbeRepository(mode: 'empty'),
        sourceId: 'avdb',
        code: 'SNOS-444',
      );
      expect(status, ActressPyLineProbeStatus.empty);
      expect(hit, isNull);
    });

    test('命中且解出直链回 found，兼容包装照旧回 hit', () async {
      final repository = _PyProbeRepository(mode: 'hit');
      final (status, hit) = await actressPyLineProbe(
        repository: repository,
        sourceId: 'avdb',
        code: 'SNOS-444',
      );
      expect(status, ActressPyLineProbeStatus.found);
      expect(hit?.plan.url, 'https://media.test/line.m3u8');
      final wrapped = await actressPyLineHit(
        repository: repository,
        sourceId: 'avdb',
        code: 'SNOS-444',
      );
      expect(wrapped?.plan.url, 'https://media.test/line.m3u8');
    });
  });

  testWidgets('线路区行序：AvPlay 六源在前、123AV/PH 在后', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ActressOnlineLinesSection(
              code: 'SNOS-444',
              onPlay: (_) {},
              sources: kActressLineSources,
              repository: _PyProbeRepository(mode: 'empty'),
              fetch: (url, headers) async => '',
              postJsonFetch: (url, headers, body) async =>
                  jsonEncode({'videos': const []}),
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    const expected = [
      'avdb',
      'javmenu',
      'memojav',
      'av01',
      'jable',
      'chaoliu',
      'av123',
      'ph',
    ];
    final tops = <String, double>{};
    for (final id in expected) {
      final finder = find.byKey(ValueKey('actress-online-line-$id'));
      expect(finder, findsOneWidget, reason: '行 $id 应出现');
      tops[id] = tester.getTopLeft(finder).dy;
    }
    final ordered = [...expected]
      ..sort((a, b) => tops[a]!.compareTo(tops[b]!));
    expect(ordered, expected);
    // py 源搜不到标「未找到」、不标失败（夹具仓库回空页）。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('actress-online-line-avdb')),
        matching: find.text('未找到'),
      ),
      findsOneWidget,
    );
  });
}
