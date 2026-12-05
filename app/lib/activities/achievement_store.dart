import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 单个成就明细（来自只读表 211_library_achievements）。
class AchievementItem {
  const AchievementItem({
    required this.groupName,
    required this.name,
    required this.description,
    required this.rarity,
    required this.earned,
    required this.sortOrder,
  });

  final String groupName;
  final String name;
  final String description;
  final String rarity;
  final bool earned;
  final int sortOrder;

  factory AchievementItem.fromJson(Map<String, dynamic> json) =>
      AchievementItem(
        groupName: (json['group_name'] as String?) ?? '',
        name: (json['name'] as String?) ?? '',
        description: (json['description'] as String?) ?? '',
        rarity: (json['rarity'] as String?) ?? '',
        earned: '${json['earned'] ?? ''}'.toLowerCase() == 'true',
        sortOrder: json['sort_order'] is num
            ? (json['sort_order'] as num).toInt()
            : int.tryParse('${json['sort_order']}') ?? 0,
      );
}

/// 成就明细数据源：只读表 211_library_achievements（public read，anon 可读）。
/// 按当前活动实时拉取；无本地缓存，失败保留空值（不写假数据）。
abstract final class AchievementStore {
  static final ValueNotifier<List<AchievementItem>> items =
      ValueNotifier<List<AchievementItem>>(const <AchievementItem>[]);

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

      for (final base in bases) {
        final raw = await _get(
          '$base/rest/v1/211_library_achievements',
          key,
          activityId,
        );
        if (raw == null) continue;
        loadedActivityId = activityId;
        items.value = raw
            .map((e) => AchievementItem.fromJson(e))
            .toList(growable: false);
        return;
      }
    } catch (_) {
      // 云端失败：保留空值，界面显示空态，不写假数据。
    }
  }

  static Future<List<Map<String, dynamic>>?> _get(
    String url,
    String key,
    String activityId,
  ) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse(url).replace(
        queryParameters: <String, String>{
          'select': 'group_name,name,description,rarity,earned,sort_order',
          'activity_id': 'eq.$activityId',
          'order': 'sort_order',
        },
      );
      final request = await client.getUrl(uri);
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(text);
      return decoded is List
          ? decoded.whereType<Map<String, dynamic>>().toList(growable: false)
          : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
