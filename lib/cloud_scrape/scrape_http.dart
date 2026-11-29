/// 刮削专用 HTTP：按站限速、超时收口、图片尺寸探测与占位图
/// 过滤。各适配器共用一个实例，限速表由设置提供。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:http/http.dart' as http;

/// 已知占位图地址特征（DMM 的 nowprinting 等）：命中直接拒，
/// 不必发探测请求。
final _placeholderUrlPatterns = <RegExp>[
  RegExp(r'nowprinting', caseSensitive: false),
  RegExp(r'no[_-]?image', caseSensitive: false),
  RegExp(r'placeholder', caseSensitive: false),
  RegExp(r'dummy', caseSensitive: false),
];

bool isPlaceholderUrl(String url) =>
    _placeholderUrlPatterns.any((p) => p.hasMatch(url));

/// 从图片文件头解析尺寸（PNG/JPEG/WebP/GIF）。解析不出回 null
/// ——调用方按「未知」处理，不得凭解析失败就拒图（JavDB 图床
/// 是加密字节，头本就解不出，靠地址形态另行判断）。
(int, int)? parseImageSize(List<int> bytes) {
  if (bytes.length < 10) return null;
  // PNG：IHDR 在 16..24。
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    final w =
        (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
    final h =
        (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
    return (w, h);
  }
  // GIF：6..10 小端。
  if (bytes.length >= 10 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46) {
    return (bytes[6] | (bytes[7] << 8), bytes[8] | (bytes[9] << 8));
  }
  // WebP。
  if (bytes.length >= 30 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    final fourcc = String.fromCharCodes(bytes.sublist(12, 16));
    if (fourcc == 'VP8X') {
      final w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      final h = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
      return (w, h);
    }
    if (fourcc == 'VP8L' && bytes.length >= 25) {
      final b = bytes.sublist(21, 25);
      final w = 1 + (((b[1] & 0x3F) << 8) | b[0]);
      final h = 1 + (((b[3] & 0x0F) << 10) | (b[2] << 2) | ((b[1] & 0xC0) >> 6));
      return (w, h);
    }
    if (fourcc == 'VP8 ' && bytes.length >= 30) {
      final w = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
      final h = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
      return (w, h);
    }
    return null;
  }
  // JPEG：扫标记找 SOF0/1/2。
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
    var i = 2;
    while (i + 9 < bytes.length) {
      if (bytes[i] != 0xFF) {
        i++;
        continue;
      }
      final marker = bytes[i + 1];
      if (marker == 0xC0 || marker == 0xC1 || marker == 0xC2) {
        final h = (bytes[i + 5] << 8) | bytes[i + 6];
        final w = (bytes[i + 7] << 8) | bytes[i + 8];
        return (w, h);
      }
      if (marker == 0xD9 || marker == 0xDA) break;
      final len = (bytes[i + 2] << 8) | bytes[i + 3];
      if (len < 2) break;
      i += 2 + len;
    }
  }
  return null;
}

/// 限速 HTTP：同主机两次请求至少间隔 minInterval（设置可调，
/// 默认 800ms）；单请求超时由调用方给。
class ScrapeHttp {
  ScrapeHttp({http.Client? client, Map<String, Duration>? minIntervals})
    : _client = client ?? http.Client(),
      _minIntervals = minIntervals ?? const {};

  final http.Client _client;
  final Map<String, Duration> _minIntervals;
  final _lastByHost = <String, int>{};

  static const defaultMinInterval = Duration(milliseconds: 800);
  static const userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0 Safari/537.36';

  Future<void> _throttle(Uri uri) async {
    final host = uri.host;
    final interval = _minIntervals[host] ?? defaultMinInterval;
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _lastByHost[host] ?? 0;
    final wait = interval.inMilliseconds - (now - last);
    if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
    _lastByHost[host] = DateTime.now().millisecondsSinceEpoch;
  }

  /// 取文本；非 200/异常回 null（适配器按没刮到处理）。
  Future<String?> getText(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    await _throttle(uri);
    try {
      final res = await _client
          .get(uri, headers: {'User-Agent': userAgent, ...?headers})
          .timeout(timeout);
      if (res.statusCode != 200) return null;
      return res.body;
    } catch (_) {
      return null;
    }
  }

  /// 取 JSON；失败回 null。
  Future<Object?> getJson(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final text = await getText(uri, headers: headers, timeout: timeout);
    if (text == null) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  /// 探测图片尺寸：只读头部字节（优先 Range，站方不支持就
  /// 读到够解析为止断开），不整图下载。
  Future<(int, int)?> probeImageSize(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return null;
    await _throttle(uri);
    final client = io.HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(uri);
      req.headers.set('User-Agent', userAgent);
      req.headers.set('Range', 'bytes=0-65535');
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200 && res.statusCode != 206) return null;
      final buffer = <int>[];
      await for (final chunk in res) {
        buffer.addAll(chunk);
        final size = parseImageSize(buffer);
        if (size != null) return size;
        if (buffer.length > 128 * 1024) break;
      }
      return parseImageSize(buffer);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// 封面收不收：占位地址拒；尺寸探得到且宽小于 [minWidth]
  /// 拒（MDCx 口径：小于 700 宽多为占位/缩略）；探不到尺寸
  /// 不拒（加密图床等合法形态）。
  Future<bool> acceptCover(String url, {required int minWidth}) async {
    if (url.isEmpty || isPlaceholderUrl(url)) return false;
    final size = await probeImageSize(url);
    if (size == null) return true;
    return size.$1 >= minWidth;
  }
}
