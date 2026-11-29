// 片库详情页对齐批预览（2026-11-28）：同一份站方原始详情，
// 补前（旧 py 桥口径：演员折进简介、无剧照/信息行/结构化
// 演员）与补后（新桥映射 + 详情页回落）各渲一张对照图。
// 一测一张：调过 toImage 的测试收尾会挂起，PNG 已落地即
// 可，单跑、超时杀掉只取 PNG（与 detail_cast_row 预览同规矩）。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moyi/actress/code_meta_section.dart';
import 'package:moyi/detail_screen.dart';
import 'package:moyi/local_store.dart';
import 'package:moyi/models.dart';
import 'package:moyi/py_contract.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

const _previewDir =
    '/home/hatch/workspace/moyi_film_detail_align_20261127/preview';

const _drama = Drama(
  id: 'pyjav:ABW-999',
  source: 'pyjav',
  sourceId: 'ABW-999',
  title: 'ABW-999 测试片',
  episodes: 1,
);

/// 补前：旧桥口径手工组装（简介折叠演员行、onlineDate 只到
/// 年、无剧照、无 extraInfo、无 castNames、标签为空）。
class _BeforeRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    return DramaDetail(
      const Drama(
        id: 'pyjav:ABW-999',
        source: 'pyjav',
        sourceId: 'ABW-999',
        title: 'ABW-999 测试片',
        description: '这是简介原文\n演员：演员甲 / 演员乙',
        cover: 'https://img.test/cover.jpg',
        episodes: 1,
        onlineDate: '2026',
      ),
      [
        Episode({'id': 'https://p.test/main.mp4', 'title': '正片'}, 1),
      ],
    );
  }
}

/// 补后：同一份站方原始详情走新 py 桥翻译。
class _AfterRepository extends FixtureRepository {
  @override
  Future<DramaDetail> detail(Drama drama) async {
    return PyContract.detailFromResult('pyjav', drama, {
      'list': [
        {
          'vod_id': 'ABW-999',
          'vod_name': 'ABW-999 测试片',
          'vod_pic': 'https://img.test/cover.jpg',
          'vod_actor': '演员甲 / 演员乙',
          'vod_director': '导演丙',
          'vod_area': '日本',
          'vod_pubdate': '2026-01-02',
          'vod_content': '这是简介原文',
          'type_name': '有码',
          'vod_play_from': '在线播放',
          'vod_play_url': '正片\$https://p.test/main.mp4',
          'stills': [
            'https://img.test/s1.jpg',
            'https://img.test/s2.jpg',
            'https://img.test/s3.jpg',
          ],
        },
      ],
    });
  }
}

Future<DbCodeCast> _noDbCast(String code) async => emptyDbCodeCast;

ThemeData _theme() {
  final base = ThemeData.dark();
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'PreviewCJK'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'PreviewCJK'),
  );
}

Future<void> _shoot(
  WidgetTester tester,
  FixtureRepository repository,
  String fileName,
) async {
  final key = GlobalKey();
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(390, 1280);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final store = LocalStore(await SharedPreferences.getInstance());
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        theme: _theme(),
        home: DetailScreen(
          drama: _drama,
          repository: repository,
          store: store,
          dbCastLoader: _noDbCast,
        ),
      ),
    ),
  );
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(seconds: 2));
  });
  for (var i = 0; i < 30; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (find.text('ABW-999 测试片').evaluate().isNotEmpty) break;
  }
  await tester.pump(const Duration(milliseconds: 300));
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 2.0);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  final bytes = data!.buffer.asUint8List(
    data.offsetInBytes,
    data.lengthInBytes,
  );
  Directory(_previewDir).createSync(recursive: true);
  File('$_previewDir/$fileName').writeAsBytesSync(bytes);
}

void main() {
  setUpAll(() async {
    try {
      final bytes = File(
        '/home/hatch/workspace/boxplayer/src/assets/fonts/NotoSansCJKsc-Regular.otf',
      ).readAsBytesSync();
      final loader = FontLoader('PreviewCJK')
        ..addFont(Future.value(ByteData.view(bytes.buffer)));
      await loader.load();
    } catch (_) {}
  });

  testWidgets('预览：补前（旧桥口径）', (tester) async {
    await _shoot(tester, _BeforeRepository(), 'jav_before.png');
  });

  testWidgets('预览：补后（新桥映射）', (tester) async {
    await _shoot(tester, _AfterRepository(), 'jav_after.png');
  });
}
