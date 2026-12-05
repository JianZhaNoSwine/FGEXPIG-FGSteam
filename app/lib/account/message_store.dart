import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../currency/currency_store.dart';
import '../help/app_time.dart';
import '../shell/app_toast.dart';
import 'auth_store.dart';

/// 一封个人邮件：字段与 541_others_message 一一对应。
/// giftStone / giftCoin 为 null 代表该邮件不赠送对应货币。
class MailItem {
  const MailItem({
    required this.id,
    required this.title,
    required this.content,
    required this.createdAt,
    this.giftStone,
    this.giftCoin,
    this.isRead = false,
  });

  final int id;
  final String title;
  final String content;
  final DateTime createdAt;
  final int? giftStone;
  final int? giftCoin;
  final bool isRead;

  /// 是否带附件。带附件时按钮显示「领取」并同时发放余额，否则显示「已读」。
  bool get hasAttachment =>
      (giftStone != null && giftStone! > 0) ||
      (giftCoin != null && giftCoin! > 0);
}

/// 当前登录用户的个人邮箱。令牌 RPC message_list / message_archive；
/// 切号立即换成该账号的邮件。
abstract final class MessageStore {
  static final ValueNotifier<List<MailItem>> items =
      ValueNotifier<List<MailItem>>(const <MailItem>[]);

  static String? _loadedFor;

  /// 顶栏 Message 标签的常亮提示：存在未读邮件即成立。
  static bool get hasAttention => items.value.any((item) => !item.isRead);

  static Future<void> load() async {
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      _loadedFor = null;
      items.value = const <MailItem>[];
      return;
    }
    if (_loadedFor == uid) return;
    final result = await _rpc('message_list', <String, Object?>{'p_token': token});
    if (result == null || result['ok'] != true) return;
    final raw = result['items'];
    final parsed = <MailItem>[];
    if (raw is List) {
      for (final row in raw) {
        if (row is! Map) continue;
        parsed.add(
          MailItem(
            id: int.tryParse('${row['id'] ?? ''}') ?? 0,
            title: '${row['title'] ?? ''}',
            content: '${row['content'] ?? ''}',
            createdAt:
                AppTime.parseCloudTime('${row['created_at'] ?? ''}') ??
                    DateTime.fromMillisecondsSinceEpoch(0),
            giftStone: _nullableInt(row['gift_stone']),
            giftCoin: _nullableInt(row['gift_coin']),
            isRead: row['is_read'] == true,
          ),
        );
      }
    }
    _loadedFor = uid;
    items.value = List<MailItem>.unmodifiable(parsed);
  }

  /// 归档一封邮件：服务端单事务标记已读并发放附件，成功后本地同步。
  /// 有无附件都走同一个按钮，服务端按 is_read 幂等。
  static Future<bool> archive(int id) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      AppToasts.show('请先登录', '登录后才能归档邮件');
      return false;
    }
    final result = await _rpc('message_archive', <String, Object?>{
      'p_token': token,
      'p_id': id,
    });
    if (result == null || result['ok'] != true) {
      AppToasts.showError('归档失败', '请稍后重试');
      return false;
    }
    final index = items.value.indexWhere((item) => item.id == id);
    final hasAttachment = index >= 0 && items.value[index].hasAttachment;
    String? mailTitle;
    if (index >= 0) {
      final next = List<MailItem>.from(items.value);
      final old = next[index];
      mailTitle = old.title;
      next[index] = MailItem(
        id: old.id,
        title: old.title,
        content: old.content,
        createdAt: old.createdAt,
        giftStone: old.giftStone,
        giftCoin: old.giftCoin,
        isRead: true,
      );
      items.value = List<MailItem>.unmodifiable(next);
    }
    if (hasAttachment) {
      unawaited(CurrencyStore.load());
      // 标题为「奖励已领取」，正文是邮件标题（云端数据，不参与翻译）。
      AppToasts.show(
        '奖励已领取',
        mailTitle ?? '',
        bodyTranslate: false,
      );
    }
    return true;
  }

  /// 账号切换/登出时清空缓存，下一页重新按身份拉取。
  static void reset() {
    _loadedFor = null;
    items.value = const <MailItem>[];
  }

  static int? _nullableInt(Object? value) {
    if (value == null) return null;
    if (value is num) return value.toInt();
    return int.tryParse('$value');
  }

  static Future<Map<String, dynamic>?> _rpc(
    String function,
    Map<String, Object?> payload,
  ) async {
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
      for (final base in bases) {
        final result = await _post('$base/rest/v1/rpc/$function', key, payload);
        if (result != null) return result;
      }
    } catch (_) {}
    return null;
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
      request.headers.set('Content-Type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(await utf8.decoder.bind(response).join());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
