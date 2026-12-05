import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../help/app_time.dart';

/// 单条活动日程（日期为业务日，UTC 日历日；切换点 UTC+0 20:00）。
class ScheduleItem {
  const ScheduleItem({required this.text, required this.date});

  final String text;
  final DateTime date;
}

/// 日程数据源：直接从云端 `221_library_schedules` 拉当前活动的完整日程。
/// 按当前活动分别拉取，无本地缓存，失败保留空值（不写假数据）。
abstract final class ScheduleStore {
  static final ValueNotifier<List<ScheduleItem>> items =
      ValueNotifier<List<ScheduleItem>>(const <ScheduleItem>[]);

  /// 当前已加载的活动 id，避免卡片切换时短暂显示上个活动的数据。
  static String? loadedActivityId;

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

      final path =
          'rest/v1/221_library_schedules?select=date,text,sort_order'
          '&activity_id=eq.${Uri.encodeComponent(activityId)}'
          '&order=sort_order.asc';
      for (final base in bases) {
        final raw = await _get('$base/$path', key);
        if (raw == null) continue;
        final list = <ScheduleItem>[];
        for (final row in raw) {
          final date = AppTime.parseBusinessDate('${row['date'] ?? ''}');
          if (date == null) continue;
          list.add(ScheduleItem(text: '${row['text'] ?? ''}', date: date));
        }
        loadedActivityId = activityId;
        items.value = list;
        return;
      }
    } catch (_) {
      // 云端失败：保留空值，界面显示空态，不写假数据。
    }
  }

  static Future<List<Map<String, dynamic>>?> _get(
    String url,
    String key,
  ) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(text);
      if (decoded is! List) return null;
      return decoded.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
