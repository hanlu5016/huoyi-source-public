import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/mdcx_checklist.dart';
import 'package:moyi/cloud_scrape/scrape_engine.dart' show buildAdapters;
import 'package:moyi/cloud_scrape/scrape_http.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/site_declarations.dart';

/// 样本新适配器（FC2 主型、兼有码）：验自动落组。
class _SampleFc2Site extends ScrapeAdapter {
  @override
  String get id => 'sample_fc2_new';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.fc2, ScrapeKind.coded};

  @override
  ScrapeKind get primaryKind => ScrapeKind.fc2;

  @override
  Set<String> get fieldsCovered => {'cover', 'title'};

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async => null;
}

/// 样本新影视站（豆瓣系）：验按系别落组。
class _SampleDoubanSite extends ScrapeAdapter {
  @override
  String get id => 'sample_douban_new';

  @override
  Set<ScrapeKind> get kinds => {ScrapeKind.normal};

  @override
  String get mediaFamily => 'douban';

  @override
  Future<ScrapedMeta?> fetch(ScrapeQuery query) async => null;
}

void main() {
  group('自动归组：新适配器样本', () {
    test('FC2 主型的新站自动落 FC2 组、兼属有码', () {
      final declarations = buildSiteDeclarations({
        'sample_fc2_new': _SampleFc2Site(),
      });
      final declaration = declarations['sample_fc2_new']!;
      expect(groupOfDeclaration(declaration), ScrapeSiteGroup.fc2);
      expect(declaration.alsoKinds, {ScrapeKind.coded});
      expect(declaration.fieldsCovered, {'cover', 'title'});
    });

    test('豆瓣系新站自动落影视库·豆瓣系组', () {
      final declarations = buildSiteDeclarations({
        'sample_douban_new': _SampleDoubanSite(),
      });
      expect(
        groupOfSite('sample_douban_new', declarations),
        ScrapeSiteGroup.mediaDouban,
      );
    });

    test('归组判定纯函数', () {
      SiteDeclaration decl({
        ScrapeKind primary = ScrapeKind.coded,
        String family = '',
        bool avatar = false,
      }) => SiteDeclaration(
        id: 'x',
        primaryKind: primary,
        alsoKinds: const {},
        fieldsCovered: const {},
        mediaFamily: family,
        avatarSource: avatar,
      );
      expect(groupOfDeclaration(decl()), ScrapeSiteGroup.coded);
      expect(
        groupOfDeclaration(decl(primary: ScrapeKind.cidJoined)),
        ScrapeSiteGroup.coded,
      );
      expect(
        groupOfDeclaration(decl(primary: ScrapeKind.uncensored)),
        ScrapeSiteGroup.uncensored,
      );
      expect(
        groupOfDeclaration(decl(primary: ScrapeKind.guochan)),
        ScrapeSiteGroup.guochan,
      );
      expect(
        groupOfDeclaration(decl(primary: ScrapeKind.normal)),
        ScrapeSiteGroup.mediaTmdb,
      );
      expect(
        groupOfDeclaration(decl(primary: ScrapeKind.normal, family: 'douban')),
        ScrapeSiteGroup.mediaDouban,
      );
      expect(
        groupOfDeclaration(decl(avatar: true)),
        ScrapeSiteGroup.avatar,
      );
    });
  });

  group('自动归组：现行站点落位', () {
    final declarations = buildSiteDeclarations(buildAdapters(ScrapeHttp()));

    test('注册表每站都有声明、都能落组', () {
      for (final entry in siteRegistry) {
        expect(
          declarations.containsKey(entry.id),
          isTrue,
          reason: '${entry.id} 缺声明',
        );
      }
      // 每组至少一站（没有空组）。
      final used = {
        for (final entry in siteRegistry)
          groupOfSite(entry.id, declarations),
      };
      expect(used, ScrapeSiteGroup.values.toSet());
    });

    test('已知落位', () {
      ScrapeSiteGroup groupOf(String id) => groupOfSite(id, declarations);
      expect(groupOf('javdb'), ScrapeSiteGroup.coded);
      expect(groupOf('local'), ScrapeSiteGroup.coded);
      expect(groupOf('dmm'), ScrapeSiteGroup.coded);
      expect(groupOf('official'), ScrapeSiteGroup.coded);
      expect(groupOf('avsox'), ScrapeSiteGroup.uncensored);
      expect(groupOf('kin8'), ScrapeSiteGroup.uncensored);
      expect(groupOf('fc2'), ScrapeSiteGroup.fc2);
      expect(groupOf('fc2ppvdb'), ScrapeSiteGroup.fc2);
      expect(groupOf('mgstage'), ScrapeSiteGroup.amateur);
      expect(groupOf('mywife'), ScrapeSiteGroup.amateur);
      expect(groupOf('cnmdb'), ScrapeSiteGroup.guochan);
      expect(groupOf('madouqu'), ScrapeSiteGroup.guochan);
      expect(groupOf('theporndb'), ScrapeSiteGroup.western);
      expect(groupOf('tmdb'), ScrapeSiteGroup.mediaTmdb);
      expect(groupOf('tvmaze'), ScrapeSiteGroup.mediaTmdb);
      expect(groupOf('douban'), ScrapeSiteGroup.mediaDouban);
      expect(groupOf('bangumi'), ScrapeSiteGroup.mediaDouban);
      expect(groupOf('gfriends'), ScrapeSiteGroup.avatar);
      expect(groupOf('minnano'), ScrapeSiteGroup.avatar);
    });

    test('跨型站兼属标注齐', () {
      // JavBus 认有码/无码/连写，主有码 → 兼无码与连写。
      final javbus = declarations['javbus']!;
      expect(javbus.primaryKind, ScrapeKind.coded);
      expect(
        javbus.alsoKinds,
        containsAll([ScrapeKind.uncensored, ScrapeKind.cidJoined]),
      );
      // AVSOX 主无码、兼有码与 FC2。
      final avsox = declarations['avsox']!;
      expect(avsox.primaryKind, ScrapeKind.uncensored);
      expect(
        avsox.alsoKinds,
        containsAll([ScrapeKind.coded, ScrapeKind.fc2]),
      );
    });
  });
}
