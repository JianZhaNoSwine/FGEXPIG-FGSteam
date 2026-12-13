import 'dart:async';

import 'package:flutter/foundation.dart';

import '../account/auth_store.dart';
import '../help/app_time.dart';
import '../net/api_client.dart';

/// 活动中心的一条活动记录：字段与 543_others_events 一一对应。
class EventItem {
  const EventItem({
    required this.id,
    required this.name,
    required this.startsAt,
    required this.endsAt,
    required this.template,
    this.readBy = const <String>[],
  });

  final int id;
  final String name;
  final DateTime startsAt;
  final DateTime endsAt;

  /// 活动类型标记（link/task/checkin/email）；原生渲染按活动名读数据文件。
  final String template;

  /// 云端 read_by 列：已读该活动的账户 id。
  final List<String> readBy;

  bool isActiveAt(DateTime now) =>
      !now.isBefore(startsAt) && now.isBefore(endsAt);

  bool isReadBy(String? userId) =>
      userId != null && userId.isNotEmpty && readBy.contains(userId);
}

/// 活动中心数据源。活动之间不重叠，因此同时最多只有一个进行中的活动。
abstract final class EventStore {
  static final ValueNotifier<List<EventItem>> items =
      ValueNotifier<List<EventItem>>(const <EventItem>[]);

  /// 分钟级时钟：顶栏未读提示与活动页时间条都据此刷新。
  static final ValueNotifier<int> clock = ValueNotifier<int>(0);

  static bool _loaded = false;
  static Timer? _clock;

  static void _ensureClock() {
    if (_clock != null) return;
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      clock.value++;
    });
  }

  static Future<void> load({bool force = false}) async {
    _ensureClock();
    if (_loaded && !force) return;
    final spec = await ApiClient.config();
    final key = spec?.$1 ?? '';
    if (key.isEmpty) return;
    final bases = spec?.$2 ?? const <String>[];
    for (final base in bases) {
      // 带 read_by 优先；云端尚未建该列导致 400 时回退，避免活动整页全空。
      var rows = await ApiClient.getRows(
        '$base/rest/v1/543_others_events'
        '?select=id,name,starts_at,ends_at,template,read_by&order=starts_at.asc',
        key,
      );
      rows ??= await ApiClient.getRows(
        '$base/rest/v1/543_others_events'
        '?select=id,name,starts_at,ends_at,template&order=starts_at.asc',
        key,
      );
      if (rows == null) continue;
      final parsed = <EventItem>[];
      for (final row in rows) {
        final starts = AppTime.parseCloudTime('${row['starts_at'] ?? ''}');
        final ends = AppTime.parseCloudTime('${row['ends_at'] ?? ''}');
        final name = '${row['name'] ?? ''}';
        if (starts == null || ends == null || name.isEmpty) continue;
        parsed.add(
          EventItem(
            id: int.tryParse('${row['id'] ?? ''}') ?? 0,
            name: name,
            startsAt: starts,
            endsAt: ends,
            template: '${row['template'] ?? 'link'}',
            readBy: _stringList(row['read_by']),
          ),
        );
      }
      _loaded = true;
      items.value = List<EventItem>.unmodifiable(parsed);
      return;
    }
  }

  /// 标记一条活动已读：令牌鉴权 RPC；成功后本地列表同步追加当前账户 id。
  static Future<bool> markRead(int id) async {
    final token = AuthStore.token;
    final uid = AuthStore.currentUserId;
    if (token == null || token.isEmpty || uid == null || uid.isEmpty) {
      return false;
    }
    final spec = await ApiClient.config();
    if (spec == null) return false;
    final payload = <String, Object?>{'p_token': token, 'p_id': id};
    for (final base in spec.$2) {
      final result = await ApiClient.postJson(
        '$base/rest/v1/rpc/event_mark_read',
        payload,
        key: spec.$1,
      );
      if (result == null || result['ok'] != true) continue;
      final current = items.value;
      final next = <EventItem>[];
      for (final item in current) {
        if (item.id == id) {
          final readers = <String>[...item.readBy];
          if (!readers.contains(uid)) readers.add(uid);
          next.add(
            EventItem(
              id: item.id,
              name: item.name,
              startsAt: item.startsAt,
              endsAt: item.endsAt,
              template: item.template,
              readBy: List<String>.unmodifiable(readers),
            ),
          );
        } else {
          next.add(item);
        }
      }
      items.value = List<EventItem>.unmodifiable(next);
      return true;
    }
    return false;
  }

  /// 当前时刻命中的活动；活动窗口不重叠，取第一个即可。
  static EventItem? active([DateTime? now]) {
    final at = now ?? DateTime.now();
    for (final item in items.value) {
      if (item.isActiveAt(at)) return item;
    }
    return null;
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const <String>[];
    return List<String>.unmodifiable(
      raw.whereType<Object?>().map((value) => '$value'),
    );
  }
}
