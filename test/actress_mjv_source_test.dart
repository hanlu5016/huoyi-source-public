// 演员库 MJV 新源批（2026-11-30）测试：
// - MissAV→MJV 尾段映射表：映射值都是 chaoliu 蜘蛛认的
//   分类形态；34 类框架逐个有归属（映射/类型下钻/未映射
//   保留 MissAV/已删除），不许有分类无声消失；
// - 线路槽位：py 线路表第四位是 MJV（chaoliu、懒查询）、
//   显示序第六位是 chaoliu、竞速表含 chaoliu 不含 missav；
// - MJV 探活：按番号直达详情（detail 吃 'code_<番号>'）、
//   不走搜索；解不出（解析型/空址）算 empty 不冒充 failed；
// - chaoliu 蜘蛛文件：域名轮换序钉死（mjv015 主、011/008/
//   006/005 免翻墙序）、类型索引与子路径分支在位。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_mjv_mapping.dart';
import 'package:moyi/actress/actress_online_lines.dart';
import 'package:moyi/actress/actress_py_lines.dart';
import 'package:moyi/actress/missav_categories.dart';
import 'package:moyi/models.dart';

import 'fixtures.dart';

class _MjvProbeRepository extends FixtureRepository {
  final searchCalls = <String>[];
  final detailIds = <String>[];
  var planNeedsParse = false;
  var planUrl = 'https://cdn.example.com/mjv.m3u8';

  @override
  Future<CatalogPage> searchProgress(String source, String query) async {
    searchCalls.add(source);
    return CatalogPage(const []);
  }

  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailIds.add('${drama.source}:${drama.id}');
    return DramaDetail(drama, [
      Episode({'id': 'jpcode:SSIS-123', 'title': '正片'}, 1),
    ]);
  }

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    bool adBlock = true,
    int quality = 0,
    int route = 0,
  }) async {
    return PlaybackPlan(
      url: planUrl,
      headers: const {'Referer': 'https://mjv015.com/'},
      needsParse: planNeedsParse,
    );
  }
}

void main() {
  group('MissAV→MJV 尾段映射表', () {
    test('映射值都是 chaoliu 蜘蛛认的分类形态', () {
      for (final entry in kMissavToMjvTailCategory.entries) {
        final v = entry.value;
        expect(
          v.endsWith('_random/all') ||
              v == 'content_news/all' ||
              v.startsWith('chinese_category/') ||
              v.startsWith('uncensored_makersr/'),
          isTrue,
          reason: '${entry.key} → $v 形态不对',
        );
      }
    });

    test('关键映射逐项钉死', () {
      expect(mjvTailCategoryFor('chinese-subtitle'), 'chinese_random/all');
      expect(mjvTailCategoryFor('new'), 'content_news/all');
      expect(mjvTailCategoryFor('release'), 'content_news/all');
      expect(mjvTailCategoryFor('uncensored-leak'), 'reducing-mosaic_random/all');
      expect(mjvTailCategoryFor('siro'), 'amateurjav_random/all');
      expect(mjvTailCategoryFor('heyzo'), 'uncensored_makersr/17/HEYZO');
      expect(mjvTailCategoryFor('1pondo'), startsWith('uncensored_makersr/32/'));
      expect(mjvTailCategoryFor('genres'), isNull);
      expect(mjvTailCategoryFor('makers'), isNull);
      expect(mjvTailCategoryFor('today-hot'), isNull);
      expect(mjvTailCategoryFor('fc2'), isNull);
    });

    test('34 类框架逐个有归属：映射∪下钻∪未映射∪已删除 = 全集', () {
      final all = kMissavCategories.map((c) => c.tid).toSet();
      expect(all, hasLength(34));
      final mapped = kMissavToMjvTailCategory.keys.toSet();
      final accounted = <String>{
        ...mapped,
        ...kMissavTailUnmappedTids,
        ...kMissavRemovedTids,
        'genres', // 类型走 MJV 索引下钻，不经映射表
      };
      expect(all.difference(accounted), isEmpty,
          reason: '有分类没归属：${all.difference(accounted)}');
      expect(mapped.intersection(kMissavTailUnmappedTids), isEmpty);
      expect(mapped.intersection(kMissavRemovedTids), isEmpty);
      // makers 在未映射表里（下钻保留 MissAV），不在映射表里。
      expect(kMissavTailUnmappedTids, contains('makers'));
    });

    test('厂商子路径与蜘蛛内置无码厂商表逐字一致', () {
      final spider = File('assets/py_spiders/chaoliu.py').readAsStringSync();
      for (final v in kMissavToMjvTailCategory.values) {
        if (v.startsWith('uncensored_makersr/')) {
          expect(spider, contains('"$v"'), reason: '蜘蛛表里没有 $v');
        }
      }
    });
  });

  group('线路槽位', () {
    test('py 线路表第四位是 MJV（chaoliu、懒查询），无 missav 条目', () {
      expect(kActressPyLineSources.map((s) => s.id),
          ['avdb', 'javmenu', 'memojav', 'chaoliu']);
      final mjv = kActressPyLineSources.last;
      expect(mjv.label, 'MJV');
      expect(mjv.lazy, isTrue);
    });

    test('显示序第六位（原 MissAV 槽位）是 chaoliu', () {
      expect(kActressLineDisplayOrder.indexOf('chaoliu'), 5);
      expect(kActressLineDisplayOrder, isNot(contains('missav')));
    });

    test('竞速表含 chaoliu、不含 missav（MissAV 走详情页 B 路）', () {
      expect(kActressPyRaceSourceIds, contains('chaoliu'));
      expect(kActressPyRaceSourceIds, isNot(contains('missav')));
    });
  });

  group('MJV 探活', () {
    test('按番号直达详情：detail 吃 code_<番号>、不走搜索', () async {
      final repo = _MjvProbeRepository();
      final (status, hit) = await actressPyLineProbe(
        repository: repo,
        sourceId: 'chaoliu',
        code: 'SSIS-123',
      );
      expect(status, ActressPyLineProbeStatus.found);
      expect(hit?.plan.url, 'https://cdn.example.com/mjv.m3u8');
      expect(repo.searchCalls, isEmpty);
      expect(repo.detailIds, ['chaoliu:code_SSIS-123']);
    });

    test('解析型计划算 empty 不冒充线路', () async {
      final repo = _MjvProbeRepository()..planNeedsParse = true;
      final (status, hit) = await actressPyLineProbe(
        repository: repo,
        sourceId: 'chaoliu',
        code: 'SSIS-123',
      );
      expect(status, ActressPyLineProbeStatus.empty);
      expect(hit, isNull);
    });
  });

  group('chaoliu 蜘蛛域名轮换与新分支', () {
    final spider = File('assets/py_spiders/chaoliu.py').readAsStringSync();

    test('轮换序钉死：mjv015 主、011/008/006/005 序', () {
      final start = spider.indexOf('DOMAINS = [');
      final end = spider.indexOf(']', start);
      final block = spider.substring(start, end);
      final order = [
        'mjv015.com',
        'mjv011.com',
        'mjv008.com',
        'mjv006.com',
        'mjv005.com',
      ];
      var last = -1;
      for (final host in order) {
        final at = block.indexOf(host);
        expect(at, greaterThan(last), reason: '$host 不在轮换序位上');
        last = at;
      }
      expect(spider, contains('_ACTIVE'));
    });

    test('类型索引与子路径分支在位', () {
      expect(spider, contains('"mjv_genres"'));
      expect(spider, contains('_category_genre_index'));
      expect(spider, contains('_category_subpath'));
      expect(spider, contains('chinese_category/'));
      expect(spider, contains('uncensored_makersr/'));
    });
  });
}
