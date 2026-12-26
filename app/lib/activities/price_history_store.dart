import 'dart:async';

import 'package:flutter/foundation.dart';

import '../account/auth_store.dart';
import '../help/app_time.dart';
import '../i18n/i18n.dart';
import '../net/api_client.dart';

/// 181_shop_pricehistory 一条打折日志：与原名 112_shop_price 通过 price_id 硬关联。
class PriceHistoryEntry {
  const PriceHistoryEntry({
    required this.priceId,
    required this.activityId,
    required this.kind,
    required this.name,
    required this.discount,
    required this.startDate,
    required this.endDate,
  });

  final int priceId;
  final String activityId;
  final String kind;
  final String name;
  final int discount;
  final DateTime startDate;
  final DateTime endDate;
}

/// 商店打折历史：全量读公开只读表 181_shop_pricehistory（约 30 行），
/// 同时持有「展开/收起」开关、251 入库日期与折线图悬停明细。
abstract final class PriceHistoryStore {
  static final ValueNotifier<List<PriceHistoryEntry>> entries =
      ValueNotifier<List<PriceHistoryEntry>>(const <PriceHistoryEntry>[]);

  static final ValueNotifier<bool> expanded = ValueNotifier<bool>(false);

  /// 当前账号 251 入库日期：key = activityId + '\u0000' + versionName。
  static final ValueNotifier<Map<String, DateTime>> ownedAt =
      ValueNotifier<Map<String, DateTime>>(const <String, DateTime>{});

  /// 折线图悬停时送窗口左下角信息条的明细。
  static final ValueNotifier<String> hoverDetail = ValueNotifier<String>('');

  /// Android 详情信息卡的四个结构化数据：日期 / 原价 / 价格 / 折扣。
  static final ValueNotifier<List<String>> hoverFields =
      ValueNotifier<List<String>>(const <String>[]);

  /// 当前显示竖线的购买卡 key 与横坐标：全页最多一条竖线，切换卡片自动转移。
  static final ValueNotifier<String?> hoverOwner = ValueNotifier<String?>(null);
  static final ValueNotifier<double?> hoverX = ValueNotifier<double?>(null);

  static String itemKey({
    required String activityId,
    required String kind,
    required String name,
  }) => '$activityId\u0000$kind\u0000$name';

  /// 每张商品卡片各自独立的折线图时间范围：ALL / 2Y / 1Y（默认） / 6M。
  /// key = activityId + '\u0000' + kind + '\u0000' + versionName。
  static final Map<String, ValueNotifier<String>> _ranges =
      <String, ValueNotifier<String>>{};

  static ValueNotifier<String> rangeFor({
    required String activityId,
    required String kind,
    required String name,
  }) =>
      _ranges.putIfAbsent(
        '$activityId\u0000$kind\u0000$name',
        () => ValueNotifier<String>('1Y'),
      );

  static bool _loaded = false;
  static bool _loading = false;
  static bool _ownedLoaded = false;
  static String _ownedForUser = '';

  static String ownedKey(String activityId, String name) =>
      '$activityId\u0000$name';

  static List<PriceHistoryEntry> forItem({
    required String activityId,
    required String kind,
    required String name,
  }) {
    return entries.value
        .where(
          (e) =>
              e.activityId == activityId &&
              e.kind == kind &&
              e.name == name,
        )
        .toList()
      ..sort((a, b) => a.startDate.compareTo(b.startDate));
  }

  /// 史低判定：只用「今日之前已结束」的折扣作为历史，与本次折扣比较。
  /// 新史低 = 首次出现的最低折扣；平史低 = 与之前最低折扣持平；非史低 = 历史有更低。
  static String historicalLowLabel({
    required String activityId,
    required String kind,
    required String name,
    required int? currentDiscount,
  }) {
    if (currentDiscount == null || currentDiscount <= 0) return '';
    final today = AppTime.businessDay();
    var maxPrev = 0;
    for (final e in forItem(
      activityId: activityId,
      kind: kind,
      name: name,
    )) {
      if (e.endDate.isBefore(today) && e.discount > maxPrev) {
        maxPrev = e.discount;
      }
    }
    if (currentDiscount > maxPrev) return I18n.tr('新史低');
    if (currentDiscount == maxPrev) return I18n.tr('平史低');
    return I18n.tr('非史低');
  }

  static DateTime? ownedDate(String activityId, String name) =>
      ownedAt.value[ownedKey(activityId, name)];

  /// 切页/退出时清掉竖线与信息区四数据。
  static void clearHover() {
    hoverOwner.value = null;
    hoverX.value = null;
    hoverDetail.value = '';
    hoverFields.value = const <String>[];
  }

  static Future<void> toggle() async {
    // 切换显示状态时立即清空悬停明细，避免收起后左下角残留折扣信息。
    clearHover();
    expanded.value = !expanded.value;
    if (expanded.value) {
      unawaited(load());
      unawaited(loadOwnedDates());
    }
  }

  static Future<void> load({bool force = false}) async {
    if (_loaded || _loading) return;
    if (!force && entries.value.isNotEmpty) return;
    _loading = true;
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return;
      for (final base in spec?.$2 ?? const <String>[]) {
        final rows = await ApiClient.getRows(
          '$base/rest/v1/181_shop_pricehistory?select=price_id,activity_id,kind,name,discount,start_date,end_date&order=start_date.asc,id.asc',
          key,
        );
        if (rows == null || rows.isEmpty) continue;
        final parsed = <PriceHistoryEntry>[];
        for (final row in rows) {
          final start = DateTime.tryParse('${row['start_date'] ?? ''}');
          final end = DateTime.tryParse('${row['end_date'] ?? ''}');
          if (start == null || end == null) continue;
          parsed.add(
            PriceHistoryEntry(
              priceId: int.tryParse('${row['price_id'] ?? 0}') ?? 0,
              activityId: '${row['activity_id'] ?? ''}',
              kind: '${row['kind'] ?? ''}',
              name: '${row['name'] ?? ''}',
              discount: int.tryParse('${row['discount'] ?? 0}') ?? 0,
              startDate: DateTime.utc(start.year, start.month, start.day),
              endDate: DateTime.utc(end.year, end.month, end.day),
            ),
          );
        }
        if (parsed.isEmpty) continue;
        entries.value = List<PriceHistoryEntry>.unmodifiable(parsed);
        _loaded = true;
        return;
      }
    } catch (_) {
      // 失败保持空列表，不造假数据。
    } finally {
      _loading = false;
    }
  }

  static Future<void> loadOwnedDates({bool force = false}) async {
    final uid = AuthStore.currentUserId ?? '';
    if (uid.isEmpty) return;
    if (!force && _ownedLoaded && _ownedForUser == uid) return;
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return;
      final encoded = Uri.encodeComponent(uid);
      for (final base in spec?.$2 ?? const <String>[]) {
        final rows = await ApiClient.getRows(
          '$base/rest/v1/251_library_entries?select=activity_id,version_name,created_at&user_id=eq.$encoded',
          key,
        );
        if (rows == null) continue;
        final map = <String, DateTime>{};
        for (final row in rows) {
          final raw = '${row['created_at'] ?? ''}';
          final parsed = DateTime.tryParse(raw);
          if (parsed == null) continue;
          final activity = '${row['activity_id'] ?? ''}';
          final version = '${row['version_name'] ?? ''}';
          if (activity.isEmpty || version.isEmpty) continue;
          map[ownedKey(activity, version)] =
              DateTime.utc(parsed.year, parsed.month, parsed.day);
        }
        ownedAt.value = Map<String, DateTime>.unmodifiable(map);
        _ownedLoaded = true;
        _ownedForUser = uid;
        return;
      }
    } catch (_) {
      // 失败保持空映射。
    }
  }
}
