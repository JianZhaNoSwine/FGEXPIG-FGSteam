import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api_client.dart';

/// Realtime 会话频道客户端。
///
/// 本项目使用自定义令牌（013_core_online）而非 Supabase Auth，RLS 无法按
/// JWT 区分用户，因此不订阅 Postgres Changes，改用 Broadcast：频道名由
/// 会话双方 id 排序拼接，正文不入广播负载，接收方收到通知后仍通过受保护
/// 的 RPC `chat_messages_get` 拉取消息。
///
/// 连接为进程级单实例：登录后连接，登出断开；断线指数退避重连，重连后
/// 自动重新加入当前订阅的频道。心跳维持 Phoenix 通道。
abstract final class RealtimeClient {
  static final ValueNotifier<bool> connected = ValueNotifier<bool>(false);

  /// 频道 join 状态变化计数：UI 据此把兜底轮询切到 3 秒或 30 秒。
  /// connected 只代表 WebSocket 通了，不代表当前会话已订阅成功。
  static final ValueNotifier<int> joinedRevision = ValueNotifier<int>(0);

  /// 当前频道是否已收到服务端 phx_reply ok。
  static bool isJoined(String topic) => _joined.contains(topic);

  /// 当前是否持有该 topic 的订阅（可能尚未 join 成功）。
  static bool isSubscribed(String topic) => _subscriptions.containsKey(topic);

  static WebSocket? _socket;
  static String? _key;
  static List<String> _bases = const <String>[];
  static int _baseIndex = 0;
  static Timer? _heartbeat;
  static Timer? _reconnect;
  static int _retryDelayMs = 1000;
  static bool _manualStop = true;
  static bool _connecting = false;

  /// 当前订阅的频道（topic -> 事件处理器）。
  static final Map<String, void Function(String event, Map<String, dynamic> payload)>
      _subscriptions =
      <String, void Function(String event, Map<String, dynamic> payload)>{};

  /// 已成功加入的频道，重连后据此恢复订阅。
  static final Set<String> _joined = <String>{};

  /// Phoenix 协议：join 推送的 ref 即后续该频道 push 的 join_ref。
  /// 必须按 ref 精确匹配 join 回包，否则广播 ack 会被误判成 join 成功。
  static final Map<String, String> _joinRefs = <String, String>{};
  static final Set<String> _joining = <String>{};
  static final Map<String, Completer<bool>> _joinWaiters =
      <String, Completer<bool>>{};

  static int _ref = 0;
  static String get _nextRef => '${++_ref}';

  /// 会话频道：双方 id 字典序拼接，保证两端算出同一 topic。
  static String chatTopic(String me, String peer) {
    final pair = <String>[me, peer]..sort();
    return 'realtime:chat:${pair[0]}_${pair[1]}';
  }

  /// 登录后启动连接。重复调用安全。
  static Future<void> start() async {
    _manualStop = false;
    final spec = await ApiClient.config();
    if (spec == null || spec.$1.isEmpty || spec.$2.isEmpty) return;
    _key = spec.$1;
    _bases = spec.$2
        .map((base) => base.replaceFirst(RegExp(r'^https://'), 'wss://'))
        .toList();
    if (_bases.isEmpty) return;
    if (_socket != null || _connecting) return;
    await _connect();
  }

  /// 登出或应用关闭时断开，不再自动重连。
  static void stop() {
    _manualStop = true;
    _reconnect?.cancel();
    _reconnect = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    if (_joined.isNotEmpty) {
      _joined.clear();
      joinedRevision.value++;
    }
    _clearJoinState();
    final socket = _socket;
    _socket = null;
    connected.value = false;
    if (socket != null) {
      unawaited(socket.close());
    }
  }

  static Future<void> _connect() async {
    if (_manualStop || _connecting || _key == null || _bases.isEmpty) return;
    _connecting = true;
    final base = _bases[_baseIndex % _bases.length];
    final uri = Uri.parse(
      '$base/realtime/v1/websocket?apikey=$_key&vsn=1.0.0',
    );
    try {
      final socket = await WebSocket.connect(uri.toString()).timeout(
        const Duration(seconds: 10),
      );
      if (_manualStop) {
        await socket.close();
        return;
      }
      _socket = socket;
      _retryDelayMs = 1000;
      connected.value = true;
      socket.listen(
        _onData,
        onError: (_) => _onDisconnected(),
        onDone: _onDisconnected,
        cancelOnError: true,
      );
      _heartbeat?.cancel();
      _heartbeat = Timer.periodic(const Duration(seconds: 20), (_) {
        _send(<String, dynamic>{
          'topic': 'phoenix',
          'event': 'heartbeat',
          'payload': <String, dynamic>{},
          'ref': _nextRef,
          'join_ref': null,
        });
      });
      // 恢复订阅：先清空已加入标记，让 join 重新执行。
      final topics = _subscriptions.keys.toList();
      if (_joined.isNotEmpty) {
        _joined.clear();
        joinedRevision.value++;
      }
      _clearJoinState();
      for (final topic in topics) {
        _join(topic);
      }
    } catch (_) {
      _onDisconnected();
    } finally {
      _connecting = false;
    }
  }

  static void _onDisconnected() {
    final socket = _socket;
    _socket = null;
    _heartbeat?.cancel();
    _heartbeat = null;
    if (_joined.isNotEmpty) {
      _joined.clear();
      joinedRevision.value++;
    }
    _clearJoinState();
    if (connected.value) connected.value = false;
    if (socket != null) unawaited(socket.close());
    if (_manualStop || _reconnect != null) return;
    // 主地址连续失败时切到备用地址，成功连接后不再回切。
    if (_retryDelayMs >= 8000 && _bases.length > 1) {
      _baseIndex = (_baseIndex + 1) % _bases.length;
    }
    _reconnect = Timer(Duration(milliseconds: _retryDelayMs), () {
      _reconnect = null;
      _retryDelayMs = _retryDelayMs < 16000 ? _retryDelayMs * 2 : 16000;
      unawaited(_connect());
    });
  }

  static void _onData(dynamic raw) {
    Map<String, dynamic>? msg;
    if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) msg = decoded;
      } catch (_) {
        return;
      }
    } else if (raw is Map<String, dynamic>) {
      msg = raw;
    }
    if (msg == null) return;
    final topic = '${msg['topic'] ?? ''}';
    final event = '${msg['event'] ?? ''}';
    final payload = msg['payload'];
    if (payload is! Map<String, dynamic>) return;

    if (event == 'phx_reply') {
      final status = '${payload['status'] ?? ''}';
      if (topic == 'phoenix') return;
      // 广播 ack 的 ref 不是 join ref，必须忽略，否则会把「未订阅」误判成已订阅。
      final joinRef = _joinRefs[topic];
      if (joinRef == null || '${msg['ref'] ?? ''}' != joinRef) return;
      _joining.remove(topic);
      if (status == 'ok') {
        if (_joined.add(topic)) joinedRevision.value++;
        _completeJoin(topic, true);
      } else {
        _completeJoin(topic, false);
      }
      return;
    }
    if (event == 'phx_close' || event == 'error') {
      // 服务端主动关频道时本地必须同步失效；仍有订阅则立即重加。
      if (_joined.remove(topic)) joinedRevision.value++;
      _completeJoin(topic, false);
      if (_subscriptions.containsKey(topic) && _socket != null) {
        _join(topic);
      }
      return;
    }
    if (event == 'broadcast') {
      final handler = _subscriptions[topic];
      if (handler == null) return;
      final inner = payload['payload'];
      final data = inner is Map<String, dynamic> ? inner : <String, dynamic>{};
      handler('${payload['event'] ?? ''}', data);
    }
  }

  static void _send(Map<String, dynamic> message) {
    final socket = _socket;
    if (socket == null) return;
    try {
      socket.add(jsonEncode(message));
    } catch (_) {
      _onDisconnected();
    }
  }

  static void _join(String topic) {
    if (_joined.contains(topic) || _joining.contains(topic)) return;
    final ref = _nextRef;
    _joinRefs[topic] = ref;
    _joining.add(topic);
    // Phoenix 协议：join 推送 join_ref 为 null，ref 即本频道后续 push 的 join_ref。
    _send(<String, dynamic>{
      'topic': topic,
      'event': 'phx_join',
      'payload': <String, dynamic>{
        'config': <String, dynamic>{
          'broadcast': <String, dynamic>{'ack': true, 'self': false},
          'presence': <String, dynamic>{'enabled': false},
          'postgres_changes': <dynamic>[],
        },
      },
      'ref': ref,
      'join_ref': null,
    });
    Timer(const Duration(seconds: 5), () {
      // 服务端未回包时不要让 _joining 永久卡住。
      if (_joining.contains(topic) && _joinRefs[topic] == ref) {
        _completeJoin(topic, false);
      }
    });
  }

  static void _completeJoin(String topic, bool ok) {
    _joining.remove(topic);
    if (!ok) _joinRefs.remove(topic);
    final waiter = _joinWaiters.remove(topic);
    if (waiter != null && !waiter.isCompleted) waiter.complete(ok);
  }

  static void _clearJoinState() {
    for (final waiter in _joinWaiters.values) {
      if (!waiter.isCompleted) waiter.complete(false);
    }
    _joinWaiters.clear();
    _joining.clear();
    _joinRefs.clear();
  }

  /// 确保频道已 join 成功。广播必须等 join 回包，否则早期广播会被服务端丢弃，
  /// 表现为「消息有时即时、有时只能等轮询」。
  static Future<bool> _ensureJoined(String topic) async {
    if (_joined.contains(topic)) return true;
    if (_socket == null) return false;
    final waiter = _joinWaiters.putIfAbsent(
      topic,
      () => Completer<bool>(),
    );
    if (!_joining.contains(topic)) _join(topic);
    return waiter.future.timeout(const Duration(seconds: 3), onTimeout: () {
      _joinWaiters.remove(topic);
      return false;
    });
  }

  /// 订阅频道。重复订阅同一 topic 时只替换处理器，不重复 join。
  static Future<void> subscribe(
    String topic,
    void Function(String event, Map<String, dynamic> payload) handler,
  ) async {
    if (_manualStop) await start();
    final isNew = !_subscriptions.containsKey(topic);
    _subscriptions[topic] = handler;
    if (isNew && _socket != null && !_joined.contains(topic)) _join(topic);
  }

  /// 取消本端事件监听。
  ///
  /// 不再发送 phx_leave：快速切走再切回同一会话时，leave 与 rejoin 可能在
  /// 服务端乱序，后到的 leave 会关掉刚建好的频道；本地却仍认为 joined，
  /// 于是后续全靠 30 秒兜底轮询。会话频道数量很少，保持 join 到登出/断线
  /// 更安全，也避免反复 join 带来的首条即时、后续失效现象。
  static void unsubscribe(String topic) {
    _subscriptions.remove(topic);
  }

  /// 向频道广播事件。负载只放通知元数据，不放聊天正文。
  static Future<void> broadcast(
    String topic,
    String event,
    Map<String, dynamic> payload,
  ) async {
    if (_manualStop) await start();
    if (_socket == null) return;
    // 关键：等 join 回包后广播，避免 join 与 broadcast 同帧发出被丢弃。
    await _ensureJoined(topic);
    _send(<String, dynamic>{
      'topic': topic,
      'event': 'broadcast',
      'payload': <String, dynamic>{
        'event': event,
        'payload': payload,
      },
      'ref': _nextRef,
      'join_ref': _joinRefs[topic],
    });
  }
}
