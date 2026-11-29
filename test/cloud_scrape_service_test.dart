import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_service.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';
import 'package:moyi/cloud_scrape/scrape_store.dart';

class _CountingAdapter extends ScrapeAdapter {
  int calls = 0;

  @override
  String get id => 'javdb';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.coded};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls++;
    return const ScrapedMeta(
      title: '刮到的标题',
      coverUrl: 'https://img/w800.jpg',
      overview: '简介',
      actresses: ['甲'],
      rating: 4.1,
    );
  }
}

/// 离线 HTTP 桩：封面探测恒收、文本/JSON 恒空——服务语义
/// 测试（缓存/复用/队列）不该被本机真网络的 stall 拖超时
/// （真 HTTP 在本机出口会挂到连接超时，单条测试 30 秒上限
/// 必爆）。适配器取数形态由 engine 组与各适配器自测负责。
class _OfflineHttp extends ScrapeHttp {
  @override
  Future<bool> acceptCover(String url, {required int minWidth}) async => true;

  @override
  Future<String?> getText(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async => null;
}

CloudScrapeService _service(_CountingAdapter adapter, ScrapeStore store) {
  final settings = ScrapeSettings(
    siteEnabled: {'javdb': true},
    chains: {
      ScrapeKind.coded: ['javdb'],
    },
  );
  final engine = ScrapeEngine(
    http: _OfflineHttp(),
    settings: settings,
    adapters: {'javdb': adapter},
  );
  return CloudScrapeService(settings: settings, store: store, engine: engine);
}

void main() {
  group('刮削服务', () {
    test('刮成落盘、正缓存命中不重跑、手动重刮强刷', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      final service = _service(adapter, store);
      const item = ScrapeItemRef(
        key: 'k1',
        fileName: 'SSIS-001.mp4',
        providerId: 'pan115',
      );

      final first = await service.scrapeOne(item);
      expect(first, isNotNull);
      expect(first!.scraped, isTrue);
      expect(first.category, '有码');
      expect(first.meta!.title, '刮到的标题');
      expect(adapter.calls, 1);

      final cached = await service.scrapeOne(item);
      expect(cached!.scraped, isTrue);
      expect(adapter.calls, 1, reason: '正缓存新鲜应直接命中');

      final forced = await service.rescrape(item);
      expect(forced!.scraped, isTrue);
      expect(adapter.calls, 2, reason: '手动重刮必须强刷');

      expect((await store.get('k1'))!.scraped, isTrue);
    });

    test('同番号跨条目复用（一个番号只刮一次）', () async {
      final adapter = _CountingAdapter();
      final service = _service(adapter, ScrapeStore.inMemory());
      const a = ScrapeItemRef(
        key: 'k1',
        fileName: 'SSIS-001.mp4',
        providerId: 'quark',
      );
      const b = ScrapeItemRef(
        key: 'k2',
        fileName: '[FHD] SSIS-001 中文字幕.mp4',
        providerId: 'quark',
      );
      await service.scrapeOne(a);
      final reused = await service.scrapeOne(b);
      expect(reused!.scraped, isTrue);
      expect(adapter.calls, 1);
    });

    test('分不出型的条目不刮不记', () async {
      final adapter = _CountingAdapter();
      final store = ScrapeStore.inMemory();
      final service = _service(adapter, store);
      const item = ScrapeItemRef(
        key: 'k9',
        fileName: '第1集.mp4',
        providerId: 'pan115',
      );
      expect(await service.scrapeOne(item), isNull);
      expect(await store.get('k9'), isNull);
      expect(adapter.calls, 0);
    });

    test('后台队列批量刮并逐个回调', () async {
      final adapter = _CountingAdapter();
      final service = _service(adapter, ScrapeStore.inMemory());
      final got = <String>[];
      final done = Completer<void>();
      service.enqueue(
        const [
          ScrapeItemRef(
            key: 'q1',
            fileName: 'SSIS-001.mp4',
            providerId: 'pan115',
          ),
          ScrapeItemRef(
            key: 'q2',
            fileName: 'IPX-811.mp4',
            providerId: 'pan115',
          ),
          ScrapeItemRef(
            key: 'q3',
            fileName: '[整理] SSIS-001.mp4',
            providerId: 'pan115',
          ),
        ],
        onRecord: (record) {
          got.add(record.key);
          if (got.length == 3 && !done.isCompleted) done.complete();
        },
      );
      await done.future.timeout(const Duration(seconds: 30));
      expect(got, containsAll(['q1', 'q2', 'q3']));
      // q3 与 q1 同番号：走同番号复用，不多打适配器。
      expect(adapter.calls, 2);
    });
  });
}
