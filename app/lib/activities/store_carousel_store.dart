import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../help/app_time.dart';

/// 商店首页活动网格的一项：由新至旧排列全部 display=1 活动。
/// 与轮播共用同一次云端拉取，不额外发请求。
class StoreProduct {
  const StoreProduct({
    required this.id,
    required this.name,
    required this.englishName,
    required this.price,
    required this.tags,
    required this.releaseDate,
    required this.discountPercent,
    required this.developer,
    required this.publisher,
    required this.mapCodes,
    this.versionName = '',
    this.isDlc = false,
    this.dlcContents = const <String>[],
    this.sortOrder = 0,
    this.shopItemId,
  });

  final String id;
  final String name;
  final String englishName;

  /// 原价标签；有折扣时价签同时显示折后价。
  final String price;
  final List<String> tags;
  final String releaseDate;

  /// shop_items.discount，如「20%」→ 20；无折扣为 null。
  final int? discountPercent;

  /// 搜索页筛选用：开发商 / 发行商 / 地图名与分享码。
  final String developer;
  final String publisher;
  final List<String> mapCodes;

  /// 商品详情页「购买《xxx》xx版」用的展示版本名（shop_items.name）。
  final String versionName;

  /// 搜索页「DLC」筛选使用：首页网格只放游戏，搜索结果额外含 DLC 条目。
  final bool isDlc;

  /// DLC 包含的内容名：账号已拥有的版本覆盖这些名称时也算拥有该 DLC。
  final List<String> dlcContents;

  /// 数据库 sort_order：个人日历给「已公告」（无具体日期）活动按数据库升序用。
  final int sortOrder;

  /// DLC 条目对应的 shop_items.id（本体为 null）。任务页首发奖励按
  /// reference=launch-dlc-<商品id> 精确匹配。
  final int? shopItemId;

  /// 缩略图 GlobalKey 的唯一标识。同一活动的游戏与 DLC 会同时出现在搜索
  /// 结果里，若都按活动 id 注册就会共用同一个 key，导致图片互斥只显示一个。
  String get artIdentity => isDlc ? 'dlc:$id:$name' : 'game:$id';
}

/// 搜索页排序用中间项：日期用于绝对新旧排序，序号保留数据库原始顺序，
/// 同一天的游戏与 DLC 按该顺序的逆序混排。
class _SearchEntry {
  const _SearchEntry(this.product, this.date, this.order);

  final StoreProduct product;
  final DateTime? date;
  final int order;
}

/// 商店轮播卡片：与旧客户端一致取最近 8 个 display=1 的活动，
/// 按当日种子做确定性洗牌；名称与价格都从云端实时读取，不落本地缓存。
class StoreCarouselItem {
  const StoreCarouselItem({
    required this.id,
    required this.name,
    required this.englishName,
    required this.price,
    required this.discountPercent,
  });

  final String id;
  final String name;
  final String englishName;

  /// 标准版原价标签，0 元显示「免费」，无商品显示「暂未上架」。
  /// 有折扣时由价签组件显示折后价，数据层不在这里提前打折。
  final String price;

  /// shop_items.discount，如「20%」→ 20；无折扣为 null。
  final int? discountPercent;
}

abstract final class StoreCarouselStore {
  static final ValueNotifier<List<StoreCarouselItem>> items =
      ValueNotifier<List<StoreCarouselItem>>(const <StoreCarouselItem>[]);

  /// 轮播的连续位置与目标索引，跨商店页进出保留：切走再回来时卡片停在原处，
  /// 不会因为组件重建而瞬间跳回第一张（观感像「无动画轮播了一次」）。
  static double carouselPosition = 0;
  static int carouselIndex = 0;

  /// 首页轮播下方「所有活动」网格：全部 display=1 活动，由新至旧排列。
  static final ValueNotifier<List<StoreProduct>> products =
      ValueNotifier<List<StoreProduct>>(const <StoreProduct>[]);

  /// 搜索页专用：游戏 + DLC（DLC 不进首页网格）。
  static final ValueNotifier<List<StoreProduct>> searchProducts =
      ValueNotifier<List<StoreProduct>>(const <StoreProduct>[]);

  static Future<void> load() async {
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
        // 三张表互不依赖：并发拉取，避免首次进商店页串行等三个往返。
        final results = await Future.wait<List<Map<String, dynamic>>?>([
          _get(
            '$base/rest/v1/111_shop_activities'
            '?select=id,name,english_name,display,release_date,sort_order,tags,developer,publisher'
            '&display=eq.1',
            key,
          ),
          _get(
            '$base/rest/v1/221_library_schedules'
            '?select=activity_id,date,sort_order'
            '&order=activity_id.asc,sort_order.asc',
            key,
          ),
          _get(
            '$base/rest/v1/112_shop_price'
            '?select=id,activity_id,kind,name,price,discount,sort_order'
            '&order=activity_id.asc,sort_order.asc',
            key,
          ),
          // 搜索页「地图代码」检索：地图名与分享码都作为可搜索文本。
          _get('$base/rest/v1/241_library_codes?select=activity_id,label,code', key),
          // DLC「库中」筛选：判断账号已拥有版本是否覆盖该 DLC 的内容。
          _get(
            '$base/rest/v1/113_shop_content?select=shop_item_id,content_name',
            key,
          ),
        ]);
        final activityRows = results[0];
        final scheduleRows = results[1];
        final shopRows = results[2];
        if (activityRows == null || activityRows.isEmpty) continue;
        if (scheduleRows == null || shopRows == null) continue;

        final codesByActivity = <String, List<String>>{};
        for (final row in results[3] ?? const <Map<String, dynamic>>[]) {
          final id = '${row['activity_id'] ?? ''}';
          if (id.isEmpty) continue;
          for (final text in <String>[
            '${row['label'] ?? ''}',
            '${row['code'] ?? ''}',
          ]) {
            if (text.trim().isNotEmpty) {
              codesByActivity.putIfAbsent(id, () => []).add(text.trim());
            }
          }
        }

        final contentsByItem = <int, List<String>>{};
        for (final row in results[4] ?? const <Map<String, dynamic>>[]) {
          final id = row['shop_item_id'];
          final content = '${row['content_name'] ?? ''}'.trim();
          if (id is! num || content.isEmpty) continue;
          contentsByItem.putIfAbsent(id.toInt(), () => <String>[]).add(content);
        }

        final firstDate = <String, DateTime>{};
        for (final row in scheduleRows) {
          final id = '${row['activity_id'] ?? ''}';
          final date = AppTime.parseBusinessDate('${row['date'] ?? ''}');
          if (id.isEmpty || date == null) continue;
          firstDate.putIfAbsent(id, () => date);
        }

        final versions = <String, List<Map<String, dynamic>>>{};
        for (final row in shopRows) {
          if ('${row['kind'] ?? ''}' == 'dlc') continue;
          final id = '${row['activity_id'] ?? ''}';
          if (id.isEmpty) continue;
          versions.putIfAbsent(id, () => []).add(row);
        }

        final latest = activityRows.where((row) {
          final id = '${row['id'] ?? ''}';
          return id.isNotEmpty;
        }).toList();
        latest.sort((a, b) => _compareNewToOld(a, b, firstDate));
        final picked = latest.take(8).toList();
        _shuffleByDay(picked);

        items.value = [
          for (final row in picked)
            StoreCarouselItem(
              id: '${row['id']}',
              name: '${row['name'] ?? ''}',
              englishName: '${row['english_name'] ?? ''}',
              price: _priceLabel(
                versions['${row['id']}'] ?? const [],
                applyDiscount: false,
              ),
              discountPercent: _discountOf(
                _displayVersion(versions['${row['id']}'] ?? const []),
              ),
            ),
        ];
        // 网格用同一批全量活动（新→旧），不洗牌、不截断。
        products.value = [
          for (final row in latest)
            StoreProduct(
              id: '${row['id']}',
              name: '${row['name'] ?? ''}',
              englishName: '${row['english_name'] ?? ''}',
              price: _priceLabel(
                versions['${row['id']}'] ?? const [],
                applyDiscount: false,
              ),
              tags: _tagsOf(row['tags']),
              releaseDate: '${row['release_date'] ?? ''}',
              discountPercent: _discountOf(
                _displayVersion(versions['${row['id']}'] ?? const []),
              ),
              developer: '${row['developer'] ?? ''}'.trim(),
              publisher: '${row['publisher'] ?? ''}'.trim(),
              mapCodes: List<String>.unmodifiable(
                codesByActivity['${row['id']}'] ?? const <String>[],
              ),
              versionName:
                  '${_displayVersion(versions['${row['id']}'] ?? const [])?['name'] ?? ''}',
              sortOrder: _intOf(row['sort_order']),
            ),
        ];
        // 搜索页额外收录 DLC：沿用所属活动的标签/年份/开发商/发行商与地图代码，
        // 名称与价格取 DLC 自身的商品行，首页网格仍只展示游戏。
        final activityById = <String, Map<String, dynamic>>{
          for (final row in latest) '${row['id']}': row,
        };
        final dlcProducts = <StoreProduct>[];
        for (final row in shopRows) {
          if ('${row['kind'] ?? ''}' != 'dlc') continue;
          final activityId = '${row['activity_id'] ?? ''}';
          final parent = activityById[activityId];
          if (parent == null) continue;
          final value = _priceValue(row);
          dlcProducts.add(
            StoreProduct(
              id: activityId,
              name: '${row['name'] ?? ''}',
              englishName: '',
              price: value > 0 ? '¥ ${value.toStringAsFixed(2)}' : '免费',
              tags: _tagsOf(parent['tags']),
              releaseDate: '${parent['release_date'] ?? ''}',
              discountPercent: _discountOf(row),
              developer: '${parent['developer'] ?? ''}'.trim(),
              publisher: '${parent['publisher'] ?? ''}'.trim(),
              mapCodes: List<String>.unmodifiable(
                codesByActivity[activityId] ?? const <String>[],
              ),
              isDlc: true,
              shopItemId: int.tryParse('${row['id'] ?? ''}'),
              versionName: '${row['name'] ?? ''}',
              dlcContents: List<String>.unmodifiable(
                contentsByItem[row['id'] is num
                        ? (row['id'] as num).toInt()
                        : -1] ??
                    const <String>[],
              ),
            ),
          );
        }
        // 搜索页不按「先游戏后 DLC」分区块：全部条目按日期绝对排序
        // （无日期的预告最新），同日期按数据库原始顺序的逆序，游戏与 DLC 混排。
        final gameByActivity = <String, StoreProduct>{
          for (final product in products.value) product.id: product,
        };
        final dlcByActivity = <String, List<StoreProduct>>{};
        for (final product in dlcProducts) {
          dlcByActivity
              .putIfAbsent(product.id, () => <StoreProduct>[])
              .add(product);
        }
        final entries = <_SearchEntry>[];
        var dbOrder = 0;
        for (final row in activityRows) {
          final id = '${row['id'] ?? ''}';
          final date = _recency(row, firstDate);
          final game = gameByActivity[id];
          if (game != null) {
            entries.add(_SearchEntry(game, date, dbOrder++));
          }
          for (final dlc in dlcByActivity[id] ?? const <StoreProduct>[]) {
            entries.add(_SearchEntry(dlc, date, dbOrder++));
          }
        }
        entries.sort((a, b) {
          if (a.date == null && b.date != null) return -1;
          if (a.date != null && b.date == null) return 1;
          if (a.date != null && b.date != null) {
            final byDate = b.date!.compareTo(a.date!);
            if (byDate != 0) return byDate;
          }
          // 同日期按数据库顺序的逆序排列。
          return b.order.compareTo(a.order);
        });
        searchProducts.value = [for (final entry in entries) entry.product];
        return;
      }
    } catch (_) {
      // 云端失败：保留上一轮结果，不发布空数据或假数据。
    }
  }

  /// 商店轮播新旧规则：预告（发行日期不可解析）最新，
  /// 其次首个日程日期，再其次发行日期；同级按 sort_order 大者更新。
  static int _compareNewToOld(
    Map<String, dynamic> a,
    Map<String, dynamic> b,
    Map<String, DateTime> firstDate,
  ) {
    final aDate = _recency(a, firstDate);
    final bDate = _recency(b, firstDate);
    if (aDate == null && bDate != null) return -1;
    if (aDate != null && bDate == null) return 1;
    if (aDate != null && bDate != null) {
      final byDate = bDate.compareTo(aDate);
      if (byDate != 0) return byDate;
    }
    return _intOf(b['sort_order']).compareTo(_intOf(a['sort_order']));
  }

  static DateTime? _recency(
    Map<String, dynamic> row,
    Map<String, DateTime> firstDate,
  ) {
    final id = '${row['id'] ?? ''}';
    final scheduled = firstDate[id];
    if (scheduled != null) return scheduled;
    return AppTime.parseBusinessDate('${row['release_date'] ?? ''}');
  }

  /// 与旧客户端同一套按天种子的 Fisher-Yates，保证当天顺序稳定。
  /// 种子必须取「当天」而不是当前秒：否则每次 load 都会洗出不同顺序，
  /// 再次进入商店页时卡片会瞬间换一批，看起来像无动画轮播了一次。
  static void _shuffleByDay(List<Map<String, dynamic>> rows) {
    if (rows.length < 2) return;
    final businessDay = AppTime.businessDay();
    final day =
        businessDay.year * 10000 + businessDay.month * 100 + businessDay.day;
    var seed = (day * 6364136223846793005 + 1442695040888963407) | 1;
    for (var index = rows.length - 1; index > 0; index--) {
      seed ^= seed << 13;
      seed ^= seed >> 7;
      seed ^= seed << 17;
      final other = ((seed & 0x7fffffffffffffff) % (index + 1)).toInt();
      final tmp = rows[index];
      rows[index] = rows[other];
      rows[other] = tmp;
    }
  }

  /// tags 可能是 jsonb 数组（List）或字符串，统一成字符串列表。
  static List<String> _tagsOf(Object? value) {
    if (value is List) {
      return List<String>.unmodifiable(
        value.map((item) => '$item'.trim()).where((item) => item.isNotEmpty),
      );
    }
    final text = '$value'.trim();
    if (text.isEmpty || text == '[]') return const <String>[];
    return List<String>.unmodifiable(
      text
          .replaceAll(RegExp(r'[\[\]"]'), '')
          .split(',')
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty),
    );
  }

  /// 价签展示版本：有折扣的非 DLC 版本中取现价最低者；都无折扣时取标准版。
  /// 高级版等任意版本打折时都优先于固定标准版，DLC 永不参与价签。
  static Map<String, dynamic>? _displayVersion(
    List<Map<String, dynamic>> versions,
  ) {
    final candidates = versions.where((row) {
      if ('${row['kind'] ?? ''}' == 'dlc') return false;
      return _discountOf(row) != null;
    }).toList();
    if (candidates.isNotEmpty) {
      candidates.sort((a, b) {
        final aNow = _priceValue(a) * (1 - (_discountOf(a) ?? 0) / 100);
        final bNow = _priceValue(b) * (1 - (_discountOf(b) ?? 0) / 100);
        final byNow = aNow.compareTo(bNow);
        if (byNow != 0) return byNow;
        final byOriginal = _priceValue(a).compareTo(_priceValue(b));
        if (byOriginal != 0) return byOriginal;
        return _intOf(a['sort_order']).compareTo(_intOf(b['sort_order']));
      });
      return candidates.first;
    }
    return _standardVersion(versions);
  }

  /// 标准版（与旧客户端一致），无商品时返回 null；DLC 永不参与价签。
  static Map<String, dynamic>? _standardVersion(
    List<Map<String, dynamic>> versions,
  ) {
    final sorted =
        versions.where((row) => '${row['kind'] ?? ''}' != 'dlc').toList()..sort(
          (a, b) => _intOf(a['sort_order']).compareTo(_intOf(b['sort_order'])),
        );
    if (sorted.isEmpty) return null;
    return sorted.firstWhere(
      (row) => '${row['name'] ?? ''}'.contains('标准'),
      orElse: () => sorted.first,
    );
  }

  /// discount 形如「20%」/「20」，表示在原价基础上减 20%。
  static int? _discountOf(Map<String, dynamic>? row) {
    if (row == null) return null;
    final text = '${row['discount'] ?? ''}'.replaceAll('%', '').trim();
    if (text.isEmpty) return null;
    final value = double.tryParse(text)?.round() ?? 0;
    return value > 0 && value < 100 ? value : null;
  }

  static double _priceValue(Map<String, dynamic> row) {
    final cleaned = '${row['price'] ?? ''}'.replaceAll(RegExp(r'[^0-9.]'), '');
    return double.tryParse(cleaned) ?? 0;
  }

  static String _priceLabel(
    List<Map<String, dynamic>> versions, {
    bool applyDiscount = true,
  }) {
    final version = _displayVersion(versions);
    if (version == null) return '暂未上架';
    final value = _priceValue(version);
    final discount = applyDiscount ? _discountOf(version) : null;
    final effective = discount == null ? value : value * (1 - discount / 100);
    return effective > 0 ? '¥ ${effective.toStringAsFixed(2)}' : '免费';
  }

  static int _intOf(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? 0;

  static Future<List<Map<String, dynamic>>?> _get(
    String url,
    String key,
  ) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set('apikey', key);
      request.headers.set('Authorization', 'Bearer $key');
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      final text = await response.transform(utf8.decoder).join();
      final decoded = jsonDecode(text);
      if (decoded is! List) return null;
      return decoded.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
