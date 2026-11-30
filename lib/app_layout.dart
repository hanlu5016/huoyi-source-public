import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

export 'app_build.dart';

const appVersion = '0.2.56';

class AppDevice {
  const AppDevice({
    this.television = false,
    this.version = appVersion,
    this.hostModel = '',
  });
  final bool television;
  final String version;

  /// 真机型号提示（红果身份轮换按机型选档案用）：由 deviceInfo 的
  /// model/brand/manufacturer 拼成的「品牌 型号」，与核心 build.prop
  /// 探读同形态。空串 = 没拿到或被判为容器/模拟器假型号——核心
  /// initialize 不带这个字段，退化为全池轮选。拼装与过滤口径在
  /// [composeHostModel]，与核心侧 hongguoSanitizeHostModel 同一张表。
  final String hostModel;
  static const channel = MethodChannel('moyi/device');

  /// 明显是容器/模拟器默认值的型号标记（小写包含匹配）：鸿蒙容器
  /// 可能改写 Build 字段，命中任一标记按「探不到」处理。
  static const fakeHostModelTokens = <String>[
    'unknown',
    'emulator',
    'generic',
    'sdk',
    'virtual',
    'container',
    'genymotion',
    'goldfish',
    'ranchu',
    'vbox',
    '容器',
  ];

  /// 把原生侧回的 model/brand/manufacturer 拼成核心要的型号提示：
  /// 型号为空、或型号（或品牌）命中假值标记时回空串；品牌不为空
  /// 且型号里不含品牌时拼「品牌 型号」，与核心探读口径一致。
  static String composeHostModel({
    String? model,
    String? brand,
    String? manufacturer,
  }) {
    final cleanModel = (model ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cleanModel.isEmpty) return '';
    final lowerModel = cleanModel.toLowerCase();
    if (fakeHostModelTokens.any(lowerModel.contains)) return '';
    var cleanBrand = (brand ?? '').trim();
    if (cleanBrand.isEmpty) cleanBrand = (manufacturer ?? '').trim();
    if (cleanBrand.isEmpty) return cleanModel;
    if (fakeHostModelTokens.any(cleanBrand.toLowerCase().contains)) {
      return cleanModel;
    }
    if (lowerModel.contains(cleanBrand.toLowerCase())) return cleanModel;
    return '$cleanBrand $cleanModel';
  }

  static Future<AppDevice> detect({
    AppDevice fallback = const AppDevice(),
  }) async {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const AppDevice();
    }
    try {
      final data = await channel
          .invokeMapMethod<String, dynamic>('deviceInfo')
          .timeout(const Duration(seconds: 2));
      final television = data?['television'];
      if (television is! bool) return fallback;
      final version = data?['version'];
      String? field(String key) {
        final value = data?[key];
        return value is String ? value : null;
      }

      return AppDevice(
        television: television,
        version: version is String && version.isNotEmpty
            ? version
            : fallback.version,
        hostModel: composeHostModel(
          model: field('model'),
          brand: field('brand'),
          manufacturer: field('manufacturer'),
        ),
      );
    } on PlatformException {
      return fallback;
    } on MissingPluginException {
      return fallback;
    } on TimeoutException {
      return fallback;
    }
  }

  static Future<bool> compatibleRendering() async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await channel.invokeMethod<bool>('compatibleRendering') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> setCompatibleRendering(bool enabled) async {
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      await channel.invokeMethod('setCompatibleRendering', {
        'enabled': enabled,
      });
      return true;
    } catch (_) {
      return false;
    }
  }
}

class AppLayout extends InheritedWidget {
  const AppLayout({
    super.key,
    required this.television,
    this.version = appVersion,
    required super.child,
  });
  final bool television;
  final String version;

  static bool isTelevision(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLayout>()?.television ??
      false;
  static String versionOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppLayout>()?.version ??
      appVersion;

  @override
  bool updateShouldNotify(AppLayout oldWidget) =>
      television != oldWidget.television || version != oldWidget.version;
}
