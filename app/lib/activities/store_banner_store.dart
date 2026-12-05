import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../help/app_time.dart';

/// 商店横幅优先级：今日推出 > 广告 > 即将推出 > 现已推出。
/// 与旧客户端一致：即将推出为日程前 1 天，今日推出为当天，现已推出为后 1~2 天。
enum StoreBannerKind {
  today,
  ad,
  upcoming,
  released;

  String get label => switch (this) {
    StoreBannerKind.today => '今日推出',
    StoreBannerKind.ad => '广告',
    StoreBannerKind.upcoming => '即将推出',
    StoreBannerKind.released => '现已推出',
  };
}

/// 云端 `ads` 表的一行：广告代码即素材文件夹名。
class StoreAd {
  const StoreAd({
    required this.id,
    required this.code,
    required this.start,
    required this.end,
  });

  final int id;
  final String code;
  final DateTime start;
  final DateTime end;

  bool activeOn(DateTime day) =>
      !day.isBefore(StoreBannerStore.dayOf(start)) &&
      !day.isAfter(StoreBannerStore.dayOf(end));
}

/// 广告素材目录：优先新客户端的 `ads/<code>`，同时兼容旧客户端的
/// `resources/ADS/<code>`（两者文件名均为 picture.webp / music.mp3）。
abstract final class StoreAdCatalog {
  static const String baseUrl = 'https://fgexpig.cc';

  static String picture(String code) =>
      '$baseUrl/ads/${Uri.encodeComponent(code)}/picture.webp';

  static String pictureLegacy(String code) =>
      '$baseUrl/resources/ADS/${Uri.encodeComponent(code)}/picture.webp';

  static String music(String code) =>
      '$baseUrl/ads/${Uri.encodeComponent(code)}/music.mp3';

  static String musicLegacy(String code) =>
      '$baseUrl/resources/ADS/${Uri.encodeComponent(code)}/music.mp3';
}

/// 当前展示的商店横幅。活动横幅用 activityId 取壁纸与 logo；
/// 广告横幅用 ad.code 取图片与音乐。
class StoreBanner {
  const StoreBanner({
    required this.kind,
    required this.text,
    this.activityId,
    this.ad,
  });

  final StoreBannerKind kind;
  final String text;
  final String? activityId;
  final StoreAd? ad;
}

/// 横幅数据：直接从云端 `114_shop_ads` + `111_shop_activities` + `221_library_schedules` 拉取，
/// 不写本地缓存，不造测试数据。拉取失败保留上一次结果。
abstract final class StoreBannerStore {
  static final ValueNotifier<StoreBanner?> current =
      ValueNotifier<StoreBanner?>(null);

  static List<StoreAd> ads = const <StoreAd>[];

  /// 最近一次成功拉取的活动/日程，供每次重进商店页重新随机广告时复用。
  static List<Map<String, dynamic>>? _activityRows;
  static List<Map<String, dynamic>>? _scheduleRows;

  /// 每次进入商店页重选一次：多个投放中的广告随机取一个，今日推出仍然优先。
  static void reselect() {
    final activities = _activityRows;
    final schedules = _scheduleRows;
    if (activities == null || schedules == null) return;
    current.value = _pick(activities, schedules);
  }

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
        final adRows = await _get(
          '$base/rest/v1/114_shop_ads?select=id,code,start_date,end_date&order=id.asc',
          key,
        );
        if (adRows == null) continue;
        final activityRows = await _get(
          '$base/rest/v1/111_shop_activities?select=id,display&display=eq.1',
          key,
        );
        if (activityRows == null) continue;
        final scheduleRows = await _get(
          '$base/rest/v1/221_library_schedules'
          '?select=activity_id,date,text,sort_order'
          '&order=activity_id.asc,sort_order.asc',
          key,
        );
        if (scheduleRows == null) continue;

        final parsed = <StoreAd>[];
        for (final row in adRows) {
          final ad = _adOf(row);
          if (ad != null) parsed.add(ad);
        }
        ads = parsed;
        _activityRows = activityRows;
        _scheduleRows = scheduleRows;
        current.value = _pick(activityRows, scheduleRows);
        return;
      }
    } catch (_) {
      // 云端失败：保留现有横幅，不发布空态或假数据。
    }
  }

  /// 横幅当前实际选中的广告：音乐只跟着它播放；横幅是活动时为 null。
  static StoreAd? activeAd() => current.value?.ad;

  /// 当天所有投放中的广告，横幅从中随机取一个。
  static List<StoreAd> activeAds([DateTime? now]) {
    final day = dayOf(now ?? DateTime.now());
    return [
      for (final ad in ads)
        if (ad.activeOn(day)) ad,
    ];
  }

  static StoreBanner? _pick(
    List<Map<String, dynamic>> activityRows,
    List<Map<String, dynamic>> scheduleRows,
  ) {
    final today = dayOf(DateTime.now());
    final visible = <String>{
      for (final row in activityRows)
        if ('${row['display'] ?? ''}' == '1' || row['display'] == 1)
          '${row['id'] ?? ''}',
    };
    return _pickWithVisible(today, scheduleRows, visible);
  }

  static StoreBanner? _pickWithVisible(
    DateTime today,
    List<Map<String, dynamic>> scheduleRows,
    Set<String> visibleIds,
  ) {
    final candidates =
        <({StoreBannerKind kind, String id, String text, int day})>[];
    for (final row in scheduleRows) {
      final id = '${row['activity_id'] ?? ''}';
      if (!visibleIds.contains(id)) continue;
      final date = AppTime.parseBusinessDate('${row['date'] ?? ''}');
      if (date == null) continue;
      final diff = dayOf(date).difference(today).inDays;
      final kind = switch (diff) {
        0 => StoreBannerKind.today,
        1 => StoreBannerKind.upcoming,
        -2 || -1 => StoreBannerKind.released,
        _ => null,
      };
      if (kind == null) continue;
      candidates.add((
        kind: kind,
        id: id,
        text: '${row['text'] ?? ''}'.trim(),
        day: diff,
      ));
    }

    final best = candidates
        .map((item) => _priority(item.kind))
        .fold<int>(99, (a, b) => a < b ? a : b);
    StoreBanner? normal;
    if (best < 99) {
      // 同一优先级内按 old client 的确定性取首项，跨天自然随日程变化。
      final pool = candidates.where((item) => _priority(item.kind) == best);
      for (final item in pool) {
        normal = StoreBanner(
          kind: item.kind,
          text: item.text,
          activityId: item.id,
        );
        break;
      }
    }

    // 只有今天没有活动推出时才让广告顶上（今日推出 > 广告 > 其它）。
    // 多个投放中的广告每次只随机展示一个，音乐也跟着这个选择走。
    if (best != _priority(StoreBannerKind.today)) {
      final pool = activeAds(today);
      if (pool.isNotEmpty) {
        final ad = pool[Random().nextInt(pool.length)];
        return StoreBanner(kind: StoreBannerKind.ad, text: '', ad: ad);
      }
    }
    return normal;
  }

  static int _priority(StoreBannerKind kind) => switch (kind) {
    StoreBannerKind.today => 0,
    StoreBannerKind.upcoming => 1,
    StoreBannerKind.released => 2,
    StoreBannerKind.ad => 1,
  };

  static StoreAd? _adOf(Map<String, dynamic> row) {
    final code = '${row['code'] ?? ''}'.trim();
    final start = AppTime.parseBusinessDate('${row['start_date'] ?? ''}');
    final end = AppTime.parseBusinessDate('${row['end_date'] ?? ''}');
    if (code.isEmpty || start == null || end == null) return null;
    return StoreAd(
      id: int.tryParse('${row['id'] ?? ''}') ?? 0,
      code: code,
      start: start,
      end: end,
    );
  }

  /// 归一到业务日（UTC+0 20:00 切换），用于横幅的今天/明天/已推出判定。
  static DateTime dayOf(DateTime value) => AppTime.businessDay(value);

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
