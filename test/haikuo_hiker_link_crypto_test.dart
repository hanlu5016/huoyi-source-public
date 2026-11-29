import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/miniapp/haikuo/haikuo_runtime_html.dart';

/// 批次四（2026-11-28 用户真机实报）回归钉：
/// 1. hiker:// 站内链接不许再丢给网页内核：运行时 x5 行/iframe
///    回落的 scheme 门、Dart 侧主框与 x5 行导航拦截、转交入口
///    __haikuoOpenLink 落点钉串。JS 行为级断言（hiker 行画成
///    可点行、http 行不变）见工作目录 batch4_verify.cjs。
/// 2. 加密 API 补齐：rsaEncrypt/rsaDecrypt/aesEncode/aesDecode
///    落点钉串；加解密行为级断言（固定向量/往返/分段）见
///    batch4_verify.cjs（Node 抽真实函数跑，19 条全过）。
void main() {
  final html = haikuoRuntimeHtml;
  final runner = File(
    'lib/miniapp/haikuo/haikuo_runner_page.dart',
  ).readAsStringSync();
  final htmlHostPage = File(
    'lib/html_host/html_host_page.dart',
  ).readAsStringSync();

  group('hiker:// 链接拦截', () {
    test('x5RowHtml 有 scheme 门：非 http(s) 画可点行不建网页行', () {
      final at = html.indexOf('function x5RowHtml(');
      expect(at, greaterThan(0));
      final body = html.substring(at, at + 900);
      expect(body, contains("url.indexOf('about:') !== 0"));
      expect(body, contains('data-index'));
      // 门必须在发原生建行消息之前。
      final gateAt = body.indexOf('about:');
      final nativeAt = html.indexOf("type: 'x5row'", at);
      expect(gateAt, lessThan(nativeAt - at));
    });

    test('x5IframeWrapHtml 同门：非网页地址不画 iframe', () {
      final at = html.indexOf('function x5IframeWrapHtml(');
      expect(at, greaterThan(0));
      final body = html.substring(at, at + 1800);
      expect(body, contains('data-index'));
      expect(body.indexOf('data-index'), lessThan(body.indexOf('<iframe')));
    });

    test('回落换行补绑点击走 openItem', () {
      expect(html, contains('currentItems[idx]'));
      expect(html, contains('if (it) openItem(it, false, idx);'));
    });

    test('运行时有 __haikuoOpenLink 转交入口', () {
      expect(html, contains('window.__haikuoOpenLink = function (url)'));
      expect(
        html,
        contains("openItem({ url: String(url || ''), title: '' }, false)"),
      );
    });

    test('Dart x5 行导航拦截 hiker:// 并转交', () {
      expect(runner, contains("request.url.toLowerCase().startsWith('hiker://')"));
      expect(runner, contains('void _routeHikerLink(String url)'));
      expect(runner, contains('window.__haikuoOpenLink && window.__haikuoOpenLink('));
    });

    test('Dart 主框导航拦截 hiker:// 且主框只许本地源', () {
      expect(runner, contains("!url.startsWith('http://127.0.0.1')"));
    });

    test('html_host 浏览器页拦非 http(s) scheme', () {
      expect(htmlHostPage, contains("scheme != 'http'"));
      expect(htmlHostPage, contains('站内链接请回小程序页打开'));
    });
  });

  group('加密 API 补齐', () {
    test('四个全局函数都已定义', () {
      expect(html, contains('function rsaEncrypt(data, key, options)'));
      expect(html, contains('function rsaDecrypt(data, key, options)'));
      expect(html, contains('function aesEncode(key, input)'));
      expect(html, contains('function aesDecode(key, input)'));
    });

    test('RSA 口径：默认 PKCS1Padding、type/long/block 选项都在', () {
      expect(html, contains("'RSA/ECB/PKCS1Padding'"));
      expect(html, contains('function rsaParseKey(keyText)'));
      expect(html, contains('function rsaModPow(base, exp, mod)'));
    });

    test('AES 口径：ECB + Pkcs7、密钥长度门', () {
      final at = html.indexOf('function aesEncode(key, input)');
      final body = html.substring(at - 1600, at + 400);
      expect(body, contains('CryptoJS.mode.ECB'));
      expect(body, contains('16/24/32'));
    });
  });
}
