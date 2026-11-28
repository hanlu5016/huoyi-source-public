/// 电报应用凭据（avwm1 那套）的构建期注入点。
///
/// 值绝不写进源码：构建时用 --dart-define=TG_API_ID=... 与
/// --dart-define=TG_API_HASH=... 注入（与 ALL_SOURCES、
/// MOYI_EMPTY_SHELL 等既有注入同一口径）。没注入时 [isConfigured]
/// 为 false，电报入口进明确的「未配置」态，不许假装能登录。
class TelegramConfig {
  const TelegramConfig({required this.apiId, required this.apiHash});

  /// 构建期注入的现行配置。
  factory TelegramConfig.fromEnvironment() {
    return const TelegramConfig(
      apiId: int.fromEnvironment('TG_API_ID'),
      apiHash: String.fromEnvironment('TG_API_HASH'),
    );
  }

  final int apiId;
  final String apiHash;

  bool get isConfigured => apiId > 0 && apiHash.isNotEmpty;
}
