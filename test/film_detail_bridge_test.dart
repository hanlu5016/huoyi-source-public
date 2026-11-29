// 片库详情页对齐批（2026-11-28）：四条详情桥的字段映射。
// 站方详情里本来就有的演员/剧照/导演/地区等真字段必须照实
// 进 DramaDetail（castNames/stills/extraInfo/tags），演员不再
// 折进简介文本；源里没有的字段保持空、不编造。
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/idj_contract.dart';
import 'package:moyi/jar_bridge.dart';
import 'package:moyi/models.dart';
import 'package:moyi/py_contract.dart';

void main() {
  group('PyContract.detailFromResult 字段映射', () {
    const base = Drama(
      id: 'py:abjav:ABW-999',
      source: 'py:abjav',
      sourceId: 'ABW-999',
      title: '旧标题',
    );

    test('演员拆结构化、剧照/信息行/标签照实映射、简介不折演员', () {
      final detail = PyContract.detailFromResult('py:abjav', base, {
        'list': [
          {
            'vod_id': 'ABW-999',
            'vod_name': 'ABW-999 测试片',
            'vod_pic': 'https://img.test/cover.jpg',
            'vod_actor': '演员甲 / 演员乙',
            'vod_director': '导演丙',
            'vod_area': '日本',
            'vod_lang': '日语',
            'vod_pubdate': '2026-01-02',
            'vod_year': '2026',
            'vod_content': '这是简介原文',
            'type_name': '有码',
            'vod_tag': '标签甲、标签乙',
            'vod_play_from': '在线播放',
            'vod_play_url': '正片\$https://p.test/main.mp4',
            'stills': ['https://img.test/s1.jpg', 'https://img.test/s2.jpg'],
          },
        ],
      });
      expect(detail.drama.description, '这是简介原文');
      expect(detail.drama.description, isNot(contains('演员：')));
      expect(detail.castNames, ['演员甲', '演员乙']);
      expect(detail.stills, [
        'https://img.test/s1.jpg',
        'https://img.test/s2.jpg',
      ]);
      expect(detail.extraInfo, contains(('导演', '导演丙')));
      expect(detail.extraInfo, contains(('地区', '日本')));
      expect(detail.extraInfo, contains(('语言', '日语')));
      // 上映日期优先于年份；演员名不进标签。
      expect(detail.drama.onlineDate, '2026-01-02');
      final tagNames = [for (final tag in detail.tags) tag.name];
      expect(tagNames, containsAll(['有码', '标签甲', '标签乙']));
      expect(tagNames, isNot(contains('演员甲')));
      expect(detail.episodes.length, 1);
    });

    test('源里没给的可选字段保持空', () {
      final detail = PyContract.detailFromResult('py:abjav', base, {
        'list': [
          {
            'vod_id': 'ABW-999',
            'vod_name': 'ABW-999 测试片',
            'vod_content': '只有简介',
            'vod_play_url': '正片\$https://p.test/main.mp4',
          },
        ],
      });
      expect(detail.castNames, isEmpty);
      expect(detail.stills, isEmpty);
      expect(detail.extraInfo, isEmpty);
      expect(detail.tags, isEmpty);
      expect(detail.drama.description, '只有简介');
    });

    test('演员分隔符五花八门都拆、「素人」剔除', () {
      final detail = PyContract.detailFromResult('py:abjav', base, {
        'list': [
          {
            'vod_id': 'ABW-999',
            'vod_name': 'x',
            'vod_actor': '甲、乙,丙，丁 / 素人',
            'vod_play_url': '正片\$https://p.test/main.mp4',
          },
        ],
      });
      expect(detail.castNames, ['甲', '乙', '丙', '丁']);
    });
  });

  group('IdjContract.detailFromResult 字段映射', () {
    const base = Drama(
      id: 'idj:x:1',
      source: 'idj:x',
      sourceId: '1',
      title: '旧标题',
    );

    test('duration/actors/stills/backdrop 照实映射', () {
      final detail = IdjContract.detailFromResult('idj:x', base, {
        'id': '1',
        'title': '插件片',
        'cover': 'https://img.test/c.jpg',
        'desc': '插件简介',
        'duration': '120分钟',
        'actors': ['演员甲', '演员乙'],
        'stills': ['https://img.test/s1.jpg'],
        'backdrop': 'https://img.test/bg.jpg',
        'tags': ['标签甲'],
        'lines': [
          {
            'name': '线路一',
            'episodes': [
              {'id': 'e1', 'name': '正片'},
            ],
          },
        ],
      });
      expect(detail.castNames, ['演员甲', '演员乙']);
      expect(detail.stills, ['https://img.test/s1.jpg']);
      expect(detail.backdrop, 'https://img.test/bg.jpg');
      expect(detail.extraInfo, contains(('长度', '120分钟')));
      expect(detail.episodes.length, 1);
    });

    test('没给的可选字段保持空', () {
      final detail = IdjContract.detailFromResult('idj:x', base, {
        'id': '1',
        'title': '插件片',
        'lines': [
          {
            'name': '线路一',
            'episodes': [
              {'id': 'e1', 'name': '正片'},
            ],
          },
        ],
      });
      expect(detail.castNames, isEmpty);
      expect(detail.stills, isEmpty);
      expect(detail.extraInfo, isEmpty);
      expect(detail.backdrop, isEmpty);
    });
  });

  group('DramaDetail.fromJson 附加字段', () {
    Map<String, dynamic> payload(Map<String, dynamic> extra) => {
      'drama': {'id': 'g:1', 'source': 'seku', 'title': '核片'},
      'chapters': [
        {'id': '1', 'title': '第1集'},
      ],
      ...extra,
    };

    test('extraInfo 二元组列表解析（此前恒空）', () {
      final detail = DramaDetail.fromJson(
        payload({
          'extraInfo': [
            ['发行日期', '2026-01-02'],
            ['制作商', '某社'],
            ['', '无名丢弃'],
            ['空值', ''],
          ],
        }),
      );
      expect(detail.extraInfo, [('发行日期', '2026-01-02'), ('制作商', '某社')]);
    });

    test('extraInfo 映射形态解析', () {
      final detail = DramaDetail.fromJson(
        payload({
          'extraInfo': {'系列': 'S1', '评分': '4.5'},
        }),
      );
      expect(detail.extraInfo, contains(('系列', 'S1')));
      expect(detail.extraInfo, contains(('评分', '4.5')));
    });

    test('castNames 从 actors 映射列表解析', () {
      final detail = DramaDetail.fromJson(
        payload({
          'actors': [
            {'name': '演员甲'},
            {'name': '演员乙'},
            {'name': '演员甲'},
          ],
        }),
      );
      expect(detail.castNames, ['演员甲', '演员乙']);
    });

    test('没给附加字段时全空', () {
      final detail = DramaDetail.fromJson(payload({}));
      expect(detail.extraInfo, isEmpty);
      expect(detail.castNames, isEmpty);
    });
  });

  group('JarBridge.detail 字段映射', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('moyi/jarbridge');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const spec = JarSiteSpec(
      siteId: 'jar:testcfg:TestSpider',
      configId: 'testcfg',
      name: '测试站',
      className: 'com.github.catvod.spider.TestSpider',
      jarUrl: 'https://example.com/test.jar',
      jarMd5: '',
      ext: '{}',
    );

    setUp(() {
      JarBridge.setTestJarPath('testcfg', '/tmp/test.jar');
      JarBridge.register(spec);
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'call') return null;
        final args = Map<String, dynamic>.from(call.arguments as Map);
        if (args['method'] != 'detailContent') return {'text': '{}'};
        return {
          'text': jsonEncode({
            'list': [
              {
                'vod_id': 'J-1',
                'vod_name': 'jar 测试片',
                'vod_pic': 'https://img.test/j.jpg',
                'vod_actor': '演员甲、演员乙',
                'vod_director': '导演丙',
                'vod_area': '日本',
                'vod_tag': '标签甲,标签乙',
                'vod_content': 'jar 简介',
                'vod_year': '2026',
                'vod_play_from': '正片',
                'vod_play_url': '正片\$https://p.test/j.mp4',
                'stills': ['https://img.test/js1.jpg'],
              },
            ],
          }),
        };
      });
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      JarBridge.unregister(spec.siteId);
      JarBridge.clearTestJarPaths();
      JarBridge.resetTestHomeCache();
    });

    test('演员拆出标签、剧照与信息行照实映射', () async {
      const drama = Drama(
        id: 'jar:testcfg:TestSpider:J-1',
        source: 'jar:testcfg:TestSpider',
        sourceId: 'J-1',
        title: 'jar 测试片',
      );
      final detail = await JarBridge.detail(spec, drama);
      expect(detail.castNames, ['演员甲', '演员乙']);
      final tagNames = detail.drama.tags;
      expect(tagNames, containsAll(['标签甲', '标签乙']));
      expect(tagNames, isNot(contains('演员甲')));
      expect(detail.stills, ['https://img.test/js1.jpg']);
      expect(detail.extraInfo, contains(('导演', '导演丙')));
      expect(detail.extraInfo, contains(('地区', '日本')));
      expect(detail.drama.description, 'jar 简介');
      expect(detail.episodes.length, 1);
    });
  });
}
