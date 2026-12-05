import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../activities/map_store.dart';
import '../currency/currency_store.dart';
import '../help/app_time.dart';
import '../shell/app_toast.dart';
import 'auth_store.dart';

/// 购物车商品：cart_list 联表返回的一条 shop_items 记录。
class CartEntry {
  const CartEntry({
    required this.shopItemId,
    required this.activityId,
    required this.kind,
    required this.name,
    required this.price,
    required this.discount,
    required this.sortOrder,
    required this.addedAt,
  });

  factory CartEntry.fromMap(Map row) => CartEntry(
    shopItemId: int.tryParse('${row['shop_item_id'] ?? ''}') ?? 0,
    activityId: '${row['activity_id'] ?? ''}',
    kind: '${row['kind'] ?? ''}',
    name: '${row['name'] ?? ''}',
    price: '${row['price'] ?? ''}',
    discount: '${row['discount'] ?? ''}',
    sortOrder: int.tryParse('${row['sort_order'] ?? 0}') ?? 0,
    addedAt: AppTime.parseCloudTime('${row['added_at'] ?? ''}') ??
        DateTime.fromMillisecondsSinceEpoch(0),
  );

  final int shopItemId;
  final String activityId;
  final String kind;
  final String name;
  final String price;
  final String discount;
  final int sortOrder;
  final DateTime addedAt;

  bool get isDlc => kind == 'dlc';

  int get discountPercent => CartStore.discountPercentOf(discount);

  /// 结算口径：price 单位是元，1 元 = 100 猪石，先算商品折扣再四舍五入。
  int get priceInStone =>
      CartStore.priceInStone(price, discountPercent: discountPercent);
}

/// 购物车：真实数据存云端 cart_items，客户端保留完整商品明细供购物车页展示。
/// 令牌 RPC：cart_add / cart_remove / cart_list / coupon_lookup / cart_checkout。
abstract final class CartStore {
  /// 完整条目；购物车页直接订阅它。
  static final ValueNotifier<List<CartEntry>> entries =
      ValueNotifier<List<CartEntry>>(const <CartEntry>[]);

  /// 供商品详情页购买按钮快速判断「已加购」。
  static final ValueNotifier<Set<int>> itemIds =
      ValueNotifier<Set<int>>(const <int>{});

  static String? _loadedFor;

  static bool contains(int shopItemId) => itemIds.value.contains(shopItemId);

  /// 启动时 / 切号时调用；同账号不重复请求。
  static Future<void> load() async {
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      _loadedFor = null;
      entries.value = const <CartEntry>[];
      itemIds.value = const <int>{};
      return;
    }
    if (_loadedFor == uid) return;
    await _fetch(uid, token);
  }

  /// 强制重拉（加购/移除/结算后校准服务端真实数据）。
  static Future<void> reload() async {
    _loadedFor = null;
    await load();
  }

  static Future<void> _fetch(String uid, String token) async {
    final result = await _rpc('cart_list', <String, Object?>{
      'p_token': token,
    });
    if (result == null || result['ok'] != true) {
      AppToasts.showDataFailure('购物车');
      return;
    }
    final rows = result['items'];
    final fetched = <CartEntry>[];
    if (rows is List) {
      for (final row in rows) {
        if (row is! Map) continue;
        final entry = CartEntry.fromMap(row);
        if (entry.shopItemId > 0) fetched.add(entry);
      }
    }
    _loadedFor = uid;
    entries.value = List<CartEntry>.unmodifiable(fetched);
    itemIds.value = Set<int>.unmodifiable(
      fetched.map((entry) => entry.shopItemId),
    );
  }

  /// 点击购买按钮：已加购则移除，否则加入。返回是否操作成功。
  /// [label] 传入《活动名》名称，供加入成功的通知展示。
  static Future<bool> toggle(int shopItemId, {String? label}) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      AppToasts.show('请先登录', '登录后才能加入购物车');
      return false;
    }
    final removing = contains(shopItemId);
    final result = await _rpc(
      removing ? 'cart_remove' : 'cart_add',
      <String, Object?>{'p_token': token, 'p_shop_item_id': shopItemId},
    );
    if (result == null || result['ok'] != true) {
      AppToasts.showError('购物车更新失败', '请检查你的网络连接');
      return false;
    }
    await reload();
    if (removing) {
      AppToasts.show('购物车移除成功', '你移除了1项商品');
    } else {
      AppToasts.show('购物车添加成功', label ?? '');
    }
    return true;
  }

  /// 校验优惠码，返回折扣百分比；无效/过期/次数用尽返回 null。
  static Future<int?> lookupCoupon(String code) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty || code.trim().isEmpty) return null;
    final checked = await _rpc('coupon_lookup', <String, Object?>{
      'p_token': token,
      'p_code': code.trim(),
    });
    if (checked == null || checked['ok'] != true) return null;
    return (checked['discount_percent'] as num?)?.toInt();
  }

  /// 结算：服务端一次性完成扣猪石、写记录、入库、清购物车。
  static Future<Map<String, dynamic>?> checkout({
    required String coupon,
  }) async {
    final token = AuthStore.token;
    final uid = AuthStore.currentUserId;
    if (token == null || token.isEmpty || uid == null || uid.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': 'unauthorized'};
    }
    final code = coupon.trim();
    final reference =
        'fgsteam-$uid-${DateTime.now().microsecondsSinceEpoch}';
    final result = await _rpc('cart_checkout', <String, Object?>{
      'p_token': token,
      'p_coupon': code.isEmpty ? null : code.toUpperCase(),
      'p_reference': reference,
    });
    if (result != null && result['ok'] == true) {
      _loadedFor = uid;
      entries.value = const <CartEntry>[];
      itemIds.value = const <int>{};
      await CurrencyStore.load();
      await MapStore.load();
    }
    return result;
  }

  /// 把折扣文本（如「30%」）解析成整数百分比。
  static int discountPercentOf(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final value = int.tryParse(digits) ?? 0;
    return value > 99 ? 99 : value;
  }

  /// 单件现价（猪石）：原价元数 × 100 × (1 - 商品折扣)。
  static int priceInStone(String price, {int discountPercent = 0}) {
    final cleaned = price.replaceAll(RegExp(r'[^0-9.]'), '');
    final yuan = double.tryParse(cleaned) ?? 0;
    final discount = discountPercent < 0
        ? 0
        : (discountPercent > 99 ? 99 : discountPercent);
    return (yuan * 100 * (100 - discount) / 100).round();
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
        final result = await _post(
          '$base/rest/v1/rpc/$function',
          key,
          payload,
        );
        if (result != null) return result;
      }
    } catch (_) {
      // 失败交给调用方给统一提示。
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
