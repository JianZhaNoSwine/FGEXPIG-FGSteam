
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../help/app_time.dart';
import 'auth_store.dart';
import '../net/api_client.dart';
import '../net/realtime_client.dart';

/// 发送结果：成功 / 失败原因 / 服务端判定禁言时的剩余秒数。
class ChatSendResult {
  const ChatSendResult({
    required this.ok,
    this.error,
    this.remainingSeconds = 0,
  });

  final bool ok;
  final String? error;
  final int remainingSeconds;
}

/// 单条聊天消息：来自云端只读 RPC `chat_messages_get`（无本地缓存、无假数据）。
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.sender,
    required this.receiver,
    required this.content,
    required this.isRead,
    required this.createdAt,
  });

  final int id;
  final String sender;
  final String receiver;
  final String content;
  final bool isRead;
  final DateTime createdAt;

  /// 是否为当前登录账号发出（决定聊天气泡左右对齐）。
  bool get mine => sender == AuthStore.currentUserId;
}

/// 聊天数据层（数据永远走云数据库，不落本地缓存文件）。
///
/// 读取：只读 RPC `chat_messages_get(p_me, p_other)`，取我与指定好友的完整会话，
/// 按时间从旧到新。发送：RPC `chat_send(p_token, p_sender, p_receiver, p_content)`，
/// 服务端按令牌校验身份与禁言状态；成功后重新拉取当前会话。
/// UI 通过 [messages] / [revision] 的
/// ValueListenableBuilder 刷新。
abstract final class ChatStore {
  /// 当前打开会话的消息列表（按时间从旧到新）。
  static final ValueNotifier<List<ChatMessage>> messages =
      ValueNotifier<List<ChatMessage>>(const <ChatMessage>[]);

  /// 当前会话对方的用户 id（null 表示未打开会话）。
  static String? peerUserId;

  /// 会话切换/刷新 Revision：切换对方但列表仍为空时也能触发重建。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 每个会话可以有多个监听者：当前聊天页 + 待已读回执保活。
  /// RealtimeClient 每个 topic 只保留一个分发器，这里统一扇出到监听者。
  static final Map<String, Set<void Function(String event)>> _peerHandlers =
      <String, Set<void Function(String event)>>{};

  /// 我发出但尚未收到对方 `read` 回执的会话。退出聊天页后仍保持订阅，
  /// 避免已读状态只能等下次打开会话才刷新。
  static final Set<String> _pendingReadPeers = <String>{};

  /// 账号切换/登出时清空订阅状态，防止上一账号的回执串到新账号。
  static void clear() {
    _peerHandlers.clear();
    _pendingReadPeers.clear();
    peerUserId = null;
    messages.value = const <ChatMessage>[];
    revision.value++;
  }

  /// 当前会话频道是否已 join 成功，供兜底轮询决定 3 秒/30 秒。
  static bool isPeerJoined(String peerId) {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty || peerId.isEmpty) return false;
    return RealtimeClient.isJoined(_topic(me, peerId));
  }

  static String _topic(String me, String peer) =>
      RealtimeClient.chatTopic(me, peer);

  /// 打开与 [otherUserId] 的会话并拉取消息；未登录或对方为空则清空。
  static Future<void> load(String? otherUserId) async {
    final me = AuthStore.currentUserId;
    if (me == null ||
        me.isEmpty ||
        otherUserId == null ||
        otherUserId.isEmpty) {
      peerUserId = otherUserId;
      messages.value = const <ChatMessage>[];
      revision.value++;
      return;
    }
    // 切换会话时先清掉上一位好友的消息，避免顶栏已换、气泡还是旧内容。
    // 调用方在 postFrame 调本方法，不会在 build 期间通知监听者。
    if (peerUserId != otherUserId) {
      messages.value = const <ChatMessage>[];
      revision.value++;
    }
    peerUserId = otherUserId;
    final spec = await _config();
    if (spec == null) return;
    final (key, bases) = spec;
    final payload = <String, Object?>{'p_me': me, 'p_other': otherUserId};
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/chat_messages_get',
        key,
        payload,
        dedup: false,
      );
      if (raw == null) continue;
      final rows = raw['data'];
      if (rows is! List) continue;
      final list = _parseMessages(rows);
      // 仅当对方仍是本次请求的目标时写入，避免切会话时旧响应覆盖新会话。
      if (peerUserId != otherUserId) return;
      messages.value = List<ChatMessage>.unmodifiable(list);
      revision.value++;
      return;
    }
  }

  /// 把 RPC 返回行解析为消息列表（按云端顺序，旧→新）。
  static List<ChatMessage> _parseMessages(List rows) {
    final list = <ChatMessage>[];
    for (final item in rows) {
      if (item is! Map) continue;
      final content = '${item['content'] ?? ''}';
      if (content.isEmpty) continue;
      list.add(
        ChatMessage(
          id: (item['id'] as num?)?.toInt() ?? 0,
          sender: '${item['sender'] ?? ''}',
          receiver: '${item['receiver'] ?? ''}',
          content: content,
          isRead: item['is_read'] == true || '${item['is_read']}' == 'true',
          createdAt:
              AppTime.parseCloudTime('${item['created_at'] ?? ''}') ??
              DateTime.fromMillisecondsSinceEpoch(0),
        ),
      );
    }
    return list;
  }

  /// 取某个好友最近一条发给我的消息正文，供「收到新消息」通知使用。
  /// 只读，不改动当前会话，也不触发 revision。
  static Future<String?> latestIncomingContent(String peerId) async {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty || peerId.isEmpty) return null;
    final spec = await _config();
    if (spec == null) return null;
    final (key, bases) = spec;
    final payload = <String, Object?>{'p_me': me, 'p_other': peerId};
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/chat_messages_get',
        key,
        payload,
        dedup: false,
      );
      if (raw == null) continue;
      final rows = raw['data'];
      if (rows is! List) continue;
      for (var i = rows.length - 1; i >= 0; i--) {
        final item = rows[i];
        if (item is! Map) continue;
        if ('${item['sender'] ?? ''}' != peerId) continue;
        final content = '${item['content'] ?? ''}'.trim();
        if (content.isNotEmpty) return content;
      }
    }
    return null;
  }

  /// 订阅当前会话的 Realtime 频道。事件只有两类：
  /// `message` 对方发来新消息；`read` 对方已读我方消息。
  /// 收到事件后调用方应走 [poll] 拉取正文，广播负载不含消息内容。
  static Future<void> subscribePeer(
    String peerId,
    void Function(String event) onEvent,
  ) async {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty || peerId.isEmpty) return;
    final handlers = _peerHandlers.putIfAbsent(
      peerId,
      () => <void Function(String event)>{},
    );
    final isFirst = handlers.isEmpty;
    handlers.add(onEvent);
    if (isFirst) {
      await RealtimeClient.subscribe(_topic(me, peerId), (event, payload) {
        final from = '${payload['from'] ?? ''}';
        if (from.isEmpty || from == me) return;
        if (event != 'message' && event != 'read') return;
        if (event == 'read') _pendingReadPeers.remove(peerId);
        // 拷贝一份再遍历，避免回调里增删监听者导致并发修改。
        for (final handler in List<void Function(String)>.from(handlers)) {
          handler(event);
        }
      });
    }
  }

  /// 取消当前会话的 UI 监听。若仍有待已读回执或其它监听者，则保留频道订阅。
  static void unsubscribePeer(String peerId) {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty || peerId.isEmpty) return;
    _peerHandlers.remove(peerId);
    if (_pendingReadPeers.contains(peerId)) return;
    RealtimeClient.unsubscribe(_topic(me, peerId));
  }

  /// 发送成功后登记待已读回执，并保持该会话订阅直到收到 `read`。
  /// 这样即使离开聊天页，对方标已读时也能促成本地状态更新。
  static Future<void> noteSent(String peerId) async {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty || peerId.isEmpty) return;
    _pendingReadPeers.add(peerId);
    if (_peerHandlers.containsKey(peerId)) return;
    final topic = _topic(me, peerId);
    if (RealtimeClient.isSubscribed(topic)) return;
    await RealtimeClient.subscribe(topic, (event, payload) {
      final from = '${payload['from'] ?? ''}';
      if (from.isEmpty || from == me) return;
      if (event != 'message' && event != 'read') return;
      if (event == 'read') {
        _pendingReadPeers.remove(peerId);
        final topic = _topicForCurrentAccount(peerId);
        if (topic != null) RealtimeClient.unsubscribe(topic);
      }
    });
  }

  static String? _topicForCurrentAccount(String peerId) {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty) return null;
    return _topic(me, peerId);
  }

  /// 向会话频道广播通知。正文不入负载，接收方收到后自行拉取 RPC。
  static Future<void> _notify(String peerId, String event) async {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty || peerId.isEmpty) return;
    await RealtimeClient.broadcast(
      RealtimeClient.chatTopic(me, peerId),
      event,
      <String, dynamic>{'from': me},
    );
  }

  /// 把对方发给我方（sender=peerId, receiver=我）的未读消息标记为已读。
  /// 接收方进入会话时调用；数据库实时写入 is_read=true。
  static Future<void> markRead(String peerId) async {
    final me = AuthStore.currentUserId;
    if (me == null || me.isEmpty || peerId.isEmpty) return;
    final spec = await _config();
    if (spec == null) return;
    final (key, bases) = spec;
    final payload = <String, Object?>{'p_me': me, 'p_other': peerId};
    for (final base in bases) {
      final raw = await _post('$base/rest/v1/rpc/chat_mark_read', key, payload);
      if (raw == null) continue;
      // 云端已标已读：本地同步把该好友发来的未读消息置为已读，
      // 不等下一轮拉取；对方客户端下次轮询也会看到 is_read=true，
      // 其「未读」标记随即消失。仅改当前会话，非选中好友不受影响。
      if (peerUserId == peerId) {
        final current = messages.value;
        final updated = <ChatMessage>[];
        var changed = false;
        for (final m in current) {
          if (!m.mine && !m.isRead) {
            updated.add(
              ChatMessage(
                id: m.id,
                sender: m.sender,
                receiver: m.receiver,
                content: m.content,
                isRead: true,
                createdAt: m.createdAt,
              ),
            );
            changed = true;
          } else {
            updated.add(m);
          }
        }
        if (changed) messages.value = List<ChatMessage>.unmodifiable(updated);
      }
      // 已读态落库后通知对方刷新其「发送已读」标记，无需等轮询。
      unawaited(_notify(peerId, 'read'));
      return;
    }
  }

  /// 低频轮询当前会话：同时感知新消息与「我发出且未读→已读」。
  ///
  /// 仅在列表真正变化时才写入 messages（新消息 / 已读态变化），不递增
  /// revision、不清空旧消息；无变化时保持同一列表实例，避免触发重建与滚动动画。
  static Future<bool> poll() async {
    final peer = peerUserId;
    final me = AuthStore.currentUserId;
    if (peer == null || peer.isEmpty || me == null || me.isEmpty) return false;
    final spec = await _config();
    if (spec == null) return false;
    final (key, bases) = spec;
    final payload = <String, Object?>{'p_me': me, 'p_other': peer};
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/chat_messages_get',
        key,
        payload,
        dedup: false,
      );
      if (raw == null) continue;
      final rows = raw['data'];
      if (rows is! List) continue;
      final latest = _parseMessages(rows);
      // 轮询期间若已切换会话，丢弃本次结果。
      if (peerUserId != peer) return false;
      final current = messages.value;
      var changed = latest.length != current.length;
      if (!changed) {
        for (var i = 0; i < latest.length; i++) {
          final a = latest[i];
          final b = current[i];
          if (a.id != b.id ||
              a.content != b.content ||
              a.isRead != b.isRead ||
              a.createdAt != b.createdAt) {
            changed = true;
            break;
          }
        }
      }
      if (changed) messages.value = List<ChatMessage>.unmodifiable(latest);
      return changed;
    }
    return false;
  }

  /// 发送一条消息；成功后重新拉取当前会话。服务端会校验令牌与禁言状态。
  static Future<ChatSendResult> send(String peerId, String content) async {
    final me = AuthStore.currentUserId;
    final token = AuthStore.token;
    final text = content.trim();
    if (me == null || me.isEmpty || token == null || token.isEmpty) {
      return const ChatSendResult(ok: false, error: 'unauthorized');
    }
    if (peerId.isEmpty || text.isEmpty) {
      return const ChatSendResult(ok: false, error: 'empty');
    }
    final spec = await _config();
    if (spec == null) {
      return const ChatSendResult(ok: false, error: 'network');
    }
    final (key, bases) = spec;
    final payload = <String, Object?>{
      'p_token': token,
      'p_sender': me,
      'p_receiver': peerId,
      'p_content': text,
    };
    for (final base in bases) {
      final raw = await _post('$base/rest/v1/rpc/chat_send', key, payload);
      if (raw == null) continue;
      if (raw['ok'] == true && raw['id'] != null) {
        // 关键：广播必须在本地刷新之前发出。原顺序先 await load()/noteSent()，
        // 两次 RPC 往返会让 message 通知晚于对方好友列表的 20 秒轮询到达，
        // 表现为「头像先出计数点、聊天区几秒后才出新消息」。
        // read 回执路径只有一次 RPC，故此前表现为实时——两条路径现在对齐。
        // 订阅登记先发起，确保对方回执 read 时本端已有监听器；本地列表刷新
        // 放到最后且不阻塞广播。
        unawaited(noteSent(peerId));
        unawaited(_notify(peerId, 'message'));
        unawaited(load(peerId));
        return const ChatSendResult(ok: true);
      }
      final error = '${raw['error'] ?? ''}';
      if (error == 'muted') {
        return ChatSendResult(
          ok: false,
          error: 'muted',
          remainingSeconds: (raw['remaining_seconds'] as num?)?.toInt() ?? 0,
        );
      }
      return ChatSendResult(ok: false, error: error.isEmpty ? 'failed' : error);
    }
    return const ChatSendResult(ok: false, error: 'network');
  }

  static Future<(String, List<String>)?> _config() async {
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return null;
      final bases = spec?.$2 ?? const <String>[];
      return (key, bases);
    } catch (_) {
      return null;
    }
  }

  /// [dedup] 默认开启（写操作防重复提交）；所有 chat_messages_get 读取必须
  /// 传 false：同一会话的请求体完全相同，若复用在途的旧请求，Realtime 事件
  /// 触发的刷新会拿到消息入库前的快照，导致新消息延迟到下一轮轮询才出现。
  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload, {
    bool dedup = true,
  }) async => ApiClient.postJson(
    url,
    payload,
    key: key,
    wrapList: true,
    dedup: dedup,
  );
}
