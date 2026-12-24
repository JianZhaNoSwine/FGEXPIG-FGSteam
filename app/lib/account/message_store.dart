import 'dart:async';

import 'package:flutter/foundation.dart';

import '../activities/task_reward_store.dart';
import '../currency/currency_store.dart';
import '../help/app_time.dart';
import '../shell/app_toast.dart';
import 'auth_store.dart';
import '../net/api_client.dart';

/// 一封个人邮件：字段与 541_others_message 一一对应。
/// 各 gift 为 null 代表该邮件不赠送对应项。
class MailItem {
  const MailItem({
    required this.id,
    required this.title,
    required this.content,
    required this.createdAt,
    this.giftStone,
    this.giftCoin,
    this.giftZhupian,
    this.giftMakeupCard,
    this.isRead = false,
  });

  final int id;
  final String title;
  final String content;
  final DateTime createdAt;
  final int? giftStone;
  final int? giftCoin;
  final int? giftZhupian;
  final int? giftMakeupCard;
  final bool isRead;

  /// 是否带附件。带附件时显示附件行与「领取」按钮；无附件时打开详情即自动已读。
  bool get hasAttachment =>
      (giftStone != null && giftStone! > 0) ||
      (giftCoin != null && giftCoin! > 0) ||
      (giftZhupian != null && giftZhupian! > 0) ||
      (giftMakeupCard != null && giftMakeupCard! > 0);
}

/// 当前登录用户的个人邮箱。令牌 RPC message_list / message_archive；
/// 切号立即换成该账号的邮件。
abstract final class MessageStore {
  static final ValueNotifier<List<MailItem>> items =
      ValueNotifier<List<MailItem>>(const <MailItem>[]);

  static String? _loadedFor;

  /// 顶栏 Message 标签的常亮提示：存在未读邮件即成立。
  static bool get hasAttention => items.value.any((item) => !item.isRead);

  static Future<void> load() => _load(force: false);

  /// 实时刷新：绕过「同账号只拉一次」短路，重新读取邮箱列表。
  static Future<void> refresh() => _load(force: true);

  static Future<void> _load({required bool force}) async {
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      _loadedFor = null;
      items.value = const <MailItem>[];
      return;
    }
    if (!force && _loadedFor == uid) return;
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
            giftZhupian: _nullableInt(row['gift_zhupian']),
            giftMakeupCard: _nullableInt(row['gift_makeup_card']),
            isRead: row['is_read'] == true,
          ),
        );
      }
    }
    _loadedFor = uid;
    items.value = List<MailItem>.unmodifiable(parsed);
  }

  /// 归档一封邮件：服务端单事务标记已读并发放附件，成功后本地同步。
  /// 有附件时由「领取」按钮触发；无附件时打开详情即自动归档。
  /// [silent] 用于自动归档：网络失败不弹打扰性提示，下次查看可重试。
  static Future<bool> archive(int id, {bool silent = false}) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      if (!silent) AppToasts.show('请先登录', '登录后才能归档邮件');
      return false;
    }
    final result = await _rpc('message_archive', <String, Object?>{
      'p_token': token,
      'p_id': id,
    });
    if (result == null || result['ok'] != true) {
      if (!silent) AppToasts.showError('归档失败', '请稍后重试');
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
        giftZhupian: old.giftZhupian,
        giftMakeupCard: old.giftMakeupCard,
        isRead: true,
      );
      items.value = List<MailItem>.unmodifiable(next);
    }
    if (hasAttachment) {
      unawaited(CurrencyStore.load());
      // 附件可能含补签卡：load() 按账号去重会早退，必须无条件刷新余额。
      unawaited(TaskRewardStore.refreshMakeupCards());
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
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return null;
      final bases = spec?.$2 ?? const <String>[];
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
  ) async => ApiClient.postJson(url, payload, key: key);
}
