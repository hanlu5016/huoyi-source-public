import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/app_layout.dart';

// 红果按真机型轮换的桥接线（2026-11-29）：AppDevice.detect 从
// moyi/device 的 deviceInfo 读 Build 字段，composeHostModel 拼成
// 「品牌 型号」提示，main.dart 写入 NativeRepository.hostModelHint，
// initialize 时传给核心。这里钉住拼装/过滤口径与 detect 的接线。
void main() {
  group('composeHostModel', () {
    test('model only passes through', () {
      expect(AppDevice.composeHostModel(model: 'ALN-AL00'), 'ALN-AL00');
    });

    test('brand is prefixed when the model does not contain it', () {
      expect(
        AppDevice.composeHostModel(model: 'ALN-AL00', brand: 'HUAWEI'),
        'HUAWEI ALN-AL00',
      );
    });

    test('brand already inside the model is not duplicated', () {
      expect(
        AppDevice.composeHostModel(model: 'HUAWEI ALN-AL00', brand: 'HUAWEI'),
        'HUAWEI ALN-AL00',
      );
      expect(
        AppDevice.composeHostModel(model: 'Samsung SM-S9180', brand: 'samsung'),
        'Samsung SM-S9180',
      );
    });

    test('manufacturer is the fallback brand source', () {
      expect(
        AppDevice.composeHostModel(model: 'PGT-AN10', manufacturer: 'HONOR'),
        'HONOR PGT-AN10',
      );
    });

    test('whitespace is collapsed', () {
      expect(
        AppDevice.composeHostModel(model: '  Redmi   25053RT47C '),
        'Redmi 25053RT47C',
      );
    });

    test('empty or missing model yields no hint', () {
      expect(AppDevice.composeHostModel(), '');
      expect(AppDevice.composeHostModel(model: ''), '');
      expect(AppDevice.composeHostModel(model: '   '), '');
      expect(AppDevice.composeHostModel(brand: 'HUAWEI'), '');
    });

    test('container/emulator fake models are filtered out', () {
      for (final fake in [
        'unknown',
        'Unknown',
        'Emulator',
        'generic_x86_64',
        'sdk_gphone64_arm64',
        'Android SDK built for arm64',
        'Virtual Device',
        'container-default',
      ]) {
        expect(
          AppDevice.composeHostModel(model: fake, brand: 'HUAWEI'),
          '',
          reason: fake,
        );
      }
    });

    test('a fake brand does not poison a real model', () {
      expect(
        AppDevice.composeHostModel(model: 'ALN-AL00', brand: 'unknown'),
        'ALN-AL00',
      );
    });
  });

  group('detect hostModel wiring', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppDevice.channel, null);
    });

    void mockDeviceInfo(Map<String, dynamic>? payload) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppDevice.channel, (call) async {
            expect(call.method, 'deviceInfo');
            return payload;
          });
    }

    test('detect composes the host model from deviceInfo fields', () async {
      mockDeviceInfo({
        'television': false,
        'version': appVersion,
        'model': 'ALN-AL00',
        'brand': 'HUAWEI',
        'manufacturer': 'HUAWEI',
      });
      final detected = await AppDevice.detect();
      expect(detected.hostModel, 'HUAWEI ALN-AL00');
    });

    test('detect yields no hint for a container fake model', () async {
      mockDeviceInfo({
        'television': false,
        'version': appVersion,
        'model': 'unknown',
        'brand': 'unknown',
        'manufacturer': 'unknown',
      });
      final detected = await AppDevice.detect();
      expect(detected.hostModel, '');
    });

    test('detect yields no hint when the native side predates the fields',
        () async {
      mockDeviceInfo({'television': false, 'version': appVersion});
      final detected = await AppDevice.detect();
      expect(detected.hostModel, '');
    });
  });
}
