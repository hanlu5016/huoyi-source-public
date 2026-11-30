import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/filename_type.dart';
import 'package:moyi/cloud_scrape/scrape_models.dart';

void main() {
  group('分型判别', () {
    test('标准番号 → 有码', () {
      final q = classifyFileName('SSIS-001.mp4');
      expect(q.kind, ScrapeKind.coded);
      expect(q.code, 'SSIS-001');
    });

    test('带发布组与字幕标记的番号 → 有码', () {
      final q = classifyFileName('[FHD]MIDV-123_中文字幕.mp4');
      expect(q.kind, ScrapeKind.coded);
      expect(q.code, 'MIDV-123');
    });

    test('FC2-PPV → fc2', () {
      final q = classifyFileName('FC2-PPV-3184567.mp4');
      expect(q.kind, ScrapeKind.fc2);
      expect(q.code, 'FC2-PPV-3184567');
    });

    test('fc2ppv 连写 → fc2', () {
      final q = classifyFileName('fc2ppv123456.mp4');
      expect(q.kind, ScrapeKind.fc2);
      expect(q.code, 'FC2-PPV-123456');
    });

    test('SIRO → 素人', () {
      final q = classifyFileName('SIRO-1234.mp4');
      expect(q.kind, ScrapeKind.amateur);
      expect(q.code, 'SIRO-1234');
    });

    test('259LUXU 数字标签 → 素人', () {
      final q = classifyFileName('259LUXU-1234.mp4');
      expect(q.kind, ScrapeKind.amateur);
      expect(q.code, '259LUXU-1234');
    });

    test('HEYZO → 无码', () {
      final q = classifyFileName('HEYZO-2345.mp4');
      expect(q.kind, ScrapeKind.uncensored);
      expect(q.code, 'HEYZO-2345');
    });

    test('1pondo 日期型番号 → 无码', () {
      final q = classifyFileName('1pondo-010123_001.mp4');
      expect(q.kind, ScrapeKind.uncensored);
      expect(q.code, '010123_001');
    });

    test('番号带 uncensored 标记 → 无码', () {
      final q = classifyFileName('SSIS-001-uncensored.mp4');
      expect(q.kind, ScrapeKind.uncensored);
      expect(q.code, 'SSIS-001');
    });

    test('连写 cid → cidJoined 并反解番号', () {
      final q = classifyFileName('midv00123.mp4');
      expect(q.kind, ScrapeKind.cidJoined);
      expect(q.cid, 'midv00123');
      expect(q.code, 'MIDV-123');
    });

    test('带 1 前缀的连写 cid → cidJoined', () {
      final q = classifyFileName('1ssis00001.mkv');
      expect(q.kind, ScrapeKind.cidJoined);
      expect(q.cid, '1ssis00001');
      expect(q.code, 'SSIS-1');
    });

    test('麻豆厂牌词＋伪番号＋中文 → 国产成人', () {
      final q = classifyFileName('麻豆传媒 MD-0314 最新出品.mp4');
      expect(q.kind, ScrapeKind.guochan);
      expect(q.code, 'MD-0314');
    });

    test('星空厂牌词（无番号）→ 国产成人、走标题检索', () {
      final q = classifyFileName('星空无限传媒 最新作品.mp4');
      expect(q.kind, ScrapeKind.guochan);
      expect(q.code, isEmpty);
      expect(q.searchTitle, contains('星空无限传媒'));
    });

    test('纯拉丁 MD 番号（无中文无厂牌）不判国产', () {
      final q = classifyFileName('MD-0314.mp4');
      expect(q.kind, isNot(ScrapeKind.guochan));
    });

    test('Brazzers 厂牌词 → 欧美', () {
      final q = classifyFileName('Brazzers - Some Scene 2024.mp4');
      expect(q.kind, ScrapeKind.western);
    });

    test('普通电影名 → 普通影视带年份', () {
      final q = classifyFileName('Inception.2010.1080p.BluRay.x264.mp4');
      expect(q.kind, ScrapeKind.normal);
      expect(q.year, '2010');
      expect(q.searchTitle.toLowerCase(), contains('inception'));
    });

    test('剧集名 → 普通影视带季集', () {
      final q = classifyFileName('Breaking.Bad.S01E02.1080p.mkv');
      expect(q.kind, ScrapeKind.normal);
      expect(q.season, 1);
      expect(q.episode, 2);
    });

    test('裸集号文件 → 未识别', () {
      final q = classifyFileName('第1集.mp4');
      expect(q.kind, ScrapeKind.unknown);
    });

    test('年份形数字不误判番号', () {
      final q = classifyFileName('ABCD-2024.mp4');
      expect(q.kind, isNot(ScrapeKind.coded));
    });
  });

  group('标题清洗', () {
    test('去站点段、番号与噪声词', () {
      final cleaned = cleanScrapeTitle(
        '[www.example.com] SSIS-001 午夜故事 1080p',
        removeCode: 'SSIS-001',
      );
      expect(cleaned, isNot(contains('SSIS')));
      expect(cleaned, isNot(contains('1080p')));
      expect(cleaned, contains('午夜故事'));
    });
  });
}
