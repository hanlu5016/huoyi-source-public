import 'dart:async';

import 'package:flutter/material.dart';

import 'telegram_models.dart';
import 'telegram_service.dart';
import 'telegram_widgets.dart';

/// 单个频道页：视频帖按时间倒序出卡片（封面＋标题＋时长/大小，
/// 真字段才显示），翻页拉更早的帖子。第一步只看列表，
/// 点卡片提示播放下一步上线，不假装能播。
class TelegramChannelPage extends StatefulWidget {
  const TelegramChannelPage({
    super.key,
    required this.channel,
    this.service,
  });

  final TelegramChannelInfo channel;
  final TelegramService? service;

  @override
  State<TelegramChannelPage> createState() => _TelegramChannelPageState();
}

class _TelegramChannelPageState extends State<TelegramChannelPage> {
  TelegramService get _service => widget.service ?? TelegramService.instance;

  final List<TelegramVideoPost> _posts = [];
  int _lastMessageId = 0;
  bool _hasMore = true;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadMore());
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await _service.discovery.loadPosts(
        widget.channel.chatId,
        fromMessageId: _lastMessageId,
      );
      if (!mounted) return;
      setState(() {
        _posts.addAll(page.posts);
        _lastMessageId = page.lastMessageId;
        _hasMore = page.hasMore;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onTapPost() {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('播放下一步上线，现在先看列表')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.channel.title.isNotEmpty ? widget.channel.title : '频道',
        ),
      ),
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_posts.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      if (_failed) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('拉取失败，请检查网络后重试'),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => unawaited(_loadMore()),
                child: const Text('重试'),
              ),
            ],
          ),
        );
      }
      return const Center(child: Text('这个频道最近没有视频帖'));
    }
    return ListView.separated(
      itemCount: _posts.length + 1,
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 16),
      itemBuilder: (context, index) {
        if (index == _posts.length) {
          if (!_hasMore) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: Text('没有更早的视频了')),
            );
          }
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: _failed
                  ? FilledButton(
                      onPressed: () => unawaited(_loadMore()),
                      child: const Text('加载失败，点重试'),
                    )
                  : FilledButton(
                      onPressed: _loading
                          ? null
                          : () => unawaited(_loadMore()),
                      child: Text(_loading ? '正在加载…' : '加载更早的视频'),
                    ),
            ),
          );
        }
        final post = _posts[index];
        final meta = <String>[
          telegramDateText(post.date),
          if (post.durationSeconds != null)
            '时长 ${telegramDurationText(post.durationSeconds!)}',
          if (post.fileSize != null && post.fileSize! > 0)
            '大小 ${telegramSizeText(post.fileSize!)}',
        ].join(' · ');
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 8,
          ),
          leading: TelegramFileImage(
            fileId: post.thumbnailFileId,
            service: _service,
          ),
          title: Text(
            post.caption.isNotEmpty ? post.caption : '视频',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(meta),
          onTap: _onTapPost,
        );
      },
    );
  }
}
