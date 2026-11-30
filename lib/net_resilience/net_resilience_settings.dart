/// 网络兜底设置（火蚁自研，2026-11-28）：两条兜底路的开关与持久化。
///
/// - GitHub 镜像兜底：拉 raw.githubusercontent.com 失败时改走
///   jsDelivr 镜像（见 github_mirror.dart）。
/// - DoH 兜底解析：默认网络档案下系统 DNS 解析/连接失败时，改走
///   内置 DoH 端点解析、按 IP 直连（见 doh_fallback_client.dart）。
///
/// 两项默认都开——开箱即生效，不用用户先去翻设置；关掉必须真关掉
/// （取数层每次都读这里的同步值）。偏好缺失/未加载时一律按开处理，
/// 保证启动早期（load 完成前）的请求也走兜底口径。
library;

import 'package:shared_preferences/shared_preferences.dart';

class NetResilienceSettings {
  NetResilienceSettings._();
  static final NetResilienceSettings instance = NetResilienceSettings._();

  static const String keyGithubMirror = 'net_resilience_github_mirror_v1';
  static const String keyDohFallback = 'net_resilience_doh_fallback_v1';

  bool _githubMirrorEnabled = true;
  bool _dohFallbackEnabled = true;
  bool _loaded = false;

  /// GitHub 镜像兜底是否开启（同步读内存值，默认开）。
  bool get githubMirrorEnabled => _githubMirrorEnabled;

  /// DoH 兜底解析是否开启（同步读内存值，默认开）。
  bool get dohFallbackEnabled => _dohFallbackEnabled;

  bool get loaded => _loaded;

  /// 从偏好读入内存。重复调用直接返回（进程内只需读一次）。
  Future<void> load([SharedPreferences? prefs]) async {
    if (_loaded) return;
    final store = prefs ?? await SharedPreferences.getInstance();
    _githubMirrorEnabled = store.getBool(keyGithubMirror) ?? true;
    _dohFallbackEnabled = store.getBool(keyDohFallback) ?? true;
    _loaded = true;
  }

  Future<void> setGithubMirrorEnabled(bool value) async {
    _githubMirrorEnabled = value;
    final store = await SharedPreferences.getInstance();
    await store.setBool(keyGithubMirror, value);
  }

  Future<void> setDohFallbackEnabled(bool value) async {
    _dohFallbackEnabled = value;
    final store = await SharedPreferences.getInstance();
    await store.setBool(keyDohFallback, value);
  }

  /// 仅供测试：直接设定内存值（不写偏好）。
  void debugSet({bool? githubMirror, bool? dohFallback}) {
    if (githubMirror != null) _githubMirrorEnabled = githubMirror;
    if (dohFallback != null) _dohFallbackEnabled = dohFallback;
  }
}
