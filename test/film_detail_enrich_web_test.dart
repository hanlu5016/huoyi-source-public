// 片库详情页 JavDB 补全网页路兜底（2026-11-30）：接口搜
// 索现要登录、内置账号被封后接口路恒失败，补全链落 JavDB
// 网页镜像（免登录）补演员/剧照。夹具是本机实拉的 javdb.pw
// 真页（NNOD-001 搜索页/作品页，2026-11-30 19:5x）与实拉
// 的 JWT 错误信封原形——只验解析/匹配/接线，真网终验待
// 装机。用例口径：带番号 JAV 补上演员与剧照区；补不到页
// 面照常、无假数据；无番号不触发补全。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/actress_online_detail.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

/// 实拉的无令牌搜索信封原形（主/兜底两域名同形）。
const _jwtEnvelope =
'{"success":0,"action":"JWTVerificationError",'
'"message":"請登錄帳號","data":null}';

String _searchHtml() =>
File('test/fixtures/javdb_web_search_nnod001.html').readAsStringSync();

String _movieHtml() =>
File('test/fixtures/javdb_web_movie_nnod001.html').readAsStringSync();

/// 假取数：接口路一律回 JWT 错误信封（账号被封后的真形
/// 状，客户端机会性登录在只注入 GET 时直接失败、整路抛
/// 错）；网页路按网址回实拉夹具（或按 [webThrows] 抛错）。
class _FakeJavdbWeb {
_FakeJavdbWeb({this.webSearchHtml, this.webMovieHtml, this.webThrows = false});

final String? webSearchHtml;
final String? webMovieHtml;
final bool webThrows;
final requested = <String>[];

Future<String> fetch(String url) async {
requested.add(url);
if (url.contains('/api/')) return _jwtEnvelope;
if (webThrows) throw StateError('网页路合成失败');
if (url.contains('/search?q=')) {
final html = webSearchHtml;
if (html == null) throw StateError('网页搜索未预置');
return html;
}
if (url.contains('/v/')) {
final html = webMovieHtml;
if (html == null) throw StateError('网页详情未预置');
return html;
}
throw StateError('未预期的网址：$url');
}

JavdbApiClient get client => JavdbApiClient(fetch: fetch);
}

class _SiteDetailRepository extends FixtureRepository {
@override
Future<DramaDetail> detail(Drama drama) async => DramaDetail(drama, [
Episode({'id': 'e1', 'title': '正片', 'currentEpisode': 1}, 1),
]);
}

void main() {
group('javdbParseMoviePageHtml（实拉 NNOD-001 作品页）', () {
final extra = javdbParseMoviePageHtml(_movieHtml());

test('演员照信息面板行解出：波多野结衣、柏木纯吉', () {
expect(extra.actors.map((a) => a.name), ['波多野结衣', '柏木纯吉']);
});

test('剧照 21 张、全是 samples 大图、不混相关推荐页链接', () {
expect(extra.stills, hasLength(21));
expect(
extra.stills.first,
'https://c0.jdbstatic.com/samples/yx/yxY4Gg_l_0.jpg',
);
expect(
extra.stills.last,
'https://c0.jdbstatic.com/samples/yx/yxY4Gg_l_20.jpg',
);
expect(
extra.stills.every((u) => u.contains('/samples/')),
isTrue,
);
});

test('封面/评分/标签/信息行照页面真值', () {
expect(extra.poster, 'https://c0.jdbstatic.com/covers/yx/yxY4Gg.jpg');
expect(extra.score, '4.35');
expect(extra.scoreCount, 0);
expect(extra.tags, ['女教师', '荡妇', '巨乳', '单体作品', '多P']);
expect(extra.extraInfo, contains(('制作商', 'JET映像')));
expect(extra.extraInfo, contains(('发行商', '别馆')));
});

test('原题去掉打头番号与站名后缀', () {
expect(extra.originTitle, startsWith(''));
expect(extra.originTitle, isNot(startsWith('NNOD')));
expect(extra.originTitle, isNot(contains('JavDB')));
});

test('空页/坏页回空、不编数据', () {
final empty = javdbParseMoviePageHtml('<html><body>无</body></html>');
expect(empty.actors, isEmpty);
expect(empty.stills, isEmpty);
expect(empty.poster, isEmpty);
expect(empty.score, isEmpty);
});
});

group('网页路客户端（假取数+实拉夹具）', () {
test('searchMovieOnWeb：番号等价才认、命中 NNOD-001', () async {
final fake = _FakeJavdbWeb(
webSearchHtml: _searchHtml(),
webMovieHtml: _movieHtml(),
);
final hit = await fake.client.searchMovieOnWeb('NNOD-001');
expect(hit, isNotNull);
expect(hit!.id, 'yxY4Gg');
expect(hit.number, 'NNOD-001');
expect(hit.poster, 'https://c0.jdbstatic.com/covers/yx/yxY4Gg.jpg');
});

test('searchMovieOnWeb：搜索页里没有的番号回 null', () async {
final fake = _FakeJavdbWeb(webSearchHtml: _searchHtml());
expect(await fake.client.searchMovieOnWeb('SSIS-001'), isNull);
});

test('movieExtraOnWeb：与解析器同产出', () async {
final fake = _FakeJavdbWeb(webMovieHtml: _movieHtml());
final extra = await fake.client.movieExtraOnWeb('yxY4Gg');
expect(extra.actors.map((a) => a.name), ['波多野结衣', '柏木纯吉']);
expect(extra.stills, hasLength(21));
});
});

group('剧照补图网页兜底', () {
final logs = <String>[];

setUp(() {
logs.clear();
javdbEnrichLogSink = logs.add;
});

tearDown(() {
javdbEnrichLogSink = null;
});

test('接口路 JWT 断链时落网页路、补上 21 张剧照', () async {
final fake = _FakeJavdbWeb(
webSearchHtml: _searchHtml(),
webMovieHtml: _movieHtml(),
);
final stills = await actressJavdbStillsSupplement(
current: const [],
code: 'NNOD-001',
client: fake.client,
);
expect(stills, hasLength(21));
expect(
stills.first,
'https://c0.jdbstatic.com/samples/yx/yxY4Gg_l_0.jpg',
);
// 接口路的失败必须留痕（不再静默）。
expect(logs.where((l) => l.contains('stills api')), isNotEmpty);
});

test('两路都失败：保持空、两路失败都记日志', () async {
final fake = _FakeJavdbWeb(webThrows: true);
final stills = await actressJavdbStillsSupplement(
current: const [],
code: 'NNOD-001',
client: fake.client,
);
expect(stills, isEmpty);
expect(logs.where((l) => l.contains('stills api')), isNotEmpty);
expect(logs.where((l) => l.contains('stills web')), isNotEmpty);
});

test('网页也没有这部：保持空、不拿别片图冒充', () async {
final fake = _FakeJavdbWeb(
webSearchHtml: _searchHtml(),
webMovieHtml: _movieHtml(),
);
final stills = await actressJavdbStillsSupplement(
current: const [],
code: 'SSIS-001',
client: fake.client,
);
expect(stills, isEmpty);
});
});

group('DetailScreen 片库详情网页补全', () {
Future<void> pumpDetail(
WidgetTester tester, {
required Drama drama,
required JavdbApiClient client,
}) async {
SharedPreferences.setMockInitialValues({});
tester.view.physicalSize = const Size(390, 844);
tester.view.devicePixelRatio = 1;
addTearDown(tester.view.reset);
final store = LocalStore(await SharedPreferences.getInstance());
await tester.pumpWidget(
MaterialApp(
home: DetailScreen(
drama: drama,
repository: _SiteDetailRepository(),
store: store,
javdbStillsClient: client,
),
),
);
}

Future<bool> waitFor(WidgetTester tester, Finder finder) async {
for (var i = 0; i < 30; i++) {
await tester.runAsync(
() => Future<void>.delayed(const Duration(milliseconds: 200)),
);
await tester.pump(const Duration(milliseconds: 100));
if (finder.evaluate().isNotEmpty) return true;
await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
await tester.pump(const Duration(milliseconds: 100));
}
return false;
}

testWidgets('带番号 JAV：演员行与剧照区经网页路补上', (tester) async {
final fake = _FakeJavdbWeb(
webSearchHtml: _searchHtml(),
webMovieHtml: _movieHtml(),
);
// 标题不带演员名：演员名出现只能是补全链补的演员行。
const drama = Drama(
id: 'json:chaoliu:nnod-001',
source: 'chaoliu',
title: 'NNOD-001 美人教师的鬼畜挑逗寸止补习',
cover: 'https://example.test/cover.jpg',
description: '站方简介原文',
episodes: 1,
);
await pumpDetail(tester, drama: drama, client: fake.client);
expect(await waitFor(tester, find.text('波多野结衣')), isTrue);
expect(
await waitFor(
tester,
find.byKey(const ValueKey('detail-stills-section')),
),
isTrue,
);
});

testWidgets('网页也查不到：页面照常、无演员行无剧照区、无假数据', (
tester,
) async {
final fake = _FakeJavdbWeb(
webSearchHtml: _searchHtml(),
webMovieHtml: _movieHtml(),
);
const drama = Drama(
id: 'json:chaoliu:abf-999',
source: 'chaoliu',
title: 'ABF-999 查不到的样本影片',
cover: 'https://example.test/cover.jpg',
description: '站方简介原文',
episodes: 1,
);
await pumpDetail(tester, drama: drama, client: fake.client);
// 等补全链跑完（网页搜索确实发过且回来了）。
expect(
await waitFor(tester, find.textContaining('ABF-999')),
isTrue,
);
for (var i = 0; i < 10; i++) {
await tester.runAsync(
() => Future<void>.delayed(const Duration(milliseconds: 200)),
);
await tester.pump(const Duration(milliseconds: 100));
}
expect(
fake.requested.where((u) => u.contains('/search?q=')),
isNotEmpty,
);
expect(find.text('波多野结衣'), findsNothing);
expect(
find.byKey(const ValueKey('detail-stills-section')),
findsNothing,
);
});

testWidgets('无番号：不触发 JavDB 补全、客户端零请求', (tester) async {
final fake = _FakeJavdbWeb(
webSearchHtml: _searchHtml(),
webMovieHtml: _movieHtml(),
);
const drama = Drama(
id: 'json:chaoliu:plain-1',
source: 'chaoliu',
title: '普通电影没有番号',
cover: 'https://example.test/cover.jpg',
description: '站方简介原文',
episodes: 1,
);
await pumpDetail(tester, drama: drama, client: fake.client);
expect(
await waitFor(tester, find.textContaining('普通电影没有番号')),
isTrue,
);
for (var i = 0; i < 10; i++) {
await tester.runAsync(
() => Future<void>.delayed(const Duration(milliseconds: 200)),
);
await tester.pump(const Duration(milliseconds: 100));
}
expect(fake.requested, isEmpty);
});
});
}
