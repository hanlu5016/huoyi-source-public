// 片库详情页对齐批（2026-11-28）详情页侧验证：
// 1) 桥层结构化演员在番号元数据没命中时回落显示（演员卡），
//    剧照区/信息卡吃桥层真字段，简介不再带「演员：」折叠行；
// 2) 本地库反查：站方详情封面/简介为空时按番号回填已导入
//    女优库真值，只填空位；
// 3) 仓库详情抛错且无候选时，点卡条目自带字段组装候选进页
//    （简介照常显示），选集区仍出报错面板带重试。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/code_meta_section.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/py_contract.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

Future<DbCodeCast> _noDbCast(String code) async => emptyDbCodeCast;

Future<DbCodeEntry?> _noDbEntry(String code) async => null;

Future<DbCodeEntry?> _libEntry(String code) async {
  if (code != 'XYZ-888') return null;
  return (
    cover: 'https://img.test/lib-cover.jpg',
    content: '本地库里的简介',
    pubdate: '2025-05-05',
    typeName: '',
  );
}

/// 详情直接走新 py 桥翻译一份站方原始详情（与真机同一条链）。
class _BridgeRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailCalls++;
    return PyContract.detailFromResult('pyjav', drama, {
      'list': [
        {
          'vod_id': 'ABW-999',
          'vod_name': 'ABW-999 测试片',
          'vod_pic': 'https://img.test/cover.jpg',
          'vod_actor': '演员甲 / 演员乙',
          'vod_director': '导演丙',
          'vod_area': '日本',
          'vod_pubdate': '2026-01-02',
          'vod_content': '这是简介原文',
          'type_name': '有码',
          'vod_play_from': '在线播放',
          'vod_play_url': '正片\$https://p.test/main.mp4',
          'stills': ['https://img.test/s1.jpg', 'https://img.test/s2.jpg'],
        },
      ],
    });
  }
}

/// 详情自带封面/简介全空，等本地库反查回填。
class _BareRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailCalls++;
    return DramaDetail(drama, [
      Episode({'id': 'https://p.test/x.mp4', 'title': '正片'}, 1),
    ]);
  }
}

/// 仓库详情直接抛错（未注册源/站点挂了的入口实况）。
class _FailRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailCalls++;
    throw Exception('仓库详情失败');
  }
}

Future<void> _pumpDetail(
  WidgetTester tester, {
  required Drama drama,
  required FixtureRepository repository,
  Future<DbCodeEntry?> Function(String code)? dbEntryLoader,
  required bool Function() ready,
  Size viewSize = const Size(500, 1600),
}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = viewSize;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = LocalStore(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: DetailScreen(
        drama: drama,
        repository: repository,
        store: store,
        dbCastLoader: _noDbCast,
        dbEntryLoader: dbEntryLoader ?? _noDbEntry,
      ),
    ),
  );
  // 后台补充链是真异步（JavDB/本地库），放行真时间再轮询断言点。
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (ready()) break;
  }
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  testWidgets('桥层演员回落显示、剧照与信息卡吃桥层真字段、简介不折演员', (tester) async {
    const drama = Drama(
      id: 'pyjav:ABW-999',
      source: 'pyjav',
      sourceId: 'ABW-999',
      title: 'ABW-999 测试片',
      episodes: 1,
    );
    await _pumpDetail(
      tester,
      drama: drama,
      repository: _BridgeRepository(),
      ready: () => find.text('演员甲').evaluate().isNotEmpty,
    );
    expect(find.text('演员甲'), findsOneWidget);
    expect(find.text('演员乙'), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-stills-section')), findsOneWidget);
    expect(find.byKey(const ValueKey('detail-info-card')), findsOneWidget);
    expect(find.text('导演丙'), findsOneWidget);
    expect(find.text('日本'), findsOneWidget);
    // 简介区在滚动区下方（页面内有多个滚动体，自动选滚动体
    // 会撞多义），手动拖主滚动区直到简介出现再断言。
    for (var i = 0; i < 8; i++) {
      if (find.text('这是简介原文').evaluate().isNotEmpty) break;
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('这是简介原文'), findsOneWidget);
    expect(find.textContaining('演员：'), findsNothing);
  });

  testWidgets('本地库反查回填空缺的简介与发行日期', (tester) async {
    const drama = Drama(
      id: 'pyjav:XYZ-888',
      source: 'pyjav',
      sourceId: 'XYZ-888',
      title: 'XYZ-888 某片',
      episodes: 1,
    );
    await _pumpDetail(
      tester,
      drama: drama,
      repository: _BareRepository(),
      dbEntryLoader: _libEntry,
      ready: () => find.text('本地库里的简介').evaluate().isNotEmpty,
    );
    expect(find.text('本地库里的简介'), findsOneWidget);
    expect(find.text('2025-05-05'), findsOneWidget);
  });

  testWidgets('仓库详情抛错时落候选进页：简介照显、选集区报错带重试', (tester) async {
    const drama = Drama(
      id: 'pyjav:QWE-777',
      source: 'pyjav',
      sourceId: 'QWE-777',
      title: 'QWE-777 命中片',
      description: '命中自带简介',
      cover: 'https://img.test/hit.jpg',
      tags: ['标签甲'],
      episodes: 1,
    );
    // 宽屏布局：左栏各区与报错面板并存（窄屏报错分支不排
    // 简介区，是既有版式属性，不在本批改动范围）。
    await _pumpDetail(
      tester,
      drama: drama,
      repository: _FailRepository(),
      viewSize: const Size(1000, 1600),
      ready: () => find.text('剧集信息暂时不可用').evaluate().isNotEmpty,
    );
    expect(find.text('剧集信息暂时不可用'), findsOneWidget);
    expect(find.text('命中自带简介'), findsOneWidget);
    expect(find.text('QWE-777 命中片'), findsWidgets);
  });
}
