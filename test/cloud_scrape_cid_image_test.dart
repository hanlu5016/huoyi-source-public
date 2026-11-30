import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/cloud_scrape/cid_map.dart';
import 'package:moyi/cloud_scrape/scrape_http.dart';

void main() {
  group('番号→cid', () {
    test('通用规则：前缀小写＋数字补零到 5 位', () {
      expect(codeToCid('MIDV-123'), 'midv00123');
      expect(codeToCid('SSIS-1'), 'ssis00001');
      expect(codeToCid('ABP-123'), 'abp00123');
    });

    test('覆写表：SOD 系带 1 前缀', () {
      expect(codeToCid('STARS-123'), '1stars00123');
      expect(codeToCid('START-45'), '1start00045');
    });

    test('认不出回空', () {
      expect(codeToCid(''), '');
      expect(codeToCid('FC2-PPV-123456'), '');
      expect(codeToCid('hello'), '');
    });

    test('cid 反解番号', () {
      expect(cidToCode('midv00123'), 'MIDV-123');
      expect(cidToCode('1ssis00001'), 'SSIS-1');
      expect(cidToCode('ssis00001'), 'SSIS-1');
    });

    test('looksLikeCid', () {
      expect(looksLikeCid('midv00123'), isTrue);
      expect(looksLikeCid('1ssis00001'), isTrue);
      expect(looksLikeCid('MIDV-123'), isFalse);
      expect(looksLikeCid('movie2024'), isFalse);
    });

    test('DMM 图地址形态', () {
      expect(
        dmmPosterUrl('ssis00001'),
        'https://pics.dmm.co.jp/digital/video/ssis00001/ssis00001pl.jpg',
      );
      expect(
        dmmFanartUrl('ssis00001', mirror: true),
        'https://awsimgsrc.dmm.co.jp/pics_dig/digital/video/ssis00001/ssis00001jp-1.jpg',
      );
      expect(dmmPosterUrl(''), '');
    });
  });

  group('图片头解析与占位过滤', () {
    test('PNG 头解析尺寸', () {
      final bytes = <int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
        0, 0, 0x03, 0x20, // 800
        0, 0, 0x04, 0x38, // 1080
      ];
      expect(parseImageSize(bytes), (800, 1080));
    });

    test('JPEG SOF0 解析尺寸', () {
      final bytes = <int>[
        0xFF, 0xD8, // SOI
        0xFF, 0xE0, 0, 16, // APP0 长 16
        ...List.filled(14, 0),
        0xFF, 0xC0, 0, 17, 8, // SOF0
        0x02, 0x10, // 高 528
        0x03, 0x20, // 宽 800
        3,
      ];
      expect(parseImageSize(bytes), (800, 528));
    });

    test('WebP VP8X 解析尺寸', () {
      final bytes = <int>[
        ...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WEBP'.codeUnits,
        ...'VP8X'.codeUnits, 0, 0, 0, 0, 0, 0, 0, 0,
        0x1F, 0x03, 0, // 宽-1 = 799
        0x37, 0x02, 0, // 高-1 = 567
      ];
      expect(parseImageSize(bytes), (800, 568));
    });

    test('GIF 头解析尺寸', () {
      final bytes = <int>[
        ...'GIF89a'.codeUnits, 0x40, 0x01, 0xF0, 0x00,
      ];
      expect(parseImageSize(bytes), (320, 240));
    });

    test('解析不出回 null（不凭失败拒图）', () {
      expect(parseImageSize([1, 2, 3]), isNull);
      expect(parseImageSize(List.filled(64, 7)), isNull);
    });

    test('占位地址特征命中', () {
      expect(
        isPlaceholderUrl('https://pics.dmm.co.jp/nowprinting.jpg'),
        isTrue,
      );
      expect(isPlaceholderUrl('https://example.com/noimage.png'), isTrue);
      expect(
        isPlaceholderUrl('https://pics.dmm.co.jp/digital/video/a/a_pl.jpg'),
        isFalse,
      );
    });
  });
}
