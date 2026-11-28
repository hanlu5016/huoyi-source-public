import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/cid_map.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';

class FakeHttp extends ScrapeHttp {
  bool rejectDmm = false;

  @override
  Future<bool> acceptCover(String url, {required int minWidth}) async {
    if (url.contains('nowprinting') || url.contains('small')) return false;
    if (rejectDmm && url.contains('dmm.co.jp')) return false;
    return true;
  }
}

class FakeAdapter extends ScrapeAdapter {
  FakeAdapter(
    this._id,
    this._result, {
    Set<ScrapeKind>? kinds,
    required this.calls,
  }) : _kinds = kinds ?? {ScrapeKind.coded};

  final String _id;
  final ScrapedMeta? _result;
  final Set<ScrapeKind> _kinds;
  final List<String> calls;

  @override
  String get id => _id;

  @override
  Set<ScrapeKind> get kinds => _kinds;

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async {
    calls.add(_id);
    return _result;
  }
}

ScrapeSettings _settings({
  List<String> chain = const ['local', 'javdb', 'javbus'],
  Map<String, bool>? siteEnabled,
  Map<String, bool>? groupEnabled,
  int maxAdapters = 8,
}) {
  return ScrapeSettings(
    siteEnabled: siteEnabled ?? {'local': true, 'javdb': true, 'javbus': true},
    groupEnabled: groupEnabled ?? const {},
    chains: {ScrapeKind.coded: chain},
    maxAdaptersPerScrape: maxAdapters,
  );
}

const _query = ScrapeQuery(
  rawName: 'SSIS-001.mp4',
  kind: ScrapeKind.coded,
  code: 'SSIS-001',
);

void main() {
  group('链回退与字段合并', () {
    test('逐站回退、字段按优先级合并、来源留痕', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(),
        adapters: {
          'local': FakeAdapter('local', null, calls: calls),
          'javdb': FakeAdapter(
            'javdb',
            const ScrapedMeta(
              title: 'J 标题',
              coverUrl: 'https://img/w800-j.jpg',
            ),
            calls: calls,
          ),
          'javbus': FakeAdapter(
            'javbus',
            const ScrapedMeta(
              title: 'B 标题',
              coverUrl: 'https://img/w800-b.jpg',
              overview: 'B 简介',
              actresses: ['甲'],
              rating: 4.2,
            ),
            calls: calls,
          ),
        },
      );
      final meta = await engine.scrape(_query);
      expect(calls, ['local', 'javdb', 'javbus']);
      expect(meta, isNotNull);
      // 标题/封面优先级 javdb 在前；简介/女优/评分只有 javbus 有。
      expect(meta!.title, 'J 标题');
      expect(meta.overview, 'B 简介');
      expect(meta.actresses, ['甲']);
      expect(meta.rating, 4.2);
      expect(meta.fieldSources['title'], 'javdb');
      expect(meta.fieldSources['overview'], 'javbus');
    });

    test('富集早停：字段齐了不再打扰后面的站', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(),
        adapters: {
          'local': FakeAdapter(
            'local',
            const ScrapedMeta(
              title: 'T',
              coverUrl: 'https://img/w800.jpg',
              overview: '简介',
              actresses: ['甲'],
              rating: 4.0,
            ),
            calls: calls,
          ),
          'javdb': FakeAdapter('javdb', null, calls: calls),
          'javbus': FakeAdapter('javbus', null, calls: calls),
        },
      );
      await engine.scrape(_query);
      expect(calls, ['local']);
    });

    test('单站勾掉跳过、整组关掉全跳', () async {
      final calls = <String>[];
      Map<String, ScrapeAdapter> adapters() => {
        'local': FakeAdapter('local', null, calls: calls),
        'javdb': FakeAdapter(
          'javdb',
          const ScrapedMeta(title: 'T', coverUrl: 'https://img/w800.jpg'),
          calls: calls,
        ),
        'javbus': FakeAdapter('javbus', null, calls: calls),
      };
      final engineOff = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(siteEnabled: {'local': true, 'javdb': false, 'javbus': true}),
        adapters: adapters(),
      );
      await engineOff.scrape(_query);
      expect(calls, ['local', 'javbus']);

      calls.clear();
      final engineGroupOff = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(groupEnabled: {'coded': false}),
        adapters: adapters(),
      );
      final meta = await engineGroupOff.scrape(_query);
      expect(meta, isNull);
      expect(calls, isEmpty);
    });

    test('分型不认的站不调用、试站数封顶', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(
          chain: ['local', 'javdb', 'javbus', 'jav321'],
          maxAdapters: 2,
        ),
        adapters: {
          'local': FakeAdapter(
            'local',
            null,
            kinds: {ScrapeKind.uncensored},
            calls: calls,
          ),
          'javdb': FakeAdapter('javdb', null, calls: calls),
          'javbus': FakeAdapter('javbus', null, calls: calls),
          'jav321': FakeAdapter('jav321', null, calls: calls),
        },
      );
      // jav321 在设置默认档里是关的，这里 siteEnabled 只开了前三家。
      final meta = await engine.scrape(_query);
      expect(meta, isNull);
      expect(calls, ['javdb', 'javbus']);
    });
  });

  group('成功门槛与封面口径', () {
    test('只有标题没封面 → 不算刮成', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(chain: ['javdb']),
        adapters: {
          'javdb': FakeAdapter(
            'javdb',
            const ScrapedMeta(title: '只有标题'),
            calls: calls,
          ),
        },
      );
      final meta = await engine.scrape(_query);
      expect(meta, isNotNull);
      expect(meta!.complete, isFalse);
    });

    test('小图封面被占位过滤拒、换下一站的图', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(chain: ['javdb', 'javbus']),
        adapters: {
          'javdb': FakeAdapter(
            'javdb',
            const ScrapedMeta(
              title: 'T',
              coverUrl: 'https://img/small_poster.jpg',
            ),
            calls: calls,
          ),
          'javbus': FakeAdapter(
            'javbus',
            const ScrapedMeta(coverUrl: 'https://img/w800-b.jpg'),
            calls: calls,
          ),
        },
      );
      final meta = await engine.scrape(_query);
      expect(meta!.coverUrl, 'https://img/w800-b.jpg');
      expect(meta.complete, isTrue);
    });

    test('全部封面都是小图 → 清空封面、门槛不过', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(chain: ['javdb']),
        adapters: {
          'javdb': FakeAdapter(
            'javdb',
            const ScrapedMeta(
              title: 'T',
              coverUrl: 'https://img/small_poster.jpg',
            ),
            calls: calls,
          ),
        },
      );
      final meta = await engine.scrape(_query);
      expect(meta!.coverUrl, isEmpty);
      expect(meta.complete, isFalse);
    });

    test('DMM 高清升级：有 cid 时换大图、来源记 dmm', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: _settings(chain: ['javdb']),
        adapters: {
          'javdb': FakeAdapter(
            'javdb',
            const ScrapedMeta(
              title: 'T',
              coverUrl: 'https://img/w800-other.jpg',
              overview: 'o',
              actresses: ['甲'],
              rating: 4.0,
            ),
            calls: calls,
          ),
        },
      );
      final meta = await engine.scrape(_query);
      expect(meta!.coverUrl, dmmPosterUrl('ssis00001'));
      expect(meta.fieldSources['cover'], 'dmm');
    });

    test('DMM 图探不到（拒）时保留原封面', () async {
      final calls = <String>[];
      final engine = ScrapeEngine(
        http: FakeHttp()..rejectDmm = true,
        settings: _settings(chain: ['javdb']),
        adapters: {
          'javdb': FakeAdapter(
            'javdb',
            const ScrapedMeta(
              title: 'T',
              coverUrl: 'https://img/w800-other.jpg',
              overview: 'o',
              actresses: ['甲'],
              rating: 4.0,
            ),
            calls: calls,
          ),
        },
      );
      final meta = await engine.scrape(_query);
      expect(meta!.coverUrl, 'https://img/w800-other.jpg');
    });

    test('成人链总开关关 → 不刮', () async {
      final calls = <String>[];
      final settings = _settings(chain: ['javdb'])
        ..adultChainEnabled = false;
      final engine = ScrapeEngine(
        http: FakeHttp(),
        settings: settings,
        adapters: {'javdb': FakeAdapter('javdb', null, calls: calls)},
      );
      expect(await engine.scrape(_query), isNull);
      expect(calls, isEmpty);
    });
  });
}
