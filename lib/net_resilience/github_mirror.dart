/// GitHub 镜像兜底（火蚁自研，2026-11-28）：把 raw.githubusercontent.com
/// 的文件地址改写成 jsDelivr 镜像地址，并在直连失败时自动改走镜像。
///
/// 改写规则（jsDelivr 公开规则）：
///   https://raw.githubusercontent.com/{user}/{repo}/{branch}/{path}
///   → https://cdn.jsdelivr.net/gh/{user}/{repo}@{branch}/{path}
/// 本树还存在「refs/heads/{branch}」全写形态与「第三方代理前缀 +
/// raw 地址」的拼接形态（ghfast / cfkua 前缀），一并识别：抽出内嵌的
/// raw 地址再改写。
///
/// 注意 jsDelivr 对分支名地址有缓存（官方口径最长约 12 小时才刷新），
/// 钉了提交哈希（40 位十六进制）的地址是不可变内容、无延迟问题；
/// 本树的索引地址全部是分支名形态，延迟风险已写进本批报告。
library;

import 'dart:io';

import 'package:http/http.dart' as http;

import 'net_resilience_settings.dart';

const String _rawHost = 'raw.githubusercontent.com';
const String _jsDelivrHost = 'cdn.jsdelivr.net';

/// 把一个地址改写成 jsDelivr 镜像地址；不是 GitHub raw 文件地址
/// （含代理前缀拼接形态）时返回 null。
String? jsDelivrMirrorUrl(String url) {
  final raw = _extractRawGitHubUrl(url);
  if (raw == null) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) return null;
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segments.length < 4) return null;
  final user = segments[0];
  final repo = segments[1];
  var ref = segments[2];
  var pathStart = 3;
  // refs/heads/<branch> 全写形态：ref 取 heads 后一段。
  if (segments[2] == 'refs' &&
      segments.length >= 6 &&
      segments[3] == 'heads') {
    ref = segments[4];
    pathStart = 5;
  }
  if (pathStart >= segments.length) return null;
  final path = segments.sublist(pathStart).join('/');
  return 'https://$_jsDelivrHost/gh/$user/$repo@$ref/$path';
}

/// 抽出地址里内嵌的 raw.githubusercontent.com 地址：地址本身就是
/// raw 地址时原样返回；是「代理前缀 + raw 地址」拼接形态时返回
/// 后半段；都没有返回 null。
String? _extractRawGitHubUrl(String url) {
  final marker = 'https://$_rawHost/';
  final idx = url.indexOf(marker);
  if (idx < 0) return null;
  return url.substring(idx);
}

/// ref 是否为提交哈希（40 位十六进制）：是则内容不可变、
/// jsDelivr 缓存无延迟风险。
bool isCommitHashRef(String ref) =>
    RegExp(r'^[0-9a-f]{40}$').hasMatch(ref.trim().toLowerCase());

/// 取数候选地址：直连原址在前，镜像在后（开关开且可改写时才有镜像）。
/// 开关关掉时只返回原址——关掉必须真关掉。
List<Uri> githubFetchCandidates(Uri uri, {bool? mirrorEnabled}) {
  final enabled =
      mirrorEnabled ?? NetResilienceSettings.instance.githubMirrorEnabled;
  final out = <Uri>[uri];
  if (enabled) {
    final mirror = jsDelivrMirrorUrl(uri.toString());
    if (mirror != null) out.add(Uri.parse(mirror));
  }
  return out;
}

/// 用 package:http 取数：先直连原址，失败（抛错或非 200）改走
/// jsDelivr 镜像。两条都失败时抛出最后一次的错误/状态异常，
/// 不返回假数据。开关关掉时只走直连。
Future<http.Response> httpGetWithMirrorFallback(
  Uri uri, {
  http.Client? client,
  Map<String, String>? headers,
  Duration timeout = const Duration(seconds: 30),
  bool? mirrorEnabled,
}) async {
  final ownClient = client == null;
  final c = client ?? http.Client();
  try {
    Object? lastError;
    for (final candidate in githubFetchCandidates(
      uri,
      mirrorEnabled: mirrorEnabled,
    )) {
      try {
        final response = await c
            .get(candidate, headers: headers)
            .timeout(timeout);
        if (response.statusCode == 200) return response;
        lastError = HttpException(
          'HTTP ${response.statusCode}',
          uri: candidate,
        );
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('取数失败');
  } finally {
    if (ownClient) c.close();
  }
}
