import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'td_gateway.dart';
import 'telegram_config.dart';
import 'telegram_models.dart';

/// 登录流程所处阶段（与 TDLib 授权状态一一对应，另加本地三态）。
enum TelegramAuthPhase {
  /// 还没启动过。
  notStarted,

  /// 构建没注入应用凭据：明确未配置，不许假装能登录。
  unconfigured,

  /// 原生库不可用（非安卓 / .so 缺失）。
  libraryUnavailable,

  /// 客户端已建，等 TDLib 推授权状态。
  starting,

  /// 等填手机号。
  waitPhone,

  /// 等填验证码（码发到官方电报应用里看）。
  waitCode,

  /// 等填两步验证密码。
  waitPassword,

  /// 等另一台设备扫码/打开链接确认。
  waitOtherDevice,

  /// 已登录。
  ready,

  /// 正在退出。
  loggingOut,

  /// 已退出且本地登录态已清干净。
  loggedOut,
}

/// 把 TDLib 的英文错误码翻成中文（只翻认得出的，其余给通用句）。
String telegramErrorText(Object error) {
  final raw = error is TdError ? error.message : '$error';
  if (raw.contains('PHONE_NUMBER_INVALID')) return '手机号格式不对，请检查区号和号码';
  if (raw.contains('PHONE_NUMBER_BANNED')) return '这个号码被电报限制登录，换个号码试试';
  if (raw.contains('PHONE_CODE_INVALID')) return '验证码不对，请重新输入';
  if (raw.contains('PHONE_CODE_EXPIRED')) return '验证码已过期，请点「重新发送」';
  if (raw.contains('PASSWORD_HASH_INVALID')) return '两步验证密码不对，请重新输入';
  if (raw.contains('FLOOD_WAIT')) return '操作太频繁，请过一会儿再试';
  if (raw.contains('tdlib unavailable')) return '电报引擎不可用';
  return '登录没成功，请检查后重试';
}

/// 电报登录状态机：只对着 [TdGateway] 写，TDLib 的授权状态更新
/// 驱动阶段变化。手机号、验证码、密码只在内存里过手，直交网关，
/// 不落盘、不进日志。
class TelegramAuthController extends ChangeNotifier {
  TelegramAuthController({
    required this.gateway,
    required this.config,
    required this.rootDirectoryProvider,
  });

  final TdGateway gateway;
  final TelegramConfig config;

  /// 电报数据根目录（App 私有目录下），登录态数据库与文件都在里面。
  final Future<Directory> Function() rootDirectoryProvider;

  TelegramAuthPhase _phase = TelegramAuthPhase.notStarted;
  TelegramAuthPhase get phase => _phase;

  TelegramAccountInfo? _account;
  TelegramAccountInfo? get account => _account;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  String? _otherDeviceLink;
  String? get otherDeviceLink => _otherDeviceLink;

  bool _busy = false;
  bool get busy => _busy;

  StreamSubscription<Map<String, dynamic>>? _subscription;
  bool _logoutRequested = false;

  Directory? _rootDir;

  Future<Directory> _root() async {
    final cached = _rootDir;
    if (cached != null) return cached;
    final dir = await rootDirectoryProvider();
    _rootDir = dir;
    return dir;
  }

  void _setPhase(TelegramAuthPhase next) {
    if (_phase == next) return;
    _phase = next;
    notifyListeners();
  }

  void _setError(String? message) {
    if (_errorMessage == message) return;
    _errorMessage = message;
    notifyListeners();
  }

  /// 启动客户端（幂等）。未配置/库不可用时停在对应阶段。
  Future<void> start() async {
    if (_phase != TelegramAuthPhase.notStarted &&
        _phase != TelegramAuthPhase.loggedOut &&
        _phase != TelegramAuthPhase.unconfigured &&
        _phase != TelegramAuthPhase.libraryUnavailable) {
      return;
    }
    _logoutRequested = false;
    if (!config.isConfigured) {
      _setPhase(TelegramAuthPhase.unconfigured);
      return;
    }
    if (!gateway.isAvailable) {
      _setPhase(TelegramAuthPhase.libraryUnavailable);
      return;
    }
    _setError(null);
    _setPhase(TelegramAuthPhase.starting);
    _subscription ??= gateway.updates.listen(
      (update) => unawaited(_onUpdate(update)),
    );
    await gateway.start();
  }

  Future<void> _onUpdate(Map<String, dynamic> update) async {
    if (update['@type'] != 'updateAuthorizationState') return;
    final state = update['authorization_state'];
    if (state is! Map<String, dynamic>) return;
    switch (state['@type']) {
      case 'authorizationStateWaitTdlibParameters':
        await _sendParameters();
      case 'authorizationStateWaitPhoneNumber':
        _setPhase(TelegramAuthPhase.waitPhone);
      case 'authorizationStateWaitCode':
        _setPhase(TelegramAuthPhase.waitCode);
      case 'authorizationStateWaitPassword':
        _setPhase(TelegramAuthPhase.waitPassword);
      case 'authorizationStateWaitOtherDeviceConfirmation':
        _otherDeviceLink = state['link'] as String?;
        _setPhase(TelegramAuthPhase.waitOtherDevice);
      case 'authorizationStateReady':
        _setPhase(TelegramAuthPhase.ready);
        unawaited(_loadAccount());
      case 'authorizationStateLoggingOut':
        _setPhase(TelegramAuthPhase.loggingOut);
      case 'authorizationStateClosed':
        await _onClosed();
      default:
        break;
    }
  }

  Future<void> _sendParameters() async {
    try {
      final root = await _root();
      final dbDir = Directory('${root.path}/tdlib');
      final filesDir = Directory('${root.path}/files');
      await dbDir.create(recursive: true);
      await filesDir.create(recursive: true);
      await gateway.send({
        '@type': 'setTdlibParameters',
        'database_directory': dbDir.path,
        'files_directory': filesDir.path,
        'database_encryption_key': '',
        'use_file_database': true,
        'use_chat_info_database': true,
        'use_message_database': true,
        'use_secret_chats': false,
        'api_id': config.apiId,
        'api_hash': config.apiHash,
        'system_language_code': 'zh-Hans',
        'device_model': 'Android Phone',
        'system_version': '',
        'application_version': 'MoyiTV',
        'enable_storage_optimizer': true,
      });
    } catch (error) {
      _setError(telegramErrorText(error));
    }
  }

  Future<void> _loadAccount() async {
    try {
      final me = await gateway.send({'@type': 'getMe'});
      _account = TelegramAccountInfo.fromJson(me);
      notifyListeners();
    } catch (_) {
      // 账号信息拉不到不挡已登录态，界面留空即可。
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    _setError(null);
    notifyListeners();
    try {
      await action();
    } catch (error) {
      _setError(telegramErrorText(error));
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  /// 提交手机号（用户输入的完整号码，含区号）。
  Future<void> submitPhone(String phoneNumber) {
    return _run(() async {
      await gateway.send({
        '@type': 'setAuthenticationPhoneNumber',
        'phone_number': phoneNumber.replaceAll(' ', ''),
        'settings': {
          '@type': 'phoneNumberAuthenticationSettings',
          'allow_flash_call': false,
          'allow_missed_call': false,
          'is_current_phone_number': false,
          'has_unknown_phone_number': false,
          'allow_sms_retriever_api': false,
        },
      });
    });
  }

  /// 重新发送验证码。
  Future<void> resendCode() {
    return _run(() async {
      await gateway.send({'@type': 'resendAuthenticationCode'});
    });
  }

  /// 提交验证码（只在内存过手）。
  Future<void> submitCode(String code) {
    return _run(() async {
      await gateway.send({
        '@type': 'checkAuthenticationCode',
        'code': code.trim(),
      });
    });
  }

  /// 提交两步验证密码（只在内存过手）。
  Future<void> submitPassword(String password) {
    return _run(() async {
      await gateway.send({
        '@type': 'checkAuthenticationPassword',
        'password': password,
      });
    });
  }

  /// 改走扫码/链接确认登录（备选路）。
  Future<void> startQrLogin() {
    return _run(() async {
      await gateway.send({
        '@type': 'requestQrCodeAuthentication',
        'other_user_ids': <int>[],
      });
    });
  }

  /// 从扫码等待退回手机号登录：拆掉客户端重开（未提交过号码，
  /// 不动任何已存登录态）。
  Future<void> cancelQrLogin() async {
    await gateway.close();
    _otherDeviceLink = null;
    _setPhase(TelegramAuthPhase.starting);
    await gateway.start();
  }

  /// 退出登录：TDLib 关完后把本地登录态目录清干净。
  Future<void> logout() async {
    if (_phase != TelegramAuthPhase.ready) return;
    _logoutRequested = true;
    _setError(null);
    try {
      await gateway.send({'@type': 'logOut'});
    } catch (error) {
      _logoutRequested = false;
      _setError(telegramErrorText(error));
    }
  }

  Future<void> _onClosed() async {
    if (!_logoutRequested) return;
    _logoutRequested = false;
    await gateway.close();
    try {
      final root = await _root();
      final dbDir = Directory('${root.path}/tdlib');
      if (await dbDir.exists()) await dbDir.delete(recursive: true);
      final filesDir = Directory('${root.path}/files');
      if (await filesDir.exists()) await filesDir.delete(recursive: true);
      final cacheFile = File('${root.path}/channels_cache.json');
      if (await cacheFile.exists()) await cacheFile.delete();
    } catch (_) {
      // 清理尽力而为；TDLib 侧已登出，残留文件下次登录会被覆盖。
    }
    _account = null;
    _otherDeviceLink = null;
    _setPhase(TelegramAuthPhase.loggedOut);
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    super.dispose();
  }
}
