/// 电报账号 / 频道 / 视频帖的数据形态（全部来自 TDLib 真返回，
/// 没返回的字段留空，不编造）。
library;

/// 已登录账号信息（getMe 的真返回摘录）。
class TelegramAccountInfo {
  const TelegramAccountInfo({
    required this.userId,
    required this.displayName,
    this.username,
    this.phoneNumber,
    this.photoFileId,
  });

  factory TelegramAccountInfo.fromJson(Map<String, dynamic> json) {
    final first = (json['first_name'] as String? ?? '').trim();
    final last = (json['last_name'] as String? ?? '').trim();
    final name = [first, last].where((s) => s.isNotEmpty).join(' ');
    String? username;
    final usernames = json['usernames'];
    if (usernames is Map<String, dynamic>) {
      final active = usernames['active_usernames'];
      if (active is List && active.isNotEmpty) {
        username = active.first as String?;
      }
    }
    username ??= json['username'] as String?;
    final photo = json['profile_photo'];
    int? photoFileId;
    if (photo is Map<String, dynamic>) {
      final small = photo['small'];
      if (small is Map<String, dynamic>) {
        photoFileId = (small['id'] as num?)?.toInt();
      }
    }
    return TelegramAccountInfo(
      userId: (json['id'] as num?)?.toInt() ?? 0,
      displayName: name,
      username: (username != null && username.isNotEmpty) ? username : null,
      phoneNumber: json['phone_number'] as String?,
      photoFileId: photoFileId,
    );
  }

  final int userId;
  final String displayName;
  final String? username;

  /// 完整号码只在内存里用于脱敏展示，绝不落盘、不进日志。
  final String? phoneNumber;
  final int? photoFileId;

  /// 脱敏：只露最后 4 位（如 ···1234），号码太短就整体不露。
  String? get maskedPhone {
    final phone = phoneNumber;
    if (phone == null || phone.length < 4) return null;
    return '···${phone.substring(phone.length - 4)}';
  }
}

/// 自动发现出的一个带视频的广播频道。
class TelegramChannelInfo {
  const TelegramChannelInfo({
    required this.chatId,
    required this.supergroupId,
    required this.title,
    this.username,
    this.memberCount,
    this.latestVideoAt,
    this.photoFileId,
  });

  factory TelegramChannelInfo.fromCacheJson(Map<String, dynamic> json) {
    return TelegramChannelInfo(
      chatId: (json['chatId'] as num).toInt(),
      supergroupId: (json['supergroupId'] as num).toInt(),
      title: json['title'] as String,
      username: json['username'] as String?,
      memberCount: (json['memberCount'] as num?)?.toInt(),
      latestVideoAt: (json['latestVideoAt'] as num?)?.toInt(),
      photoFileId: (json['photoFileId'] as num?)?.toInt(),
    );
  }

  final int chatId;
  final int supergroupId;
  final String title;
  final String? username;

  /// 订阅数：TDLib 真返回才有，没有就是 null，界面不显示。
  final int? memberCount;

  /// 最近一条视频帖的时间（Unix 秒），探测窗口内没有就 null。
  final int? latestVideoAt;
  final int? photoFileId;

  Map<String, dynamic> toCacheJson() {
    return {
      'chatId': chatId,
      'supergroupId': supergroupId,
      'title': title,
      'username': username,
      'memberCount': memberCount,
      'latestVideoAt': latestVideoAt,
      'photoFileId': photoFileId,
    };
  }
}

/// 频道里的一条视频帖。
class TelegramVideoPost {
  const TelegramVideoPost({
    required this.messageId,
    required this.dateSeconds,
    required this.caption,
    this.durationSeconds,
    this.fileSize,
    this.fileId,
    this.thumbnailFileId,
  });

  /// 从一条 TDLib message 里摘视频帖；不是视频帖返回 null。
  ///
  /// 认两种形态（与网关口径一致）：messageVideo 本体，或
  /// messageDocument 且文件 mime 是 video/ 开头。
  static TelegramVideoPost? fromMessageJson(Map<String, dynamic> json) {
    final content = json['content'];
    if (content is! Map<String, dynamic>) return null;
    final type = content['@type'] as String?;
    Map<String, dynamic>? media;
    if (type == 'messageVideo') {
      media = content['video'] as Map<String, dynamic>?;
    } else if (type == 'messageDocument') {
      final document = content['document'] as Map<String, dynamic>?;
      final mime = document?['mime_type'] as String? ?? '';
      if (document != null && mime.startsWith('video/')) {
        media = document;
      }
    }
    if (media == null) return null;
    final caption = content['caption'];
    var captionText = '';
    if (caption is Map<String, dynamic>) {
      captionText = (caption['text'] as String? ?? '').trim();
    }
    final file = media['file'] as Map<String, dynamic>?;
    final thumbnail = media['thumbnail'] as Map<String, dynamic>?;
    final thumbFile = thumbnail?['file'] as Map<String, dynamic>?;
    return TelegramVideoPost(
      messageId: (json['id'] as num?)?.toInt() ?? 0,
      dateSeconds: (json['date'] as num?)?.toInt() ?? 0,
      caption: captionText,
      durationSeconds: (media['duration'] as num?)?.toInt(),
      fileSize: (file?['size'] as num?)?.toInt(),
      fileId: (file?['id'] as num?)?.toInt(),
      thumbnailFileId: (thumbFile?['id'] as num?)?.toInt(),
    );
  }

  final int messageId;
  final int dateSeconds;
  final String caption;
  final int? durationSeconds;
  final int? fileSize;
  final int? fileId;
  final int? thumbnailFileId;

  DateTime get date => DateTime.fromMillisecondsSinceEpoch(dateSeconds * 1000);
}
