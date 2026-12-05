import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 活动宣传图：数据库 `115_shop_awards`（id / activity_id / file / sort_order）。
/// 图片只读本地缓存 `%APPDATA%\FGSteam\resources\<活动代号>\awards\<名字>`。
class ActivityAward {
  const ActivityAward({
    required this.id,
    required this.activityId,
    required this.file,
    required this.sortOrder,
  });

  final int id;
  final String activityId;
  final String file;
  final int sortOrder;

  /// 官网 URL，交给 ActivityCache 解析成本地缓存路径。
  String get url =>
      'https://fgexpig.cc/resources/${Uri.encodeComponent(activityId)}'
      '/awards/${Uri.encodeComponent(file)}';
}

/// 宣传图读取：按活动 id 直接读 REST，公开可读，不落本地缓存。
abstract final class AwardStore {
  static final ValueNotifier<List<ActivityAward>> items =
      ValueNotifier<List<ActivityAward>>(const <ActivityAward>[]);

  static String _loadedId = '';

  /// 同一活动只拉一次；切换活动时先清空旧列表避免串图。
  static Future<void> load(String activityId) async {
    if (_loadedId == activityId && items.value.isNotEmpty) return;
    _loadedId = activityId;
    items.value = const <ActivityAward>[];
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
          'rest/v1/115_shop_awards'
          '?select=id,activity_id,file,sort_order'
          '&activity_id=eq.${Uri.encodeComponent(activityId)}'
          '&order=sort_order.asc,id.asc';
      for (final base in bases) {
        final rows = await _get('$base/$path', key);
        if (rows == null) continue;
        final list = <ActivityAward>[
          for (final row in rows)
            ActivityAward(
              id: int.tryParse('${row['id'] ?? 0}') ?? 0,
              activityId: '${row['activity_id'] ?? ''}',
              file: '${row['file'] ?? ''}',
              sortOrder: int.tryParse('${row['sort_order'] ?? 0}') ?? 0,
            ),
        ];
        items.value = List<ActivityAward>.unmodifiable(list);
        return;
      }
    } catch (_) {
      // 网络失败保持空列表，详情页显示空态，不造假数据。
    }
  }

  static Future<List<dynamic>?> _get(String uri, String key) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(uri));
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      final response = await request.close();
      if (response.statusCode != 200) return null;
      return jsonDecode(await utf8.decoder.bind(response).join())
          as List<dynamic>;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }
}
