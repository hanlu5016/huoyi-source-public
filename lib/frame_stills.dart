import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'actress/actress_models.dart';
import 'frame_extractor.dart';
import 'models.dart';

/// 截帧补剧照（2026-11-30 用户令）：详情页剧照链走完仍为空
/// （源站详情无剧照区、JavDB 无此番号或取不到）时，等作品真
/// 起播后从可播流里沿时长均匀截 6–10 帧当剧照，按番号归一
/// 键落盘缓存，下次打开直接出、不再重截。
///
/// 红线（同日定版）：
/// - 真剧照（源站自带/JavDB）永远优先：已有真剧照绝不触发
///   截帧；真剧照晚到时整组替换截帧（页面侧守卫认
///   [stillsAreAllFrames]）。截帧只补空缺、绝不与真剧照混排。
/// - 截帧走原生取帧桥（MediaMetadataRetriever 按地址直取，
///   不建播放器、不碰正在播的流），不打断、不拖慢播放；探
///   时长/取帧/存帧任一失败整路静默回空，详情页照常。
/// - 截的是真内容帧，不是封面裁切——「封面不冒充剧照」的
///   老规矩不破。

/// 一条剧照引用是不是本地截帧文件：截帧只落本缓存目录、
/// 以 .jpg 结尾、绝不是 http 地址。
bool isFrameStillRef(String ref) {
  final value = ref.trim();
  if (value.isEmpty) return false;
  if (value.startsWith('http://') || value.startsWith('https://')) {
    return false;
  }
  return value.contains('/${FrameStillsCache.dirName}/') &&
      value.endsWith('.jpg');
}

/// 一组剧照是不是全由截帧组成（非空且每条都是截帧）：真剧
/// 照写回守卫用它决定「能不能整组替换」——全是截帧才让真
/// 剧照后来居上，混有真剧照一律不动。
bool stillsAreAllFrames(List<String> stills) =>
    stills.isNotEmpty && stills.every(isFrameStillRef);

/// 沿时长均匀取点：避开首尾各 5%，[count] 个点等距分布在
/// 5%..95% 之间。时长无效（≤0）回空——不知道总长就不乱截。
/// [count] 钳在 6..10（用户口径「截 6–10 帧」）。
List<Duration> frameStillPositions(
  Duration duration, {
  int count = FrameStillsSupplement.defaultFrameCount,
}) {
  if (duration <= Duration.zero) return const [];
  final n = count.clamp(6, 10);
  final totalUs = duration.inMicroseconds;
  final startUs = totalUs * 5 ~/ 100;
  final endUs = totalUs * 95 ~/ 100;
  if (endUs <= startUs) return const [];
  return [
    for (var i = 0; i < n; i++)
      Duration(
        microseconds: n == 1
            ? (startUs + endUs) ~/ 2
            : startUs + (endUs - startUs) * i ~/ (n - 1),
      ),
  ];
}

/// 截帧剧照的落盘缓存：键是番号归一键（[canonicalAvCodeKey]），
/// 一部作品一组帧文件 `<sha1>_<序号>.jpg`，放在应用缓存目录
/// 的 stills_frames/ 下。作品数与总字节双上限，超了按作品
/// 整体最旧先删（同一部的帧要留就整组留、要删整组删）。
/// 全部操作失败静默——缓存不可用时详情页只是没截帧剧照，
/// 其余行为不变（同 EpisodeFrameCache 口径）。
class FrameStillsCache {
  FrameStillsCache({
    Future<Directory> Function()? directoryProvider,
    this.maxWorks = maxWorksDefault,
    this.maxBytes = maxBytesDefault,
  }) : _directoryProvider =
           directoryProvider ?? FrameStillsCache._defaultDirectory;

  static final FrameStillsCache instance = FrameStillsCache();

  static const int maxWorksDefault = 80;
  static const int maxBytesDefault = 120 * 1024 * 1024;
  static const String dirName = 'stills_frames';

  final int maxWorks;
  final int maxBytes;

  final Future<Directory> Function() _directoryProvider;
  Directory? _dir;

  static Future<Directory> _defaultDirectory() async {
    final cache = await getApplicationCacheDirectory();
    final dir = Directory(p.join(cache.path, dirName));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// 一部作品的帧文件名前缀：同一番号（任意写法）永远同一
  /// 组文件——序号前缀形与正番号形经归一键收敛到同一组。
  static String workPrefix(String code) {
    final key = canonicalAvCodeKey(code);
    return sha1.convert(utf8.encode('stills|$key')).toString();
  }

  /// 已落盘的帧路径（按序号升序）；没有/读失败回空。只认
  /// 真存在且非空的文件——半截文件不算数。
  Future<List<String>> pathsFor(String code) async {
    if (canonicalAvCodeKey(code).isEmpty) return const [];
    try {
      final dir = await _directory();
      final prefix = workPrefix(code);
      final found = <(int, String)>[];
      await for (final entry in dir.list()) {
        if (entry is! File) continue;
        final name = p.basename(entry.path);
        if (!name.startsWith('${prefix}_') || !name.endsWith('.jpg')) {
          continue;
        }
        final indexText = name.substring(
          prefix.length + 1,
          name.length - 4,
        );
        final index = int.tryParse(indexText);
        if (index == null) continue;
        final stat = await entry.stat();
        if (stat.size <= 0) continue;
        found.add((index, entry.path));
      }
      found.sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final row in found) row.$2];
    } catch (_) {
      return const [];
    }
  }

  Future<bool> hasFrames(String code) async =>
      (await pathsFor(code)).isNotEmpty;

  /// 存一组帧：先清掉这部作品的旧帧再按序号写新帧（同番号
  /// 重截不留两组混杂），写完顺手清理超上限的旧作品。返回
  /// 实际落盘的路径；全失败回空、部分失败只回写成的。
  Future<List<String>> saveFrames(
    String code,
    List<Uint8List> frames,
  ) async {
    if (canonicalAvCodeKey(code).isEmpty) return const [];
    final usable = [for (final bytes in frames) if (bytes.isNotEmpty) bytes];
    if (usable.isEmpty) return const [];
    try {
      final dir = await _directory();
      final prefix = workPrefix(code);
      await for (final entry in dir.list()) {
        if (entry is File &&
            p.basename(entry.path).startsWith('${prefix}_')) {
          try {
            await entry.delete();
          } catch (_) {
            // 单个旧帧删不掉不影响写新帧。
          }
        }
      }
      final written = <String>[];
      for (var i = 0; i < usable.length; i++) {
        final file = File(p.join(dir.path, '${prefix}_$i.jpg'));
        try {
          await file.writeAsBytes(usable[i], flush: true);
          written.add(file.path);
        } catch (_) {
          // 单帧写失败跳过，其余照常。
        }
      }
      if (written.isEmpty) return const [];
      await _prune(dir);
      // 清理可能把刚写的（极端小上限）也删了：以盘上实况为准。
      return await pathsFor(code);
    } catch (_) {
      return const [];
    }
  }

  Future<Directory> _directory() async {
    final existing = _dir;
    if (existing != null) return existing;
    final dir = await _directoryProvider();
    // 目录不存在先建：注入的提供方（测试/特殊入口）只给路
    // 径不保证已建，writeAsBytes 不建父目录、会整组写空。
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _dir = dir;
    return dir;
  }

  Future<void> _prune(Directory dir) async {
    try {
      final works = <String, FrameStillsWorkEntry>{};
      await for (final entry in dir.list()) {
        if (entry is! File || !entry.path.endsWith('.jpg')) continue;
        final name = p.basename(entry.path);
        final cut = name.lastIndexOf('_');
        if (cut <= 0) continue;
        final prefix = name.substring(0, cut);
        final stat = await entry.stat();
        final current = works[prefix];
        if (current == null) {
          works[prefix] = FrameStillsWorkEntry(
            prefix: prefix,
            files: [name],
            totalBytes: stat.size,
            newest: stat.modified,
          );
        } else {
          works[prefix] = FrameStillsWorkEntry(
            prefix: prefix,
            files: [...current.files, name],
            totalBytes: current.totalBytes + stat.size,
            newest: stat.modified.isAfter(current.newest)
                ? stat.modified
                : current.newest,
          );
        }
      }
      final doomed = frameStillsPrunePlan(
        works.values.toList(),
        maxWorks: maxWorks,
        maxBytes: maxBytes,
      );
      for (final prefix in doomed) {
        for (final name in works[prefix]?.files ?? const <String>[]) {
          try {
            await File(p.join(dir.path, name)).delete();
          } catch (_) {
            // 单个删失败不影响其它。
          }
        }
      }
    } catch (_) {
      // 清理失败不影响存帧本身。
    }
  }
}

class FrameStillsWorkEntry {
  const FrameStillsWorkEntry({
    required this.prefix,
    required this.files,
    required this.totalBytes,
    required this.newest,
  });

  /// 作品帧文件名前缀（一部作品一组）。
  final String prefix;
  final List<String> files;
  final int totalBytes;

  /// 这组帧里最新的修改时间（作品新鲜度按它排）。
  final DateTime newest;
}

/// 纯函数：按「最旧作品整组先删」算出要删的作品前缀，直到
/// 作品数与总字节都回到上限内；未超上限返回空。
List<String> frameStillsPrunePlan(
  List<FrameStillsWorkEntry> works, {
  int maxWorks = FrameStillsCache.maxWorksDefault,
  int maxBytes = FrameStillsCache.maxBytesDefault,
}) {
  var total = 0;
  for (final work in works) {
    total += work.totalBytes;
  }
  if (works.length <= maxWorks && total <= maxBytes) return const [];
  final ordered = List<FrameStillsWorkEntry>.of(works)
    ..sort((a, b) => a.newest.compareTo(b.newest));
  final doomed = <String>[];
  var remaining = works.length;
  for (final work in ordered) {
    if (remaining <= maxWorks && total <= maxBytes) break;
    doomed.add(work.prefix);
    remaining -= 1;
    total -= work.totalBytes;
  }
  return doomed;
}

/// 探时长：给已解析的播放计划探总时长，失败返回 null。
typedef StillsDurationProbe = Future<Duration?> Function(PlaybackPlan plan);

/// 取帧：给已解析的播放计划取 [at] 处的一帧 JPEG，失败返回 null。
typedef StillsFrameExtract =
    Future<Uint8List?> Function(PlaybackPlan plan, Duration at);

/// 截帧补剧照的执行体：给一部已起播的作品（番号＋起播成功
/// 的播放计划）截一组帧落盘，返回帧路径。
///
/// - 缓存里已有这部的帧 → 直接返回缓存路径，绝不重截
///   （settled 口径：截过一次就认结）。
/// - 探不到时长 / 每个点都取不到帧 / 落盘失败 → 回空，
///   调用方保持剧照为空，什么都不发生。
/// - 单点取帧失败（黑帧/场景切换点）向后挪 2% 再试一次，
///   仍失败就跳过该点；≥1 帧即算截成。
class FrameStillsSupplement {
  FrameStillsSupplement({
    FrameStillsCache? cache,
    FrameExtractor? extractor,
    StillsDurationProbe? probeDuration,
    StillsFrameExtract? extractFrame,
    this.frameCount = defaultFrameCount,
  }) : _cache = cache ?? FrameStillsCache.instance,
       _extractor = extractor ?? FrameExtractor(),
       _probeDuration = probeDuration,
       _extractFrame = extractFrame;

  static const int defaultFrameCount = 8;

  final FrameStillsCache _cache;
  final FrameExtractor _extractor;
  final StillsDurationProbe? _probeDuration;
  final StillsFrameExtract? _extractFrame;

  Future<Duration?> _probe(PlaybackPlan plan) {
    final probe = _probeDuration;
    return probe != null ? probe(plan) : _extractor.probeDuration(plan);
  }

  Future<Uint8List?> _extract(PlaybackPlan plan, Duration at) {
    final extract = _extractFrame;
    return extract != null
        ? extract(plan, at)
        : _extractor.extract(plan, at: at);
  }

  /// 单点取帧吞错版：一个点抛错只当这个点没帧，不拖死整组
  /// （生产提取器本身不抛，这是给注入实现的保险）。
  Future<Uint8List?> _extractSilently(PlaybackPlan plan, Duration at) async {
    try {
      return await _extract(plan, at);
    } catch (_) {
      return null;
    }
  }

  /// 每部截的帧数（钳在 6..10 的实际取点在
  /// [frameStillPositions] 里做）。
  final int frameCount;

  Future<List<String>> capture({
    required String code,
    required PlaybackPlan plan,
  }) async {
    try {
      if (code.trim().isEmpty || plan.url.isEmpty) return const [];
      final cached = await _cache.pathsFor(code);
      if (cached.isNotEmpty) return cached;
      final duration = await _probe(plan);
      if (duration == null) return const [];
      final positions = frameStillPositions(duration, count: frameCount);
      if (positions.isEmpty) return const [];
      final frames = <Uint8List>[];
      for (final at in positions) {
        var bytes = await _extractSilently(plan, at);
        if (bytes == null || bytes.isEmpty) {
          // 这个点没帧（多半是黑场/切点）：向后挪 2% 再试一次。
          final nudged = at + duration ~/ 50;
          if (nudged < duration) {
            bytes = await _extractSilently(plan, nudged);
          }
        }
        if (bytes != null && bytes.isNotEmpty) frames.add(bytes);
      }
      if (frames.isEmpty) return const [];
      return await _cache.saveFrames(code, frames);
    } catch (_) {
      // 截帧是补缺，任何异常整路静默放弃。
      return const [];
    }
  }
}
