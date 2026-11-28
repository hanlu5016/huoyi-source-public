import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// TDLib 客户端的最小封装面：发请求（带 @extra 关联应答）、
/// 订更新流。登录状态机、频道发现都只对着这个面写，测试用假实现。
abstract class TdGateway {
  /// TDLib 主动推的更新（updateAuthorizationState、updateFile 等）。
  Stream<Map<String, dynamic>> get updates;

  /// 原生库是否真的可用（.so 缺失/非安卓时为 false）。
  bool get isAvailable;

  /// 建客户端并开始收更新。重复调用无副作用。
  Future<void> start();

  /// 发一个请求，等带同一 @extra 的应答；应答是 error 形态时
  /// 抛 [TdError]。请求与应答都不落任何日志（里面可能有验证码、
  /// 密码、手机号）。
  Future<Map<String, dynamic>> send(Map<String, dynamic> request);

  /// 关客户端并停收更新。
  Future<void> close();
}

/// TDLib 返回的 error 应答。
class TdError implements Exception {
  const TdError(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'TdError($code)';
}

// ---------------------------------------------------------------------------
// FFI 真实现：libtdjson.so 的 td_create_client_id / td_send /
// td_receive / td_execute（up9cloud 预编译 TDLib 1.8.52，arm64）。
// 收包用 100ms 定时轮询 td_receive(0) 非阻塞抽干，不另起 isolate。
// ---------------------------------------------------------------------------

typedef _CreateClientIdNative = Int32 Function();
typedef _CreateClientIdDart = int Function();
typedef _SendNative = Void Function(Int32, Pointer<Utf8>);
typedef _SendDart = void Function(int, Pointer<Utf8>);
typedef _ReceiveNative = Pointer<Utf8> Function(Double);
typedef _ReceiveDart = Pointer<Utf8> Function(double);

class FfiTdGateway implements TdGateway {
  FfiTdGateway({this.libraryName = 'libtdjson.so'});

  final String libraryName;

  DynamicLibrary? _library;
  _CreateClientIdDart? _createClientId;
  _SendDart? _sendFn;
  _ReceiveDart? _receiveFn;
  int _clientId = 0;
  Timer? _poller;
  int _extraSeq = 0;
  bool _loadFailed = false;

  final _updates = StreamController<Map<String, dynamic>>.broadcast();
  final _pending = <String, Completer<Map<String, dynamic>>>{};

  @override
  Stream<Map<String, dynamic>> get updates => _updates.stream;

  @override
  bool get isAvailable {
    if (_loadFailed) return false;
    if (_library != null) return true;
    return _tryLoad();
  }

  bool _tryLoad() {
    if (_library != null) return true;
    if (_loadFailed) return false;
    try {
      _library = DynamicLibrary.open(libraryName);
      _createClientId = _library!
          .lookupFunction<_CreateClientIdNative, _CreateClientIdDart>(
            'td_create_client_id',
          );
      _sendFn = _library!.lookupFunction<_SendNative, _SendDart>('td_send');
      _receiveFn = _library!
          .lookupFunction<_ReceiveNative, _ReceiveDart>('td_receive');
      return true;
    } catch (_) {
      _loadFailed = true;
      return false;
    }
  }

  @override
  Future<void> start() async {
    if (_clientId != 0) return;
    if (!_tryLoad()) return;
    _clientId = _createClientId!();
    _poller ??= Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => _drain(),
    );
  }

  void _drain() {
    final receive = _receiveFn;
    if (receive == null || _clientId == 0) return;
    for (var i = 0; i < 64; i++) {
      final ptr = receive(0);
      if (ptr == nullptr) return;
      Map<String, dynamic> decoded;
      try {
        decoded = jsonDecode(ptr.toDartString()) as Map<String, dynamic>;
      } catch (_) {
        continue;
      }
      _route(decoded);
    }
  }

  void _route(Map<String, dynamic> message) {
    final extra = message['@extra'];
    if (extra != null) {
      final completer = _pending.remove(extra.toString());
      if (completer != null && !completer.isCompleted) {
        if (message['@type'] == 'error') {
          completer.completeError(
            TdError(
              (message['code'] as num?)?.toInt() ?? 0,
              (message['message'] as String?) ?? '',
            ),
          );
        } else {
          completer.complete(message);
        }
        return;
      }
    }
    _updates.add(message);
  }

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> request) async {
    if (_clientId == 0) {
      await start();
    }
    if (_clientId == 0 || _sendFn == null) {
      throw const TdError(0, 'tdlib unavailable');
    }
    final extra = '${++_extraSeq}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[extra] = completer;
    final payload = Map<String, dynamic>.from(request)..['@extra'] = extra;
    final text = jsonEncode(payload);
    final ptr = text.toNativeUtf8();
    try {
      _sendFn!(_clientId, ptr);
    } finally {
      malloc.free(ptr);
    }
    return completer.future;
  }

  @override
  Future<void> close() async {
    _poller?.cancel();
    _poller = null;
    if (_clientId != 0 && _sendFn != null) {
      final ptr = jsonEncode({'@type': 'close'}).toNativeUtf8();
      try {
        _sendFn!(_clientId, ptr);
      } catch (_) {
        // 关客户端尽力而为，失败不往外抛。
      } finally {
        malloc.free(ptr);
      }
    }
    _clientId = 0;
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(const TdError(0, 'client closed'));
      }
    }
    _pending.clear();
  }
}

/// 测试与桌面占位用的假网关基类：默认不可用，子类覆写行为。
class UnavailableTdGateway implements TdGateway {
  const UnavailableTdGateway();

  @override
  Stream<Map<String, dynamic>> get updates =>
      const Stream<Map<String, dynamic>>.empty();

  @override
  bool get isAvailable => false;

  @override
  Future<void> start() async {}

  @override
  Future<Map<String, dynamic>> send(Map<String, dynamic> request) {
    throw const TdError(0, 'tdlib unavailable');
  }

  @override
  Future<void> close() async {}
}

/// 是否安卓平台（.so 只为安卓 arm64 备）。
bool get tdPlatformSupported => Platform.isAndroid;
