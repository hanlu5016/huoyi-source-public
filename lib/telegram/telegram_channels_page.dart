import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_page_route.dart';
import 'telegram_channel_page.dart';
import 'telegram_controller.dart';
import 'telegram_discovery.dart';
import 'telegram_models.dart';
import 'telegram_service.dart';
import 'telegram_widgets.dart';

/// 「我的频道」页：只出账号自动发现的、近窗口里有视频的广播
/// 频道。打开先出落盘缓存，后台再刷新；探测深度三档可选。
class TelegramChannelsPage extends StatefulWidget {
  const TelegramChannelsPage({super.key, this.service});

  final TelegramService? service;

  @override
  State<TelegramChannelsPage> createState() => _TelegramChannelsPageState();
}

class _TelegramChannelsPageState extends State<TelegramChannelsPage> {
  TelegramService get _service => widget.service ?? TelegramService.instance;

  static const _depthKey = 'telegram_probe_depth';

  List<TelegramChannelInfo>? _channels;
  bool _refreshing = false;
  bool _refreshFailed = false;
  int _probeDepth = 30;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _probeDepth = prefs.getInt(_depthKey) ?? 30;
    if (!TelegramDiscovery.probeDepths.contains(_probeDepth)) {
      _probeDepth = 30;
    }
    // 先出已在内存里的缓存（「我的」页预热时读过），再补读盘。
    if (!mounted) return;
    setState(() => _channels = _service.cache.entries);
    await _service.cache.load();
    if (!mounted) return;
    if (_channels == null) {
      setState(() => _channels = _service.cache.entries);
    }
    await _refresh();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    if (_service.controller.phase != TelegramAuthPhase.ready) return;
    setState(() {
      _refreshing = true;
      _refreshFailed = false;
    });
    try {
      final found = await _service.discovery.discover(
        probeDepth: _probeDepth,
      );
      if (!mounted) return;
      setState(() => _channels = found);
      await _service.storeDiscovered(found);
    } catch (_) {
      if (!mounted) return;
      setState(() => _refreshFailed = true);
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _setDepth(int depth) async {
    if (depth == _probeDepth) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_depthKey, depth);
    if (!mounted) return;
    setState(() => _probeDepth = depth);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的频道'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: _refreshing ? null : () => unawaited(_refresh()),
          ),
        ],
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_service.controller.phase != TelegramAuthPhase.ready) {
      return const Center(child: Text('先登录电报才能看频道'));
    }
    final channels = _channels;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Row(
            children: [
              const Text('探测深度'),
              const SizedBox(width: 10),
              for (final depth in TelegramDiscovery.probeDepths)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text('$depth'),
                    selected: _probeDepth == depth,
                    onSelected: (_) => unawaited(_setDepth(depth)),
                  ),
                ),
              const Spacer(),
              if (_refreshing)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ),
        if (_refreshFailed)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                channels == null ? '刷新失败，请检查网络后重试' : '刷新失败，下面是上次的列表',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ),
        const Divider(height: 1),
        Expanded(child: _list(context, channels)),
      ],
    );
  }

  Widget _list(BuildContext context, List<TelegramChannelInfo>? channels) {
    if (channels == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (channels.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text('还没发现带视频的频道，点右上角刷新再看看', textAlign: TextAlign.center),
        ),
      );
    }
    return ListView.separated(
      itemCount: channels.length,
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 72),
      itemBuilder: (context, index) {
        final channel = channels[index];
        final subtitle = <String>[
          if (channel.username != null) '@${channel.username}',
          if (channel.memberCount != null) '订阅 ${channel.memberCount}',
          if (channel.latestVideoAt != null)
            '最近视频 ${telegramDateText(DateTime.fromMillisecondsSinceEpoch(channel.latestVideoAt! * 1000))}',
        ].join(' · ');
        return ListTile(
          leading: TelegramFileAvatar(
            fileId: channel.photoFileId,
            label: channel.title.isNotEmpty ? channel.title : '频',
            service: _service,
          ),
          title: Text(
            channel.title.isNotEmpty ? channel.title : '未命名频道',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: subtitle.isEmpty
              ? null
              : Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.of(context).push(
              appPageRoute<void>(
                builder: (_) => TelegramChannelPage(
                  channel: channel,
                  service: _service,
                ),
              ),
            );
          },
        );
      },
    );
  }
}
