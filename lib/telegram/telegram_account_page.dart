import 'dart:async';

import 'package:flutter/material.dart';

import '../app_page_route.dart';
import '../neon_glass_kit.dart';
import 'telegram_channels_page.dart';
import 'telegram_controller.dart';
import 'telegram_service.dart';
import 'telegram_widgets.dart';

/// 「我的」页帐户组里的「电报」行：右侧状态随登录态变，
/// 点进电报账号页。
class TelegramAccountEntry extends StatefulWidget {
  const TelegramAccountEntry({super.key, this.service});

  final TelegramService? service;

  @override
  State<TelegramAccountEntry> createState() => _TelegramAccountEntryState();
}

class _TelegramAccountEntryState extends State<TelegramAccountEntry> {
  TelegramService get _service => widget.service ?? TelegramService.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_service.warmUp());
  }

  String get _statusText {
    final controller = _service.controller;
    switch (controller.phase) {
      case TelegramAuthPhase.ready:
        final count = _service.channelCount;
        return count != null ? '已登录 · $count 个频道' : '已登录';
      case TelegramAuthPhase.unconfigured:
        return '未配置';
      case TelegramAuthPhase.libraryUnavailable:
        return '不可用';
      case TelegramAuthPhase.starting:
      case TelegramAuthPhase.waitPhone:
      case TelegramAuthPhase.waitCode:
      case TelegramAuthPhase.waitPassword:
      case TelegramAuthPhase.waitOtherDevice:
      case TelegramAuthPhase.loggingOut:
        return '登录中';
      case TelegramAuthPhase.notStarted:
      case TelegramAuthPhase.loggedOut:
        return '未登录';
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _service.controller,
      builder: (context, _) {
        return NeonRow(
          icon: Icons.send_outlined,
          title: '电报',
          detail: _statusText,
          onTap: () {
            Navigator.of(context).push(
              appPageRoute<void>(
                builder: (_) => TelegramAccountPage(service: _service),
              ),
            );
          },
        );
      },
    );
  }
}

/// 电报账号页：一页管登录（手机号→验证码→两步密码，扫码备选）、
/// 账号信息、频道入口、退出。形态照网盘登录中心。
class TelegramAccountPage extends StatefulWidget {
  const TelegramAccountPage({super.key, this.service});

  final TelegramService? service;

  @override
  State<TelegramAccountPage> createState() => _TelegramAccountPageState();
}

class _TelegramAccountPageState extends State<TelegramAccountPage> {
  TelegramService get _service => widget.service ?? TelegramService.instance;
  TelegramAuthController get _controller => _service.controller;

  final _phoneField = TextEditingController(text: '+86');
  final _codeField = TextEditingController();
  final _passwordField = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_service.warmUp());
    unawaited(_controller.start());
  }

  @override
  void dispose() {
    _phoneField.dispose();
    _codeField.dispose();
    _passwordField.dispose();
    super.dispose();
  }

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出电报登录'),
        content: const Text('退出后本机保存的电报登录信息会被清掉，下次要重新输手机号和验证码。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _controller.logout();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('电报')),
      body: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => _body(context),
      ),
    );
  }

  Widget _body(BuildContext context) {
    switch (_controller.phase) {
      case TelegramAuthPhase.notStarted:
      case TelegramAuthPhase.starting:
        return const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('正在连接电报…'),
            ],
          ),
        );
      case TelegramAuthPhase.unconfigured:
        return const _HintBody(
          icon: Icons.settings_outlined,
          text: '电报功能未配置：这个安装包构建时没有注入电报应用凭据，暂时不能登录。',
        );
      case TelegramAuthPhase.libraryUnavailable:
        return const _HintBody(
          icon: Icons.error_outline,
          text: '电报引擎库不可用（需要安卓版且安装完整），暂时不能登录。',
        );
      case TelegramAuthPhase.waitPhone:
        return _formBody(
          context,
          children: [
            const _HintText('用你的电报账号手机号登录，登录后能看你账号里有视频的频道。'),
            TextField(
              controller: _phoneField,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(
                labelText: '手机号（含国家区号）',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            _submitButton(
              context,
              label: '发送验证码',
              onPressed: () => _controller.submitPhone(_phoneField.text),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _controller.busy
                  ? null
                  : () => _controller.startQrLogin(),
              child: const Text('用扫码登录（备选）'),
            ),
          ],
        );
      case TelegramAuthPhase.waitCode:
        return _formBody(
          context,
          children: [
            const _HintText('验证码会发到你这台手机的电报应用里，去那边看数字再回来填。'),
            TextField(
              controller: _codeField,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '验证码',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            _submitButton(
              context,
              label: '提交验证码',
              onPressed: () => _controller.submitCode(_codeField.text),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: _controller.busy ? null : () => _controller.resendCode(),
              child: const Text('重新发送验证码'),
            ),
          ],
        );
      case TelegramAuthPhase.waitPassword:
        return _formBody(
          context,
          children: [
            const _HintText('这个账号开了两步验证，再输一下你在电报里设的密码。密码只在本机交给电报，不保存。'),
            TextField(
              controller: _passwordField,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '两步验证密码',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            _submitButton(
              context,
              label: '提交密码',
              onPressed: () => _controller.submitPassword(_passwordField.text),
            ),
          ],
        );
      case TelegramAuthPhase.waitOtherDevice:
        return _formBody(
          context,
          children: [
            const _HintText('用另一台已经登录电报的设备打开下面这个链接确认登录。只有一台手机的话，返回用手机号登录。'),
            SelectableText(_controller.otherDeviceLink ?? ''),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () => _controller.cancelQrLogin(),
              child: const Text('返回手机号登录'),
            ),
          ],
        );
      case TelegramAuthPhase.ready:
        return _readyBody(context);
      case TelegramAuthPhase.loggingOut:
        return const Center(child: Text('正在退出…'));
      case TelegramAuthPhase.loggedOut:
        return _formBody(
          context,
          children: [
            const _HintText('已退出登录，本机保存的电报登录信息已清除。'),
            _submitButton(
              context,
              label: '重新登录',
              onPressed: () => _controller.start(),
            ),
          ],
        );
    }
  }

  Widget _formBody(BuildContext context, {required List<Widget> children}) {
    final error = _controller.errorMessage;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      children: [
        ...children,
        if (error != null) ...[
          const SizedBox(height: 12),
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
      ],
    );
  }

  Widget _submitButton(
    BuildContext context, {
    required String label,
    required VoidCallback onPressed,
  }) {
    return FilledButton(
      onPressed: _controller.busy ? null : onPressed,
      child: _controller.busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(label),
    );
  }

  Widget _readyBody(BuildContext context) {
    final account = _controller.account;
    final name = account?.displayName ?? '';
    final username = account?.username;
    final masked = account?.maskedPhone;
    final count = _service.channelCount;
    return ListView(
      children: [
        const SizedBox(height: 20),
        Center(
          child: TelegramFileAvatar(
            fileId: account?.photoFileId,
            label: name.isNotEmpty ? name : '电',
            service: _service,
            radius: 36,
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: Text(
            name.isNotEmpty ? name : '已登录',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (username != null)
          Center(child: Text('@$username')),
        if (masked != null) Center(child: Text('手机号 $masked')),
        const SizedBox(height: 20),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.video_library_outlined),
          title: const Text('我的频道'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (count != null) Text('$count 个'),
              const Icon(Icons.chevron_right),
            ],
          ),
          onTap: () {
            Navigator.of(context).push(
              appPageRoute<void>(
                builder: (_) => TelegramChannelsPage(service: _service),
              ),
            );
          },
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.logout),
          title: const Text('退出登录'),
          onTap: _confirmLogout,
        ),
      ],
    );
  }
}

class _HintBody extends StatelessWidget {
  const _HintBody({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class _HintText extends StatelessWidget {
  const _HintText(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
    );
  }
}
