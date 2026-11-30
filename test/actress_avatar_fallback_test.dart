// 女优头像多地址兜底测试（2026-11-29 用户令）。
//
// 钉住的口径：
// - jdbstatic 加密图必须走字节+解密通道才出得来（男优 258
//   人头像 100% 在这家、旧 Image.network 全灭是实测账）；
// - 瞬时失败（超时等）同地址重试一次、不记黑名单（真机证
//   据：同一女优同地址一会儿出一会儿空，好地址不许冤杀）；
// - 硬失败（404）不重试、记黑名单，时限内新组件也不重撞；
// - 成功地址按名落盘缓存，名单卡/女优页/轮播共用一份——
//   一处成功，别处（ActressAvatar 与 ActressAvatarImage
//   两个入口）直接命中，不再各撞一次运气；
// - jdbstatic 地址配出潮流同人镜像候选（站方自有回落口
//   径），非图字节（镜像站的 HTML 回落页）被魔数校验拦下。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_avatar.dart';
import 'package:moyi/actress/actress_json_fallback.dart'
    show normalizeActressJsonName;
import 'package:moyi/actress/actress_widgets.dart';
import 'package:moyi/core_bridge.dart' show AppFailure;

/// 1x1 透明 PNG（真图字节，组件能真解码）。
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk'
  '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

/// JavDB 加密形态：首字节为密钥，其余逐字节异或（与
/// javdbDecryptImageBytes 互逆）。
Uint8List _xorWrap(Uint8List plain, int key) {
  final out = Uint8List(plain.length + 1);
  out[0] = key;
  for (var i = 0; i < plain.length; i++) {
    out[i + 1] = plain[i] ^ key;
  }
  return out;
}

class _MemBacking {
  String? value;
}

ActressAvatarStore _store(_MemBacking backing, {DateTime Function()? clock}) {
  return ActressAvatarStore(
    read: () async => backing.value,
    write: (v) async => backing.value = v,
    clock: clock,
  );
}

/// 假取数：按地址排队出结果（字节=成功、Exception=失败），
/// 队列只剩一个时重复用它；计数供断言。
class _FakeFetch {
  final outcomes = <String, List<Object>>{};
  final counts = <String, int>{};

  Future<Uint8List> call(String url) async {
    counts[url] = (counts[url] ?? 0) + 1;
    final queue = outcomes[url];
    if (queue == null || queue.isEmpty) {
      throw StateError('no outcome for $url');
    }
    final next = queue.length == 1 ? queue.first : queue.removeAt(0);
    if (next is Exception) throw next;
    return next as Uint8List;
  }
}

ActressAvatarResolver _resolver(
  _MemBacking backing, {
  Map<String, String> javdb = const {},
  Map<String, String> chaoliu = const {},
  DateTime Function()? clock,
}) {
  return ActressAvatarResolver(
    store: _store(backing, clock: clock),
    javdbMapFetch: () async => javdb,
    chaoliuMapFetch: () async => chaoliu,
  );
}

const _phKey = ValueKey('avatar-ph');

Widget _host(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(width: 60, height: 60, child: child),
      ),
    ),
  );
}

ActressAvatarImage _img({
  required String name,
  required List<String> candidates,
  required ActressAvatarResolver resolver,
  required _FakeFetch fetch,
  bool lookup = true,
}) {
  return ActressAvatarImage(
    name: name,
    candidates: candidates,
    placeholder: const SizedBox(key: _phKey, width: 10, height: 10),
    resolver: resolver,
    fetchBytes: fetch.call,
    lookup: lookup,
  );
}

/// 推够时间让重试延时（600ms）与异步链走完。
Future<void> _settle(WidgetTester tester, {int rounds = 10}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.pump(const Duration(milliseconds: 700));
  }
}

void main() {
  group('decodeAvatarBytes', () {
    test('普通 PNG 透传', () {
      expect(decodeAvatarBytes(_png), _png);
    });

    test('JavDB 加密字节解出原图', () {
      expect(decodeAvatarBytes(_xorWrap(_png, 0x5A)), _png);
    });

    test('HTML 页与空字节不是图', () {
      expect(
        decodeAvatarBytes(Uint8List.fromList(utf8.encode('<html>404</html>'))),
        isNull,
      );
      expect(decodeAvatarBytes(Uint8List(0)), isNull);
    });
  });

  group('chaoliuMirrorAvatarUrl', () {
    test('jdbstatic 头像配出潮流镜像（不同图床）', () {
      expect(
        chaoliuMirrorAvatarUrl('https://c0.jdbstatic.com/avatars/k4/k4OAm.jpg'),
        'https://chaoliu-av-tk8m.web.zaka.live/jp/av/k4OAm.jpg',
      );
      expect(
        chaoliuMirrorAvatarUrl(
          'https://c0.jdbstatic.com/avatars/kz/kZrY.jpeg',
        ),
        'https://chaoliu-av-tk8m.web.zaka.live/jp/av/kZrY.jpg',
      );
    });

    test('非 jdbstatic 与无名占位图不配镜像', () {
      expect(
        chaoliuMirrorAvatarUrl(
          'https://v.hersav.me/actress/avatar/07601a787d517edfe7e9b2432ff77ac0_hd.jpg',
        ),
        isNull,
      );
      expect(
        chaoliuMirrorAvatarUrl(
          'https://c0.jdbstatic.com/images/actor_unknow.jpg',
        ),
        isNull,
      );
      expect(
        chaoliuMirrorAvatarUrl(
          'https://tp.spfcas.com/rhe951l4q/avatars/kz/kzx6.jpg',
        ),
        isNull,
      );
    });
  });

  group('ActressAvatarStore', () {
    test('成功账落盘：新实例读得回', () async {
      final backing = _MemBacking();
      await _store(backing).recordGood('花子', 'https://img.example/a.jpg');
      expect(backing.value, isNotNull);
      final reread = _store(backing);
      expect(await reread.goodUrlFor('花子'), 'https://img.example/a.jpg');
    });

    test('黑名单带时限：过期自动放行', () async {
      final backing = _MemBacking();
      var now = DateTime(2026, 11, 29, 12);
      final store = _store(backing, clock: () => now);
      await store.recordBad('https://img.example/dead.jpg');
      expect(await store.badUrls(), {'https://img.example/dead.jpg'});
      now = now.add(const Duration(hours: 7));
      expect(await store.badUrls(), isEmpty);
    });

    test('成功后摘黑名单（地址活过来了）', () async {
      final backing = _MemBacking();
      final store = _store(backing);
      await store.recordBad('https://img.example/a.jpg');
      await store.recordGood('花子', 'https://img.example/a.jpg');
      expect(await store.badUrls(), isEmpty);
    });
  });

  group('ActressAvatarResolver 候选组装', () {
    test('成功缓存排第一、jdbstatic 紧跟镜像、裸域名被滤', () async {
      final backing = _MemBacking();
      final resolver = _resolver(backing);
      await resolver.store.recordGood(
        normalizeActressJsonName('测试花子'),
        'https://img.example/good.jpg',
      );
      final out = await resolver.primaryCandidates(
        name: '测试花子',
        urls: [
          'https://c0.jdbstatic.com/avatars/k4/k4OAm.jpg',
          'https://v.hersav.me/',
        ],
      );
      expect(out, [
        'https://img.example/good.jpg',
        'https://c0.jdbstatic.com/avatars/k4/k4OAm.jpg',
        'https://chaoliu-av-tk8m.web.zaka.live/jp/av/k4OAm.jpg',
      ]);
    });

    test('黑名单内的成功缓存被跳过', () async {
      final backing = _MemBacking();
      final resolver = _resolver(backing);
      final key = normalizeActressJsonName('花子');
      await resolver.store.recordGood(key, 'https://img.example/good.jpg');
      await resolver.store.recordBad('https://img.example/good.jpg');
      final out = await resolver.primaryCandidates(
        name: '花子',
        urls: ['https://img.example/good.jpg'],
      );
      expect(out, isEmpty);
    });

    test('按名追加：JavDB 命中带镜像、潮流接后、exclude 生效', () async {
      final backing = _MemBacking();
      final key = normalizeActressJsonName('花子');
      final resolver = _resolver(
        backing,
        javdb: {key: 'https://c0.jdbstatic.com/avatars/eg/egPR.jpg'},
        chaoliu: {key: 'https://img.example/chaoliu.jpg'},
      );
      final out = await resolver.lookupCandidates('花子');
      expect(out, [
        'https://c0.jdbstatic.com/avatars/eg/egPR.jpg',
        'https://chaoliu-av-tk8m.web.zaka.live/jp/av/egPR.jpg',
        'https://img.example/chaoliu.jpg',
      ]);
      final excluded = await resolver.lookupCandidates(
        '花子',
        exclude: {'https://c0.jdbstatic.com/avatars/eg/egPR.jpg'},
      );
      expect(excluded.first, 'https://img.example/chaoliu.jpg');
    });
  });

  group('ActressAvatarImage 加载链', () {
    testWidgets('瞬时失败同地址重试一次后成功，不换候选', (tester) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url1 = 'https://img.example/flaky-a.jpg';
      const url2 = 'https://img.example/flaky-b.jpg';
      fetch.outcomes[url1] = [TimeoutException('slow'), _png];
      fetch.outcomes[url2] = [_png];
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子甲',
            candidates: [url1, url2],
            resolver: _resolver(backing),
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(fetch.counts[url1], 2);
      expect(fetch.counts[url2] ?? 0, 0);
      // 瞬时失败不记黑名单。
      expect(await _store(backing).badUrls(), isEmpty);
    });

    testWidgets('硬失败 404 不重试、记黑名单、换下一候选', (tester) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url1 = 'https://img.example/dead-a.jpg';
      const url2 = 'https://img.example/dead-b.jpg';
      fetch.outcomes[url1] = [AppFailure('内容源返回 404')];
      fetch.outcomes[url2] = [_png];
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子乙',
            candidates: [url1, url2],
            resolver: _resolver(backing),
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(fetch.counts[url1], 1);
      expect(await _store(backing).badUrls(), {url1});
    });

    testWidgets('瞬时失败两次只换候选、不记黑名单（不冤杀好地址）', (
      tester,
    ) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url1 = 'https://img.example/slow-a.jpg';
      const url2 = 'https://img.example/slow-b.jpg';
      fetch.outcomes[url1] = [TimeoutException('t1'), TimeoutException('t2')];
      fetch.outcomes[url2] = [_png];
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子丙',
            candidates: [url1, url2],
            resolver: _resolver(backing),
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(fetch.counts[url1], 2);
      expect(await _store(backing).badUrls(), isEmpty);
    });

    testWidgets('全候选失败出占位', (tester) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url1 = 'https://img.example/none-a.jpg';
      fetch.outcomes[url1] = [AppFailure('内容源返回 404')];
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子丁',
            candidates: [url1],
            resolver: _resolver(backing),
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsNothing);
      expect(find.byKey(_phKey), findsOneWidget);
    });

    testWidgets('jdbstatic 加密字节经解密通道出图（男优头像全灭的修法）', (
      tester,
    ) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url = 'https://c0.jdbstatic.com/avatars/eg/egPR.jpg';
      fetch.outcomes[url] = [_xorWrap(_png, 0x5A)];
      await tester.pumpWidget(
        _host(
          _img(
            name: '向理来',
            candidates: [url],
            resolver: _resolver(backing),
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(
        await _store(backing).goodUrlFor(normalizeActressJsonName('向理来')),
        url,
      );
    });

    testWidgets('成功缓存共用：第二个组件直用成功地址、不撞坏候选', (
      tester,
    ) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const good = 'https://img.example/shared-good.jpg';
      const bad = 'https://img.example/shared-bad.jpg';
      fetch.outcomes[good] = [_png];
      fetch.outcomes[bad] = [AppFailure('内容源返回 404')];
      final resolver = _resolver(backing);
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子戊',
            candidates: [good],
            resolver: resolver,
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);

      // 第二个组件（模拟另一处调用点）：候选只给坏地址，
      // 但成功账里有这名女优的好地址且排第一——直接出图，
      // 坏地址一次都不撞。
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子戊',
            candidates: [bad],
            resolver: resolver,
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(fetch.counts[bad] ?? 0, 0);
    });

    testWidgets('黑名单时限内新组件不重撞死地址', (tester) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url = 'https://img.example/blocked-a.jpg';
      fetch.outcomes[url] = [AppFailure('内容源返回 404')];
      final resolver = _resolver(backing);
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子己',
            candidates: [url],
            resolver: resolver,
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(fetch.counts[url], 1);
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子己',
            candidates: [url],
            resolver: resolver,
            fetch: fetch,
            lookup: false,
          ),
        ),
      );
      await _settle(tester);
      expect(fetch.counts[url], 1);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('库里没地址时按名追加 JavDB 候选出图', (tester) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url = 'https://img.example/lookup-a.jpg';
      fetch.outcomes[url] = [_png];
      final key = normalizeActressJsonName('花子庚');
      final resolver = _resolver(backing, javdb: {key: url});
      await tester.pumpWidget(
        _host(
          _img(
            name: '花子庚',
            candidates: const [],
            resolver: resolver,
            fetch: fetch,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
      expect(fetch.counts[url], 1);
    });
  });

  group('ActressAvatar 共用入口', () {
    testWidgets('名单/排行/详情共用的 ActressAvatar 同走解密通道', (
      tester,
    ) async {
      final backing = _MemBacking();
      final fetch = _FakeFetch();
      const url = 'https://c0.jdbstatic.com/avatars/wq/wqD1e.jpg';
      fetch.outcomes[url] = [_xorWrap(_png, 0x33)];
      await tester.pumpWidget(
        _host(
          ActressAvatar(
            avatarUrl: url,
            name: '東雲怜弥',
            resolver: _resolver(backing),
            fetchBytes: fetch.call,
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(Image), findsOneWidget);
    });
  });
}
