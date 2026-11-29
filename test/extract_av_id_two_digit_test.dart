import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/crosssite_probe.dart';

/// extractAvId 两位番号收口（2026-11-29）：CWPBD-07 类两位
/// 数字番号与 Tokyo-hot n 号进共用提取层；三位以上既有口径
/// 逐字不变、日期形/停用词/中文标题夹短数字不误提。
void main() {
  group('两位数字番号（CWPBD 类）', () {
    test('标题里提出正形', () {
      expect(extractAvId(title: 'CWPBD-07'), 'CWPBD-07');
      expect(extractAvId(title: 'CWPBD-09 猫步毒药'), 'CWPBD-09');
      expect(extractAvId(title: '[无码字幕]CWPBD-09 猫步毒药'), 'CWPBD-09');
    });

    test('id 路也认（_startPan115 传 drama.id 的形态）', () {
      expect(extractAvId(title: '', id: 'cwpbd-07'), 'CWPBD-07');
      expect(extractAvId(title: '', id: 'CWPBD-09'), 'CWPBD-09');
    });

    test('连字符必备：无分隔/空格分隔不认', () {
      expect(extractAvId(title: 'CWPBD09 猫步毒药'), isNull);
      expect(extractAvId(title: 'CWPBD 09 猫步毒药'), isNull);
    });

    test('停用词两位段不误认', () {
      expect(extractAvId(title: 'Some Show EP-01 Special'), isNull);
      expect(extractAvId(title: 'TV-56 频道'), isNull);
      expect(extractAvId(title: 'CD-01 音乐'), isNull);
    });

    test('不翻转三位以上既有结果', () {
      expect(extractAvId(title: 'CWPBD-09 SSIS-123'), 'SSIS-123');
      expect(extractAvId(title: 'SSIS-123 CWPBD-09'), 'SSIS-123');
      expect(extractAvId(title: 'ABC-1234'), 'ABC-1234');
      expect(extractAvId(title: 'ABC-123'), 'ABC-123');
    });
  });

  group('Tokyo-hot n 号', () {
    test('各写法都提出 n 号原形', () {
      expect(extractAvId(title: 'Tokyo-hot n0999 山手栞'), 'N0999');
      expect(extractAvId(title: 'Tokyo-hot-n0999'), 'N0999');
      expect(extractAvId(title: 'TOKYO-HOT N0999'), 'N0999');
      expect(extractAvId(title: '[Tokyo-hot] n0999'), 'N0999');
      expect(extractAvId(title: '', id: 'tokyo-hot-n0999'), 'N0999');
    });

    test('无 n 写法不再误截 HOT-0999', () {
      expect(extractAvId(title: 'Tokyo hot 0999'), isNull);
      expect(extractAvId(title: 'Tokyo-hot-0999'), isNull);
    });

    test('双码同题标准形优先不翻转、Tokyo 优先于两位形', () {
      expect(extractAvId(title: 'SSIS-123 Tokyo-hot n0999'), 'SSIS-123');
      expect(extractAvId(title: 'Tokyo-hot n0999 CWPBD-09'), 'N0999');
    });
  });

  group('基线逐字不变与不误提', () {
    test('真数字厂牌与常见形', () {
      expect(extractAvId(title: '259LUXU-1234'), '259LUXU-1234');
      expect(extractAvId(title: '1PONDO-102726'), '1PONDO-102726');
      expect(extractAvId(title: '200GANA-3068'), '200GANA-3068');
      expect(extractAvId(title: 'SSIS-001'), 'SSIS-001');
      expect(extractAvId(title: 'FC2-PPV-1234567'), 'FC2-PPV-1234567');
    });

    test('日期形不误提', () {
      expect(extractAvId(title: '2024-11-29 新片上架'), isNull);
      expect(extractAvId(title: '042816-01'), isNull);
      expect(extractAvId(title: '20241129-01 无码'), isNull);
    });

    test('普通中文标题夹短数字不误提', () {
      expect(extractAvId(title: '某电影 第12集 完结'), isNull);
      expect(extractAvId(title: '国产新片 2024 第08集'), isNull);
      expect(extractAvId(title: 'HD-1080 高清'), isNull);
    });

    test('哈希 id 不误认', () {
      expect(
        extractAvId(title: '', id: 'magnet-1663f760dd9a4b2c8e01'),
        isNull,
      );
    });
  });
}
