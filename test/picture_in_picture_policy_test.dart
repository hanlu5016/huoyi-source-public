import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/picture_in_picture_policy.dart';

/// 画中画政策层验收：宽高比编码、进窗资格、通道参数、动作分发。
/// 三个播放面（主/西瓜/红果）进窗都走这套口径，这里钉住数值事实；
/// 面内接线由各面回归组覆盖，真机小窗手感属未验项。
void main() {
  group('宽高比编码', () {
    test('16:9 横屏编码为 1778x1000', () {
      expect(pipAspectSize(16 / 9), const PipAspectSize(1778, 1000));
    });

    test('9:16 竖屏编码为 1000x1778', () {
      expect(pipAspectSize(9 / 16), const PipAspectSize(1000, 1778));
    });

    test('1:1 编码为 1000x1000', () {
      expect(pipAspectSize(1), const PipAspectSize(1000, 1000));
    });

    test('未知/非法宽高比退 16:9', () {
      expect(pipAspectSize(null), const PipAspectSize(1778, 1000));
      expect(pipAspectSize(0), const PipAspectSize(1778, 1000));
      expect(pipAspectSize(-2), const PipAspectSize(1778, 1000));
      expect(pipAspectSize(double.nan), const PipAspectSize(1778, 1000));
      expect(pipAspectSize(double.infinity), const PipAspectSize(1778, 1000));
    });

    test('超宽钳制到 2.39、超窄钳制到 1/2.39', () {
      expect(pipAspectSize(3.5), const PipAspectSize(2390, 1000));
      expect(pipAspectSize(0.2), const PipAspectSize(1000, 2390));
    });
  });

  group('进窗资格', () {
    test('非电视＋安卓＋设备支持才可用', () {
      expect(
        pipCanUse(television: false, android: true, supported: true),
        isTrue,
      );
      expect(
        pipCanUse(television: true, android: true, supported: true),
        isFalse,
      );
      expect(
        pipCanUse(television: false, android: false, supported: true),
        isFalse,
      );
      expect(
        pipCanUse(television: false, android: true, supported: false),
        isFalse,
      );
    });

    test('加载中/有错误/面板开/已关闭都不能发起进窗', () {
      expect(
        pipCanEnter(
          canUse: true,
          closed: false,
          loading: false,
          hasError: false,
          panelOpen: false,
        ),
        isTrue,
      );
      expect(
        pipCanEnter(
          canUse: false,
          closed: false,
          loading: false,
          hasError: false,
          panelOpen: false,
        ),
        isFalse,
      );
      expect(
        pipCanEnter(
          canUse: true,
          closed: true,
          loading: false,
          hasError: false,
          panelOpen: false,
        ),
        isFalse,
      );
      expect(
        pipCanEnter(
          canUse: true,
          closed: false,
          loading: true,
          hasError: false,
          panelOpen: false,
        ),
        isFalse,
      );
      expect(
        pipCanEnter(
          canUse: true,
          closed: false,
          loading: false,
          hasError: true,
          panelOpen: false,
        ),
        isFalse,
      );
      expect(
        pipCanEnter(
          canUse: true,
          closed: false,
          loading: false,
          hasError: false,
          panelOpen: true,
        ),
        isFalse,
      );
    });
  });

  group('configure 通道参数', () {
    test('键名与原生侧对齐、宽高走编码', () {
      final args = pipConfigureArguments(
        enabled: true,
        playing: false,
        aspectRatio: 4 / 3,
      );
      expect(args, <String, Object>{
        'enabled': true,
        'playing': false,
        'width': 1333,
        'height': 1000,
      });
    });
  });

  group('小窗动作分发', () {
    test('参数解析', () {
      expect(
        pipRemoteActionFromArguments({'action': 'play'}),
        PipRemoteAction.play,
      );
      expect(
        pipRemoteActionFromArguments({'action': 'pause'}),
        PipRemoteAction.pause,
      );
      expect(pipRemoteActionFromArguments({'action': 'stop'}), PipRemoteAction.unknown);
      expect(pipRemoteActionFromArguments(null), PipRemoteAction.unknown);
      expect(pipRemoteActionFromArguments('play'), PipRemoteAction.unknown);
    });

    test('已在目标态时不重复切换', () {
      expect(pipActionNeedsToggle(PipRemoteAction.play, playing: false), isTrue);
      expect(pipActionNeedsToggle(PipRemoteAction.play, playing: true), isFalse);
      expect(pipActionNeedsToggle(PipRemoteAction.pause, playing: true), isTrue);
      expect(pipActionNeedsToggle(PipRemoteAction.pause, playing: false), isFalse);
      expect(pipActionNeedsToggle(PipRemoteAction.unknown, playing: true), isFalse);
    });
  });
}
