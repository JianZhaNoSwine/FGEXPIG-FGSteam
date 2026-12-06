
import 'package:flutter/foundation.dart';

import 'auth_store.dart';
import '../net/api_client.dart';

/// 当前账号拥有的单个称号（`my_data.titles`）。
class TitleItem {
  const TitleItem({
    required this.id,
    required this.titleIndex,
    required this.level,
    required this.text,
  });

  final int id;
  final int titleIndex;
  final int level;
  final String text;
}

/// 称号列表数据层：只读 `my_data` 的 titles/equipped_user_title_id，
/// 选择后写 RPC `set_equipped_title(p_token, p_title_id)`（null = 自动佩戴）。
/// 不落本地缓存、不造假数据。
abstract final class TitleStore {
  /// 当前账号拥有的称号（按 title_index 排序，服务端已排好）。
  static final ValueNotifier<List<TitleItem>> titles =
      ValueNotifier<List<TitleItem>>(const <TitleItem>[]);

  /// 佩戴设置：null = 自动佩戴，非 null = user_titles.id。
  static final ValueNotifier<int?> equippedId = ValueNotifier<int?>(null);

  /// 写入进行中：点击后先乐观切换选中态并锁住列表，等云端确认后再返回好友列表。
  /// 仅作点击锁，不改变任何视觉表现。
  static bool switching = false;

  /// 刷新称号与佩戴设置。未登录时清空。
  static Future<void> load() async {
    switching = false;
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      titles.value = const <TitleItem>[];
      equippedId.value = null;
      return;
    }
    final spec = await _config();
    if (spec == null) return;
    final (key, bases) = spec;
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/my_data',
        key,
        <String, Object?>{'p_token': token},
      );
      if (raw == null || raw['ok'] != true) continue;
      final profile = raw['profile'];
      equippedId.value = profile is Map
          ? (profile['equipped_user_title_id'] as num?)?.toInt()
          : null;
      final rows = raw['titles'];
      final list = <TitleItem>[];
      if (rows is List) {
        for (final item in rows) {
          if (item is! Map) continue;
          final text = '${item['title_text'] ?? ''}'.trim();
          if (text.isEmpty) continue;
          list.add(
            TitleItem(
              id: (item['id'] as num?)?.toInt() ?? 0,
              titleIndex: (item['title_index'] as num?)?.toInt() ?? 0,
              level: (item['level'] as num?)?.toInt() ?? 0,
              text: text,
            ),
          );
        }
      }
      titles.value = list;
      return;
    }
  }

  /// 保存佩戴设置；[titleId] 为 null 表示自动佩戴。返回是否成功。
  static Future<bool> equip(int? titleId) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return false;
    final spec = await _config();
    if (spec == null) return false;
    final (key, bases) = spec;
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/set_equipped_title',
        key,
        <String, Object?>{'p_token': token, 'p_title_id': titleId},
      );
      if (raw == null || raw['ok'] != true) continue;
      equippedId.value = (raw['equipped_user_title_id'] as num?)?.toInt();
      return true;
    }
    return false;
  }

  static Future<(String, List<String>)?> _config() async {
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return null;
      final bases = spec?.$2 ?? const <String>[];
      return (key, bases);
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async => ApiClient.postJson(url, payload, key: key);
}
