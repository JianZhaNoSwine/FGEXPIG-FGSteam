import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../help/app_time.dart';
import 'auth_store.dart';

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
      );
      if (raw == null) continue;
      final rows = raw['data'];
      if (rows is! List) continue;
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
      // 仅当对方仍是本次请求的目标时写入，避免切会话时旧响应覆盖新会话。
      if (peerUserId != otherUserId) return;
      messages.value = List<ChatMessage>.unmodifiable(list);
      revision.value++;
      return;
    }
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
      return;
    }
  }

  /// 静默刷新已读状态：仅更新当前会话每条消息的 is_read，不重建会话、
  /// 不递增 revision。返回是否有变化。供发送方低频轮询感知「未读→已读」。
  static Future<bool> refreshReadState() async {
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
      );
      if (raw == null) continue;
      final rows = raw['data'];
      if (rows is! List) continue;
      final readById = <int, bool>{};
      for (final item in rows) {
        if (item is! Map) continue;
        final id = (item['id'] as num?)?.toInt() ?? 0;
        readById[id] =
            item['is_read'] == true || '${item['is_read']}' == 'true';
      }
      var changed = false;
      final updated = <ChatMessage>[];
      for (final m in messages.value) {
        final newRead = readById[m.id] ?? m.isRead;
        if (newRead != m.isRead) {
          updated.add(
            ChatMessage(
              id: m.id,
              sender: m.sender,
              receiver: m.receiver,
              content: m.content,
              isRead: newRead,
              createdAt: m.createdAt,
            ),
          );
          changed = true;
        } else {
          updated.add(m);
        }
      }
      // 轮询期间若已切换会话，丢弃本次结果。
      if (peerUserId != peer) return false;
      if (changed) messages.value = List<ChatMessage>.unmodifiable(updated);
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
        await load(peerId);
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
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) return null;
      final bases =
          <String>[
                (config['url'] as String? ?? '').trim(),
                (config['fallback_url'] as String? ?? '').trim(),
              ]
              .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
              .where((base) => base.isNotEmpty)
              .toList();
      return (key, bases);
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(Uri.parse(url));
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      // 必须显式 UTF-8：Dart HttpClient 在 application/json 未带 charset 时
      // 按 Latin-1 编码，request.write() 遇到中文会抛 "Contains invalid
      // characters"，这正是中文消息一直发不出去的根因。
      request.headers.set('Content-Type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return <String, dynamic>{'data': decoded};
      }
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
