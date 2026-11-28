import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'td_gateway.dart';
import 'telegram_config.dart';
import 'telegram_controller.dart';
import 'telegram_discovery.dart';
import 'telegram_models.dart';

/// 电报功能的装配点：控制器、发现、缓存共用一套网关与数据目录。
/// 「我的」页行、电报账号页、频道页都从这里取同一份实例。
class TelegramService {
  TelegramService({
    required this.controller,
    required this.discovery,
    required this.cache,
    required this.gateway,
  });

  factory TelegramService.live() {
    final gateway = FfiTdGateway();
    Future<Directory> rootProvider() async {
      final support = await getApplicationSupportDirectory();
      return Directory('${support.path}/telegram');
    }

    return TelegramService(
      controller: TelegramAuthController(
        gateway: gateway,
        config: TelegramConfig.fromEnvironment(),
        rootDirectoryProvider: rootProvider,
      ),
      discovery: TelegramDiscovery(gateway),
      cache: TelegramChannelCache(() async {
        final root = await rootProvider();
        return File('${root.path}/channels_cache.json');
      }),
      gateway: gateway,
    );
  }

  static TelegramService? _instance;
  static TelegramService get instance => _instance ??= TelegramService.live();

  /// 测试注入用：换掉单例。
  static set instanceForTest(TelegramService? service) => _instance = service;

  final TelegramAuthController controller;
  final TelegramDiscovery discovery;
  final TelegramChannelCache cache;
  final TdGateway gateway;

  int? _channelCount;

  /// 已知的频道数（缓存/发现的真数）；没有就是 null，界面不显示。
  int? get channelCount => _channelCount;

  bool _warmedUp = false;

  /// 「我的」页行首次出现时调：读缓存频道数、按需启动客户端
  /// 探登录态。幂等、失败静默（入口行留空态即可）。
  Future<void> warmUp() async {
    if (_warmedUp) return;
    _warmedUp = true;
    try {
      await cache.load();
      final entries = cache.entries;
      if (entries != null) _channelCount = entries.length;
    } catch (_) {}
    unawaited(controller.start());
  }

  /// 发现完成后回填频道数并落盘缓存。
  Future<void> storeDiscovered(List<TelegramChannelInfo> channels) async {
    _channelCount = channels.length;
    await cache.save(channels);
  }

  final _filePaths = <int, String>{};

  /// 下载一个小文件（头像/封面/缩略图），返回本地路径；
  /// 拉不到返回 null，界面走占位。同一文件只下一次。
  Future<String?> downloadSmallFile(int fileId) async {
    final cached = _filePaths[fileId];
    if (cached != null) return cached;
    try {
      var file = await gateway.send({
        '@type': 'downloadFile',
        'file_id': fileId,
        'priority': 16,
        'offset': 0,
        'limit': 0,
        'synchronous': false,
      });
      for (var i = 0; i < 25; i++) {
        final local = file['local'];
        if (local is Map<String, dynamic> &&
            local['is_downloading_completed'] == true) {
          final path = local['path'] as String?;
          if (path != null && path.isNotEmpty) {
            _filePaths[fileId] = path;
            return path;
          }
          return null;
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
        file = await gateway.send({'@type': 'getFile', 'file_id': fileId});
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}
