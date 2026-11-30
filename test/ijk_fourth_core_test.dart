import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/ijk_player_bridge.dart';
import 'package:moyi/player_core.dart';
import 'package:moyi/player_core_fallback.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// IJK 正式入列（第四核口径，本树现行三核并列）的可用性与
/// 入列契约：探活真值路径、切核选项置灰口径、落盘、回退链。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void mockProbe(Future<Object?>? Function(MethodCall call)? handler) {
    messenger.setMockMethodCallHandler(
      IjkPlayerController.probeChannel,
      handler,
    );
  }

  tearDown(() {
    mockProbe(null);
    IjkAvailability.resetForTest();
  });

  group('IjkAvailability 真探活', () {
    test('原生回 true：探得可用且同进程缓存复用', () async {
      var calls = 0;
      mockProbe((call) async {
        calls++;
        expect(call.method, 'probe');
        return true;
      });
      expect(await IjkAvailability.ensure(), isTrue);
      expect(IjkAvailability.cachedOrNull, isTrue);
      expect(await IjkAvailability.ensure(), isTrue);
      expect(calls, 1, reason: '同进程只真探一次，之后走缓存');
    });

    test('原生回 false：探得不可用（库加载失败的设备）', () async {
      mockProbe((call) async => false);
      expect(await IjkAvailability.ensure(), isFalse);
      expect(IjkAvailability.cachedOrNull, isFalse);
    });

    test('通道回错（PlatformException）按不可用处理', () async {
      mockProbe(
        (call) async => throw PlatformException(
          code: 'ijk_player_error',
          message: 'boom',
        ),
      );
      expect(await IjkAvailability.ensure(), isFalse);
    });

    test('原生未接探活通道（老包）：不因探活缺失误杀，回 true', () async {
      mockProbe(null);
      expect(await IjkAvailability.ensure(), isTrue);
    });
  });

  group('切核选项：探活真值驱动置灰', () {
    test('探活可用时 IJK 与 EXO/MPV 并列可选', () {
      final options = playerCoreOptions(exoAvailable: true, ijkAvailable: true);
      expect(options.length, PlayerCore.values.length);
      expect(options.every((option) => option.enabled), isTrue);
    });

    test('探活失败时 IJK 置灰且原因是中文实话', () {
      final options = playerCoreOptions(
        exoAvailable: true,
        ijkAvailable: false,
        ijkDisabledNote: '本机 IJK 播放库加载失败',
      );
      final ijk = options.firstWhere(
        (option) => option.core == PlayerCore.ijk,
      );
      expect(ijk.enabled, isFalse);
      expect(ijk.disabledNote, '本机 IJK 播放库加载失败');
    });

    test('不给原因时维持旧口径「仅 Android 可用」', () {
      final options = playerCoreOptions(
        exoAvailable: true,
        ijkAvailable: false,
      );
      final ijk = options.firstWhere(
        (option) => option.core == PlayerCore.ijk,
      );
      expect(ijk.enabled, isFalse);
      expect(ijk.disabledNote, '仅 Android 可用');
    });
  });

  group('落盘与回退链', () {
    test('选 IJK 落盘后读回仍是 IJK', () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await PlayerCoreStorage.write(preferences, PlayerCore.ijk);
      expect(PlayerCoreStorage.read(preferences), PlayerCore.ijk);
    });

    test('钉站映射不被可用性影响：EroShort 仍钉 IJK', () {
      expect(
        effectivePlayerCore(
          stored: PlayerCore.mpv,
          siteId: 'jar:zakatv:EroShort',
        ),
        PlayerCore.ijk,
      );
    });

    test('IJK 起始的回退顺序是 MPV → EXO → MDK，全试完回 null', () {
      // 2026-11-30 MDK 恢复入列后更新：四核环序 MPV → EXO →
      // MDK → IJK，IJK 起始依次试 MPV、EXO、MDK。
      expect(coreFallbackSequence(PlayerCore.ijk), [
        PlayerCore.mpv,
        PlayerCore.exo,
        PlayerCore.mdk,
      ]);
      final controller = CoreFallbackController(start: PlayerCore.ijk);
      expect(
        controller.advance(CoreFailureKind.decode),
        PlayerCore.mpv,
      );
      expect(
        controller.advance(CoreFailureKind.decode),
        PlayerCore.exo,
      );
      expect(
        controller.advance(CoreFailureKind.decode),
        PlayerCore.mdk,
      );
      expect(controller.advance(CoreFailureKind.decode), isNull);
    });
  });

  group('桥层错误不吞', () {
    test('原生 open 回错时 Future 如实抛错（面板据此转 onError）', () async {
      const viewChannel = MethodChannel('moyi/ijkplayer/42');
      messenger.setMockMethodCallHandler(viewChannel, (call) async {
        if (call.method == 'open') {
          throw PlatformException(
            code: 'ijk_player_error',
            message: '库加载失败',
          );
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(viewChannel, null),
      );
      final controller = IjkPlayerController.attach(42);
      await expectLater(
        controller.open(url: 'https://example.com/a.mp4'),
        throwsA(isA<PlatformException>()),
      );
    });
  });
}
