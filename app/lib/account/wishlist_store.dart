import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../activities/store_carousel_store.dart';
import '../help/app_time.dart';
import '../shell/app_toast.dart';
import 'auth_store.dart';

/// 愿望单一项：表里有自编号 / 用户名 / 活动名 / 加入时间戳，
/// 卡片所需的活动元信息由 wishlist_list 联表一并返回。
class WishlistEntry {
  const WishlistEntry({
    required this.id,
    required this.addedAt,
    required this.activityId,
    required this.activityName,
    required this.name,
    required this.englishName,
    required this.releaseDate,
    required this.tags,
    required this.sortOrder,
    required this.price,
    required this.discountPercent,
  });

  /// 自增编号：同时间戳时用来稳定排序。
  final int id;

  /// 服务端 wishlist.created_at：排序卡「添加时间」的唯一依据。
  final DateTime addedAt;
  final String activityId;
  final String activityName;
  final String name;
  final String englishName;
  final String releaseDate;
  final List<String> tags;
  final int sortOrder;
  final String price;
  final int? discountPercent;

  /// 商品卡与商店其它页面同款；云端商品列表已加载时由页面优先复用
  /// 那里的 StoreProduct（价格/折扣口径完全一致），这里只作为兜底。
  StoreProduct toProduct() => StoreProduct(
        id: activityId,
        name: name,
        englishName: englishName,
        price: price,
        tags: tags,
        releaseDate: releaseDate,
        discountPercent: discountPercent,
        developer: '',
        publisher: '',
        mapCodes: const <String>[],
        sortOrder: sortOrder,
      );
}

/// 当前账号的愿望单：真实数据存云端 wishlist，令牌 RPC
/// wishlist_list / wishlist_add / wishlist_remove；切号立即换成该账号的数据。
abstract final class WishlistStore {
  static final ValueNotifier<List<WishlistEntry>> entries =
      ValueNotifier<List<WishlistEntry>>(const <WishlistEntry>[]);

  /// 详情页心形按钮用活动名判断是否已加入（表里存的就是活动名）。
  static final ValueNotifier<Set<String>> activityNames =
      ValueNotifier<Set<String>>(const <String>{});

  static String? _loadedFor;

  static bool contains(String activityName) =>
      activityNames.value.contains(activityName);

  /// 未登录 / 切号时按当前账号重拉；同账号不重复请求。
  static Future<void> load() async {
    final uid = AuthStore.currentUserId;
    final token = AuthStore.token;
    if (uid == null || uid.isEmpty || token == null || token.isEmpty) {
      _loadedFor = null;
      _publish(const <WishlistEntry>[]);
      return;
    }
    if (_loadedFor == uid) return;
    final result = await _rpc('wishlist_list', <String, Object?>{
      'p_token': token,
    });
    if (result == null || result['ok'] != true) {
      AppToasts.showDataFailure('愿望单');
      return;
    }
    final items = result['items'];
    final parsed = <WishlistEntry>[];
    if (items is List) {
      for (final row in items) {
        if (row is! Map) continue;
        final id = int.tryParse('${row['id'] ?? ''}') ?? 0;
        final activityName = '${row['activity_name'] ?? ''}';
        if (activityName.isEmpty) continue;
        parsed.add(
          WishlistEntry(
            id: id,
            addedAt: AppTime.parseCloudTime('${row['created_at'] ?? ''}') ??
                DateTime.fromMillisecondsSinceEpoch(0),
            activityId: '${row['activity_id'] ?? ''}',
            activityName: activityName,
            name: '${row['name'] ?? activityName}',
            englishName: '${row['english_name'] ?? ''}',
            releaseDate: '${row['release_date'] ?? ''}',
            tags: _tagsOf(row['tags']),
            sortOrder: _intOf(row['sort_order']),
            price: _priceLabel(_doubleOf(row['price'])),
            discountPercent: _discountOf(row['discount']),
          ),
        );
      }
    }
    _loadedFor = uid;
    _publish(parsed);
  }

  static void _publish(List<WishlistEntry> items) {
    entries.value = List<WishlistEntry>.unmodifiable(items);
    activityNames.value = Set<String>.unmodifiable(
      items.map((item) => item.activityName),
    );
  }

  /// 详情页心形按钮：已加入则移出，否则加入。返回是否操作成功。
  static Future<bool> toggle(String activityId, String activityName) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      AppToasts.show('请先登录', '登录后才能加入愿望单');
      return false;
    }
    // 详情页数据是异步加载的；名称还没到时从商品列表按 id 兜底解析。
    var name = activityName.trim();
    if (name.isEmpty) {
      for (final product in StoreCarouselStore.products.value) {
        if (product.id == activityId) {
          name = product.name;
          break;
        }
      }
    }
    if (name.isEmpty) return false;
    // 首次点击时若还没拉过愿望单，先拉一次再决定是加入还是移出。
    if (_loadedFor == null) await load();
    final removing = contains(name);
    final result = await _rpc(
      removing ? 'wishlist_remove' : 'wishlist_add',
      <String, Object?>{'p_token': token, 'p_activity_name': name},
    );
    if (result == null || result['ok'] != true) {
      AppToasts.showError('愿望单更新失败', '请检查你的网络连接');
      return false;
    }
    final next = <WishlistEntry>[...entries.value];
    if (removing) {
      next.removeWhere((item) => item.activityName == name);
    } else {
      // 新加入的排在最前（时间戳最新），客户端先乐观插入，随后静默重拉校准。
      StoreProduct? fallback;
      for (final product in StoreCarouselStore.products.value) {
        if (product.id == activityId) {
          fallback = product;
          break;
        }
      }
      next.insert(
        0,
        WishlistEntry(
          id: DateTime.now().microsecondsSinceEpoch,
          addedAt: DateTime.now(),
          activityId: activityId,
          activityName: name,
          name: fallback?.name ?? name,
          englishName: fallback?.englishName ?? '',
          releaseDate: fallback?.releaseDate ?? '',
          tags: fallback?.tags ?? const <String>[],
          sortOrder: fallback?.sortOrder ?? 0,
          price: fallback?.price ?? '暂未上架',
          discountPercent: fallback?.discountPercent,
        ),
      );
    }
    _publish(next);
    if (removing) {
      AppToasts.show('愿望单移除成功', '你移除了1项愿望');
    } else {
      AppToasts.show('愿望单添加成功', name);
    }
    // 服务端生成的真实编号不回传，静默重拉一次保证排序口径一致。
    _loadedFor = null;
    unawaited(load());
    return true;
  }

  static List<String> _tagsOf(Object? value) {
    if (value is List) {
      return List<String>.unmodifiable(
        value.map((tag) => '$tag').where((tag) => tag.isNotEmpty),
      );
    }
    if (value is String && value.isNotEmpty) {
      try {
        final decoded = jsonDecode(value);
        if (decoded is List) {
          return List<String>.unmodifiable(
            decoded.map((tag) => '$tag').where((tag) => tag.isNotEmpty),
          );
        }
      } catch (_) {}
    }
    return const <String>[];
  }

  static String _priceLabel(double value) =>
      value > 0 ? '¥ ${value.toStringAsFixed(2)}' : '免费';

  static double _doubleOf(Object? value) {
    if (value is num) return value.toDouble();
    if (value == null) return 0;
    final text = '$value'.replaceAll(RegExp(r'[^0-9.]'), '');
    return double.tryParse(text) ?? 0;
  }

  static int _intOf(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  static int? _discountOf(Object? value) {
    final number = _intOf('$value'.replaceAll('%', ''));
    return number > 0 ? number : null;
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
      final bases = <String>[
            (config['url'] as String? ?? '').trim(),
            (config['fallback_url'] as String? ?? '').trim(),
          ]
          .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
          .where((base) => base.isNotEmpty)
          .toList();
      for (final base in bases) {
        final result = await _post('$base/rest/v1/rpc/$function', key, payload);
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
      // 活动名含中文：必须在 Content-Type 里带 charset，并显式写 UTF-8 字节。
      // 单独设 charset 头无效，Dart HttpClient 仍按 Latin-1 处理 request.write()。
      request.headers.set('Content-Type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(const Duration(seconds: 20));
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
