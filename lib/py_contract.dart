import 'dart:convert';

import 'models.dart';
import 'track_selection.dart';

class PyContract {
  PyContract._();

  static String _text(Object? value) => value?.toString() ?? '';

  static int _int(Object? value) =>
      value is num ? value.toInt() : int.tryParse('${value ?? ''}') ?? 0;

  static bool _parseFlag(Object? value) => value == true || _int(value) == 1;

  static Drama itemToDrama(String source, Map<String, dynamic> item) {
    final vodId = _text(item['vod_id']);
    final tag = _text(item['vod_tag']);
    final folder = tag == 'folder' || tag == 'folder卡';
    final action = tag == 'action';
    return Drama(
      id: '$source:$vodId',
      source: source,
      sourceId: vodId,
      title: _text(item['vod_name']).isEmpty ? '未命名' : _text(item['vod_name']),
      description: _text(item['vod_remarks']),
      cover: _text(item['vod_pic']),
      kind: folder ? 'folder' : action ? 'action' : 'video',
      folderId: folder ? vodId : '',
    );
  }

  static List<Drama> itemsToDramas(String source, Object? raw) => [
    for (final row in raw as List? ?? const [])
      if (row is Map) itemToDrama(source, Map<String, dynamic>.from(row)),
  ];

  static List<CatalogCategory> categoriesFromHome(Map<String, dynamic> home) {
    return [
          CatalogCategory.all,
          for (final row in home['class'] as List? ?? const [])
            if (row is Map)
              CatalogCategory(
                _text(Map<String, dynamic>.from(row)['type_id']),
                _text(Map<String, dynamic>.from(row)['type_name']).isEmpty
                    ? _text(Map<String, dynamic>.from(row)['type_id'])
                    : _text(Map<String, dynamic>.from(row)['type_name']),
              ),
        ]
        .where((category) => category.id.isNotEmpty || category.name == '全部')
        .toList();
  }

  static Map<String, dynamic> filtersFromHome(Map<String, dynamic> home) {
    final raw = home['filters'];
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return const {};
  }

  static List<CatalogFilterGroup> filterGroupsForCategory(
    Map<String, dynamic> filters,
    String category,
  ) {
    final rows = <Object?>[];
    final direct = filters[category];
    if (direct is List) rows.addAll(direct);
    if (rows.isEmpty) {
      for (final key in const ['all', '']) {
        final fallback = filters[key];
        if (fallback is List) rows.addAll(fallback);
      }
    }
    final groups = <CatalogFilterGroup>[];
    for (final row in rows) {
      if (row is! Map) continue;
      final group = Map<String, dynamic>.from(row);
      final key = _text(group['key']);
      if (key.isEmpty) continue;
      final options = <CatalogFilterOption>[];
      for (final option in group['value'] as List? ?? const []) {
        if (option is Map) {
          final parsed = Map<String, dynamic>.from(option);
          options.add(
            CatalogFilterOption(
              _text(parsed['v']),
              _text(parsed['n']).isEmpty
                  ? _text(parsed['v'])
                  : _text(parsed['n']),
            ),
          );
        }
      }
      groups.add(
        CatalogFilterGroup(
          key,
          _text(group['name']).isEmpty ? key : _text(group['name']),
          options,
        ),
      );
    }
    return groups;
  }

  static CatalogPage pageFromResult(
    String source,
    Map<String, dynamic> result, {
    int page = 1,
  }) {
    final current = _int(result['page']) > 0 ? _int(result['page']) : page;
    final pageCount = _int(result['pagecount']);
    final items = itemsToDramas(source, result['list']);
    return CatalogPage(items, hasMore: pageCount > current, page: current);
  }

  static DramaDetail detailFromResult(
    String source,
    Drama base,
    Map<String, dynamic> result,
  ) {
    final rows = result['list'] as List? ?? const [];
    if (rows.isEmpty || rows.first is! Map) {
      return DramaDetail(base, const [], warning: '该站未返回详情');
    }
    final item = Map<String, dynamic>.from(rows.first as Map);
    final fromRaw = _text(item['vod_play_from']);
    final urlRaw = _text(item['vod_play_url']);
    final froms = fromRaw.isEmpty ? ['默认'] : fromRaw.split('\$\$\$');
    final groups = urlRaw.isEmpty ? <String>[] : urlRaw.split('\$\$\$');
    final episodes = <Episode>[];
    for (var g = 0; g < groups.length; g++) {
      final flag = g < froms.length ? froms[g] : '线路${g + 1}';
      for (final segment in groups[g].split('#')) {
        final trimmed = segment.trim();
        if (trimmed.isEmpty) continue;
        final at = trimmed.indexOf('\$');
        final name = at > 0
            ? trimmed.substring(0, at)
            : '第${episodes.length + 1}集';
        final playId = at > 0 ? trimmed.substring(at + 1) : trimmed;
        if (playId.isEmpty) continue;
        episodes.add(
          Episode({
            'id': playId,
            'title': name,
            'flag': flag,
          }, episodes.length + 1),
        );
      }
    }
    final content = _text(item['vod_content']);
    // 站方详情里本来就有的字段照实映射（2026-11-28 片库详情
    // 对齐批）：演员不再折进简介文本，拆成结构化 castNames 交
    // 详情页演员区；剧照走 stills；导演/地区/语言/时长/上映走
    // extraInfo 信息卡。源里没有的字段保持空，绝不编造。
    final castNames = _splitNames(item['vod_actor']);
    final director = _text(item['vod_director']).trim();
    final pubdate = _text(item['vod_pubdate']).trim();
    final drama = Drama(
      id: base.id,
      source: source,
      sourceId: _text(item['vod_id']).isEmpty
          ? base.sourceId
          : _text(item['vod_id']),
      title: _text(item['vod_name']).isEmpty
          ? base.title
          : _text(item['vod_name']),
      description: content,
      cover: _text(item['vod_pic']).isEmpty
          ? base.cover
          : _text(item['vod_pic']),
      episodes: episodes.length,
      category: _text(item['vod_class']).isNotEmpty
          ? _text(item['vod_class'])
          : _text(item['type_name']),
      onlineDate: pubdate.isNotEmpty ? pubdate : _text(item['vod_year']),
    );
    // 站方详情磁力表（2026-12-01 1wk 全量补齐）：py 蜘蛛把
    // 详情页磁力行放进 vod 的 'magnets' 列表（形状与 jar 路
    // DramaDetail.fromJson 的 'magnets' 键一致），此前本路完
    // 全没映射、蜘蛛回了也被丢，1wk 详情在 App 里一条磁力都
    // 没有。照 fromJson 同口径用 MagnetLink.fromJson 映射，
    // 只收 magnet: 开头的真链接。
    final magnets = <MagnetLink>[
      for (final row in item['magnets'] as List? ?? const [])
        if (row is Map)
          MagnetLink.fromJson(Map<String, dynamic>.from(row)),
    ].where((magnet) => magnet.url.startsWith('magnet:')).toList();
    // 未上线文案（2026-12-01）：蜘蛛对站方明确未上线的作品
    // 带 'vod_warning'（如「尚未上线（预计 … 上线）」），无集
    // 数时优先用它，别让用户把未上线误读成站点坏了；蜘蛛没
    // 给才落回通用文案。
    final spiderWarning = _text(item['vod_warning']).trim();
    return DramaDetail(
      drama,
      episodes,
      warning: episodes.isEmpty
          ? (spiderWarning.isNotEmpty ? spiderWarning : '该站详情未提供播放地址')
          : '',
      magnets: magnets,
      stills: _stringList(item['stills']),
      tags: [
        for (final name in _tagNames(item))
          DetailTag(id: name, name: name),
      ],
      extraInfo: [
        if (director.isNotEmpty) ('导演', director),
        if (_text(item['vod_area']).trim().isNotEmpty)
          ('地区', _text(item['vod_area']).trim()),
        if (_text(item['vod_lang']).trim().isNotEmpty)
          ('语言', _text(item['vod_lang']).trim()),
        if (_text(item['vod_duration']).trim().isNotEmpty)
          ('时长', _text(item['vod_duration']).trim()),
      ],
      castNames: castNames,
    );
  }

  /// 人名拆分：蜘蛛 vod_actor 的分隔五花八门（' / '、'、'、
  /// ','、'，'、';'），统一拆开去重；「素人」是通用标注不是
  /// 真人（与番号元数据同一口径），剔除。
  static List<String> _splitNames(Object? raw) {
    final text = _text(raw);
    if (text.isEmpty) return const [];
    final out = <String>[];
    for (final part in text.split(RegExp(r'[,，、/;；]'))) {
      final name = part.trim();
      if (name.isEmpty || name == '素人' || out.contains(name)) continue;
      out.add(name);
    }
    return out;
  }

  static List<String> _stringList(Object? raw) {
    if (raw is List) {
      return [
        for (final row in raw)
          if (row != null && row.toString().trim().isNotEmpty)
            row.toString().trim(),
      ];
    }
    final text = _text(raw).trim();
    if (text.startsWith('http')) return [text];
    return const [];
  }

  /// 标签名来源：type_name（分类/标签串）与 vod_tag（标签串），
  /// 都是站方原样字符串，拆开去重；演员名不进标签（演员走
  /// castNames，详情页标签行也会再按演员名过滤一遍）。
  static List<String> _tagNames(Map<String, dynamic> item) {
    final out = <String>[];
    for (final key in const ['type_name', 'vod_tag']) {
      for (final part in _text(item[key]).split(RegExp(r'[,，、/;；]'))) {
        final name = part.trim();
        if (name.isNotEmpty && !out.contains(name)) out.add(name);
      }
    }
    return out;
  }

  static PlaybackPlan planFromResult(Map<String, dynamic> result) {
    final headers = <String, String>{};
    final rawHeaders = result['header'];
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        headers[entry.key.toString()] = entry.value.toString();
      }
    } else if (rawHeaders is String) {
      final trimmed = rawHeaders.trim();
      if (trimmed.startsWith('{')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map) {
            for (final entry in decoded.entries) {
              headers[entry.key.toString()] = entry.value.toString();
            }
          }
        } catch (_) {}
      }
    } else if (rawHeaders is List) {
      for (final row in rawHeaders) {
        if (row is List && row.length >= 2) {
          headers[row[0].toString()] = row[1].toString();
        } else if (row is Map) {
          final parsed = Map<String, dynamic>.from(row);
          final key = parsed['key'] ?? parsed['name'];
          final value = parsed['value'];
          if (key != null && value != null) {
            headers[key.toString()] = value.toString();
          }
        }
      }
    }
    final needsParse = _parseFlag(result['parse']) || _parseFlag(result['jx']);
    var url = _text(result['url']);
    if (url.isEmpty) url = _text(result['playUrl']);
    return PlaybackPlan(
      url: url,
      headers: headers,
      needsParse: needsParse,
      subs: parseSubtitleSources(result['subs']),
    );
  }
}
