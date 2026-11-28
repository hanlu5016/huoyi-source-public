import 'package:flutter/services.dart' show rootBundle;

import 'content_legado.dart';
import 'content_py.dart';
import 'content_registry.dart';
import 'station_library.dart';

/// 内置站点打底数据（2026-11-28 用户令：取消站点激活）。
///
/// 名单站（阅读 legado 书源 101 + 听读 py 蜘蛛 11）的代码本来
/// 就随包带着：assets/legado_sources 与 assets/audio_spiders
/// 里的文件与「魔蚁站点.sql」里的行同源同字节（生成器就是
/// 读这批资产出的库）。取消激活后不再要求用户先导入站点库
/// 文件——StationLibrary 在没有用户导入库时调本提供者，把
/// 包内资产按站点库条目的形状读进内存，下游（legado 取
/// JSON、听读 py 落盘、内容区名单行）走的还是 StationLibrary
/// 出口，一行不用改。字段口径与生成器 gen_station_sql.py
/// 逐项对齐：legado 的 section 取登记表里的分区名、extra 为
/// 空；听读 py 的 section 固定 audio、extra 只带登记表里
/// 非空的 fixedCategoryId/fixedCategoryName/filterKey。
Future<List<StationLibraryItem>> loadBuiltinStationItems() async {
  final items = <StationLibraryItem>[];
  for (final source in ContentRegistry.novelJsonBuiltins) {
    if (source is! JsonContentSource || !source.stationGated) continue;
    final content = await rootBundle.loadString(source.assetPath);
    items.add(
      StationLibraryItem(
        siteId: source.id,
        kind: 'legado_json',
        section: source.section.name,
        name: source.name,
        assetPath: source.assetPath,
        sourceType: source.sourceType,
        extra: const {},
        content: content,
      ),
    );
  }
  for (final source in ContentRegistry.allSources) {
    if (source is! PyContentSource || !source.stationGated) continue;
    final content = await rootBundle.loadString(source.assetPath);
    items.add(
      StationLibraryItem(
        siteId: source.id,
        kind: 'audio_py',
        section: 'audio',
        name: source.name,
        assetPath: source.assetPath,
        sourceType: null,
        extra: {
          if (source.fixedCategoryId.isNotEmpty)
            'fixedCategoryId': source.fixedCategoryId,
          if (source.fixedCategoryName.isNotEmpty)
            'fixedCategoryName': source.fixedCategoryName,
          if (source.filterKey.isNotEmpty) 'filterKey': source.filterKey,
        },
        content: content,
      ),
    );
  }
  return items;
}

/// 启动时注册包内打底（main 里调一次）：注册只是记下提供者，
/// 真正读资产发生在 StationLibrary 首次加载且盘上无导入库时。
void registerBuiltinStationLibrary() {
  StationLibrary.registerBuiltinProvider(loadBuiltinStationItems);
}
