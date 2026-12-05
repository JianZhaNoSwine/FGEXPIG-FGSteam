import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../help/app_time.dart';

/// 商品详情页购买卡片：一个版本一条，数据直读 shop_items（kind=version），
/// 不复用首页的「展示版本」聚合结果，避免名称/价格/折扣串版。
class PurchaseItem {
  const PurchaseItem({
    required this.id,
    required this.activityId,
    required this.versionName,
    required this.price,
    required this.discountPercent,
    required this.sortOrder,
    required this.contents,
    required this.isDlc,
  });

  final int id;
  final String activityId;
  final String versionName;
  final String price;
  final int? discountPercent;
  final int sortOrder;

  /// 该版本包含的内容名（shop_item_contents），用于判断是否已被库中版本覆盖。
  final List<String> contents;

  /// 是否为 DLC：DLC 购买卡文本不重复活动名（只写「购买 DLC名」）。
  final bool isDlc;
}

/// 测评：activity_reviews 一行一卡。重制与原版已在该表合并（重制文本在上、
/// 原版在下、分数取均分），source 标记本体或所属 DLC。
class ReviewItem {
  const ReviewItem({
    required this.id,
    required this.source,
    required this.reviewer,
    required this.text,
    required this.score,
    required this.sortOrder,
  });

  final int id;
  final String source;
  final String reviewer;
  final String text;
  final String score;
  final int sortOrder;
}

/// 商品详情页数据层：购买版本 + 活动名 + 测评，全部实时读云端，不落缓存。
abstract final class StoreDetailData {
  static final ValueNotifier<String> name = ValueNotifier<String>('');
  static final ValueNotifier<String> englishName = ValueNotifier<String>('');
  static final ValueNotifier<List<PurchaseItem>> purchases =
      ValueNotifier<List<PurchaseItem>>(const <PurchaseItem>[]);

  /// 本活动的 DLC 购买项（与版本同款四态按钮）。
  static final ValueNotifier<List<PurchaseItem>> dlcs =
      ValueNotifier<List<PurchaseItem>>(const <PurchaseItem>[]);

  /// 活动是否已推出：发行日期已过或就是今天。无法解析（如「已公告」）视为未推出。
  static final ValueNotifier<bool> isReleased = ValueNotifier<bool>(true);

  static final ValueNotifier<List<ReviewItem>> reviews =
      ValueNotifier<List<ReviewItem>>(const <ReviewItem>[]);

  static String _loadedId = '';

  static Future<void> load(String activityId) async {
    if (_loadedId == activityId) return;
    _loadedId = activityId;
    name.value = '';
    englishName.value = '';
    purchases.value = const <PurchaseItem>[];
    dlcs.value = const <PurchaseItem>[];
    isReleased.value = true;
    reviews.value = const <ReviewItem>[];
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

      final encoded = Uri.encodeComponent(activityId);
      for (final base in bases) {
        final activityRows = await _get(
          '$base/rest/v1/111_shop_activities?select=name,english_name,release_date'
          '&id=eq.$encoded',
          key,
        );
        if (activityRows == null || activityRows.isEmpty) continue;

        final versionRows = await _get(
          '$base/rest/v1/112_shop_price?select=id,activity_id,name,price,discount,sort_order'
          '&activity_id=eq.$encoded&kind=eq.version&order=sort_order.asc,id.asc',
          key,
        );
        final dlcRows = await _get(
          '$base/rest/v1/112_shop_price?select=id,activity_id,name,price,discount,sort_order'
          '&activity_id=eq.$encoded&kind=eq.dlc&order=sort_order.asc,id.asc',
          key,
        );
        final reviewRows = await _get(
          '$base/rest/v1/116_shop_reviews?select=id,activity_id,source,reviewer,score,text'
          '&activity_id=eq.$encoded&order=id.asc',
          key,
        );

        // 版本/DLC 所含内容：用于判定「已包含」（库中已有版本覆盖其全部内容）。
        final itemIds = <int>[
          if (versionRows != null)
            for (final row in versionRows)
              int.tryParse('${(row as Map)['id'] ?? 0}') ?? 0,
          if (dlcRows != null)
            for (final row in dlcRows)
              int.tryParse('${(row as Map)['id'] ?? 0}') ?? 0,
        ];
        final contentsById = <int, List<String>>{};
        if (itemIds.isNotEmpty) {
          final contentRows = await _get(
            '$base/rest/v1/113_shop_content?select=shop_item_id,content_name'
            '&shop_item_id=in.(${itemIds.join(',')})'
            '&order=shop_item_id.asc,sort_order.asc',
            key,
          );
          if (contentRows != null) {
            for (final row in contentRows) {
              final id =
                  int.tryParse('${(row as Map)['shop_item_id'] ?? 0}') ?? 0;
              contentsById
                  .putIfAbsent(id, () => <String>[])
                  .add('${row['content_name'] ?? ''}');
            }
          }
        }

        final first = activityRows.first as Map;
        name.value = '${first['name'] ?? ''}';
        englishName.value = '${first['english_name'] ?? ''}';
        final release = _parseRelease('${first['release_date'] ?? ''}');
        final today = AppTime.businessDay();
        // 无法解析日期（如「已公告」）一律按未推出处理。
        isReleased.value = release != null && !release.isAfter(today);

        PurchaseItem buildPurchase(Map row, {required bool isDlc}) =>
            PurchaseItem(
              id: int.tryParse('${row['id'] ?? 0}') ?? 0,
              activityId: '${row['activity_id'] ?? ''}',
              versionName: '${row['name'] ?? ''}',
              price: '${row['price'] ?? ''}',
              discountPercent: _discountOf('${row['discount'] ?? ''}'),
              sortOrder: int.tryParse('${row['sort_order'] ?? 0}') ?? 0,
              contents:
                  contentsById[int.tryParse('${row['id'] ?? 0}') ?? 0] ??
                  const <String>[],
              isDlc: isDlc,
            );

        purchases.value = [
          if (versionRows != null)
            for (final row in versionRows)
              buildPurchase(row as Map, isDlc: false),
        ];
        dlcs.value = [
          if (dlcRows != null)
            for (final row in dlcRows) buildPurchase(row as Map, isDlc: true),
        ];

        final sortedReviews = <ReviewItem>[
          if (reviewRows != null)
            for (final row in reviewRows)
              ReviewItem(
                id: int.tryParse('${(row as Map)['id'] ?? 0}') ?? 0,
                source: '${row['source'] ?? ''}',
                reviewer: '${row['reviewer'] ?? ''}',
                text: '${row['text'] ?? ''}',
                score: _scoreOf(row['score']),
                sortOrder: 0,
              ),
        ];
        // 有评论文本的排前面；同级按分数降序；同分按 id 升序保持稳定顺序。
        sortedReviews.sort(_compareReviews);
        reviews.value = sortedReviews;
        return;
      }
    } catch (_) {
      // 失败保持空值，不造假数据。
    }
  }

  /// 解析发行日期：中文「2026 年 12 月 25 日」或 ISO「2026-12-25」。
  /// 无法解析（如「已公告」）返回 null，按未推出处理。
  static DateTime? _parseRelease(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final chinese =
        RegExp(r'^(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日?$')
            .firstMatch(text);
    final match =
        chinese ??
        RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$').firstMatch(text);
    if (match == null) return null;
    final year = int.tryParse(match.group(1) ?? '');
    final month = int.tryParse(match.group(2) ?? '');
    final day = int.tryParse(match.group(3) ?? '');
    if (year == null || month == null || day == null) return null;
    return DateTime.utc(year, month, day);
  }

  /// 有评论文本优先 → 分数降序 → id 升序（稳定兜底）。
  static int _compareReviews(ReviewItem a, ReviewItem b) {
    final aHasText = a.text.trim().isNotEmpty;
    final bHasText = b.text.trim().isNotEmpty;
    if (aHasText != bHasText) return aHasText ? -1 : 1;
    final byScore = (num.tryParse(b.score) ?? 0).compareTo(
      num.tryParse(a.score) ?? 0,
    );
    if (byScore != 0) return byScore;
    return a.id.compareTo(b.id);
  }

  /// PostgREST 的 numeric 返回 "99.0"；整数去掉 .0，半分保留一位小数。
  static String _scoreOf(Object? value) {
    final raw = '${value ?? ''}';
    final number = double.tryParse(raw);
    if (number == null) return raw;
    if (number == number.roundToDouble()) return number.toInt().toString();
    return number.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  }

  static int? _discountOf(String raw) {
    final text = raw.replaceAll('%', '').trim();
    if (text.isEmpty) return null;
    final value = double.tryParse(text)?.round() ?? 0;
    return value > 0 && value < 100 ? value : null;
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
