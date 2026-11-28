import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/telegram/telegram_discovery.dart';
import 'package:moyi/telegram/telegram_models.dart';

void main() {
  test('账号信息：新版 usernames 形态与旧版 username 形态都能解析', () {
    final fresh = TelegramAccountInfo.fromJson({
      'id': 7,
      'first_name': '阿',
      'last_name': '明',
      'usernames': {
        'active_usernames': ['aming'],
      },
      'phone_number': '+8613800001234',
      'profile_photo': {
        'small': {'id': 31},
      },
    });
    expect(fresh.displayName, '阿 明');
    expect(fresh.username, 'aming');
    expect(fresh.maskedPhone, '···1234');
    expect(fresh.photoFileId, 31);

    final legacy = TelegramAccountInfo.fromJson({
      'id': 8,
      'first_name': '老李',
      'username': 'laoli',
    });
    expect(legacy.username, 'laoli');
    expect(legacy.maskedPhone, isNull);
  });

  test('视频帖解析：messageVideo 与 video 文档认，纯文字不认', () {
    final video = TelegramVideoPost.fromMessageJson({
      'id': 5,
      'date': 1234,
      'content': {
        '@type': 'messageVideo',
        'video': {
          'duration': 90,
          'file': {'id': 1, 'size': 2048},
          'thumbnail': {
            'file': {'id': 2},
          },
        },
        'caption': {'text': '  片名  '},
      },
    });
    expect(video, isNotNull);
    expect(video!.caption, '片名');
    expect(video.durationSeconds, 90);
    expect(video.fileSize, 2048);
    expect(video.thumbnailFileId, 2);

    final document = TelegramVideoPost.fromMessageJson({
      'id': 6,
      'date': 1235,
      'content': {
        '@type': 'messageDocument',
        'document': {
          'mime_type': 'video/x-matroska',
          'file': {'id': 3, 'size': 4096},
        },
        'caption': {'text': ''},
      },
    });
    expect(document, isNotNull);

    final pdf = TelegramVideoPost.fromMessageJson({
      'id': 7,
      'date': 1236,
      'content': {
        '@type': 'messageDocument',
        'document': {
          'mime_type': 'application/pdf',
          'file': {'id': 4, 'size': 10},
        },
      },
    });
    expect(pdf, isNull);

    final text = TelegramVideoPost.fromMessageJson({
      'id': 8,
      'date': 1237,
      'content': {
        '@type': 'messageText',
        'text': {'text': 'hi'},
      },
    });
    expect(text, isNull);
  });

  test('频道缓存落盘往返一致', () async {
    final dir = Directory.systemTemp.createTempSync('tg_cache_test');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final file = File('${dir.path}/channels_cache.json');
    final cache = TelegramChannelCache(() async => file);
    const channels = [
      TelegramChannelInfo(
        chatId: -1001,
        supergroupId: 101,
        title: '频道甲',
        username: 'jia',
        memberCount: 88,
        latestVideoAt: 1700000000,
        photoFileId: 9,
      ),
      TelegramChannelInfo(chatId: -1002, supergroupId: 102, title: '频道乙'),
    ];
    await cache.save(channels);
    expect(file.existsSync(), isTrue);

    final reloaded = TelegramChannelCache(() async => file);
    await reloaded.load();
    expect(reloaded.entries, hasLength(2));
    expect(reloaded.entries!.first.title, '频道甲');
    expect(reloaded.entries!.first.username, 'jia');
    expect(reloaded.entries!.first.memberCount, 88);
    expect(reloaded.entries!.first.latestVideoAt, 1700000000);
    expect(reloaded.entries!.last.username, isNull);
    expect(reloaded.storedAt, isNotNull);
  });
}
