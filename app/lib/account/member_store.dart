import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../currency/currency_store.dart';
import '../help/app_time.dart';
import '../shell/app_toast.dart';
import 'auth_store.dart';

/// 会员档位与时长（与云端 351_commu_vip.member_level 口径一致）。
enum MemberTier { bronze, silver, gold }

enum MemberDuration { month, quarter, year }

/// 会员套餐：价格单位为猪石，与服务端 member_purchase 的定价表一致。
class MemberPlan {
  const MemberPlan({
    required this.tier,
    required this.name,
    required this.code,
    required this.benefits,
    required this.prices,
  });

  final MemberTier tier;
  final String name;
  final String code;
  final String benefits;
  final Map<MemberDuration, int> prices;
}

/// 会员：读取当前账号到期时间，令牌 RPC 购买（服务端定价并扣猪石）。
abstract final class MemberStore {
  static const List<MemberPlan> plans = <MemberPlan>[
    MemberPlan(
      tier: MemberTier.bronze,
      name: '青铜会员',
      code: 'bronze',
      benefits: '5%悬赏增益',
      prices: <MemberDuration, int>{
        MemberDuration.month: 990,
        MemberDuration.quarter: 2490,
        MemberDuration.year: 8990,
      },
    ),
    MemberPlan(
      tier: MemberTier.silver,
      name: '白银会员',
      code: 'silver',
      benefits: '10%悬赏增益/随机黑胶会员',
      prices: <MemberDuration, int>{
        MemberDuration.month: 1990,
        MemberDuration.quarter: 4990,
        MemberDuration.year: 17990,
      },
    ),
    MemberPlan(
      tier: MemberTier.gold,
      name: '黄金会员',
      code: 'gold',
      benefits: '20%悬赏增益/随机黑胶会员/月度专属红包',
      prices: <MemberDuration, int>{
        MemberDuration.month: 2990,
        MemberDuration.quarter: 6990,
        MemberDuration.year: 24990,
      },
    ),
  ];

  /// 当前账号会员到期时间；null 表示暂无会员。
  static final ValueNotifier<DateTime?> expiresAt = ValueNotifier<DateTime?>(
    null,
  );

  /// 当前账号会员档位；null 表示暂无会员。只有该档位展示真实到期时间。
  static final ValueNotifier<MemberTier?> currentTier =
      ValueNotifier<MemberTier?>(null);

  /// 会员升级统计：累计签到天数与当月游玩局数（来自 351_commu_vip）。
  /// 任务页「升级活动」进度条直接读取，不在客户端累计或造假。
  static final ValueNotifier<int> checkinDays = ValueNotifier<int>(0);
  static final ValueNotifier<int> playCount = ValueNotifier<int>(0);

  static String? _loadedFor;

  static MemberPlan planOf(MemberTier tier) =>
      plans.firstWhere((plan) => plan.tier == tier);

  static String codeOf(MemberTier tier) => planOf(tier).code;

  static String labelOf(MemberDuration duration) => switch (duration) {
    MemberDuration.month => '月付',
    MemberDuration.quarter => '季付',
    MemberDuration.year => '年付',
  };

  static int daysOf(MemberDuration duration) => switch (duration) {
    MemberDuration.month => 30,
    MemberDuration.quarter => 90,
    MemberDuration.year => 365,
  };

  static int priceOf(MemberTier tier, MemberDuration duration) =>
      planOf(tier).prices[duration] ?? 0;

  /// 档位次序：普通（或未生效）=0 / 青铜=1 / 白银=2 / 黄金=3，
  /// 与服务端 member_purchase 的 v_cur_rank / v_target_rank 口径一致。
  static int rankOf(MemberTier? tier) => switch (tier) {
    MemberTier.bronze => 1,
    MemberTier.silver => 2,
    MemberTier.gold => 3,
    _ => 0,
  };

  /// 当前生效档位：会员已过期视为普通（服务端同样按到期时间判定次序）。
  static MemberTier? effectiveTier(MemberTier? tier, DateTime? expiresAt) {
    if (tier == null || expiresAt == null) return null;
    return expiresAt.isAfter(DateTime.now()) ? tier : null;
  }

  /// 启动时 / 切号时读取；同账号不重复请求。
  static Future<void> load() async {
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      _loadedFor = null;
      expiresAt.value = null;
      currentTier.value = null;
      checkinDays.value = 0;
      playCount.value = 0;
      return;
    }
    if (_loadedFor == uid) return;
    final result = await _rpc('my_member', <String, Object?>{'p_token': token});
    if (result == null || result['ok'] != true) {
      AppToasts.showDataFailure('会员信息');
      return;
    }
    _loadedFor = uid;
    expiresAt.value = _parseDate(result['member_expires_at']);
    currentTier.value = _tierFromCode(result['member_level']);
    checkinDays.value = _asInt(result['checkin_days']);
    playCount.value = _asInt(result['play_count']);
  }

  /// 购买套餐：扣猪石与发放会员均由服务端单次事务完成。
  static Future<Map<String, dynamic>?> purchase({
    required MemberTier tier,
    required MemberDuration duration,
  }) async {
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': 'unauthorized'};
    }
    final reference =
        'fgsteam-member-$uid-${DateTime.now().microsecondsSinceEpoch}';
    final result = await _rpc('member_purchase', <String, Object?>{
      'p_token': token,
      'p_level': codeOf(tier),
      'p_days': daysOf(duration),
      'p_reference': reference,
    });
    if (result != null && result['ok'] == true) {
      expiresAt.value = _parseDate(result['expires_at']);
      currentTier.value = _tierFromCode(result['level'] ?? codeOf(tier));
      await CurrencyStore.load();
    }
    return result;
  }

  static int _asInt(Object? value) {
    if (value is num) return value.round();
    return int.tryParse('$value') ?? 0;
  }

  static MemberTier? _tierFromCode(Object? value) {
    final code = '$value';
    for (final plan in plans) {
      if (plan.code == code) return plan.tier;
    }
    return null;
  }

  static DateTime? _parseDate(Object? value) {
    if (value == null) return null;
    return AppTime.parseCloudTime('$value');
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
    } catch (_) {
      // 失败交给调用方统一提示。
    }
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
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(await utf8.decoder.bind(response).join());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
