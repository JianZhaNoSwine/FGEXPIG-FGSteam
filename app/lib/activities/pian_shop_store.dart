import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../account/auth_store.dart';
import '../currency/currency_store.dart';
import 'task_reward_store.dart';
import '../net/api_client.dart';

/// 单个猪片商品（来自只读 RPC pian_shop_list / 表 372_commu_shop）。
class PianShopItem {
  const PianShopItem({
    required this.id,
    required this.category,
    required this.name,
    required this.amount,
    required this.costPian,
    required this.activityId,
    required this.versionName,
    required this.validUntil,
  });

  final int id;
  final String category;
  final String name;
  final int amount;
  final int costPian;
  final String activityId;
  final String versionName;
  final String validUntil;

  /// 是否游戏兑换：使用游戏封面而非货币图标。
  bool get isGame => category == 'game';

  factory PianShopItem.fromJson(Map<String, dynamic> json) => PianShopItem(
    id: (json['id'] as num?)?.toInt() ?? 0,
    category: '${json['category'] ?? ''}',
    name: '${json['name'] ?? ''}',
    amount: (json['amount'] as num?)?.toInt() ?? 1,
    costPian: (json['cost_pian'] as num?)?.toInt() ?? 0,
    activityId: '${json['activity_id'] ?? ''}',
    versionName: '${json['version_name'] ?? ''}',
    validUntil: json['valid_until'] == null ? '' : '${json['valid_until']}',
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'category': category,
    'name': name,
    'amount': amount,
    'cost_pian': costPian,
    'activity_id': activityId,
    'version_name': versionName,
    'valid_until': validUntil,
  };
}

/// 猪片商店：只读商品列表 + 令牌 RPC 兑换。全部真实数据，不写假数据。
/// 商品目录为静态配置：本地磁盘缓存即时可用，后台静默刷新，进入页面零等待。
abstract final class PianShopStore {
  static final ValueNotifier<List<PianShopItem>> items =
      ValueNotifier<List<PianShopItem>>(const <PianShopItem>[]);

  static bool _loaded = false;
  static Future<void>? _loading;

  static File? get _cacheFile {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return null;
    return File('$appData\\FGSteam\\data\\pian_shop.json');
  }

  /// 同步读取本地缓存：无需 await，供首帧立即显示。
  static void warmupFromDisk() {
    if (_loaded) return;
    try {
      final file = _cacheFile;
      if (file == null || !file.existsSync()) return;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List) return;
      final parsed = decoded
          .whereType<Map<String, dynamic>>()
          .map(PianShopItem.fromJson)
          .toList(growable: false);
      if (parsed.isEmpty) return;
      items.value = parsed;
      _loaded = true;
    } catch (_) {
      // 缓存损坏当作没有，交给后台刷新。
    }
  }

  /// 进入页面时调用：已有缓存直接用，后台静默刷新，不再阻塞首帧。
  static Future<void> load() async {
    warmupFromDisk();
    await _refresh();
  }

  /// 启动时预热：不阻塞开屏，进入商店页时通常已完成。
  static Future<void> warmup() => _refresh();

  static Future<void> _refresh() {
    final existing = _loading;
    if (existing != null) return existing;
    final future = _fetch().whenComplete(() => _loading = null);
    return _loading = future;
  }

  static Future<void> _fetch() async {
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return;
      final bases = spec?.$2 ?? const <String>[];
      for (final base in bases) {
        final result = await ApiClient.postJson(
          '$base/rest/v1/rpc/pian_shop_list',
          const <String, Object?>{},
          key: key,
          wrapList: true,
        );
        if (result == null) continue;
        final rows = result['data'];
        if (rows is! List) continue;
        final parsed = rows
            .whereType<Map<String, dynamic>>()
            .map(PianShopItem.fromJson)
            .toList(growable: false);
        items.value = parsed;
        _loaded = true;
        _writeCache(parsed);
        return;
      }
    } catch (_) {
      // 失败保留缓存值，不写假数据。
    }
  }

  static void _writeCache(List<PianShopItem> parsed) {
    try {
      final file = _cacheFile;
      if (file == null) return;
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode(parsed.map((item) => item.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// 兑换一个商品：令牌 RPC，服务端幂等。成功后刷新余额。
  static Future<Map<String, dynamic>?> redeem(int itemId) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': 'unauthorized'};
    }
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return null;
      final bases = spec?.$2 ?? const <String>[];
      for (final base in bases) {
        final result = await ApiClient.postJson(
          '$base/rest/v1/rpc/pian_shop_redeem',
          <String, Object?>{
            'p_token': token,
            'p_item_id': itemId,
            'p_reference': '',
          },
          key: key,
        );
        if (result == null) continue;
        if (result['ok'] == true) {
          await CurrencyStore.load();
          // 兑换可能含补签卡：无条件刷新，避免任务页数量不更新。
          await TaskRewardStore.refreshMakeupCards();
        }
        return result;
      }
    } catch (_) {
      // 失败交给调用方统一提示。
    }
    return null;
  }
}
