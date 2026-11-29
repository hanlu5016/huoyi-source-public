// 版本号解析/比较（原 fix4 更新测试的保留部分）：内置更新
// 已于 2026-11-29 按用户令整体取消，发布选择与断点下载器
// 随之撤除，本文件只留 AppVersion 纯数学的既有断言。
import 'package:moyi/app_update.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('AppVersion', () {
    test('parses tags and build numbers', () {
      expect(AppVersion.tryParse('v1.4.10'), const AppVersion(1, 4, 10, 0));
      expect(
        AppVersion.tryParse('release-1.4.9+102'),
        const AppVersion(1, 4, 9, 102),
      );
      expect(AppVersion.tryParse('v1.4.8-101'), const AppVersion(1, 4, 8, 101));
      expect(AppVersion.tryParse('no-version'), isNull);
    });

    test('parses date versions and renders them raw', () {
      expect(
        AppVersion.tryParse('20261126'),
        const AppVersion(20261126, 0, 0, 0),
      );
      expect(
        AppVersion.tryParse('20261126+1'),
        const AppVersion(20261126, 0, 0, 1),
      );
      expect(
        AppVersion.tryParse('魔蚁TV 20261126'),
        const AppVersion(20261126, 0, 0, 0),
      );
      expect(AppVersion.tryParse('20261326'), isNull);
      // pubspec 的点分日期写法归一成裸日期，构建号不进比较。
      expect(
        AppVersion.tryParse('2026.11.26+39'),
        const AppVersion(20261126, 0, 0, 0),
      );
      expect(AppVersion.tryParse('2026.11.26+39').toString(), '20261126');
      expect(AppVersion.tryParse('20261126').toString(), '20261126');
      expect(AppVersion.tryParse('20261126+1').toString(), '20261126+1');
      expect(
        AppVersion.tryParse('20261126')! > AppVersion.tryParse('1.0.13+38')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('20261126+1')! > AppVersion.tryParse('20261126')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('20261127')! > AppVersion.tryParse('20261126+9')!,
        isTrue,
      );
      // 同日第二版（20261126+1）：pubspec 写预发布段 2026.11.26-1+40，
      // -1 是同日序号进比较、+40 是安装序号不进比较。
      expect(
        AppVersion.tryParse('2026.11.26-1'),
        const AppVersion(20261126, 0, 0, 1),
      );
      expect(AppVersion.tryParse('2026.11.26-1').toString(), '20261126+1');
      // 装的 20261126（pubspec 2026.11.26+39）看 20261126+1 是新版。
      expect(
        AppVersion.tryParse('20261126+1')! >
            AppVersion.tryParse('2026.11.26+39')!,
        isTrue,
      );
      // 装上 +1 后认出自己：最新版与本机相等，不再自弹更新。
      expect(
        AppVersion.tryParse('20261126+1')! <=
            AppVersion.tryParse('2026.11.26-1')!,
        isTrue,
      );
      // 同日再出 +2、次日新日期，+1 的机器都还能认出是新版。
      expect(
        AppVersion.tryParse('20261126+2')! >
            AppVersion.tryParse('2026.11.26-1')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('20261127')! >
            AppVersion.tryParse('2026.11.26-1')!,
        isTrue,
      );
    });

    test('compares version before build', () {
      expect(
        AppVersion.tryParse('1.4.10+1')! > AppVersion.tryParse('1.4.9+999')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('1.4.9+103')! > AppVersion.tryParse('1.4.9+102')!,
        isTrue,
      );
      expect(
        AppVersion.tryParse('1.4.9+102')! == AppVersion.tryParse('v1.4.9+102')!,
        isTrue,
      );
    });
  });
}
