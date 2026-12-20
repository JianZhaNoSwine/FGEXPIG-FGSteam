
import 'package:flutter/foundation.dart';

import '../account/auth_store.dart';
import '../account/member_store.dart';
import '../currency/currency_store.dart';
import '../help/app_time.dart';
import '../net/api_client.dart';

/// 猪币任务奖励：签到与奖励日志，全部走令牌 RPC。
/// 猪币即 511_others_balance.coin，签到发放由服务端按会员等级定价。
abstract final class TaskRewardStore {
  /// 最近签到：日期 -> 当日获得猪币。
  static final ValueNotifier<Map<DateTime, int>> signins =
      ValueNotifier<Map<DateTime, int>>(<DateTime, int>{});

  /// 最近奖励日志（服务端返回原始 jsonb 行）。
  static final ValueNotifier<List<Map<String, dynamic>>> logs =
      ValueNotifier<List<Map<String, dynamic>>>(<Map<String, dynamic>>[]);

  /// 当前账号剩余补签卡（511_others_balance.makeup_card）。
  static final ValueNotifier<int> makeupCards = ValueNotifier<int>(0);

  /// 当前最大连续签到天数（含昨日今日，服务端按业务日实时计算）。
  static final ValueNotifier<int> streakDays = ValueNotifier<int>(0);

  static String? _loadedFor;

  /// 启动时 / 切号时拉取；同账号不重复请求。
  static Future<void> load() async {
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      _loadedFor = null;
      signins.value = <DateTime, int>{};
      logs.value = <Map<String, dynamic>>[];
      makeupCards.value = 0;
      streakDays.value = 0;
      return;
    }
    if (_loadedFor == uid) return;
    await refreshMakeupCards();
    final streakResult = await _rpc('my_streak', <String, Object?>{
      'p_token': token,
    });
    if (streakResult != null && streakResult['ok'] == true) {
      streakDays.value = _asInt(streakResult['streak']);
    }
    final result = await _rpc('my_coin_rewards', <String, Object?>{
      'p_token': token,
    });
    if (result == null || result['ok'] != true) return;
    _loadedFor = uid;
    final next = <DateTime, int>{};
    for (final row in _rows(result['signins'])) {
      final date = _parseDate(row['date']);
      if (date == null) continue;
      next[date] = _asInt(row['amount']);
    }
    signins.value = next;
    logs.value = _rows(result['logs']);
  }

  /// 领取任务奖励：按 task_type + 真实显示名找到未领取日志，服务端发放猪币
  /// 并把 claimed 置 true。成功后本地同步标记并刷新余额。
  static Future<Map<String, dynamic>?> claim(
    String type,
    String reference,
  ) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': 'unauthorized'};
    }
    final result = await _rpc('claim_coin_reward', <String, Object?>{
      'p_token': token,
      'p_task_type': type,
      'p_reference': reference,
    });
    if (result != null && result['ok'] == true) {
      logs.value = [
        for (final row in logs.value)
          if ('${row['type']}' == type &&
              '${row['reference'] ?? ''}' == reference)
            <String, dynamic>{...row, 'claimed': true}
          else
            row,
      ];
      await CurrencyStore.load();
    }
    return result;
  }

  /// 补签/补做历史任务：按任务类型消耗 1~5 张补签卡，服务端同时写签到/奖励日志并发币。
  /// 成功后本地同步卡数、签到表与奖励日志，再刷新余额。
  static Future<Map<String, dynamic>?> useMakeupCard(
    String type,
    String reference,
    int amount,
    int cost,
  ) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': 'unauthorized'};
    }
    final result = await _rpc('use_makeup_card', <String, Object?>{
      'p_token': token,
      'p_task_type': type,
      'p_reference': reference,
      'p_amount': amount,
      'p_cost': cost,
    });
    if (result != null && result['ok'] == true) {
      makeupCards.value = _asInt(result['cards']);
      if (type == 'signin') {
        final date = _dateFromSigninRef(reference);
        if (date != null) {
          signins.value = <DateTime, int>{
            ...signins.value,
            date: _asInt(result['amount']),
          };
        }
      } else {
        logs.value = <Map<String, dynamic>>[
          <String, dynamic>{
            'type': type,
            'amount': _asInt(result['amount']),
            'at': DateTime.now().toUtc().toIso8601String(),
            'claimed': true,
            'reference': reference,
          },
          ...logs.value,
        ];
      }
      await refreshStreak();
      await CurrencyStore.load();
    }
    return result;
  }

  /// 无条件刷新补签卡余额：邮件领取附件、猪片商店兑换补签卡等外部发放后调用。
  /// 与 load() 的账号去重不同，这里每次都向服务端取真实值，避免数量不更新。
  static Future<void> refreshMakeupCards() async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return;
    final result = await _rpc('my_makeup_cards', <String, Object?>{
      'p_token': token,
    });
    if (result != null && result['ok'] == true) {
      makeupCards.value = _asInt(result['count']);
    }
  }

  /// 刷新连签天数：进入任务页、签到/补签后调用。
  /// 服务端按业务日实时计算，「今天过了才归 0」的宽限也由此反映。
  static Future<void> refreshStreak() async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return;
    final result = await _rpc('my_streak', <String, Object?>{'p_token': token});
    if (result != null && result['ok'] == true) {
      streakDays.value = _asInt(result['streak']);
    }
  }

  /// `signin-<user_id>-YYYY-MM-DD` → 业务日期。
  static DateTime? _dateFromSigninRef(String reference) {
    final parts = reference.split('-');
    if (parts.length != 5 || parts.first != 'signin') return null;
    final y = int.tryParse(parts[2]);
    final m = int.tryParse(parts[3]);
    final d = int.tryParse(parts[4]);
    if (y == null || m == null || d == null) return null;
    return DateTime.utc(y, m, d);
  }

  /// 签到：成功返回 ok=true、amount 为本次发放猪币；失败返回服务端结果。
  /// 签到日志在点击后由服务端生成，claimed 必为 true。
  static Future<Map<String, dynamic>?> signin() async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': 'unauthorized'};
    }
    final result = await _rpc('coin_signin', <String, Object?>{
      'p_token': token,
    });
    if (result != null && result['ok'] == true) {
      final date = _parseDate(result['date']);
      if (date != null && _asInt(result['amount']) > 0) {
        signins.value = <DateTime, int>{
          ...signins.value,
          date: _asInt(result['amount']),
        };
      }
      await refreshStreak();
      await CurrencyStore.load();
      // 会员档位/签到天数/游玩局数来自 351 表的 my_member RPC，签到后必须
      // 无条件重拉，否则任务页第 5 张「升级」卡的签到天数停在旧值。
      await MemberStore.refreshStats();
    }
    return result;
  }

  static List<Map<String, dynamic>> _rows(Object? value) {
    if (value is! List) return <Map<String, dynamic>>[];
    return value.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  static int _asInt(Object? value) {
    if (value is num) return value.round();
    return int.tryParse('$value') ?? 0;
  }

  static DateTime? _parseDate(Object? value) {
    if (value == null) return null;
    return AppTime.parseBusinessDate('$value');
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
    } catch (_) {
      // 失败交给调用方统一提示。
    }
    return null;
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async => ApiClient.postJson(url, payload, key: key);
}
