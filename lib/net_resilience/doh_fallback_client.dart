/// DoH 兜底解析客户端（火蚁自研，2026-11-28）。
///
/// 场景：默认网络档案（系统 DNS、无自定义 Hosts/SNI）下，系统 DNS
/// 解析失败/被污染导致连接失败时，自动改走内置 DoH 端点拿到真实
/// IP、按 IP 直连，TLS 仍按原域名做 SNI 与证书校验（严格校验，
/// 不放行坏证书）。用户在网络设置里配了自定义 DNS/Hosts/SNI 时
/// 走既有档案路（NetworkClientBuilder），不进本文件。
///
/// 实现：给裸 HttpClient 挂 connectionFactory——
/// 路一：系统解析直连（与裸客户端行为一致，含 TLS 握手）；
/// 路二：路一失败（含握手失败，投毒 IP 常在此暴露）→ DoH 解析，
/// 候选 IP 逐个直连，https 用原域名完成 TLS 握手；
/// 两路全败抛最后一个错误，不吞错、不假成功。
/// 走代理时（proxyHost 非空）代理自己解析目标域名，本工厂只把
/// TCP 连到代理，不介入。
///
/// DoH 解析复用树内既有 DnsResolver（dns-json 问答、裸客户端引导，
/// 不会自引用递归）；端点名单里带 IP 直连形态（1.1.1.1 / 8.8.8.8），
/// 系统 DNS 全灭时端点域名本身解不出来，靠 IP 形态引导。
library;

import 'dart:async';
import 'dart:io';

import '../nexhub_scraper/network/model/network_config.dart';
import '../nexhub_scraper/network/runtime/dns_resolver.dart';

/// 内置 DoH 端点（按序尝试）：域名形态在前（证书名对齐），
/// IP 形态在后（系统 DNS 全灭时的引导路）。
const List<String> kBuiltinDohEndpoints = <String>[
  'https://dns.google/dns-query',
  'https://cloudflare-dns.com/dns-query',
  'https://1.1.1.1/dns-query',
  'https://8.8.8.8/dns-query',
];

/// 经内置 DoH 端点解析主机名：逐个端点问，第一个给出非空答案的
/// 即返回；全灭返回空列表（不抛错，调用方决定下一步）。
Future<List<InternetAddress>> resolveViaBuiltinDoh(
  String host, {
  List<String> endpoints = kBuiltinDohEndpoints,
}) async {
  for (final endpoint in endpoints) {
    try {
      final result = await DnsResolver.instance.resolve(
        host,
        DnsConfig(mode: DnsMode.doh, dohUrl: endpoint),
        const <HostsEntry>[],
      );
      if (result.isNotEmpty) return result;
    } catch (_) {
      // 单个端点失败继续下一个；DnsResolver 内部已回退系统解析，
      // 系统也灭时异常冒到这里，吞掉继续。
    }
  }
  return const <InternetAddress>[];
}

/// 系统路 TCP 连接（可注入，供测试模拟系统解析/连接失败）。
typedef SystemTcpConnect = Future<Socket> Function(String host, int port);

/// DoH 解析函数（可注入，供测试）。
typedef DohResolve = Future<List<InternetAddress>> Function(String host);

Future<Socket> _tcpConnect(Object hostOrAddress, int port, Duration timeout) {
  return Socket.startConnect(hostOrAddress, port).then((task) async {
    try {
      return await task.socket.timeout(timeout);
    } catch (_) {
      task.cancel();
      rethrow;
    }
  });
}

/// 构建带 DoH 兜底的 HttpClient（连接层参数可注入供测试）。
HttpClient buildDohFallbackClient({
  SecurityContext? context,
  SystemTcpConnect? systemConnect,
  DohResolve? dohResolve,
  Duration connectTimeout = const Duration(seconds: 10),
  Duration dohTimeout = const Duration(seconds: 12),
}) {
  final client = HttpOverrides.runWithHttpOverrides<HttpClient>(
    () => HttpClient(context: context),
    _PassthroughHttpOverrides(),
  );
  final system =
      systemConnect ??
      (String host, int port) => _tcpConnect(host, port, connectTimeout);
  final doh = dohResolve ?? resolveViaBuiltinDoh;

  client.connectionFactory =
      (Uri uri, String? proxyHost, int? proxyPort) async {
        if (proxyHost != null) {
          // 代理路：代理负责解析目标域名，只把 TCP 连到代理。
          return Socket.startConnect(proxyHost, proxyPort ?? 443);
        }
        final future = _connectWithFallback(
          uri,
          context: context,
          systemConnect: system,
          dohResolve: doh,
          connectTimeout: connectTimeout,
          dohTimeout: dohTimeout,
        );
        return ConnectionTask.fromSocket(future, () {
          unawaited(
            future.then<void>(
              (socket) => socket.destroy(),
              onError: (Object _) {},
            ),
          );
        });
      };
  return client;
}

Future<Socket> _connectWithFallback(
  Uri uri, {
  required SecurityContext? context,
  required SystemTcpConnect systemConnect,
  required DohResolve dohResolve,
  required Duration connectTimeout,
  required Duration dohTimeout,
}) async {
  final host = uri.host;
  final defaultPort = uri.scheme == 'https' ? 443 : 80;
  final port = uri.port != 0 ? uri.port : defaultPort;
  final secure = uri.scheme == 'https';

  // https 直连时 connectionFactory 必须交回已握手的 SecureSocket
  // （SDK 不会再补 TLS）；证书按原域名严格校验（不传
  // onBadCertificate，坏证书直接握手失败）。
  Future<Socket> finish(Socket raw) async {
    if (!secure) return raw;
    return SecureSocket.secure(raw, host: host, context: context);
  }

  Object? lastError;

  // IP 字面量没有解析问题：直连即可，失败如实抛。
  if (InternetAddress.tryParse(host) != null) {
    final raw = await systemConnect(host, port);
    return finish(raw);
  }

  // 路一：系统解析直连。
  try {
    final raw = await systemConnect(host, port);
    return await finish(raw);
  } catch (e) {
    lastError = e;
  }

  // 路二：DoH 解析 → 按 IP 逐个直连。
  List<InternetAddress> addresses;
  try {
    addresses = await dohResolve(
      host,
    ).timeout(dohTimeout, onTimeout: () => const <InternetAddress>[]);
  } catch (e) {
    addresses = const <InternetAddress>[];
    lastError = e;
  }
  for (final address in addresses) {
    try {
      final raw = await _tcpConnect(address, port, connectTimeout);
      return await finish(raw);
    } catch (e) {
      lastError = e;
    }
  }

  throw lastError ?? SocketException('连接失败：$host', port: port);
}

/// 空覆盖：建裸客户端时临时替换全局覆盖，避免递归命中
/// NexHubHttpOverrides（与 dns_resolver / network_client_builder
/// 里同名用途的小类同理，各文件自带一份）。
class _PassthroughHttpOverrides extends HttpOverrides {}
