import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 单个活动的奖杯成就统计（全站数据，不区分账号）。
class TrophyCounts {
  const TrophyCounts({this.cai = 0, this.yin = 0, this.tong = 0, this.jin = 0});

  final int cai;
  final int yin;
  final int tong;
  final int jin;

  static const TrophyCounts empty = TrophyCounts();

  /// 四种奖杯全为 0 即「没有奖杯」。
  bool get hasAny => cai > 0 || jin > 0 || yin > 0 || tong > 0;

  int of(String key) => switch (key) {
    '彩杯' => cai,
    '银杯' => yin,
    '铜杯' => tong,
    '金杯' => jin,
    _ => 0,
  };
}

/// 奖杯统计数据源：只读 RPC `activity_trophy_counts(activity_id)`。
/// 按当前活动拉取；无本地缓存，失败保留空值（不写假数据）。
abstract final class TrophyStore {
  static final ValueNotifier<TrophyCounts> counts = ValueNotifier<TrophyCounts>(
    TrophyCounts.empty,
  );

  /// 当前已加载的活动 id，避免卡片切换时短暂显示上个活动的数据。
  static String? loadedActivityId;

  /// 指定活动是否已有奖杯。未加载/加载失败时按「没有」处理，
  /// 由卡片和提示条共用作空态与禁用展开的统一判定。
  static bool hasTrophies(String activityId) =>
      loadedActivityId == activityId && counts.value.hasAny;

  static Future<void> load(String activityId) async {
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
        final raw = await _post(
          '$base/rest/v1/rpc/activity_trophy_counts',
          key,
          <String, Object?>{'p_activity_id': activityId},
        );
        if (raw == null) continue;
        loadedActivityId = activityId;
        counts.value = TrophyCounts(
          cai: _intOf(raw['彩杯']),
          yin: _intOf(raw['银杯']),
          tong: _intOf(raw['铜杯']),
          jin: _intOf(raw['金杯']),
        );
        return;
      }
    } catch (_) {
      // 云端失败：保留空值，界面显示 0，不写假数据。
    }
  }

  static int _intOf(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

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
