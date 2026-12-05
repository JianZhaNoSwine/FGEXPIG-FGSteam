import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../account/auth_store.dart';
import '../currency/currency_store.dart';
import '../help/app_time.dart';

/// 猪币任务奖励：签到、奖励日志与特殊活动，全部走令牌 RPC。
/// 猪币即 511_others_balance.coin，签到发放由服务端按会员等级定价。
abstract final class TaskRewardStore {
  /// 最近签到：日期 -> 当日获得猪币。
  static final ValueNotifier<Map<DateTime, int>> signins =
      ValueNotifier<Map<DateTime, int>>(<DateTime, int>{});

  /// 最近奖励日志（服务端返回原始 jsonb 行）。
  static final ValueNotifier<List<Map<String, dynamic>>> logs =
      ValueNotifier<List<Map<String, dynamic>>>(<Map<String, dynamic>>[]);

  /// 进行中的特殊活动（服务端返回原始 jsonb 行）。
  static final ValueNotifier<List<Map<String, dynamic>>> events =
      ValueNotifier<List<Map<String, dynamic>>>(<Map<String, dynamic>>[]);

  static String? _loadedFor;

  /// 启动时 / 切号时拉取；同账号不重复请求。
  static Future<void> load() async {
    await _loadEvents();
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      _loadedFor = null;
      signins.value = <DateTime, int>{};
      logs.value = <Map<String, dynamic>>[];
      return;
    }
    if (_loadedFor == uid) return;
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

  /// 签到：成功返回 ok=true、amount 为本次发放猪币；失败返回服务端结果。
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
      await CurrencyStore.load();
    }
    return result;
  }

  static Future<void> _loadEvents() async {
    final result = await _rpc('special_events_list', <String, Object?>{});
    if (result == null || result['ok'] != true) return;
    events.value = _rows(result['events']);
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
