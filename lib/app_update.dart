import 'package:flutter/services.dart';

/// 版本号工具（原「软件更新」功能的残留可用部分）。
///
/// 内置更新已按 2026-11-29 用户令整体取消：启动自动检查、
/// 更新提示弹窗、设置里的「软件更新」入口与更新页、整包下
/// 载/安装（AppUpdateChecker / AppReleaseInfo /
/// app_update_prompt.dart / app_update_screen.dart /
/// update_download.dart）全部撤除，软件不再自己查更新。
/// 留下的只有与更新无关、被其它模块借用的两件：
/// - [AppVersion]：日期版本号的解析与比较（纯数学）；
/// - [AppUpdateChannel.appInfo]：读本机版本名/构建号的设备
///   通道——插件市场按构建号判插件兼容、站点库读应用信息
///   都在用，只断更新用途、不动这条通道。通道名 moyi/appupdate
///   是原生侧注册名，改名要动原生层，不在本批范围。
class AppVersion implements Comparable<AppVersion> {
  const AppVersion(this.major, this.minor, this.patch, this.build);

  final int major;
  final int minor;
  final int patch;
  final int build;

  static final RegExp _pattern = RegExp(r'(\d+)\.(\d+)\.(\d+)(?:[+-](\d+))?');

  // 日期版本号（2026-11-26 起的发版口径）：YYYYMMDD，同日后续版 +N。
  static final RegExp _datePattern = RegExp(r'(\d{8})(?:\+(\d+))?');

  // pubspec 里受 pub 语义版本约束只能写点分日期（2026.11.26+39）：
  // 解析时归一成裸日期版本号，其 +构建号是安装序号、不进版本比较。
  // 同日后续版写预发布段（2026.11.26-1+40）：-N 是同日序号、进版本比较，
  // 这样装上 +1 的机器能认出自己就是 20261126+1。
  static final RegExp _dottedDatePattern = RegExp(
    r'(\d{4})\.(\d{1,2})\.(\d{1,2})(?:([+-])(\d+))?',
  );

  static AppVersion? tryParse(String text) {
    final dottedDate = _dottedDatePattern.firstMatch(text);
    if (dottedDate != null) {
      final year = int.parse(dottedDate.group(1)!);
      final month = int.parse(dottedDate.group(2)!);
      final day = int.parse(dottedDate.group(3)!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        final suffix = dottedDate.group(4) == '-'
            ? int.tryParse(dottedDate.group(5) ?? '') ?? 0
            : 0;
        return AppVersion(year * 10000 + month * 100 + day, 0, 0, suffix);
      }
    }
    final match = _pattern.firstMatch(text);
    if (match != null) {
      return AppVersion(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
        int.tryParse(match.group(4) ?? '') ?? 0,
      );
    }
    final dateMatch = _datePattern.firstMatch(text);
    if (dateMatch != null) {
      final date = int.parse(dateMatch.group(1)!);
      final month = (date ~/ 100) % 100;
      final day = date % 100;
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return AppVersion(
          date,
          0,
          0,
          int.tryParse(dateMatch.group(2) ?? '') ?? 0,
        );
      }
    }
    return null;
  }

  @override
  int compareTo(AppVersion other) {
    if (major != other.major) return major.compareTo(other.major);
    if (minor != other.minor) return minor.compareTo(other.minor);
    if (patch != other.patch) return patch.compareTo(other.patch);
    return build.compareTo(other.build);
  }

  bool operator >(AppVersion other) => compareTo(other) > 0;
  bool operator <(AppVersion other) => compareTo(other) < 0;
  bool operator >=(AppVersion other) => compareTo(other) >= 0;
  bool operator <=(AppVersion other) => compareTo(other) <= 0;

  @override
  bool operator ==(Object other) =>
      other is AppVersion &&
      other.major == major &&
      other.minor == minor &&
      other.patch == patch &&
      other.build == build;

  @override
  int get hashCode => Object.hash(major, minor, patch, build);

  @override
  String toString() {
    // 日期版本号原样显示（20261126 / 20261126+1），不渲染成 20261126.0.0。
    if (minor == 0 && patch == 0 && major >= 19000101 && major <= 21991231) {
      return build > 0 ? '$major+$build' : '$major';
    }
    return '$major.$minor.$patch';
  }
}

/// 本机应用信息通道：只保留读版本名/构建号（插件市场、
/// 站点库在用）。原 installApk / openUrl 只服务于已撤除的
/// 更新下载/安装与发布页跳转，一并撤下。
class AppUpdateChannel {
  AppUpdateChannel._();

  static const MethodChannel _channel = MethodChannel('moyi/appupdate');

  static Future<({String versionName, int build})> appInfo() async {
    final result = await _channel.invokeMapMethod<String, dynamic>('appInfo');
    return (
      versionName: result?['versionName'] as String? ?? '',
      build: (result?['versionCode'] as num?)?.toInt() ?? 0,
    );
  }
}
