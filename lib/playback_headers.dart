/// 播放请求头里 User-Agent 的读取（供 MPV/media_kit 递交用）。
///
/// 背景：115 直链的请求头契约是「播放 UA 必须与取链 UA 一致」，而
/// 取链 UA 是空串（见 cloud_drive 的 CloudDirectLink.fetchUserAgent）。
/// 取链侧（Dart 网络栈）线上发出的就是 `user-agent: ` 空值行（本地
/// 抓包实证，2026-11-30）。
///
/// MPV 侧曾经的做法是把空 UA 翻译成字面量 `User-Agent;`（curl 的
/// 空头语法）塞进 mpv 属性 http-header-fields——**这是错的**：
/// libmpv 的 http 流层是 libavformat，它不认无冒号的这一行，照常
/// 发自带的 `User-Agent: Lavf/<版本>`，115 校验不过回 403，MPV
/// 播不了 115 网盘电影（ffmpeg 与 libmpv 同一份 lavf http 实现，
/// 本地抓包对读实证，含 302 跳转两跳）。
///
/// lavf 真正认的形状有两种（同批实证）：字段表里带冒号的
/// `User-Agent: `（空值）——它会认出 UA 条目、不再发自带 UA、只
/// 发一行空值；或 user_agent 选项置空。media_kit 的原生通道把
/// Media.httpHeaders 拼成 `键: 值`，空 UA 正好拼出前者，所以
/// 计划头应当**原样**走 Media 原生通道，再把计划 UA 同步进 mpv
/// 的 user-agent 属性作双保险（见 player_screen 的
/// _syncMpvPlanUserAgent）。
library;

/// 计划请求头里的 User-Agent 值（键大小写不敏感）：
/// 没带 UA 返回 null；带了原样返回——空串是有效值（115 契约），
/// 不许把空串当没带。
String? planUserAgentValue(Map<String, String> headers) {
  for (final entry in headers.entries) {
    if (entry.key.toLowerCase() == 'user-agent') return entry.value;
  }
  return null;
}
