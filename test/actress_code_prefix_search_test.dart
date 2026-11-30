// 番号序号前缀兼容（2026-11-29 用户实报：001hmnf-071、016dht-0282
// 这类带序号前缀的番号有的能搜到、有的搜不到，用正番号就能搜到）。
//
// 钉住的口径：
// - 归一是通用算法（^\d{2,4} 序号前缀剥离 + 大小写/连字符归一），
//   不枚举已知前缀——库里不存在的造例（999xyz-999）照样工作；
// - 带前缀形与正番号互搜互通（四象限），近似番号不误认；
// - 真数字厂牌（1PONDO 的 1 是厂牌本身）与日期形码不误剥；
// - 片名/女优名搜索行为不变；
// - 线路缓存键、跨站命中判定、115 文件认亲共用同一等价口径。
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_database.dart';
import 'package:moyi/actress/actress_line_cache.dart';
import 'package:moyi/actress/actress_models.dart';
import 'package:moyi/cloud_drive/cloud_115_offline.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/crosssite_probe.dart';

void main() {
  group('正番号规范形（通用算法）', () {
    test('序号前缀剥离 + 去零归一', () {
      expect(canonicalAvCodeKey('001hmnf-071'), 'HMNF71');
      expect(canonicalAvCodeKey('016DHT-0282'), 'DHT282');
      expect(canonicalAvCodeKey('HMNF-071'), 'HMNF71');
      expect(canonicalAvCodeKey('hmnf071'), 'HMNF71');
      expect(canonicalAvCodeKey('SSIS-00123'), 'SSIS123');
    });

    test('库里不存在的造例照样归一（不靠库存凑）', () {
      expect(canonicalAvCodeKey('999xyz-999'), 'XYZ999');
      expect(canonicalAvCodeKey('888QRS-123'), 'QRS123');
      expect(avCodeBareForm('999xyz-999'), 'XYZ-999');
      expect(avCodeMatchKeys('999xyz-999'), {'999XYZ999', 'XYZ999'});
      expect(avCodeKeysOverlap('999XYZ-999', 'XYZ-999'), isTrue);
    });

    test('真数字厂牌与日期形不误剥', () {
      // 1 位数字是厂牌的一部分（1PONDO/1 本道），不剥。
      expect(canonicalAvCodeKey('1PONDO-102726'), '1PONDO102726');
      expect(avCodeBareForm('1pondo-102726'), isNull);
      // 纯数字日期形码没有字母段，不剥。
      expect(canonicalAvCodeKey('042816-01'), '04281601');
      expect(canonicalAvCodeKey('003826-001'), '003826001');
      expect(avCodeBareForm('042816-01'), isNull);
    });

    test('等价键集合与交集判定四象限', () {
      expect(avCodeMatchKeys('001HMNF-071'), {'001HMNF071', 'HMNF71'});
      expect(avCodeMatchKeys('HMNF-071'), {'HMNF71'});
      expect(avCodeKeysOverlap('001HMNF-071', 'HMNF-071'), isTrue);
      expect(avCodeKeysOverlap('HMNF-071', '001HMNF-071'), isTrue);
      expect(avCodeKeysOverlap('001HMNF-071', '001HMNF-071'), isTrue);
      expect(avCodeKeysOverlap('HMNF-071', 'HMNF-071'), isTrue);
      // 近似番号不误认（去零后前缀相撞的 SSIS-001/SSIS-100）。
      expect(avCodeKeysOverlap('SSIS-001', 'SSIS-100'), isFalse);
      expect(avCodeKeysOverlap('HMNF-071', 'HMNF-072'), isFalse);
    });

    test('查询键与 bare 形', () {
      expect(actressCodeQueryKey('001HMNF-071'), 'HMNF71');
      expect(actressCodeQueryKey('016dht-0282'), 'DHT282');
      expect(actressCodeQueryKey('1PONDO-102726'), '1PONDO102726');
      expect(avCodeBareForm('001hmnf-071'), 'HMNF-071');
      expect(avCodeBareForm('016DHT-0282'), 'DHT-0282');
      expect(avCodeBareForm('HMNF-071'), isNull);
      expect(avCodeBareForm('SSIS123'), isNull);
    });
  });

  group('内存库名单搜索四象限', () {
    late MemoryActressDatabase db;

    setUp(() {
      db = MemoryActressDatabase();
    });

    Future<ActressPerson> seedPerson(String name) async =>
        (await db.upsertRosterPerson(
          RosterPerson(
            source: ActressRosterSourceId.chaoliu,
            sourceId: 'id-$name',
            name: name,
            sex: 'female',
          ),
        ))!;

    Future<List<ActressPerson>> search(String query) => db.listPersons(
      sex: ActressSexFilter.all,
      sort: ActressSort.nameAsc,
      query: query,
      offset: 0,
      limit: 60,
    );

    test('库存正番号×搜带前缀、库存带前缀×搜正番号都命中同一作品', () async {
      final a = await seedPerson('女演员甲');
      final b = await seedPerson('女演员乙');
      await db.upsertWorks(a.localId, [
        const RosterFilm(code: 'HMNF-071', title: 'HMNF-071 标题甲'),
      ]);
      await db.upsertWorks(b.localId, [
        const RosterFilm(code: '016DHT-0282', title: '016DHT-0282 标题乙'),
      ]);
      // 库存正番号、搜带序号前缀。
      expect(
        (await search('001hmnf-071')).map((p) => p.displayName),
        ['女演员甲'],
      );
      // 库存带序号前缀、搜正番号（用户实报的搜不到场景）。
      expect(
        (await search('dht-0282')).map((p) => p.displayName),
        ['女演员乙'],
      );
      // 双带、双不带。
      expect(
        (await search('016DHT-0282')).map((p) => p.displayName),
        ['女演员乙'],
      );
      expect(
        (await search('HMNF-071')).map((p) => p.displayName),
        ['女演员甲'],
      );
      // 近似番号不串片。
      expect(await search('hmnf-072'), isEmpty);
      expect(await search('dht-0283'), isEmpty);
    });

    test('女优名搜索行为不变（名单搜不认片名是既有口径）', () async {
      final a = await seedPerson('女演员甲');
      await db.upsertWorks(a.localId, [
        const RosterFilm(code: 'HMNF-071', title: '独特片名甲'),
      ]);
      // 名单搜索既有口径：认人名与番号，不认作品片名（片名搜在
      // 片库 listFilms 的 title LIKE，本批未动）——行为保持不变。
      expect(
        (await search('女演员甲')).map((p) => p.displayName),
        ['女演员甲'],
      );
      expect(await search('独特片名'), isEmpty);
      expect(await search('123'), isEmpty);
    });
  });

  group('线路缓存键统一', () {
    CachedActressLine line() => const CachedActressLine(
      sourceId: 'site-a',
      sourceLabel: '站点甲',
      dramaId: 'site-a:HMNF-071',
      episodes: [
        CachedLineEpisode(
          title: '正片',
          url: 'https://example.com/1.m3u8',
          raw: {'id': 'https://example.com/1.m3u8', 'title': '正片'},
        ),
      ],
      savedAtMs: 0,
      lastSuccessAtMs: 0,
    );

    test('带前缀存、正番号读得到；删除跨写法生效', () async {
      String? stored;
      final cache = ActressLineCache(
        read: () async => stored,
        write: (value) async => stored = value,
      );
      await cache.recordSuccess('001HMNF-071', line());
      expect(await cache.linesFor('HMNF-071'), hasLength(1));
      expect(await cache.linesFor('001hmnf-071'), hasLength(1));
      await cache.removeLine('hmnf-071', 'site-a');
      expect(await cache.linesFor('001HMNF-071'), isEmpty);
    });

    test('正番号存、带前缀读得到', () async {
      String? stored;
      final cache = ActressLineCache(
        read: () async => stored,
        write: (value) async => stored = value,
      );
      await cache.recordSuccess('HMNF-071', line());
      expect(await cache.linesFor('001HMNF-071'), hasLength(1));
    });
  });

  group('跨站命中判定', () {
    test('带前缀目标×正番号标题、正番号目标×带前缀标题都认', () {
      expect(
        crossSiteHitMatches(
          title: 'HMNF-071 高清版',
          id: 'x1',
          avId: '001HMNF-071',
        ),
        isTrue,
      );
      expect(
        crossSiteHitMatches(
          title: '001HMNF-071 高清版',
          id: 'x1',
          avId: 'HMNF-071',
        ),
        isTrue,
      );
      expect(
        crossSiteHitMatches(
          title: 'HMNF-072 高清版',
          id: 'x1',
          avId: '001HMNF-071',
        ),
        isFalse,
      );
    });
  });

  group('115 文件认亲', () {
    CloudDriveFile file(String name) => CloudDriveFile(
      id: 'f-$name',
      name: name,
      isFolder: false,
      kind: CloudFileKind.video,
    );

    test('网盘存带前缀文件名、详情番号正番号能认出', () {
      final hit = pan115FileForCode([file('001HMNF-071.mp4')], 'HMNF-071');
      expect(hit?.name, '001HMNF-071.mp4');
      final miss = pan115FileForCode([file('001HMNF-072.mp4')], 'HMNF-071');
      expect(miss, isNull);
    });
  });
}
