import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/playback_headers.dart';

void main() {
  group('planUserAgentValue', () {
    test('115 契约：空 UA 是有效值，原样读出、不是 null', () {
      // 115 直链计划头的真实形状：取链 UA 置空 + 下载会话 Cookie。
      final headers = {
        'User-Agent': '',
        'Cookie': 'abcd1234abcd1234abcd1234abcd1234=beef5678beef5678beef5678beef5678',
      };
      expect(planUserAgentValue(headers), '');
      expect(planUserAgentValue(headers), isNotNull);
    });

    test('键大小写不敏感', () {
      expect(planUserAgentValue({'user-agent': ''}), '');
      expect(planUserAgentValue({'USER-AGENT': 'Mozilla/5.0'}), 'Mozilla/5.0');
    });

    test('非空 UA 原样返回', () {
      expect(
        planUserAgentValue({'User-Agent': 'Mozilla/5.0'}),
        'Mozilla/5.0',
      );
    });

    test('没带 UA 返回 null（与空串严格区分）', () {
      expect(planUserAgentValue({'Cookie': 'a=b'}), isNull);
      expect(planUserAgentValue(const {}), isNull);
    });
  });
}
