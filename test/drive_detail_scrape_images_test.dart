// 网盘详情页取图新规矩（2026-11-30 用户令「网盘视频取不
// 到详情页就使用网盘刮出来的图片」）：详情补全链取不到图
// 时用该文件网盘刮削记录里已刮到的图片填充封面位/剧照位，
// 只顶空缺；真图后来到仍以真图为准；刮削也没图时保持现行
// 空态。钉三例组件测＋取数函数四例单测。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/code_meta_section.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/javdb_image.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const _scrapeCover = 'https://img.test/scrape-cover.jpg';
const _scrapeStill1 = 'https://img.test/scrape-s1.jpg';
const _scrapeStill2 = 'https://img.test/scrape-s2.jpg';
const _dbCover = 'https://img.test/db-cover.jpg';
const _realStill1 = 'https://c0.jdbstatic.com/samples/real1.jpg';
const _realStill2 = 'https://c0.jdbstatic.com/samples/real2.jpg';

String _envelope(Map<String, Object?> data) => jsonEncode({
  'success': true,
  'message': 'ok',
  'data': data,
});

/// 假 JavDB 客户端（与 actress_javdb_stills_test 同款回信
/// 形态）：搜索只回给定结果，详情接口给剧照，其余接口抛错
/// 由链内吞掉。
class _FakeJavdb {
  _FakeJavdb({required this.searchResults, required this.stillsById});

  final List<Map<String, dynamic>> searchResults;
  final Map<String, List<String>> stillsById;

  Future<String> fetch(String url) async {
    if (url.contains('api/v2/search')) {
      return _envelope({'movies': searchResults});
    }
    if (url.contains('api/v4/movies/')) {
      final id = url.split('api/v4/movies/').last;
      final stills = stillsById[id] ?? const <String>[];
      // v4 详情信封照 jar 版：data.movie 才是作品本体。
      return _envelope({
        'movie': {
          'preview_images': [
            for (final s in stills) {'large_url': s},
          ],
        },
      });
    }
    throw StateError('未预期的网址：$url');
  }

  JavdbApiClient get client => JavdbApiClient(fetch: fetch);
}

Map<String, dynamic> _movieJson(String id, String number) => {
  'id': id,
  'number': number,
  'title': 't',
  'thumb_url': '',
  'cover_url': '',
  'score': '',
  'release_date': '',
  'duration': 0,
  'actors': <dynamic>[],
  'tags': <dynamic>[],
};

/// 网盘详情仓库：站方详情只有选集与引擎标签（封面来源片），
/// 封面/剧照/背景全空——复刻截图形态。
class _CloudDetailRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    return DramaDetail(
      drama,
      [Episode({'id': '1', 'title': '第1集', 'currentEpisode': 1}, 1)],
      tags: const [
        DetailTag(id: 'kind', name: '视频'),
        DetailTag(id: 'cover', name: '封面：无封面'),
      ],
    );
  }
}

void main() {
  group('driveScrapeMetaForDrama 取数', () {
    ScrapeRecord record(String key, ScrapedMeta? meta, {String status = 'scraped'}) =>
        ScrapeRecord(
          key: key,
          fileName: 'f.mp4',
          kind: ScrapeKind.coded,
          code: 'SSIS-123',
          status: status,
          updatedAtMs: 0,
          meta: meta,
          category: 'pan115',
          fingerprint: 'pan115|f|f.mp4',
          folderId: '',
          folderPath: '',
        );

    const drama = Drama(
      id: 'pan115:file1',
      source: 'cloud:pan115',
      title: 'SSIS-123 网盘电影',
    );

    test('本文件记录有图按 id 命中', () async {
      final store = ScrapeStore.inMemory();
      await store.put(
        record(
          'pan115:file1',
          const ScrapedMeta(
            code: 'SSIS-123',
            title: 't',
            coverUrl: _scrapeCover,
            fanartUrl: '',
            stills: [_scrapeStill1],
          ),
        ),
      );
      final meta = await driveScrapeMetaForDrama(store, drama);
      expect(meta?.coverUrl, _scrapeCover);
      expect(meta?.stills, [_scrapeStill1]);
    });

    test('本文件没图时按番号复用同番号已刮记录', () async {
      final store = ScrapeStore.inMemory();
      await store.put(record('pan115:file1', null));
      await store.put(
        record(
          'pan115:file2',
          const ScrapedMeta(
            code: 'SSIS-123',
            title: 't',
            coverUrl: _scrapeCover,
            fanartUrl: '',
            stills: [],
          ),
        ),
      );
      final meta = await driveScrapeMetaForDrama(store, drama);
      expect(meta?.coverUrl, _scrapeCover);
    });

    test('失败记录里带的部分图（只有剧照）也认', () async {
      final store = ScrapeStore.inMemory();
      await store.put(
        record(
          'pan115:file1',
          const ScrapedMeta(
            code: 'SSIS-123',
            title: 't',
            coverUrl: '',
            fanartUrl: '',
            stills: [_scrapeStill2],
          ),
          status: 'failed',
        ),
      );
      final meta = await driveScrapeMetaForDrama(store, drama);
      expect(meta?.stills, [_scrapeStill2]);
    });

    test('记录无图或没记录都回 null', () async {
      final store = ScrapeStore.inMemory();
      await store.put(
        record(
          'pan115:file1',
          const ScrapedMeta(
            code: 'SSIS-123',
            title: 't',
            coverUrl: '',
            fanartUrl: '',
            stills: [],
          ),
        ),
      );
      expect(await driveScrapeMetaForDrama(store, drama), isNull);
      expect(
        await driveScrapeMetaForDrama(ScrapeStore.inMemory(), drama),
        isNull,
      );
    });
  });

  group('DetailScreen 网盘刮削补图', () {
    const drama = Drama(
      id: 'pan115:file1',
      source: 'cloud:pan115',
      title: 'SSIS-123 网盘电影',
      episodes: 1,
    );

    Future<void> pumpDetail(
      WidgetTester tester, {
      required JavdbApiClient client,
      required Future<ScrapedMeta?> Function(Drama drama)? scrapeLoader,
      Future<DbCodeEntry?> Function(String code)? dbEntryLoader,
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
            repository: _CloudDetailRepository(),
            store: store,
            javdbStillsClient: client,
            dbEntryLoader: dbEntryLoader ?? (_) async => null,
            driveScrapeMetaLoader: scrapeLoader,
          ),
        ),
      );
    }

    // 剧照区在懒加载滚动体下半段：轮询等补图落地的同时拖拽
    // 滚到该区（与 actress_javdb_stills_test 同口径）。
    Future<bool> waitForStillsSection(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        if (find
            .byKey(const ValueKey('detail-stills-section'))
            .evaluate()
            .isNotEmpty) {
          return true;
        }
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -400),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      return false;
    }

    Future<void> settleToBottom(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump(const Duration(milliseconds: 100));
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -400),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    bool hasNetworkImage(String url) => find
        .byWidgetPredicate(
          (w) =>
              w is Image &&
              w.image is NetworkImage &&
              (w.image as NetworkImage).url == url,
        )
        .evaluate()
        .isNotEmpty;

    bool hasJavdbImage(String url) => find
        .byWidgetPredicate((w) => w is JavdbImage && w.url == url)
        .evaluate()
        .isNotEmpty;

    bool hasCover(String cover) => find
        .byWidgetPredicate((w) => w is DramaCover && w.drama.cover == cover)
        .evaluate()
        .isNotEmpty;

    testWidgets('补全取不到＋刮削有图→详情页出刮削封面与剧照', (tester) async {
      final fake = _FakeJavdb(
        searchResults: [_movieJson('m9', 'SSIS-999')],
        stillsById: const {},
      );
      await pumpDetail(
        tester,
        client: fake.client,
        scrapeLoader: (_) async => const ScrapedMeta(
          code: 'SSIS-123',
          title: 't',
          coverUrl: _scrapeCover,
          fanartUrl: '',
          stills: [_scrapeStill1, _scrapeStill2],
        ),
      );
      expect(await waitForStillsSection(tester), isTrue);
      expect(hasNetworkImage(_scrapeStill1), isTrue);
      expect(hasNetworkImage(_scrapeStill2), isTrue);
      expect(hasCover(_scrapeCover), isTrue);
      // 刮削图在本机测试环境必然加载失败（网络图回 400）：
      // 页面其余部分照常渲染、无异常冒泡，即「加载失败不挡
      // 页面」的实证。
      expect(find.text('SSIS-123 网盘电影'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('补全有真图→不用刮削图（真封面与真剧照胜出）', (tester) async {
      final fake = _FakeJavdb(
        searchResults: [_movieJson('m1', 'SSIS-123')],
        stillsById: const {
          'm1': [_realStill1, _realStill2],
        },
      );
      await pumpDetail(
        tester,
        client: fake.client,
        dbEntryLoader: (_) async => (
          cover: _dbCover,
          content: '',
          pubdate: '',
          typeName: '',
        ),
        scrapeLoader: (_) async => const ScrapedMeta(
          code: 'SSIS-123',
          title: 't',
          coverUrl: _scrapeCover,
          fanartUrl: '',
          stills: [_scrapeStill1, _scrapeStill2],
        ),
      );
      expect(await waitForStillsSection(tester), isTrue);
      expect(hasJavdbImage(_realStill1), isTrue);
      expect(hasJavdbImage(_realStill2), isTrue);
      expect(hasNetworkImage(_scrapeStill1), isFalse);
      expect(hasNetworkImage(_scrapeStill2), isFalse);
      expect(hasCover(_dbCover), isTrue);
      expect(hasCover(_scrapeCover), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('刮削也无图→空态不变（无剧照区、封面仍空）', (tester) async {
      final fake = _FakeJavdb(
        searchResults: [_movieJson('m9', 'SSIS-999')],
        stillsById: const {},
      );
      await pumpDetail(tester, client: fake.client, scrapeLoader: (_) async => null);
      await settleToBottom(tester);
      expect(
        find.byKey(const ValueKey('detail-stills-section')),
        findsNothing,
      );
      expect(find.text('剧照'), findsNothing);
      // 封面保持空：海报位 DramaCover 的 cover 仍为空串（占位
      // 呈现），没有被任何图顶上。
      final covers = find.byWidgetPredicate((w) => w is DramaCover);
      expect(covers, findsWidgets);
      for (final element in covers.evaluate()) {
        expect((element.widget as DramaCover).drama.cover, isEmpty);
      }
      expect(find.text('SSIS-123 网盘电影'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
