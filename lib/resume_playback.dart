/// 分集断点续播的键与政策（纯逻辑、无 IO）：全 App 续播的唯一口径。
/// 存储与读写在 LocalStore（prefs 键 resumePoints），各播放面只经它
/// 出入，不许再各存一份。键用「来源|作品稳定标识|集号」：集 URL
/// 可能是会话级的（P2P 回环地址、签名直链）会变，不进键；集身份
/// 用集号（Episode.number）。
library;

/// 看完判定线：进度达到总长的 95% 视为看完——断点清除、下次从头。
const double kResumeFinishedRatio = 0.95;

/// 剩余路程不超过这个秒数时不再续播（避免片尾一两秒的假续播）。
const double kResumeTailSeconds = 2;

/// 断点作用域：来源＋作品稳定标识。
String resumeScopeId(String source, String workId) => '$source|$workId';

/// 一条断点的完整键：作用域＋集号。
String resumePointKey(String scopeId, int episodeNumber) =>
    '$scopeId|ep:$episodeNumber';

/// 是否已看完（该清断点）：时长未知（≤0）时不判完。
bool resumeIsFinished(double position, double duration) =>
    duration > 0 && position >= duration * kResumeFinishedRatio;

/// 从一条已存断点算起播位置：看完或只剩尾巴都归 0（从头播）。
double resumeStartFrom(double position, double duration) {
  if (position <= 0) return 0;
  if (resumeIsFinished(position, duration)) return 0;
  if (duration > 0 && duration - position <= kResumeTailSeconds) return 0;
  return position;
}

/// 直播来源不记断点（用户口径：直播除外）。
bool resumeScopeExcluded(String source) => source == 'live';

/// 一条已存断点的只读快照（继续观看类呈现用）：呈现层拿它把
/// 断点对回自己的条目（来源＋作品标识），只读、不改存储。
class ResumePointSnapshot {
  const ResumePointSnapshot({
    required this.scopeId,
    required this.source,
    required this.workId,
    required this.episodeNumber,
    required this.position,
    required this.duration,
    required this.updatedAtMs,
  });

  final String scopeId;

  /// 来源（作用域第一段，如 cloud:pan115）。
  final String source;

  /// 作品稳定标识（作用域第二段，如条目 id）。
  final String workId;
  final int episodeNumber;
  final double position;
  final double duration;
  final int updatedAtMs;

  /// 已看占比（时长未知时 0）。
  double get progress =>
      duration > 0 ? (position / duration).clamp(0, 1).toDouble() : 0;
}
