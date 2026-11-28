// 网络兜底（jsDelivr 镜像 + DoH 兜底解析）针对性测试。
//
// 覆盖：改写规则全形态、候选与开关两态、package:http 兜底取数
// （MockClient 记录请求顺序）、DoH 兜底客户端真 socket 行为
// （回环服务器 + 注入的系统路失败/DoH 结果）、https 按原域名
// 严格验签（自建测试 CA 签 victim.example 服务器证书）、
// 全局覆盖按开关两态分流。
//
// 测试证书是本文件专用的自签测试 CA 与服务器证书（域名
// victim.example，纯测试材料，与任何真实服务无关）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/net_resilience/doh_fallback_client.dart';
import 'package:moyi/net_resilience/github_mirror.dart';
import 'package:moyi/net_resilience/net_resilience_settings.dart';
import 'package:moyi/nexhub_scraper/network/network_config_service.dart';
import 'package:moyi/nexhub_scraper/network/runtime/nexhub_http_overrides.dart';

const _caPem = '''
-----BEGIN CERTIFICATE-----
MIIDITCCAgmgAwIBAgIUYBHM6k0QUrR+RqIzcGD3NywiYPcwDQYJKoZIhvcNAQEL
BQAwIDEeMBwGA1UEAwwVTmV0UmVzaWxpZW5jZSBUZXN0IENBMB4XDTI2MTEyODE0
MDYzMloXDTM2MTEyNTE0MDYzMlowIDEeMBwGA1UEAwwVTmV0UmVzaWxpZW5jZSBU
ZXN0IENBMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAtOC6Jjxuk071
Rem9B8WOG4jQ4aEN/+35zQ16tE98oYrwUyJIv73ndOtTZGzkJtG7QYEdijHV5H7y
RFCtKtrphQtQSmw+q/00wxHMLlcvWzaK5uoYFl59MLWIXsV8A7ATGCkPgmMex+jc
8+0gFfatxhJsoGh4xi7vjP6jAZOoJCqN/b4k8ZpR93cB2Vho0qf++W6GfDWvjfqH
+LF6y00v9A2O2VpyQqFVZs0er1bsyvISviN1ohMi0ZZgrb8SL8tVTb7wOr3I/Gq1
7wm/55emXA8BKq+beNh2499/Xp5gjxf7NmW1V8a2fB5JmoCm+pbbBpvwdxQjidkz
I4OlTIzy9wIDAQABo1MwUTAdBgNVHQ4EFgQUnccYW/aYh6nfNdRy7+5SDGTV3KIw
HwYDVR0jBBgwFoAUnccYW/aYh6nfNdRy7+5SDGTV3KIwDwYDVR0TAQH/BAUwAwEB
/zANBgkqhkiG9w0BAQsFAAOCAQEABcK4VZFLEbQLM4FGnPFFfZdV5bKCty3LN42j
lAsHItLEpxQC7wULcOdXyHLOzlesXf+7b2XoRUy/3WWpJIqCqwoVRFcEVb1IXpl1
O6jCIdNFGGoO6p/nVWLbH8BUjvwvUcdDh+RR7g/jfxzGarlA8+BXSAotuCLZhJ3F
5exK53ayaFCtzTUtB/Fq+NAxyHG7aDzQFk2wLAC+825Dr1qybRDH1x3lnHgr5nWe
OOhyCC27rCIDsvL+jtdHaE3kxMPeCTMZJZyNxDBPKD49aLghlQqZBySL3X+H0T8R
D5wN/21WktRdlQ+akZWzT03OAKgoHiLm4qBkFmVAzczP4MZLBQ==
-----END CERTIFICATE-----
''';

const _serverCertPem = '''
-----BEGIN CERTIFICATE-----
MIIDJDCCAgygAwIBAgIUbJpvlVHNVeLk/vSjRmmr1JrjqngwDQYJKoZIhvcNAQEL
BQAwIDEeMBwGA1UEAwwVTmV0UmVzaWxpZW5jZSBUZXN0IENBMB4XDTI2MTEyODE0
MDYzM1oXDTM2MTEyNTE0MDYzM1owGTEXMBUGA1UEAwwOdmljdGltLmV4YW1wbGUw
ggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEKAoIBAQC+9Be/ZldyXGeTkrxkAbhN
+oAvzpXIt7d75UvuuiBV42e2cg/7W/DrrJnqpUbrHnd9W8cHqUbj5c/47FGcWVPd
3Beec7pOuVArdPKCxQT4d80rKwnBMUJyVmT6dmxmAtnTRUSF1f+wUOLhUPukvl8W
wSmCCVqQhfTwAVBSB+TaUASHrAw2DQG9Slv8WcHdu3bpIYbbhhT8HvkXYPj6X0ET
IV7HtN/XWFjIvcpI9H+pwtpoT8K+vV+Tqw4VAzCsZTygPetpeUAEvPSbMrUurcug
KW1F6ULDUFr+6tjYzNT6M0eXdDxSXSA4dtWRqxpdwbHoxlgq+lXCL3s9y9gniQfj
AgMBAAGjXTBbMBkGA1UdEQQSMBCCDnZpY3RpbS5leGFtcGxlMB0GA1UdDgQWBBSe
FVKpXYb2D1hTr/UmGRE5MaSCDzAfBgNVHSMEGDAWgBSdxxhb9piHqd811HLv7lIM
ZNXcojANBgkqhkiG9w0BAQsFAAOCAQEAqgyx3PjK7onU1KXbdaIdh1tHmpnApxi4
OGUBm27U3PT0SBRk4IO7pVVJqF7U9PdwLi9vGJL/VizLnhMsnLRq91v6QyZL+MhM
gIm+bB3ieqdR7RfkKzy10Cdu/lK53askqY5Qf12WeMzTKEe04KXfdjApNMjgkKLz
HdMiywh2piOP08ZbIihQK2I10ELYdoWSh3TNoO0Y66OOWQhKL/+pDDdC1hl2Fhoz
ZUpYgsrhhgjTovckJPhYsye/OB6+XgOtBAaDkCWBgeBG8XFoLuo4lcNhIvVGmDMz
u10eyOTNY2xPvNjvKE4FY+tPk7leRaJeQmE0hA82hCTUbGVH6CFJkQ==
-----END CERTIFICATE-----
''';

const _serverKeyPem = '''
-----BEGIN PRIVATE KEY-----
MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQC+9Be/ZldyXGeT
krxkAbhN+oAvzpXIt7d75UvuuiBV42e2cg/7W/DrrJnqpUbrHnd9W8cHqUbj5c/4
7FGcWVPd3Beec7pOuVArdPKCxQT4d80rKwnBMUJyVmT6dmxmAtnTRUSF1f+wUOLh
UPukvl8WwSmCCVqQhfTwAVBSB+TaUASHrAw2DQG9Slv8WcHdu3bpIYbbhhT8HvkX
YPj6X0ETIV7HtN/XWFjIvcpI9H+pwtpoT8K+vV+Tqw4VAzCsZTygPetpeUAEvPSb
MrUurcugKW1F6ULDUFr+6tjYzNT6M0eXdDxSXSA4dtWRqxpdwbHoxlgq+lXCL3s9
y9gniQfjAgMBAAECggEABl6J9D5rqErgwZFha0yLYz55zB5t7JYELsPFNp9KuNKv
AOzpD49Ph+zn7WW56dnITowjJWRGEw/1Ue5AAqEQJRRUTVq62ilgPTLXa/k6YzdL
xqbW2nTULJApKhmNIBH0RhHHaVdsAeuQxcc3vZUEAvRKeCXruWpecyr4DORqg8Wc
ne4Q0YiZJGUr1dC70bTD3kSl7ZC+z9KW1En1o61/VZmuzaXW2xZhTPV8VLqUqxgQ
gLdFC9GXFCCasApUTdWUaqukGYFmBkjCt/eXWVy+SJCIMx8jQG4ndv0qZcJEH+8C
Axlxf2+khQdSDLM5Priu2CL5FIiyWA9iQqG6X2+H0QKBgQD9bFrgihXL+T1dYBBg
5MZJRHqzV71LbSNkn7Qg5t1pcRwniSN8CCEsFZ9vOR6maO+zjhczzXvudck+s0gL
49Iu30bMJCW60S7cqOcvGagbGF8lD3jlPDF2T6vQ7bx94BR8S3lPVGas/SQixuOx
ZQwwKyZErKo30Tl2n7FRuDAVnQKBgQDA5SIBU0P0TX/379XzxohRH4413HlX5Xqv
EMLecUueluScvTRYsVM8PEcxWJH/ABhLEJYKA3M5o+RKgTs4cEm21GYNGg4DP2iA
UoWwmRw3SWSKxWOsgoGC4cNvkYPSvuB/ocSEbY0OrHgMBtLkpRoJfbSLeHvQF6OJ
Ltn/Y6XbfwKBgDGgoINMR0x0eKHqiAqRgosij+zDB9zXeJDh/YJb84wMjHjpkDtf
1C8v5NMBGpF4B0jgUIbifJyMEGbo8PjzGlv3eYPMqF7XTBgGM4+ztInp0egOCZzK
lt0WaQ03ISx9T0Wv+geg/aJuyD7POBOrOCHOsWXNcmAP5vLl/vGD4la5AoGAMNjV
Z6iCSNdnVI3zjCv2UTTAens+bze5faOs9U+TarGjat2u59bf0R0imihnsD+B52Bn
3llJUItkQEnBiWVGBXp77U1vxvrDp9s9556eOpHnWAzsVL8ntNEfAJ3E2BVmHGwG
q9JiKhkavVDtDuGQWl7u3XLBR8z0qMSoh7fgRFkCgYAyzxXVOCFpOnHzVmqR+3k0
Ca9FIfohnTfINaF+iXO70ZvEDmQgyZjUxXzttRfFeD0bY7Dt9mIA37mkNr7yw1G8
eDcJEKzZW7BF7f+/Bc3I9sLWygBplKoXoxp/GeI16De1ndFNmK6QTOngvlLnIIWy
z8QEnn+WIFQlbwWHkiB6vQ==
-----END PRIVATE KEY-----
''';

/// 测试环境（本机沙箱）的真实 HttpClient 默认会读环境变量里的
/// 代理，工厂会先收到代理分支、轮不到 DoH 路。把测试客户端钉成
/// 直连，让工厂走目标主机分支——这只是测试环境接线，生产环境
/// （手机无环境代理）天然直连，代理分支另有其正确语义。
HttpClient directOnly(HttpClient client) =>
    client..findProxy = (_) => 'DIRECT';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('兜底设置默认值', () {
    test('未加载任何偏好时两开关默认全开（开箱生效）', () {
      // 本例必须先于任何 load/debugSet 执行（文件内按声明顺序跑）。
      expect(NetResilienceSettings.instance.githubMirrorEnabled, isTrue);
      expect(NetResilienceSettings.instance.dohFallbackEnabled, isTrue);
    });

    test('开关写入偏好且内存同步', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await NetResilienceSettings.instance.setGithubMirrorEnabled(false);
      expect(NetResilienceSettings.instance.githubMirrorEnabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getBool(NetResilienceSettings.keyGithubMirror),
        isFalse,
      );
      await NetResilienceSettings.instance.setGithubMirrorEnabled(true);
      expect(NetResilienceSettings.instance.githubMirrorEnabled, isTrue);
    });
  });

  group('jsDelivr 地址改写', () {
    test('标准形态（分支名）', () {
      expect(
        jsDelivrMirrorUrl(
          'https://raw.githubusercontent.com/hoyittvggfh45/moytv/plugins/index.json',
        ),
        'https://cdn.jsdelivr.net/gh/hoyittvggfh45/moytv@plugins/index.json',
      );
      expect(
        jsDelivrMirrorUrl(
          'https://raw.githubusercontent.com/hoyittvggfh45/haikuo-rules/main/index.json',
        ),
        'https://cdn.jsdelivr.net/gh/hoyittvggfh45/haikuo-rules@main/index.json',
      );
    });

    test('refs/heads 全写形态', () {
      expect(
        jsDelivrMirrorUrl(
          'https://raw.githubusercontent.com/wokaotianshi123/jgcj/refs/heads/main/hongguo.json',
        ),
        'https://cdn.jsdelivr.net/gh/wokaotianshi123/jgcj@main/hongguo.json',
      );
    });

    test('代理前缀拼接形态（抽出内嵌 raw 地址再改写）', () {
      expect(
        jsDelivrMirrorUrl(
          'https://ghfast.top/https://raw.githubusercontent.com/ant-video/ant-video/refs/heads/main/mini-app/market/market.json',
        ),
        'https://cdn.jsdelivr.net/gh/ant-video/ant-video@main/mini-app/market/market.json',
      );
    });

    test('非 GitHub raw 地址不改写', () {
      expect(jsDelivrMirrorUrl('https://example.com/a/b/c/d.json'), isNull);
      expect(
        jsDelivrMirrorUrl('https://api.github.com/repos/a/b/releases'),
        isNull,
      );
      expect(jsDelivrMirrorUrl('https://github.com/a/b'), isNull);
    });

    test('提交哈希识别（钉哈希无缓存延迟）', () {
      expect(
        isCommitHashRef('0123456789abcdef0123456789abcdef01234567'),
        isTrue,
      );
      expect(isCommitHashRef('main'), isFalse);
      expect(isCommitHashRef('plugins'), isFalse);
    });
  });

  group('取数候选与开关', () {
    final uri = Uri.parse(
      'https://raw.githubusercontent.com/hoyittvggfh45/moytv/engines/index.json',
    );

    test('开关开：直连在前、镜像在后', () {
      final candidates = githubFetchCandidates(uri, mirrorEnabled: true);
      expect(candidates.length, 2);
      expect(candidates[0], uri);
      expect(
        candidates[1].toString(),
        'https://cdn.jsdelivr.net/gh/hoyittvggfh45/moytv@engines/index.json',
      );
    });

    test('开关关：只有直连（关掉真关掉）', () {
      final candidates = githubFetchCandidates(uri, mirrorEnabled: false);
      expect(candidates, [uri]);
    });
  });

  group('httpGetWithMirrorFallback（MockClient）', () {
    final uri = Uri.parse(
      'https://raw.githubusercontent.com/hoyittvggfh45/moytv/plugins/index.json',
    );

    test('直连成功不走镜像', () async {
      final hosts = <String>[];
      final client = http_testing.MockClient((request) async {
        hosts.add(request.url.host);
        return http.Response('{"name":"direct"}', 200);
      });
      final response = await httpGetWithMirrorFallback(uri, client: client);
      expect(utf8.decode(response.bodyBytes), contains('direct'));
      expect(hosts, ['raw.githubusercontent.com']);
    });

    test('直连抛错 → 改走镜像拿到内容', () async {
      final hosts = <String>[];
      final client = http_testing.MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'raw.githubusercontent.com') {
          throw http.ClientException('连不上', request.url);
        }
        return http.Response('{"name":"mirror"}', 200);
      });
      final response = await httpGetWithMirrorFallback(uri, client: client);
      expect(utf8.decode(response.bodyBytes), contains('mirror'));
      expect(hosts, ['raw.githubusercontent.com', 'cdn.jsdelivr.net']);
    });

    test('直连非 200 → 改走镜像', () async {
      final hosts = <String>[];
      final client = http_testing.MockClient((request) async {
        hosts.add(request.url.host);
        if (request.url.host == 'raw.githubusercontent.com') {
          return http.Response('gone', 404);
        }
        return http.Response('{"name":"mirror"}', 200);
      });
      final response = await httpGetWithMirrorFallback(uri, client: client);
      expect(response.statusCode, 200);
      expect(hosts, ['raw.githubusercontent.com', 'cdn.jsdelivr.net']);
    });

    test('开关关：直连失败直接抛错、不碰镜像', () async {
      final hosts = <String>[];
      final client = http_testing.MockClient((request) async {
        hosts.add(request.url.host);
        throw http.ClientException('连不上', request.url);
      });
      await expectLater(
        httpGetWithMirrorFallback(uri, client: client, mirrorEnabled: false),
        throwsA(isA<http.ClientException>()),
      );
      expect(hosts, ['raw.githubusercontent.com']);
    });
  });

  group('DoH 兜底客户端（回环真 socket）', () {
    late HttpServer server;
    late int port;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;
      server.listen((request) {
        request.response.write('hello-doh');
        request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Future<String> getBody(HttpClient client, String url) async {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close();
      return response.transform(utf8.decoder).join();
    }

    test('系统路失败 → DoH 给 IP 按 IP 连通（http）', () async {
      String? dohAskedHost;
      final client = directOnly(
        buildDohFallbackClient(
          systemConnect: (host, port) async =>
              throw const SocketException('模拟：系统解析失败'),
          dohResolve: (host) async {
            dohAskedHost = host;
            return [InternetAddress.loopbackIPv4];
          },
        ),
      );
      try {
        final body = await getBody(
          client,
          'http://poisoned.example:$port/x',
        ).timeout(const Duration(seconds: 10));
        expect(body, 'hello-doh');
        expect(dohAskedHost, 'poisoned.example');
      } finally {
        client.close(force: true);
      }
    });

    test('系统路正常 → 不惊动 DoH', () async {
      var dohCalled = false;
      final client = directOnly(
        buildDohFallbackClient(
          systemConnect: (host, port) =>
              Socket.connect(InternetAddress.loopbackIPv4, port),
          dohResolve: (host) async {
            dohCalled = true;
            return [InternetAddress.loopbackIPv4];
          },
        ),
      );
      try {
        final body = await getBody(
          client,
          'http://fine.example:$port/x',
        ).timeout(const Duration(seconds: 10));
        expect(body, 'hello-doh');
        expect(dohCalled, isFalse);
      } finally {
        client.close(force: true);
      }
    });

    test('系统路与 DoH 都失败 → 如实抛错不假成功', () async {
      final client = directOnly(
        buildDohFallbackClient(
          systemConnect: (host, port) async =>
              throw const SocketException('模拟：系统解析失败'),
          dohResolve: (host) async => const <InternetAddress>[],
        ),
      );
      try {
        await expectLater(
          getBody(
            client,
            'http://dead.example:$port/x',
          ).timeout(const Duration(seconds: 10)),
          throwsA(isA<SocketException>()),
        );
      } finally {
        client.close(force: true);
      }
    });
  });

  group('DoH 兜底 https 按原域名验签（测试 CA）', () {
    late HttpServer secureServer;
    late int securePort;

    setUp(() async {
      final serverContext = SecurityContext()
        ..useCertificateChainBytes(utf8.encode(_serverCertPem))
        ..usePrivateKeyBytes(utf8.encode(_serverKeyPem));
      secureServer = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        serverContext,
      );
      securePort = secureServer.port;
      secureServer.listen((request) {
        request.response.write('hello-doh');
        request.response.close();
      });
    });

    tearDown(() async {
      await secureServer.close(force: true);
    });

    HttpClient fallbackClient() {
      final clientContext = SecurityContext()
        ..setTrustedCertificatesBytes(utf8.encode(_caPem));
      return directOnly(buildDohFallbackClient(
        context: clientContext,
        systemConnect: (host, port) async =>
            throw const SocketException('模拟：系统解析失败'),
        dohResolve: (host) async => [InternetAddress.loopbackIPv4],
      ));
    }

    test('按 DoH 的 IP 连上且证书按原域名验过', () async {
      final client = fallbackClient();
      try {
        final request = await client.getUrl(
          Uri.parse('https://victim.example:$securePort/x'),
        );
        final response = await request.close();
        final body = await response.transform(utf8.decoder).join();
        expect(body, 'hello-doh');
      } finally {
        client.close(force: true);
      }
    });

    test('域名与证书对不上 → 握手失败（不放行坏证书）', () async {
      final client = fallbackClient();
      try {
        await expectLater(
          () async {
            final request = await client.getUrl(
              Uri.parse('https://other.example:$securePort/x'),
            );
            final response = await request.close();
            await response.transform(utf8.decoder).join();
          }(),
          throwsA(anything),
        );
      } finally {
        client.close(force: true);
      }
    });
  });

  group('全局覆盖按 DoH 兜底开关分流', () {
    tearDown(() {
      NetResilienceSettings.instance.debugSet(dohFallback: true);
    });

    test('开关开：默认档案下兜底生效（分流决策）', () {
      NetResilienceSettings.instance.debugSet(dohFallback: true);
      final profile = NetworkConfigService.instance.globalProfile;
      expect(profile.needsCustomConnection, isFalse);
      expect(NexHubHttpOverrides.dohFallbackActiveFor(profile), isTrue);
      // 覆盖能正常造出客户端（兜底客户端的工厂行为由上面
      // socket 组实测覆盖）。
      final client = NexHubHttpOverrides().createHttpClient(null);
      client.close(force: true);
    });

    test('开关关：默认档案下兜底不生效、回到裸客户端路', () {
      NetResilienceSettings.instance.debugSet(dohFallback: false);
      final profile = NetworkConfigService.instance.globalProfile;
      expect(NexHubHttpOverrides.dohFallbackActiveFor(profile), isFalse);
      final client = NexHubHttpOverrides().createHttpClient(null);
      client.close(force: true);
    });
  });
}
