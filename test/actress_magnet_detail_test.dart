// 详情页磁力三腿接通（2026-11-29）：
// - 磁力作品（CWPBD-07 形态：番号栏位是磁力哈希、封面空、
//   站方 0 集）打开详情，本地磁力被捞出成「磁力」线路行，
//   选集区出指引而非「暂时没有可播放的集数」死胡同；
// - 点磁力行：引擎未装、115 未登录 → 中文引导登入，不默
//   默失败。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moyi/cloud_drive/cloud_115_offline.dart';
import 'package:moyi/cloud_drive/cloud_drive_types.dart';
import 'package:moyi/cloud_drive/cloud_providers.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';

import 'fixtures.dart';

class _EmptyDetailRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async => DramaDetail(drama, const []);
}

class _LoggedOutGateway implements Pan115Gateway {
  @override
  Future<bool> isLoggedIn() async => false;

  @override
  Future<CloudDriveFile?> findFileByCode(String code) async => null;

  @override
  Future<CloudDirectLink?> directLink(CloudDriveFile file) async => null;

  @override
  Future<List<Pan115OfflineTask>> listOfflineTasks() async => const [];

  @override
  Future<bool> submitOffline(String url) async => false;

  @override
  Future<Set<String>> submittedHashes() async => const {};

  @override
  Future<void> recordSubmitted(String hash) async {}
}

const _magnetDrama = Drama(
  id: 'whoslocal:magnet-1663f760dd9aabbccddeeff0011223344556677',
  source: 'whos',
  sourceId: 'whoslocal:magnet-1663f760dd9aabbccddeeff0011223344556677',
  title: '[无码字幕]CWPBD-07 猫步毒药 水森翠',
  tags: ['magnet-1663f760dd9aabbccddeeff0011223344556677'],
);

const _magnetUrl =
    'magnet:?xt=urn:btih:1663f760dd9aabbccddeeff0011223344556677';

Future<List<String>> _fakeLocalMagnets(String code) async =>
    code == 'CWPBD-07' ? const [_magnetUrl] : const [];

Future<void> _pumpDetail(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final store = LocalStore(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    MaterialApp(
      home: DetailScreen(
        drama: _magnetDrama,
        repository: _EmptyDetailRepository(),
        store: store,
        pan115Gateway: _LoggedOutGateway(),
        localMagnetLoader: _fakeLocalMagnets,
      ),
    ),
  );
  // 等磁力线路行出现（本地磁力装载是后台补充链）。
  for (var i = 0; i < 30; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 100));
    if (find
        .byKey(const ValueKey('actress-local-magnet-section'))
        .evaluate()
        .isNotEmpty) {
      break;
    }
  }
  await tester.pump(const Duration(milliseconds: 200));
}

/// 磁力区在懒加载滚动区中部，没进视口不会构建：滚到它
/// （页面里另有嵌套滚动区，须显式指定主滚动区）。
Future<void> _scrollToMagnetSection(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('actress-local-magnet-section')),
    240,
    maxScrolls: 40,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('磁力作品进详情：磁力线路行出现、无零集数死胡同', (tester) async {
    await _pumpDetail(tester);
    // 选集状态区：出磁力指引，不出死胡同面板。
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('magnet-line-hint')),
      240,
      maxScrolls: 40,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const ValueKey('magnet-line-hint')), findsOneWidget);
    expect(find.text('暂时没有可播放的集数'), findsNothing);
    expect(find.text('暂无可播线路'), findsNothing);
    await _scrollToMagnetSection(tester);
    expect(
      find.byKey(const ValueKey('actress-local-magnet-section')),
      findsOneWidget,
    );
  });

  testWidgets('点磁力行：115 未登录给中文引导，不默默失败', (tester) async {
    await _pumpDetail(tester);
    await _scrollToMagnetSection(tester);
    final tile = find.byKey(const ValueKey('actress-local-magnet-play'));
    expect(tile, findsOneWidget);
    // 直调 onTap（点按的墨水飞溅 shader 在本机测试环境缺
    // 失、会污染断言；要验的是点播处理路径本身）。
    tester.widget<ListTile>(tile).onTap!();
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      if (find.textContaining('还没登入').evaluate().isNotEmpty) break;
    }
    expect(find.textContaining('还没登入'), findsWidgets);
  });
}
