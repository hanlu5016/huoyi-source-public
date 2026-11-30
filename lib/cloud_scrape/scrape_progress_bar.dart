/// 网盘页顶部细进度条：刮削（含翻页发现）在跑时才出现，
/// 显示当前网盘、阶段文案（翻页查找/刮削）与队列真计数；
/// 封控节奏休息时如实显示「已暂停 … 防封控」，不消失、
/// 不假装在跑；跑完短暂显示「刮削完成」后自动收起。不挡
/// 操作、不整页转圈。数据源只有一份：
/// [CloudScrapeAutoRunner.progress]。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import 'scrape_auto_runner.dart';

class ScrapeProgressBar extends StatefulWidget {
  const ScrapeProgressBar({
    super.key,
    required this.runner,
    this.displayNames = const {},
  });

  final CloudScrapeAutoRunner runner;

  /// providerId → 显示名（空串 id 固定显示「全部网盘」）。
  final Map<String, String> displayNames;

  @override
  State<ScrapeProgressBar> createState() => _ScrapeProgressBarState();
}

class _ScrapeProgressBarState extends State<ScrapeProgressBar> {
  StreamSubscription<ScrapeProgressSnapshot>? _sub;
  Timer? _lingerTimer;
  ScrapeProgressSnapshot? _snapshot;

  /// 「刮削完成」短暂展示时长。
  static const doneLinger = Duration(seconds: 3);

  @override
  void initState() {
    super.initState();
    _snapshot = widget.runner.currentProgress;
    _sub = widget.runner.progress.listen((snap) {
      if (!mounted) return;
      setState(() => _snapshot = snap);
      _armLinger(snap);
    });
    _armLinger(_snapshot!);
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _lingerTimer?.cancel();
    super.dispose();
  }

  void _armLinger(ScrapeProgressSnapshot snap) {
    _lingerTimer?.cancel();
    final primary = snap.primary;
    if (snap.active || primary == null || primary.done <= 0) return;
    final elapsed =
        DateTime.now().millisecondsSinceEpoch - snap.lastActivityMs;
    final remain = doneLinger.inMilliseconds - elapsed;
    _lingerTimer = Timer(
      Duration(milliseconds: remain < 0 ? 0 : remain + 50),
      () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snapshot ?? widget.runner.currentProgress;
    final primary = snap.primary;
    if (primary == null) return const SizedBox.shrink();
    final name = primary.providerId.isEmpty
        ? '全部网盘'
        : (widget.displayNames[primary.providerId] ?? primary.providerId);
    if (primary.active) {
      if (primary.phase == ScrapePhase.resting) {
        // 封控节奏休息：如实说暂停，不许装作还在跑、也不
        // 许收起装完事；进度值停在当前完成比上不动。
        final label = primary.restMinutes > 0
            ? '已暂停 ${primary.restMinutes} 分钟防封控'
            : '已暂停防封控';
        return _bar(
          context,
          title: '$name $label',
          counts: '已完成 ${primary.done}/${primary.total}',
          value: primary.total > 0 ? primary.done / primary.total : null,
        );
      }
      final discovering = primary.phase == ScrapePhase.discovering;
      final label = discovering ? '正在翻页查找…' : '正在刮削';
      final counts = discovering
          ? (primary.total > 0
                ? '已找到 ${primary.discovered} · ${primary.done}/${primary.total}'
                : '已找到 ${primary.discovered}')
          : '${primary.done}/${primary.total}';
      return _bar(
        context,
        title: '$name $label',
        counts: counts,
        value: discovering
            ? null
            : (primary.total > 0 ? primary.done / primary.total : null),
      );
    }
    final withinLinger =
        DateTime.now().millisecondsSinceEpoch - snap.lastActivityMs <=
        doneLinger.inMilliseconds;
    if (primary.done > 0 && withinLinger) {
      return _bar(
        context,
        title: '$name 刮削完成',
        counts: '${primary.done}/${primary.total}',
        value: 1,
      );
    }
    return const SizedBox.shrink();
  }

  Widget _bar(
    BuildContext context, {
    required String title,
    required String counts,
    required double? value,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('scrape-progress-bar'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                counts,
                style: TextStyle(fontSize: 11, color: colors.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 3),
          LinearProgressIndicator(value: value, minHeight: 3),
        ],
      ),
    );
  }
}
