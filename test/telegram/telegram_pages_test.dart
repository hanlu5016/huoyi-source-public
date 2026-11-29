import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/telegram/td_gateway.dart';
import 'package:moyi/telegram/telegram_account_page.dart';
import 'package:moyi/telegram/telegram_channel_page.dart';
import 'package:moyi/telegram/telegram_channels_page.dart';
import 'package:moyi/telegram/telegram_config.dart';
import 'package:moyi/telegram/telegram_controller.dart';
import 'package:moyi/telegram/telegram_discovery.dart';
import 'package:moyi/telegram/telegram_models.dart';
import 'package:moyi/telegram/telegram_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_td_gateway.dart';

class Harness {
  late final Directory root;
  late final FakeTdGateway gateway;
  late final TelegramAuthController controller;
  late final TelegramDiscovery discovery;
  late final TelegramChannelCache cache;
  late final TelegramService service;

  Future<void> setUp() async {
    root = Directory.systemTemp.createTempSync('tg_page_test');
    gateway = FakeTdGateway();
    controller = TelegramAuthController(
      gateway: gateway,
      config: const TelegramConfig(apiId: 123, apiHash: 'fake-hash'),
      rootDirectoryProvider: () async => root,
    );
    discovery = TelegramDiscovery(gateway);
    cache = TelegramChannelCache(
      () async => File('${root.path}/channels_cache.json'),
    );
    service = TelegramService(
      controller: controller,
      discovery: discovery,
      cache: cache,
      gateway: gateway,
    );
  }

  void tearDown() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Harness h;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    h = Harness();
    await h.setUp();
  });

  tearDown(() => h.tearDown());

  testWidgets('账号页：手机号表单带收码提示，发码请求照填的号码发', (tester) async {
    await tester.runAsync(() async {
      await h.controller.start();
      h.gateway.pushAuthState({'@type': 'authorizationStateWaitPhoneNumber'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpWidget(
      MaterialApp(home: TelegramAccountPage(service: h.service)),
    );
    await tester.pump();

    expect(find.text('手机号（含国家区号）'), findsOneWidget);
    expect(find.textContaining('有视频的频道'), findsOneWidget);
    expect(find.text('发送验证码'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, '+10000000000');
    await tester.tap(find.text('发送验证码'));
    await tester.pump();
    final requests = h.gateway.requestsOfType('setAuthenticationPhoneNumber');
    expect(requests, hasLength(1));
    expect(requests.single['phone_number'], '+10000000000');
  });

  testWidgets('账号页：未配置态明说未配置，不给假表单', (tester) async {
    final unconfigured = TelegramAuthController(
      gateway: h.gateway,
      config: const TelegramConfig(apiId: 0, apiHash: ''),
      rootDirectoryProvider: () async => h.root,
    );
    final service = TelegramService(
      controller: unconfigured,
      discovery: h.discovery,
      cache: h.cache,
      gateway: h.gateway,
    );
    await tester.pumpWidget(
      MaterialApp(home: TelegramAccountPage(service: service)),
    );
    await tester.pump();
    expect(find.textContaining('未配置'), findsWidgets);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('账号页：已登录态显示真名、用户名与我的频道入口', (tester) async {
    h.gateway.responder = (request) {
      if (request['@type'] == 'getMe') {
        return {
          '@type': 'user',
          'id': 42,
          'first_name': '测试用户',
          'usernames': {
            'active_usernames': ['test_user'],
          },
          'phone_number': '+10000000000',
        };
      }
      return {'@type': 'ok'};
    };
    await tester.runAsync(() async {
      await h.controller.start();
      h.gateway.pushAuthState({'@type': 'authorizationStateReady'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpWidget(
      MaterialApp(home: TelegramAccountPage(service: h.service)),
    );
    await tester.pump();

    expect(find.text('测试用户'), findsOneWidget);
    expect(find.text('@test_user'), findsOneWidget);
    expect(find.text('我的频道'), findsOneWidget);
    expect(find.text('退出登录'), findsOneWidget);
  });

  testWidgets('频道页：缓存列表先出，点视频帖只给下一步提示', (tester) async {
    const channel = TelegramChannelInfo(
      chatId: -100101,
      supergroupId: 101,
      title: '缓存频道',
      username: 'cached_channel',
      memberCount: 777,
      latestVideoAt: 1700000000,
    );
    h.gateway.responder = (request) {
      if (request['@type'] == 'getMe') {
        return {'@type': 'user', 'id': 1, 'first_name': '甲'};
      }
      if (request['@type'] == 'loadChats') {
        throw const TdError(404, 'Not Found');
      }
      if (request['@type'] == 'getChats') {
        return {
          '@type': 'chats',
          'chat_ids': [-100101],
        };
      }
      if (request['@type'] == 'getChat') {
        return {
          '@type': 'chat',
          'id': -100101,
          'type': {
            '@type': 'chatTypeSupergroup',
            'supergroup_id': 101,
            'is_channel': true,
          },
          'title': '缓存频道',
        };
      }
      if (request['@type'] == 'getSupergroup') {
        return {
          'usernames': {
            'active_usernames': ['cached_channel'],
          },
          'member_count': 777,
        };
      }
      if (request['@type'] == 'getChatHistory') {
        return {
          '@type': 'messages',
          'messages': [
            {
              'id': 10,
              'date': 1700000000,
              'content': {
                '@type': 'messageVideo',
                'video': {
                  'duration': 125,
                  'file': {'id': 5, 'size': 5242880},
                },
                'caption': {'text': '缓存频道的一条视频'},
              },
            },
          ],
        };
      }
      return {'@type': 'ok'};
    };
    await tester.runAsync(() async {
      await h.cache.save(const [channel]);
      await h.controller.start();
      h.gateway.pushAuthState({'@type': 'authorizationStateReady'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });

    await tester.pumpWidget(
      MaterialApp(home: TelegramChannelsPage(service: h.service)),
    );
    await tester.pump();
    expect(find.text('缓存频道'), findsOneWidget);
    expect(find.textContaining('订阅 777'), findsOneWidget);

    await tester.tap(find.text('缓存频道'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('缓存频道的一条视频'), findsOneWidget);

    await tester.tap(find.text('缓存频道的一条视频'));
    await tester.pump();
    // 提示条动画期树里有两份文本，用 findsWidgets。
    expect(find.textContaining('播放下一步上线'), findsWidgets);
  });

  testWidgets('账号页：验证码表单带去电报应用看码的提示', (tester) async {
    await tester.runAsync(() async {
      await h.controller.start();
      h.gateway.pushAuthState({'@type': 'authorizationStateWaitCode'});
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpWidget(
      MaterialApp(home: TelegramAccountPage(service: h.service)),
    );
    await tester.pump();

    expect(find.text('验证码'), findsOneWidget);
    expect(find.textContaining('电报应用里'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '54321');
    await tester.tap(find.text('提交验证码'));
    await tester.pump();
    final requests = h.gateway.requestsOfType('checkAuthenticationCode');
    expect(requests, hasLength(1));
    expect(requests.single['code'], '54321');
  });

  testWidgets('频道页单独打开：视频卡带时长与大小', (tester) async {
    const channel = TelegramChannelInfo(
      chatId: -100101,
      supergroupId: 101,
      title: '某频道',
    );
    h.gateway.responder = (request) {
      if (request['@type'] == 'getChatHistory') {
        return {
          '@type': 'messages',
          'messages': [
            {
              'id': 3,
              'date': 1700000000,
              'content': {
                '@type': 'messageVideo',
                'video': {
                  'duration': 65,
                  'file': {'id': 8, 'size': 1048576},
                },
                'caption': {'text': ''},
              },
            },
          ],
        };
      }
      return {'@type': 'ok'};
    };
    await tester.pumpWidget(
      MaterialApp(
        home: TelegramChannelPage(channel: channel, service: h.service),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('时长 1:05'), findsOneWidget);
    expect(find.textContaining('大小 1.0 MB'), findsOneWidget);
  });
}
