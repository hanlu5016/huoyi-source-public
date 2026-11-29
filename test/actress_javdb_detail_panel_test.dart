// 批次五（2026-11-28）：详情页底部 JavDB 三页签面板
// （JavdbDetailPanel）单测。照 AvPlay 详情页底部面板形态：
// 页签固定序 评论 → 相关清单 → 在线播放；评论带看过片数/
// 日期/点赞、评论里的磁力原文照显；没数据的页签不出现；
// 在线播放体常驻（切页签不卸载、自动搜索不中断）。数据全
// 是夹具（记录里的实证字段形态），真接口未验（本机出口断）。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/javdb_api.dart';
import 'package:moyi/actress/javdb_detail_panel.dart';

Widget _panel({
  List<JavdbReview> reviews = const [],
  List<JavdbRelatedList> lists = const [],
  String sort = 'hotly',
  ValueChanged<String>? onSort,
  Widget onlineLines = const SizedBox(
    key: ValueKey('stub-online-lines'),
    height: 40,
  ),
}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: JavdbDetailPanel(
          reviews: reviews,
          relatedLists: lists,
          onlineLines: onlineLines,
          reviewsSort: sort,
          onReviewsSortChanged: onSort ?? (_) {},
          stillImage: (url) => const SizedBox(width: 36, height: 36),
        ),
      ),
    ),
  );
}

const _review = JavdbReview(
  username: 'snoopy419',
  content: 'magnet:?xt=urn:btih:ABCDEF0123456789ABCDEF0123456789ABCDEF01 不错',
  createdAt: '2025-03-29 21:27:50',
  likes: 6,
  watchedCount: 143,
);

const _list = JavdbRelatedList(id: 'L1', name: '三上悠亜', moviesCount: 42);

void main() {
  testWidgets('三页签齐全时顺序是 评论/相关清单/在线播放、默认停评论', (tester) async {
    await tester.pumpWidget(_panel(reviews: const [_review], lists: const [_list]));
    final commentsTab = find.byKey(const ValueKey('javdb-panel-tab-comments'));
    final listsTab = find.byKey(const ValueKey('javdb-panel-tab-lists'));
    final playbackTab = find.byKey(
      const ValueKey('javdb-panel-tab-playback'),
    );
    expect(commentsTab, findsOneWidget);
    expect(listsTab, findsOneWidget);
    expect(playbackTab, findsOneWidget);
    // 固定序：评论在清单左、清单在在线播放左。
    expect(
      tester.getTopLeft(commentsTab).dx,
      lessThan(tester.getTopLeft(listsTab).dx),
    );
    expect(
      tester.getTopLeft(listsTab).dx,
      lessThan(tester.getTopLeft(playbackTab).dx),
    );
    // 默认评论页签：评论内容可见（含看过片数与磁力原文）。
    expect(find.text('snoopy419'), findsOneWidget);
    expect(find.text('看过143部影片'), findsOneWidget);
    expect(find.textContaining('magnet:?xt=urn:btih:'), findsOneWidget);
    expect(find.text('2025-03-29'), findsOneWidget);
    // 在线播放体常驻树内（IndexedStack），切页签前就已挂载。
    expect(
      find.byKey(const ValueKey('stub-online-lines'), skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('点相关清单页签列清单名、点在线播放页签体可见', (tester) async {
    await tester.pumpWidget(_panel(reviews: const [_review], lists: const [_list]));
    await tester.tap(find.byKey(const ValueKey('javdb-panel-tab-lists')));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('javdb-related-lists-section')),
      findsOneWidget,
    );
    expect(find.text('三上悠亜'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('javdb-panel-tab-playback')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stub-online-lines')), findsOneWidget);
  });

  testWidgets('评论与清单都没数据时只剩在线播放一个页签', (tester) async {
    await tester.pumpWidget(_panel());
    expect(find.byKey(const ValueKey('javdb-panel-tab-comments')), findsNothing);
    expect(find.byKey(const ValueKey('javdb-panel-tab-lists')), findsNothing);
    expect(
      find.byKey(const ValueKey('javdb-panel-tab-playback')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('stub-online-lines')), findsOneWidget);
  });

  testWidgets('只有清单没评论时默认停清单页签', (tester) async {
    await tester.pumpWidget(_panel(lists: const [_list]));
    expect(find.byKey(const ValueKey('javdb-panel-tab-comments')), findsNothing);
    expect(
      find.byKey(const ValueKey('javdb-related-lists-section')),
      findsOneWidget,
    );
    expect(find.text('三上悠亜'), findsOneWidget);
  });

  testWidgets('排序切换回调带新序（热门→最新→热门）', (tester) async {
    final seen = <String>[];
    await tester.pumpWidget(
      _panel(reviews: const [_review], onSort: seen.add),
    );
    expect(find.text('热门'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('javdb-reviews-sort')));
    await tester.pump();
    expect(seen, ['recently']);
  });

  testWidgets('当前序是最新时排序标签显示最新、点按回热门', (tester) async {
    final seen = <String>[];
    await tester.pumpWidget(
      _panel(reviews: const [_review], sort: 'recently', onSort: seen.add),
    );
    expect(find.text('最新'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('javdb-reviews-sort')));
    await tester.pump();
    expect(seen, ['hotly']);
  });

  testWidgets('看过片数为 0 时不显示那段、点赞为 0 时不显示点赞', (tester) async {
    const plain = JavdbReview(
      username: '路人',
      content: '普通评论',
      createdAt: '2025-01-01',
    );
    await tester.pumpWidget(_panel(reviews: const [plain]));
    expect(find.text('路人'), findsOneWidget);
    expect(find.textContaining('看过'), findsNothing);
    expect(find.byIcon(Icons.thumb_up_outlined), findsNothing);
  });
}
