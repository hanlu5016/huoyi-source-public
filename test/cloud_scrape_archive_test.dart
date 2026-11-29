import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/scrape_archive.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';
import 'package:moyi/cloud_scrape/scrape_settings.dart';

ScrapedMeta _meta({
  String mediaType = '',
  List<String> genres = const [],
}) => ScrapedMeta(
  title: 'T',
  coverUrl: 'https://img/w.jpg',
  mediaType: mediaType,
  genres: genres,
);

String _category(ScrapeKind kind, ScrapedMeta? meta) =>
    decideArchiveCategory(kind: kind, meta: meta);

void main() {
  group('分类判定', () {
    test('成人按分型直判', () {
      expect(_category(ScrapeKind.coded, _meta()), '有码');
      expect(_category(ScrapeKind.cidJoined, _meta()), '有码');
      expect(_category(ScrapeKind.uncensored, _meta()), '无码');
      expect(_category(ScrapeKind.fc2, _meta()), 'FC2');
      expect(_category(ScrapeKind.amateur, _meta()), '素人');
      expect(_category(ScrapeKind.guochan, _meta()), '国产成人');
      expect(_category(ScrapeKind.western, _meta()), '欧美');
    });

    test('普通影视按类型与题材判', () {
      expect(_category(ScrapeKind.normal, _meta(mediaType: 'movie')), '电影');
      expect(_category(ScrapeKind.normal, _meta(mediaType: 'tv')), '电视剧');
      expect(
        _category(ScrapeKind.normal, _meta(mediaType: 'tv', genres: ['动画'])),
        '动漫',
      );
      expect(
        _category(
          ScrapeKind.normal,
          _meta(mediaType: 'movie', genres: ['Documentary']),
        ),
        '纪录片',
      );
      expect(
        _category(ScrapeKind.normal, _meta(mediaType: 'tv', genres: ['真人秀'])),
        '综艺',
      );
      expect(_category(ScrapeKind.normal, _meta()), '未识别');
      expect(_category(ScrapeKind.normal, null), '未识别');
    });
  });

  group('归档规划', () {
    final settings = ScrapeSettings();
    final complete = _meta(mediaType: 'movie');

    test('五家移动账：五家建夹/移动均已落码', () {
      expect(providerArchiveCapabilities.length, 5);
      for (final id in ['pan115', 'quark', 'baidu', 'aliyun', 'yun139']) {
        final cap = providerArchiveCapabilities[id]!;
        expect(cap.canCreateFolder, isTrue, reason: cap.auditNote);
        expect(cap.canMove, isTrue, reason: cap.auditNote);
        expect(cap.auditNote, contains('待真机验'));
      }
      // 条目源 id 形如 cloud:pan115，从里面认 provider。
      expect(providerIdOf('cloud:pan115'), 'pan115');
      expect(providerIdOf('cloud:quark'), 'quark');
      expect(providerIdOf('未知盘'), '');
    });

    test('默认档（仅虚拟）下能力齐也只走虚拟分类', () {
      // 安全口径：出厂默认 archiveMode=virtualOnly，不搬用户
      // 文件；能力表四家为 true 也被模式门挡住。
      const planner = ArchivePlanner();
      final action = planner.plan(
        providerId: 'pan115',
        kind: ScrapeKind.normal,
        meta: complete,
        settings: settings,
      );
      expect(action.category, '电影');
      expect(action.type, ArchiveActionType.virtual);
    });

    test('能力注入 true＋真实优先＋刮成＋分类明确 → 真实归档', () {
      const planner = ArchivePlanner(
        capabilities: {
          'pan115': ProviderArchiveCapability(
            canCreateFolder: true,
            canMove: true,
            auditNote: 'x',
          ),
        },
      );
      final realSettings = ScrapeSettings()
        ..archiveMode = ArchiveMode.realFirst;
      final action = planner.plan(
        providerId: 'pan115',
        kind: ScrapeKind.normal,
        meta: complete,
        settings: realSettings,
      );
      expect(action.type, ArchiveActionType.real);
    });

    test('未识别永不真实移动；没刮成只虚拟', () {
      const planner = ArchivePlanner(
        capabilities: {
          'pan115': ProviderArchiveCapability(
            canCreateFolder: true,
            canMove: true,
            auditNote: 'x',
          ),
        },
      );
      // 用真实优先档验硬规则本身（不是被模式门挡下的假象）。
      final realSettings = ScrapeSettings()
        ..archiveMode = ArchiveMode.realFirst;
      final unknownAction = planner.plan(
        providerId: 'pan115',
        kind: ScrapeKind.normal,
        meta: _meta(),
        settings: realSettings,
      );
      expect(unknownAction.category, '未识别');
      expect(unknownAction.type, ArchiveActionType.virtual);

      const incomplete = ScrapedMeta(title: '只有标题');
      final partialAction = planner.plan(
        providerId: 'pan115',
        kind: ScrapeKind.normal,
        meta: incomplete,
        settings: realSettings,
      );
      expect(partialAction.type, ArchiveActionType.virtual);
    });

    test('分类未启用 → 不归档；模式 off → 不归档', () {
      final offSettings = ScrapeSettings()..archiveCategories.remove('电影');
      const planner = ArchivePlanner();
      final planOff = planner.plan(
        providerId: 'pan115',
        kind: ScrapeKind.normal,
        meta: complete,
        settings: offSettings,
      );
      expect(planOff.type, ArchiveActionType.none);

      final modeOff = ScrapeSettings()..archiveMode = ArchiveMode.off;
      final planModeOff = planner.plan(
        providerId: 'pan115',
        kind: ScrapeKind.normal,
        meta: complete,
        settings: modeOff,
      );
      expect(planModeOff.type, ArchiveActionType.none);
    });
  });
}
