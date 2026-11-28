import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/telegram/td_gateway.dart';
import 'package:moyi/telegram/telegram_discovery.dart';

import 'fake_td_gateway.dart';

Map<String, dynamic> videoMessage(int id, int date, {String caption = ''}) {
  return {
    'id': id,
    'date': date,
    'content': {
      '@type': 'messageVideo',
      'video': {
        'duration': 61,
        'file': {'id': 900 + id, 'size': 1048576},
        'thumbnail': {
          'file': {'id': 800 + id},
        },
      },
      'caption': {'text': caption},
    },
  };
}

Map<String, dynamic> textMessage(int id, int date) {
  return {
    'id': id,
    'date': date,
    'content': {
      '@type': 'messageText',
      'text': {'text': '纯文字'},
    },
  };
}

void main() {
  late FakeTdGateway gateway;
  late TelegramDiscovery discovery;

  setUp(() {
    gateway = FakeTdGateway();
    discovery = TelegramDiscovery(gateway);
  });

  test('永排三频道按用户名硬剔（大小写不敏感）', () {
    expect(TelegramDiscovery.isExcludedUsername('qifulaoshirenbis'), isTrue);
    expect(TelegramDiscovery.isExcludedUsername('HFDtydhgfdhtr'), isTrue);
    expect(TelegramDiscovery.isExcludedUsername('Gaoxiao854'), isTrue);
    expect(TelegramDiscovery.isExcludedUsername('some_channel'), isFalse);
    expect(TelegramDiscovery.isExcludedUsername(null), isFalse);
    expect(TelegramDiscovery.isExcludedUsername(''), isFalse);
  });

  test('发现：只留有视频的广播频道，超级群/纯文字/永排都剔掉', () async {
    final chats = <int, Map<String, dynamic>>{
      1: {
        '@type': 'chat',
        'id': 1,
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 101,
          'is_channel': true,
        },
        'title': '好频道',
        'photo': {'small_file_id': 55},
      },
      2: {
        '@type': 'chat',
        'id': 2,
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 102,
          'is_channel': false,
        },
        'title': '超级群',
      },
      3: {
        '@type': 'chat',
        'id': 3,
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 103,
          'is_channel': true,
        },
        'title': '永排频道',
      },
      4: {
        '@type': 'chat',
        'id': 4,
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 104,
          'is_channel': true,
        },
        'title': '纯文字频道',
      },
      5: {
        '@type': 'chat',
        'id': 5,
        'type': {'@type': 'chatTypeBasicGroup', 'basic_group_id': 105},
        'title': '普通群',
      },
    };
    final groups = <int, Map<String, dynamic>>{
      101: {
        'usernames': {
          'active_usernames': ['good_channel'],
        },
        'member_count': 4321,
      },
      103: {
        'usernames': {
          'active_usernames': ['hfdtydhgfdhtr'],
        },
        'member_count': 99,
      },
      104: {
        'usernames': {
          'active_usernames': ['text_only'],
        },
        'member_count': 0,
      },
    };
    gateway.responder = (request) {
      switch (request['@type']) {
        case 'loadChats':
          throw const TdError(404, 'Not Found');
        case 'getChats':
          return {
            '@type': 'chats',
            'chat_ids': [1, 2, 3, 4, 5],
          };
        case 'getChat':
          return chats[request['chat_id']]!;
        case 'getSupergroup':
          return groups[request['supergroup_id']]!;
        case 'getChatHistory':
          final chatId = request['chat_id'] as int;
          if (chatId == 1) {
            return {
              '@type': 'messages',
              'messages': [
                textMessage(11, 2000),
                videoMessage(10, 1500, caption: '标题甲'),
              ],
            };
          }
          return {
            '@type': 'messages',
            'messages': [textMessage(40, 900)],
          };
        default:
          return {'@type': 'ok'};
      }
    };

    final found = await discovery.discover(probeDepth: 30);
    expect(found, hasLength(1));
    final channel = found.single;
    expect(channel.title, '好频道');
    expect(channel.username, 'good_channel');
    expect(channel.memberCount, 4321);
    expect(channel.latestVideoAt, 1500);
    expect(channel.photoFileId, 55);

    // 探测深度照档位传给历史拉取。
    final history = gateway.requestsOfType('getChatHistory');
    expect(history.first['limit'], 30);
    // 超级群与普通群在探测前就被挡掉，不浪费历史拉取。
    expect(history.map((r) => r['chat_id']), isNot(contains(2)));
    expect(history.map((r) => r['chat_id']), isNot(contains(5)));
    // 永排频道在探测前就被用户名挡掉。
    expect(history.map((r) => r['chat_id']), isNot(contains(3)));
  });

  test('loadPosts：摘视频帖、翻页游标与 hasMore', () async {
    gateway.responder = (request) {
      if (request['@type'] == 'getChatHistory') {
        expect(request['from_message_id'], 777);
        return {
          '@type': 'messages',
          'messages': [videoMessage(776, 100), textMessage(775, 99)],
        };
      }
      return {'@type': 'ok'};
    };
    final page = await discovery.loadPosts(9, fromMessageId: 777, limit: 2);
    expect(page.posts, hasLength(1));
    expect(page.posts.single.messageId, 776);
    expect(page.lastMessageId, 775);
    expect(page.hasMore, isTrue);
  });
}
