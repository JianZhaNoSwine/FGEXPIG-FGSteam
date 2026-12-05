import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../account/auth_store.dart';
import '../shell/app_toast.dart';

/// 单张地图：地图名（展示）+ Fall Guys 创意工坊分享码（复制）。
///
/// [hasCode] 为 false 表示云端 241_library_codes 有该地图条目但分享码为空：
/// 列表里仍显示（次要色），但不可选中、不可复制。
class GameMap {
  const GameMap({required this.label, required this.code});

  final String label;
  final String code;

  bool get hasCode => code.trim().isNotEmpty;
}

/// 用户库中数据：内容名集合 + 版本名集合，都按活动 id 分组。
class _OwnedData {
  const _OwnedData(this.contentsByActivity, this.versionsByActivity);

  final Map<String, Set<String>> contentsByActivity;
  final Map<String, Set<String>> versionsByActivity;
}

/// 地图数据统一来自云端 Supabase：
/// - `241_library_codes`：地图名 + 分享码（含空码条目，按 activity_id 分组、id 顺序）。
/// - `251_library_entries` → `112_shop_price` → `113_shop_content`：当前登录用户拥有的
///   版本/DLC 所包含的地图名。已登录时列表只显示拥有且云端有码/无码条目的地图；
///   未登录时不按拥有过滤，显示全部地图。
///
/// 规则（用户设定）：数据永远走云数据库，不落本地缓存文件；图片一律网站下载后
/// 读本地缓存。配置沿用 `assets/supabase.json` 的 url + fallback_url。
abstract final class MapStore {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static final Map<String, List<GameMap>> _byActivity =
      <String, List<GameMap>>{};

  /// 当前登录用户拥有的地图名：activityId 对应内容名集合。
  static final Map<String, Set<String>> _ownedByActivity =
      <String, Set<String>>{};

  /// 当前账号在库中记录的版本名（含 DLC 名）：activityId 对应版本名集合。
  /// 游戏按活动 id 判定，DLC 必须按具体版本名判定，否则同活动的任意 DLC
  /// 都会把整个活动和其它 DLC 一起算成已拥有。
  static final Map<String, Set<String>> _ownedVersionsByActivity =
      <String, Set<String>>{};

  /// 账号拥有数据是否可用（已登录且已成功拉取）。不可用时搜索页两个偏好
  /// 筛选项都不改变结果，与旧客户端「未关联账号」口径一致。
  static bool get ownershipAvailable =>
      _ownedForUser != null &&
      _ownedForUser!.isNotEmpty &&
      _ownedForUser == AuthStore.currentUserId;

  /// 商店搜索页「隐藏库中 / 仅显示库中」用：当前账号拥有内容所属活动 id 的集合。
  static Set<String> get ownedActivityIds => Set<String>.unmodifiable(
    ownershipAvailable ? _ownedByActivity.keys : const <String>{},
  );

  /// 当前账号库中是否拥有某个具体版本（按 251_library_entries 的版本名判定）。
  static bool ownsVersion(String activityId, String versionName) =>
      ownershipAvailable &&
      (_ownedVersionsByActivity[activityId]?.contains(versionName) ?? false);

  /// 免费商品直接入库/出库（不进购物车）。成功后重拉拥有数据，
  /// 让库存、搜索筛选与购买按钮状态同步。
  static Future<bool> toggleFreeOwnership(
    String activityId,
    String versionName, [
    String label = '',
  ]) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      AppToasts.show('请先登录', '登录后才能入库');
      return false;
    }
    final removing = ownsVersion(activityId, versionName);
    final result = await _rpc(
      removing ? 'library_remove' : 'library_add',
      <String, Object?>{
        'p_token': token,
        'p_activity_id': activityId,
        'p_version_name': versionName,
      },
    );
    if (result == null || result['ok'] != true) {
      AppToasts.showError('入库失败', '请检查你的网络连接');
      return false;
    }
    await load();
    if (!removing) {
      AppToasts.show('入库成功', label.isEmpty ? versionName : label);
    }
    return true;
  }

  /// 某个版本的内容是否已被当前账号库中的版本/DLC 全部覆盖。
  /// 用于商品详情页「已包含」：禁止重复购买（未登录一律不触发）。
  static bool versionCoveredByOwned(String activityId, List<String> contents) {
    if (!ownershipAvailable || contents.isEmpty) return false;
    final owned = _ownedByActivity[activityId] ?? const <String>{};
    return contents.every(owned.contains);
  }

  /// DLC 是否属于当前账号库中：直接拥有该 DLC 版本，或已拥有的版本/DLC
  /// 覆盖了它的全部内容（与旧客户端 dlc_in_library 一致）。
  static bool ownsDlc(
    String activityId,
    String dlcName, [
    List<String> contents = const <String>[],
  ]) {
    if (!ownershipAvailable) return false;
    if (_ownedVersionsByActivity[activityId]?.contains(dlcName) ?? false) {
      return true;
    }
    if (contents.isEmpty) return false;
    final owned = _ownedByActivity[activityId] ?? const <String>{};
    return contents.every(owned.contains);
  }

  /// 拥有数据是为哪个用户加载的；null 表示未登录/尚未加载。
  static String? _ownedForUser;

  static final Map<String, int> _selectedIndex = <String, int>{};

  /// 该活动的地图列表（按云端 id 顺序，即官方书写顺序）。
  ///
  /// 已登录：只保留「拥有」的地图（拥有的版本/DLC 所含地图名 ∩ 241_library_codes 条目）。
  /// 未登录：不过滤，显示全部；拥有数据尚未加载时也显示全部（避免空列表闪烁）。
  static List<GameMap> mapsOf(String activityId) {
    final all = _byActivity[activityId] ?? const <GameMap>[];
    final uid = AuthStore.currentUserId;
    if (uid == null || uid.isEmpty || _ownedForUser != uid) {
      return List<GameMap>.unmodifiable(all);
    }
    final owned = _ownedByActivity[activityId] ?? const <String>{};
    return List<GameMap>.unmodifiable(
      all.where((map) => owned.contains(map.label)).toList(),
    );
  }

  /// 实际生效的选中行：优先用户选过的有码地图；默认项无码或拥有数据变化后
  /// 自动落到列表里第一张有码地图，保证「只要有地图码就能开始游戏」。
  /// 全部无码 / 无数据时返回 -1。
  static int _effectiveIndex(String activityId) {
    final list = mapsOf(activityId);
    if (list.isEmpty) return -1;
    final requested = _selectedIndex[activityId] ?? 0;
    final bounded = requested.clamp(0, list.length - 1);
    if (list[bounded].hasCode) return bounded;
    for (var i = 0; i < list.length; i++) {
      if (list[i].hasCode) return i;
    }
    return -1;
  }

  /// 当前选中的地图；无数据或全部无码时为 null。
  static GameMap? selectedOf(String activityId) {
    final index = _effectiveIndex(activityId);
    if (index < 0) return null;
    return mapsOf(activityId)[index];
  }

  /// 当前选中的行索引；无码/无数据时为 -1（不画对勾）。
  static int selectedIndexOf(String activityId) => _effectiveIndex(activityId);

  /// 选中一张地图；无码地图不可选中。
  static void select(String activityId, int index) {
    final list = mapsOf(activityId);
    if (index < 0 || index >= list.length) return;
    if (!list[index].hasCode) return;
    _selectedIndex[activityId] = index;
    revision.value++;
  }

  /// 加载云端地图与拥有数据。登录态变化后由 AppShell 再调用一次。
  static Future<void> load() async {
    try {
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) {
        AppToasts.showDataFailure('地图');
        return;
      }
      final bases =
          <String>[
                (config['url'] as String? ?? '').trim(),
                (config['fallback_url'] as String? ?? '').trim(),
              ]
              .map((base) => base.replaceAll(RegExp(r'/+$'), ''))
              .where((base) => base.isNotEmpty)
              .toList();

      var codesLoaded = false;
      for (final base in bases) {
        final rows = await _fetchAll(
          base,
          key,
          '241_library_codes',
          'id,activity_id,label,code',
          'id.asc',
        );
        // 空列表是有效结果；只有 null 才是网络/解析失败。
        if (rows == null) continue;
        codesLoaded = true;
        final grouped = <String, List<GameMap>>{};
        for (final row in rows) {
          final activityId = '${row['activity_id'] ?? ''}';
          final label = '${row['label'] ?? ''}';
          if (activityId.isEmpty || label.isEmpty) continue;
          // 空码条目同样入库（列表显示次要色、不可选）。
          grouped
              .putIfAbsent(activityId, () => [])
              .add(GameMap(label: label, code: '${row['code'] ?? ''}'));
        }
        _byActivity
          ..clear()
          ..addAll(grouped);
        revision.value++;
        break;
      }
      if (!codesLoaded) {
        AppToasts.showDataFailure('地图');
        return;
      }

      // 拥有数据：RLS 允许 anon 读 251_library_entries / 112_shop_price / 113_shop_content。
      final uid = AuthStore.currentUserId;
      if (uid == null || uid.isEmpty) {
        _ownedForUser = null;
        _ownedByActivity.clear();
        _ownedVersionsByActivity.clear();
        revision.value++;
        return;
      }
      for (final base in bases) {
        final owned = await _loadOwned(base, key, uid);
        if (owned == null) continue;
        _ownedByActivity
          ..clear()
          ..addAll(owned.contentsByActivity);
        _ownedVersionsByActivity
          ..clear()
          ..addAll(owned.versionsByActivity);
        _ownedForUser = uid;
        revision.value++;
        return;
      }
      // 拥有数据拉失败：保持未登录口径（不过滤），而不是误显示空列表。
      _ownedForUser = null;
      _ownedByActivity.clear();
      _ownedVersionsByActivity.clear();
      revision.value++;
      AppToasts.showDataFailure('地图');
    } catch (_) {
      // 云端失败：保留已有数据，界面按现有口径显示。
      AppToasts.showDataFailure('地图');
    }
  }

  /// 251_library_entries(user) -> 112_shop_price(id/name/activity) -> 113_shop_content。
  static Future<_OwnedData?> _loadOwned(
    String base,
    String key,
    String userId,
  ) async {
    final encoded = Uri.encodeComponent(userId);
    final entries = await _fetchAll(
      base,
      key,
      '251_library_entries',
      'user_id,activity_id,version_name',
      null,
      "user_id=eq.$encoded",
    );
    if (entries == null) return null;
    final items = await _fetchAll(
      base,
      key,
      '112_shop_price',
      'id,activity_id,name',
      null,
    );
    if (items == null) return null;
    final contents = await _fetchAll(
      base,
      key,
      '113_shop_content',
      'shop_item_id,content_name',
      null,
    );
    if (contents == null) return null;

    // itemId -> (activityId, name)
    final itemById = <int, Map<String, String>>{};
    for (final row in items) {
      final id = row['id'];
      if (id is! num) continue;
      itemById[id.toInt()] = {
        'activity': '${row['activity_id'] ?? ''}',
        'name': '${row['name'] ?? ''}',
      };
    }
    // (activity, name) -> itemIds
    final idsByVersion = <String, List<int>>{};
    itemById.forEach((id, info) {
      idsByVersion
          .putIfAbsent('${info['activity']}\u0000${info['name']}', () => [])
          .add(id);
    });
    // itemId -> labels
    final labelsByItem = <int, Set<String>>{};
    for (final row in contents) {
      final id = row['shop_item_id'];
      final label = '${row['content_name'] ?? ''}';
      if (id is! num || label.isEmpty) continue;
      labelsByItem.putIfAbsent(id.toInt(), () => <String>{}).add(label);
    }

    final contentsByActivity = <String, Set<String>>{};
    final versionsByActivity = <String, Set<String>>{};
    for (final entry in entries) {
      final activityId = '${entry['activity_id'] ?? ''}';
      final version = '${entry['version_name'] ?? ''}';
      if (activityId.isEmpty || version.isEmpty) continue;
      versionsByActivity.putIfAbsent(activityId, () => <String>{}).add(version);
      final ids = idsByVersion['$activityId\u0000$version'] ?? const <int>[];
      final set = contentsByActivity.putIfAbsent(activityId, () => <String>{});
      for (final id in ids) {
        final labels = labelsByItem[id];
        if (labels != null) set.addAll(labels);
      }
    }
    return _OwnedData(contentsByActivity, versionsByActivity);
  }

  /// 分页拉取单张表；返回 null 表示网络/解析失败，空列表表示确实无数据。
  static Future<List<Map<String, dynamic>>?> _fetchAll(
    String base,
    String key,
    String table,
    String columns,
    String? order, [
    String? filter,
  ]) async {
    const pageSize = 1000;
    final all = <Map<String, dynamic>>[];
    var offset = 0;
    while (offset <= 20000) {
      var uri =
          '$base/rest/v1/$table?select=$columns&limit=$pageSize&offset=$offset';
      if (order != null) uri += '&order=$order';
      if (filter != null) uri += '&$filter';
      final page = await _fetchPage(uri, key);
      if (page == null) return null;
      all.addAll(page);
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    return all;
  }

  /// 同一地址最多请求两次：启动瞬间多个数据层并发拉取，主地址偶发被
  /// Cloudflare 限流/拦截时重试一次即可恢复，避免直接切换备用地址或弹失败提示。
  /// 两次都失败才返回 null，由上层 [load] 切换到下一个 base。
  static Future<List<Map<String, dynamic>>?> _fetchPage(
    String uri,
    String key,
  ) async {
    const attempts = 2;
    for (var attempt = 0; attempt < attempts; attempt++) {
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      final client = HttpClient()
        ..userAgent = 'FGSteam/1.0'
        ..connectionTimeout = const Duration(seconds: 8);
      try {
        final request = await client.getUrl(Uri.parse(uri));
        request.headers.set('apikey', key);
        request.headers.set('Authorization', 'Bearer $key');
        final response = await request.close().timeout(
          const Duration(seconds: 20),
        );
        if (response.statusCode != HttpStatus.ok) continue;
        final text = await response.transform(utf8.decoder).join();
        final decoded = jsonDecode(text);
        if (decoded is! List) continue;
        return decoded.whereType<Map<String, dynamic>>().toList();
      } catch (_) {
        // 本次失败，交给下一轮重试。
      } finally {
        client.close(force: true);
      }
    }
    return null;
  }

  /// 带登录令牌调用服务端 RPC（library_add / library_remove）。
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
      // 失败交给调用方统一提示。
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
      // 版本名含中文：必须在 Content-Type 里带 charset，并显式写 UTF-8 字节。
      // 单独设 charset 头无效，Dart HttpClient 仍按 Latin-1 处理 request.write()。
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
