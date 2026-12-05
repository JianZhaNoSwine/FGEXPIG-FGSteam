import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../account/auth_store.dart';
import 'currency.dart';

/// 货币余额：一行一个用户（云端 511_others_balance 宽表：user_id / coin / yuan / stone）；
/// 顶栏展示 coin + stone。
///
/// 读取链路：本地缓存（秒开）→ 云端 `my_currency`（按登录令牌取自己那行）→
/// 失败保留缓存。全部是真实数据，不做任何示例/假数据。
/// 未登录时清空余额，界面显示 0。
abstract final class CurrencyStore {
  /// 当前余额；界面订阅它即可。
  static final ValueNotifier<Map<Currency, int>> balances =
      ValueNotifier<Map<Currency, int>>(const <Currency, int>{});

  static int amountOf(Currency currency) => balances.value[currency] ?? 0;

  static String? get _appData {
    final dir = Platform.environment['APPDATA'];
    if (dir == null || dir.isEmpty) return null;
    return dir;
  }

  static File? get _cacheFile {
    final dir = _appData;
    return dir == null ? null : File('$dir\\FGSteam\\currency.json');
  }

  /// 启动或登录态变化时调用。
  static Future<void> load() async {
    final token = AuthStore.token;
    final userId = AuthStore.currentUserId;
    if (token == null || userId == null) {
      balances.value = const <Currency, int>{};
      return;
    }
    _readCache(userId);
    await _fetchRemote(token, userId);
  }

  /// 只应用属于当前账号的缓存，避免切号后短暂显示上一个号的余额。
  static void _readCache(String userId) {
    try {
      final file = _cacheFile;
      if (file == null || !file.existsSync()) return;
      final raw = jsonDecode(file.readAsStringSync());
      if (raw is! Map || '${raw['user'] ?? ''}' != userId) return;
      final parsed = <Currency, int>{
        for (final currency in Currency.all)
          currency: (raw[currency.code] as num?)?.toInt() ?? 0,
      };
      balances.value = parsed;
    } catch (_) {
      // 缓存坏掉就当没有。
    }
  }

  static void _writeCache(String userId, Map<Currency, int> values) {
    try {
      final file = _cacheFile;
      if (file == null) return;
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode(<String, Object?>{
          'user': userId,
          for (final entry in values.entries) entry.key.code: entry.value,
        }),
      );
    } catch (_) {
      // 写缓存失败不影响显示。
    }
  }

  static Future<void> _fetchRemote(String token, String userId) async {
    try {
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) return;

      final bases =
          <String>[
                (config['url'] as String? ?? '').trim(),
                (config['fallback_url'] as String? ?? '').trim(),
              ]
              .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
              .where((base) => base.isNotEmpty)
              .toList();

      for (final base in bases) {
        final result = await _post(
          '$base/rest/v1/rpc/my_currency',
          key,
          <String, Object?>{'p_token': token},
        );
        if (result == null || result['ok'] != true) continue;
        // 令牌被换号/失效时结果对不上，直接忽略。
        if ('${result['user_id'] ?? ''}' != userId) continue;
        final parsed = <Currency, int>{
          for (final currency in Currency.all)
            currency: (result[currency.code] as num?)?.toInt() ?? 0,
        };
        balances.value = parsed;
        _writeCache(userId, parsed);
        return;
      }
    } catch (_) {
      // 保留缓存值，不打断界面。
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
      request.headers.set('Content-Type', 'application/json');
      request.write(jsonEncode(payload));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(text);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
