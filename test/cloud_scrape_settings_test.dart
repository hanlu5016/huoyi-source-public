import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/mdcx_checklist.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart' show buildAdapters;
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';
import 'package:moyi/cloud_scrape/site_declarations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('预置默认档', () {
    final s = ScrapeSettings();

    test('总开关：自动刮/成人链/国产链/封面升级默认开', () {
      expect(s.autoScrape, isTrue);
      expect(s.adultChainEnabled, isTrue);
      expect(s.guochanChainEnabled, isTrue);
      expect(s.coverUpgradeEnabled, isTrue);
      // 安全口径：真实归档默认不开（仅虚拟），不默认搬用户文件。
      expect(s.archiveMode, ArchiveMode.virtualOnly);
      expect(s.tmdbLanguage, 'zh-CN');
    });

    test('主链全勾、冷门不勾、未接入不可勾', () {
      for (final id in [
        'local',
        'javdb',
        'dmm',
        'javbus',
        'javlibrary',
        'thejavdb',
        'avsox',
        'fc2',
        'tmdb',
        'official',
        'cnmdb',
      ]) {
        expect(s.siteOn(id), isTrue, reason: '$id 应默认开');
      }
      for (final id in ['jav321', 'airav_cc', 'getchu', 'fantastica']) {
        expect(s.siteOn(id), isFalse, reason: '$id 冷门应默认关');
      }
      // 未接入：恒关。
      expect(s.siteOn('theporndb'), isFalse);
      expect(s.siteOn('javmenu'), isFalse);
      expect(s.siteOn('no_such_site'), isFalse);
    });

    test('分组默认全开', () {
      for (final group in ScrapeSiteGroup.values) {
        expect(s.groupOn(group), isTrue, reason: '${group.name} 应默认开');
      }
    });

    test('归档分类默认启用集（除欧美外全开）', () {
      expect(s.archiveCategories.length, 11);
      expect(s.archiveCategories.contains('欧美'), isFalse);
      for (final c in [
        '电影',
        '电视剧',
        '动漫',
        '纪录片',
        '综艺',
        '有码',
        '无码',
        'FC2',
        '国产成人',
        '素人',
        '未识别',
      ]) {
        expect(s.archiveCategories.contains(c), isTrue, reason: c);
      }
    });

    test('链与字段优先级里的站点 id 必须都在注册表', () {
      final ids = {for (final e in siteRegistry) e.id};
      for (final chain in s.chains.values) {
        for (final id in chain) {
          expect(ids.contains(id), isTrue, reason: '链含未注册站 $id');
        }
      }
      for (final list in s.fieldPriorities.values) {
        for (final id in list) {
          expect(ids.contains(id), isTrue, reason: '字段优先级含未注册站 $id');
        }
      }
    });

    test('番号链顺序合规格（本地→JavDB→…→JavBus→JavLibrary）', () {
      final coded = s.chains[ScrapeKind.coded]!;
      expect(coded.first, 'local');
      expect(coded.indexOf('javdb'), lessThan(coded.indexOf('javbus')));
      expect(coded.indexOf('javbus'), lessThan(coded.indexOf('javlibrary')));
      final normal = s.chains[ScrapeKind.normal]!;
      expect(normal.first, 'tmdb');
      expect(normal.indexOf('tmdb'), lessThan(normal.indexOf('douban')));
    });
  });

  group('注册表与适配器底账', () {
    test('MDCx 对账条目齐（≥36 条带 mdcxFile）', () {
      final mdcx = siteRegistry.where((e) => e.mdcxFile.isNotEmpty).toList();
      expect(mdcx.length, greaterThanOrEqualTo(36));
    });

    test('已接入标记与适配器表互对', () {
      final adapters = buildAdapters(ScrapeHttp());
      final declarations = buildSiteDeclarations(adapters);
      for (final entry in siteRegistry) {
        if (entry.implemented) {
          expect(
            adapters.containsKey(entry.id) ||
                declarations.containsKey(entry.id),
            isTrue,
            reason: '${entry.id} 标已接入但无适配器/声明',
          );
        } else {
          expect(
            adapters.containsKey(entry.id),
            isFalse,
            reason: '${entry.id} 未标接入却有适配器',
          );
        }
      }
      // 适配器 id 不许游离在注册表之外。
      final ids = {for (final e in siteRegistry) e.id};
      for (final id in adapters.keys) {
        expect(ids.contains(id), isTrue, reason: '适配器 $id 不在注册表');
      }
    });
  });

  group('落盘与恢复默认', () {
    test('JSON 往返不丢字段（含分组开关）', () {
      final s = ScrapeSettings()
        ..autoScrape = false
        ..siteEnabled['javdb'] = false
        ..groupEnabled['fc2'] = false
        ..archiveCategories.remove('有码')
        ..hostMinIntervalMs = 1234;
      final back = ScrapeSettings.fromJson(s.toJson());
      expect(back.autoScrape, isFalse);
      expect(back.siteOn('javdb'), isFalse);
      expect(back.groupOn(ScrapeSiteGroup.fc2), isFalse);
      expect(back.archiveCategories.contains('有码'), isFalse);
      expect(back.hostMinIntervalMs, 1234);
    });

    test('SharedPreferences 存取与恢复默认', () async {
      SharedPreferences.setMockInitialValues({});
      final changed = ScrapeSettings()
        ..autoScrape = false
        ..siteEnabled['javdb'] = false;
      await ScrapeSettingsStore.save(changed);
      final loaded = await ScrapeSettingsStore.load();
      expect(loaded.autoScrape, isFalse);
      expect(loaded.siteOn('javdb'), isFalse);

      await ScrapeSettingsStore.restoreDefaults();
      final restored = await ScrapeSettingsStore.load();
      final fresh = ScrapeSettings();
      expect(restored.autoScrape, fresh.autoScrape);
      expect(restored.siteOn('javdb'), fresh.siteOn('javdb'));
      expect(restored.toJson().toString(), fresh.toJson().toString());
    });
  });
}
