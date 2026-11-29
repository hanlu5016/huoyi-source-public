import 'dart:convert';
import 'dart:io';

import 'td_gateway.dart';
import 'telegram_models.dart';

/// 频道列表落盘缓存：下次打开先出缓存再后台刷新（照网关与
/// tg_catalog_cache 的形态，另加一份带时间戳的落盘副本）。
class TelegramChannelCache {
  TelegramChannelCache(this._fileProvider);

  /// 缓存文件（路径在 App 私有目录下，异步解析）。
  final Future<File> Function() _fileProvider;

  List<TelegramChannelInfo>? _entries;
  List<TelegramChannelInfo>? get entries => _entries;

  DateTime? _storedAt;
  DateTime? get storedAt => _storedAt;

  Future<void> load() async {
    try {
      final file = await _fileProvider();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      final list = decoded['channels'];
      if (list is! List) return;
      _entries = [
        for (final item in list)
          if (item is Map<String, dynamic>)
            TelegramChannelInfo.fromCacheJson(item),
      ];
      final stored = decoded['storedAt'];
      if (stored is String) _storedAt = DateTime.tryParse(stored);
    } catch (_) {
      // 缓存坏了就当没有，不挡正事。
      _entries = null;
      _storedAt = null;
    }
  }

  Future<void> save(List<TelegramChannelInfo> channels) async {
    _entries = channels;
    _storedAt = DateTime.now();
    try {
      final file = await _fileProvider();
      await file.parent.create(recursive: true);
      await file.writeAsString(
        jsonEncode({
          'storedAt': _storedAt!.toIso8601String(),
          'channels': [for (final c in channels) c.toCacheJson()],
        }),
      );
    } catch (_) {
      // 落盘失败只丢缓存，不挡列表显示。
    }
  }

  Future<void> clear() async {
    _entries = null;
    _storedAt = null;
    try {
      final file = await _fileProvider();
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

/// 一页频道视频帖（翻页用）。
class TelegramPostPage {
  const TelegramPostPage({
    required this.posts,
    required this.lastMessageId,
    required this.hasMore,
  });

  final List<TelegramVideoPost> posts;

  /// 本页最后一条原始消息的 id（下一页从这里续）。
  final int lastMessageId;

  /// 原始页拉满了 limit，可能还有更早的。
  final bool hasMore;
}

/// 频道自动发现：平移网关已验过的算法到 TDLib——
/// 拉账号全部会话 → 只留广播频道（超级群不要）→ 逐个探测最近
/// 若干条帖子、含视频的才留 → 永排三频道按用户名硬剔。
class TelegramDiscovery {
  TelegramDiscovery(this.gateway);

  final TdGateway gateway;

  /// 永排频道（硬线）：自动发现里永不出现，按用户名匹配
  /// （三个都是公开频道、用户名必有；大小写不敏感）。
  static const Set<String> excludedUsernames = {
    'qifulaoshirenbis',
    'hfdtydhgfdhtr',
    'gaoxiao854',
  };

  static bool isExcludedUsername(String? username) {
    if (username == null || username.isEmpty) return false;
    return excludedUsernames.contains(username.toLowerCase());
  }

  /// 探测深度档位（设置里可选，默认 30，与网关一致）。
  static const List<int> probeDepths = [30, 100, 200];

  Future<List<TelegramChannelInfo>> discover({int probeDepth = 30}) async {
    await _loadAllChats();
    final chats = await gateway.send({
      '@type': 'getChats',
      'chat_list': {'@type': 'chatListMain'},
      'limit': 10000,
    });
    final ids = (chats['chat_ids'] as List? ?? const [])
        .whereType<num>()
        .map((n) => n.toInt());
    final found = <TelegramChannelInfo>[];
    for (final chatId in ids) {
      final channel = await _probeChannel(chatId, probeDepth);
      if (channel != null) found.add(channel);
    }
    return found;
  }

  Future<void> _loadAllChats() async {
    // loadChats 一页页往服务器拉，返回 404 表示没有更多了。
    for (var i = 0; i < 64; i++) {
      try {
        await gateway.send({
          '@type': 'loadChats',
          'chat_list': {'@type': 'chatListMain'},
          'limit': 100,
        });
      } on TdError catch (error) {
        if (error.code == 404) return;
        rethrow;
      }
    }
  }

  Future<TelegramChannelInfo?> _probeChannel(
    int chatId,
    int probeDepth,
  ) async {
    Map<String, dynamic> chat;
    try {
      chat = await gateway.send({'@type': 'getChat', 'chat_id': chatId});
    } catch (_) {
      return null;
    }
    final type = chat['type'];
    if (type is! Map<String, dynamic>) return null;
    // 只认广播频道：chatTypeSupergroup 且 is_channel；超级群
    // （is_channel=false）与普通群、私聊一律不纳入（网关口径）。
    if (type['@type'] != 'chatTypeSupergroup' || type['is_channel'] != true) {
      return null;
    }
    final supergroupId = (type['supergroup_id'] as num?)?.toInt() ?? 0;

    String? username;
    int? memberCount;
    try {
      final group = await gateway.send({
        '@type': 'getSupergroup',
        'supergroup_id': supergroupId,
      });
      username = _firstUsername(group);
      final count = (group['member_count'] as num?)?.toInt();
      if (count != null && count > 0) memberCount = count;
    } catch (_) {
      // 拿不到用户名/人数不挡发现本身（但永排校验只能靠用户名，
      // 拿不到时按未命中处理，三个永排频道都是公开大号、
      // 正常路径必有用户名）。
    }
    if (isExcludedUsername(username)) return null;

    List<TelegramVideoPost> videos;
    try {
      final page = await loadPosts(chatId, limit: probeDepth);
      videos = page.posts;
    } catch (_) {
      return null;
    }
    if (videos.isEmpty) return null;
    var latest = 0;
    for (final post in videos) {
      if (post.dateSeconds > latest) latest = post.dateSeconds;
    }
    int? photoFileId;
    final photo = chat['photo'];
    if (photo is Map<String, dynamic>) {
      photoFileId = (photo['small_file_id'] as num?)?.toInt();
    }
    return TelegramChannelInfo(
      chatId: chatId,
      supergroupId: supergroupId,
      title: (chat['title'] as String? ?? '').trim(),
      username: username,
      memberCount: memberCount,
      latestVideoAt: latest > 0 ? latest : null,
      photoFileId: photoFileId,
    );
  }

  static String? _firstUsername(Map<String, dynamic> supergroup) {
    final usernames = supergroup['usernames'];
    if (usernames is Map<String, dynamic>) {
      final active = usernames['active_usernames'];
      if (active is List && active.isNotEmpty) {
        final first = active.first;
        if (first is String && first.isNotEmpty) return first;
      }
    }
    final legacy = supergroup['username'];
    if (legacy is String && legacy.isNotEmpty) return legacy;
    return null;
  }

  /// 拉一页历史并摘出视频帖（频道页翻页与发现探测共用）。
  Future<TelegramPostPage> loadPosts(
    int chatId, {
    int fromMessageId = 0,
    int limit = 100,
  }) async {
    final result = await gateway.send({
      '@type': 'getChatHistory',
      'chat_id': chatId,
      'from_message_id': fromMessageId,
      'offset': 0,
      'limit': limit,
      'only_local': false,
    });
    final raw = (result['messages'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final posts = <TelegramVideoPost>[];
    for (final message in raw) {
      final post = TelegramVideoPost.fromMessageJson(message);
      if (post != null) posts.add(post);
    }
    return TelegramPostPage(
      posts: posts,
      lastMessageId: raw.isEmpty
          ? fromMessageId
          : ((raw.last['id'] as num?)?.toInt() ?? fromMessageId),
      hasMore: raw.length >= limit,
    );
  }
}
