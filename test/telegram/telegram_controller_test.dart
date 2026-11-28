import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/telegram/td_gateway.dart';
import 'package:moyi/telegram/telegram_config.dart';
import 'package:moyi/telegram/telegram_controller.dart';

import 'fake_td_gateway.dart';

Future<void> tick() async {
  // 状态机里有真文件操作（建登录态目录），零延时拍数不够，用真延时等。
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory root;
  late FakeTdGateway gateway;

  TelegramAuthController build({
    TelegramConfig config = const TelegramConfig(
      apiId: 123,
      apiHash: 'fake-hash-for-test',
    ),
  }) {
    return TelegramAuthController(
      gateway: gateway,
      config: config,
      rootDirectoryProvider: () async => root,
    );
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('tg_ctrl_test');
    gateway = FakeTdGateway();
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('未注入凭据时停在未配置态，不碰网关', () async {
    final controller = build(
      config: const TelegramConfig(apiId: 0, apiHash: ''),
    );
    await controller.start();
    expect(controller.phase, TelegramAuthPhase.unconfigured);
    expect(gateway.started, isFalse);
  });

  test('原生库不可用时停在不可用态', () async {
    gateway.available = false;
    final controller = build();
    await controller.start();
    expect(controller.phase, TelegramAuthPhase.libraryUnavailable);
  });

  test('全链：参数→手机号→验证码→密码→就绪，账号信息照真返回解析', () async {
    gateway.responder = (request) {
      if (request['@type'] == 'getMe') {
        return {
          '@type': 'user',
          'id': 42,
          'first_name': '测试',
          'last_name': '用户',
          'usernames': {
            'active_usernames': ['test_user'],
          },
          'phone_number': '+10000000000',
        };
      }
      return {'@type': 'ok'};
    };
    final controller = build();
    await controller.start();
    expect(controller.phase, TelegramAuthPhase.starting);

    gateway.pushAuthState({'@type': 'authorizationStateWaitTdlibParameters'});
    await tick();
    final params = gateway.requestsOfType('setTdlibParameters');
    expect(params, hasLength(1));
    expect(params.single['api_id'], 123);
    expect(params.single['api_hash'], 'fake-hash-for-test');
    expect(
      (params.single['database_directory'] as String).endsWith('/tdlib'),
      isTrue,
    );
    expect(Directory('${root.path}/tdlib').existsSync(), isTrue);

    gateway.pushAuthState({'@type': 'authorizationStateWaitPhoneNumber'});
    await tick();
    expect(controller.phase, TelegramAuthPhase.waitPhone);

    await controller.submitPhone('+1 000 000 0000');
    final phoneReq = gateway.requestsOfType('setAuthenticationPhoneNumber');
    expect(phoneReq, hasLength(1));
    expect(phoneReq.single['phone_number'], '+10000000000');

    gateway.pushAuthState({'@type': 'authorizationStateWaitCode'});
    await tick();
    expect(controller.phase, TelegramAuthPhase.waitCode);

    await controller.submitCode(' 54321 ');
    final codeReq = gateway.requestsOfType('checkAuthenticationCode');
    expect(codeReq.single['code'], '54321');

    gateway.pushAuthState({'@type': 'authorizationStateWaitPassword'});
    await tick();
    expect(controller.phase, TelegramAuthPhase.waitPassword);

    await controller.submitPassword('fake-password');
    final pwReq = gateway.requestsOfType('checkAuthenticationPassword');
    expect(pwReq.single['password'], 'fake-password');

    gateway.pushAuthState({'@type': 'authorizationStateReady'});
    await tick();
    expect(controller.phase, TelegramAuthPhase.ready);
    expect(controller.account?.displayName, '测试 用户');
    expect(controller.account?.username, 'test_user');
    // 脱敏：只露最后 4 位。
    expect(controller.account?.maskedPhone, '···0000');
  });

  test('验证码错：留在验证码阶段并给中文错误', () async {
    gateway.responder = (request) {
      if (request['@type'] == 'checkAuthenticationCode') {
        throw const TdError(400, 'PHONE_CODE_INVALID');
      }
      return {'@type': 'ok'};
    };
    final controller = build();
    await controller.start();
    gateway.pushAuthState({'@type': 'authorizationStateWaitCode'});
    await tick();
    await controller.submitCode('00000');
    expect(controller.phase, TelegramAuthPhase.waitCode);
    expect(controller.errorMessage, contains('验证码不对'));
  });

  test('扫码备选：发请求后进等确认态并留链接', () async {
    final controller = build();
    await controller.start();
    gateway.pushAuthState({'@type': 'authorizationStateWaitPhoneNumber'});
    await tick();
    await controller.startQrLogin();
    expect(
      gateway.requestsOfType('requestQrCodeAuthentication'),
      hasLength(1),
    );
    gateway.pushAuthState({
      '@type': 'authorizationStateWaitOtherDeviceConfirmation',
      'link': 'https://t.me/login?token=fake-token',
    });
    await tick();
    expect(controller.phase, TelegramAuthPhase.waitOtherDevice);
    expect(controller.otherDeviceLink, contains('fake-token'));
  });

  test('退出登录：关完后清干净本地登录态目录', () async {
    gateway.responder = (request) => {'@type': 'ok'};
    final controller = build();
    await controller.start();
    gateway.pushAuthState({'@type': 'authorizationStateReady'});
    await tick();
    expect(controller.phase, TelegramAuthPhase.ready);

    // 造一点假登录态文件，验证退出后被清掉。
    final dbDir = Directory('${root.path}/tdlib')..createSync(recursive: true);
    File('${dbDir.path}/db.sqlite').writeAsStringSync('fake');
    File('${root.path}/channels_cache.json').writeAsStringSync('{}');

    await controller.logout();
    expect(gateway.requestsOfType('logOut'), hasLength(1));
    gateway.pushAuthState({'@type': 'authorizationStateLoggingOut'});
    await tick();
    gateway.pushAuthState({'@type': 'authorizationStateClosed'});
    await tick();
    expect(controller.phase, TelegramAuthPhase.loggedOut);
    expect(Directory('${root.path}/tdlib').existsSync(), isFalse);
    expect(File('${root.path}/channels_cache.json').existsSync(), isFalse);
    expect(gateway.closed, isTrue);
  });
}
