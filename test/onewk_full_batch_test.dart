// 1wk 全量补齐（2026-12-01）：桥层磁力承载、未上线文案、
// 站方磁力区＋115 自动离线接线、片库 MissAV 换位与演员库内
// 部源保留、漫画两区注册的钉死例。真网全链自检在工地脚本
// selfcheck.py（实拉活站），这里只验解析/接线/注册口径。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/builtin_py_sites.dart';
import 'package:moyi/cloud_drive/cloud_115_offline.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart' show CloudDirectLink;
import 'package:moyi/content_models.dart';
import 'package:moyi/content_registry.dart';
import 'package:moyi/core_bridge.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/py_contract.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const _magnetUrl =
    'magnet:?xt=urn:btih:22D3262E27B4D179A31B44CC8957780B6F92F9ABCDEF'
    '&dn=SSIS-123';

Map<String, dynamic> _detailResult({
  List<Object?> magnets = const [],
  String warning = '',
  bool withEpisodes = false,
}) {
  return {
    'list': [
      {
        'vod_id': 'SSIS-123',
        'vod_name': 'SSIS-123 样本',
        'vod_pic': '',
        'vod_content': '',
        if (withEpisodes) 'vod_play_from': '1wk预览',
        if (withEpisodes)
          'vod_play_url': '预览\$https://example.test/sample.mp4',
        if (magnets.isNotEmpty) 'magnets': magnets,
        if (warning.isNotEmpty) 'vod_warning': warning,
      },
    ],
  };
}

const _baseDrama = Drama(
  id: 'onewk:SSIS-123',
  source: 'onewk',
  sourceId: 'SSIS-123',
  title: 'SSIS-123 样本',
);

void main() {
  group('PyContract 站方磁力承载', () {
    test('magnets 列表照 jar 路同形状映射，非磁力条目剔除', () {
      final detail = PyContract.detailFromResult(
        'onewk',
        _baseDrama,
        _detailResult(
          magnets: [
            {
              'name': 'SSIS-123_FHD_CH',
              'url': _magnetUrl,
              'sizeLabel': '5.43GB',
              'quality': '',
              'date': '20221231',
              'tags': ['字幕', '高清'],
            },
            {'name': '假条目', 'url': 'https://example.test/not-a-magnet'},
          ],
        ),
      );
      expect(detail.magnets, hasLength(1));
      final magnet = detail.magnets.single;
      expect(magnet.url, _magnetUrl);
      expect(magnet.name, 'SSIS-123_FHD_CH');
      expect(magnet.sizeLabel, '5.43GB');
      expect(magnet.date, '20221231');
      expect(magnet.tags, ['字幕', '高清']);
      expect(magnet.metaLabel, contains('2022-12-31'));
    });

    test('无 magnets 键时为空列表，不受影响', () {
      final detail = PyContract.detailFromResult(
        'onewk',
        _baseDrama,
        _detailResult(),
      );
      expect(detail.magnets, isEmpty);
    });
  });

  group('PyContract 未上线文案', () {
    test('无集数时优先用蜘蛛 vod_warning', () {
      final detail = PyContract.detailFromResult(
        'onewk',
        _baseDrama,
        _detailResult(warning: '尚未上线（预计 2026-12-21 上线），站方暂未提供播放与磁力'),
      );
      expect(detail.warning, startsWith('尚未上线'));
    });

    test('无集数且蜘蛛没给文案时落回通用提示', () {
      final detail = PyContract.detailFromResult(
        'onewk',
        _baseDrama,
        _detailResult(),
      );
      expect(detail.warning, '该站详情未提供播放地址');
    });

    test('有集数时不挂未上线文案', () {
      final detail = PyContract.detailFromResult(
        'onewk',
        _baseDrama,
        _detailResult(warning: '尚未上线', withEpisodes: true),
      );
      expect(detail.episodes, isNotEmpty);
      expect(detail.warning, isEmpty);
    });
  });

  group('片库 MissAV 换位 / 演员库内部源', () {
    test('片库 entries 不再有 missav、onewk 在册', () {
      final ids = BuiltinPySites.entries.map((e) => e.siteId).toSet();
      expect(ids.contains('missav'), isFalse);
      expect(ids.contains('onewk'), isTrue);
      expect(BuiltinPySites.entryFor('missav'), isNull);
    });

    test('missav 只作演员库内部源登记，蜘蛛文件恒落盘口径在册', () {
      expect(BuiltinPySites.actressInternalEntries, hasLength(1));
      expect(
        BuiltinPySites.actressInternalEntries.single.siteId,
        'missav',
      );
      expect(
        BuiltinPySites.actressInternalEntries.single.assetPath,
        'assets/py_spiders/missav.py',
      );
      final site = SourceSite.actressOnlySites['missav'];
      expect(site, isNotNull);
      expect(site!.importType, 'py');
      expect(NativeRepository.isPySource('missav'), isTrue);
    });

    test('LocalStore 站源面（片库选站来源）不含 missav', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore(await SharedPreferences.getInstance());
      expect(store.sources.map((s) => s.id).contains('missav'), isFalse);
      expect(
        store.visibleSources.map((s) => s.id).contains('missav'),
        isFalse,
      );
    });
  });

  group('漫画区注册', () {
    test('onewk_comic 在 onewk_novel 之后、id 不重复；韩漫未落不注册', () {
      final novel = ContentRegistry.sourcesFor(ContentSection.novel);
      final ids = novel.map((s) => s.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
      final novelIdx = ids.indexOf('onewk_novel');
      expect(novelIdx, isNonNegative);
      expect(ids.indexOf('onewk_comic'), greaterThan(novelIdx));
      // h11 韩漫详情页实拉无阅读图片/入口（见工地报告），
      // 不注册假源。
      expect(ids.contains('onewk_hanman'), isFalse);
    });
  });

  group('详情页站方磁力区', () {
    setUpAll(() {
      SourceSite.importedSites['onewk'] = const SourceSite(
        'onewk',
        '🔞1wk',
        '',
        section: SourceSite.sectionVideo,
        origin: SourceSite.originBuiltin,
        importType: 'py',
      );
    });

    tearDownAll(() {
      SourceSite.importedSites.remove('onewk');
    });

    Future<void> pumpDetail(
      WidgetTester tester, {
      required Drama drama,
      required Pan115Gateway gateway,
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
            repository: _StationDetailRepository(),
            store: store,
            pan115Gateway: gateway,
            localMagnetLoader: (code) async => const [],
            webMagnetLoader: (code) async => const [],
            javdbStillsClient: JavdbApiClient(
              fetch: (url) async =>
                  jsonEncode({'success': true, 'data': {'movies': []}}),
            ),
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

    testWidgets('py 源详情磁力出可播区、自动提交 115 离线一次', (tester) async {
      final gateway = _FakePan115Gateway(loggedIn: true);
      await pumpDetail(
        tester,
        drama: const Drama(
          id: 'onewk:SSIS-123',
          source: 'onewk',
          sourceId: 'SSIS-123',
          title: 'SSIS-123 样本影片',
          episodes: 1,
        ),
        gateway: gateway,
      );
      expect(
        await waitFor(
          tester,
          find.byKey(const ValueKey('station-magnets-section')),
        ),
        isTrue,
      );
      expect(find.textContaining('磁力播放已移除'), findsNothing);
      expect(
        await waitFor(tester, find.textContaining('已提交 115 离线')),
        isTrue,
      );
      expect(gateway.submitCalls, [_magnetUrl]);
    });

    testWidgets('非 py 源同批磁力维持展示口径、不出站方区不提交', (tester) async {
      final gateway = _FakePan115Gateway(loggedIn: true);
      await pumpDetail(
        tester,
        drama: const Drama(
          id: 'zakatv:SSIS-123',
          source: 'zakatv',
          sourceId: 'SSIS-123',
          title: 'SSIS-123 样本影片',
          episodes: 1,
        ),
        gateway: gateway,
      );
      expect(
        await waitFor(tester, find.textContaining('磁力播放已移除')),
        isTrue,
      );
      expect(
        find.byKey(const ValueKey('station-magnets-section')),
        findsNothing,
      );
      expect(gateway.submitCalls, isEmpty);
    });
  });
}

class _StationDetailRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(
    drama,
    [Episode({'id': 'e1', 'title': '预览', 'currentEpisode': 1}, 1)],
    magnets: const [
      MagnetLink(
        name: 'SSIS-123_FHD_CH',
        url: _magnetUrl,
        sizeLabel: '5.43GB',
        date: '20221231',
        tags: ['字幕'],
      ),
    ],
  );
}

class _FakePan115Gateway implements Pan115Gateway {
  _FakePan115Gateway({required this.loggedIn});

  final bool loggedIn;
  final submitCalls = <String>[];
  final recordedHashes = <String>[];
  final _submitted = <String>{};

  @override
  Future<bool> isLoggedIn() async => loggedIn;

  @override
  Future<CloudDriveFile?> findFileByCode(String code) async => null;

  @override
  Future<CloudDirectLink?> directLink(CloudDriveFile file) async =>
      const CloudDirectLink(url: 'https://cdn.example.com/v.mp4');

  @override
  Future<List<Pan115OfflineTask>> listOfflineTasks() async => const [];

  @override
  Future<bool> submitOffline(String url) async {
    submitCalls.add(url);
    return true;
  }

  @override
  Future<Set<String>> submittedHashes() async => {..._submitted};

  @override
  Future<void> recordSubmitted(String hash) async {
    recordedHashes.add(hash);
    _submitted.add(hash);
  }
}
