import 'dart:async';

import 'package:moyi/telegram/td_gateway.dart';

/// 可编排的假 TDLib 网关：记录所有请求，更新靠手动推，
/// 应答靠 [responder]（不设就回 ok）。测试数据全是假号假码。
class FakeTdGateway implements TdGateway {
  final _updates = StreamController<Map<String, dynamic>>.broadcast();

  final List<Map<String, dynamic>> sent = [];

  bool available = true;
  bool started = false;
  bool closed = false;

  /// 按请求给出应答；抛 TdError 模拟失败应答。
  Map<String, dynamic> Function(Map<String, dynamic> request)? responder;

  @override
  Stream<Map<String, dynamic>> get updates => _updates.stream;

  @override
  bool get isAvailable => available;

  @override
  Future<void> start() async {
    started = true;
    closed = false;
  }

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> request) async {
    sent.add(request);
    final respond = responder;
    if (respond != null) return respond(request);
    return {'@type': 'ok'};
  }

  @override
  Future<void> close() async {
    closed = true;
  }

  void pushUpdate(Map<String, dynamic> update) => _updates.add(update);

  void pushAuthState(Map<String, dynamic> state) {
    pushUpdate({
      '@type': 'updateAuthorizationState',
      'authorization_state': state,
    });
  }

  List<Map<String, dynamic>> requestsOfType(String type) =>
      sent.where((r) => r['@type'] == type).toList();
}
