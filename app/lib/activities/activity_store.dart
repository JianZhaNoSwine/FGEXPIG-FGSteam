import 'dart:async';

import 'package:flutter/foundation.dart';

import '../help/app_time.dart';
import '../net/api_client.dart';
import '../net/static_cache.dart';

/// 单个活动进行筛选与默认选中所需的最小信息。
///
/// 日期均按业务日保存（UTC 日历日，切换点 UTC+0 20:00），不含时区偏移。
class _ActivityInfo {
  const _ActivityInfo({
    required this.id,
    required this.sortOrder,
    required this.lastDate,
    required this.releaseDate,
    required this.announced,
  });

  final String id;
  final int sortOrder;

  /// 按 sort_order 排列的最后一个日程日期；无日程为 null。
  final DateTime? lastDate;

  /// 可解析的发行日期；发行日期为"已公告"或无法解析时为 null。
  final DateTime? releaseDate;

  /// 发行日期为"已公告"（无法解析成日期）即为预告，无论有无日程。
  /// 有日程的已公告活动代表即将重制，同样未出、算最新未出的预告。
  final bool announced;

  /// 新旧排序键：发行日期；预告（发行日期无法解析）无日期，永远算最新。
  DateTime? get recencyDate => releaseDate;
}

/// 人工无缝循环攻略：第一轮整首播放，第二轮及以后在 [mop, med] 区间循环。
/// 时间按「分:秒」记法（如 00:23 / 3:05），两端均为 null 表示无特殊循环。
class MusicLoopRange {
  const MusicLoopRange(this.mop, this.med);

  final double? mop;
  final double? med;

  static double? _parseSeconds(Object? raw) {
    if (raw == null) return null;
    final match = RegExp(r'^(\d{1,3}):([0-5]\d)(?:\.(\d{1,3}))?$')
        .firstMatch('$raw'.trim());
    if (match == null) return null;
    final fraction = match.group(3);
    return int.parse(match.group(1)!) * 60 +
        int.parse(match.group(2)!) +
        (fraction == null ? 0.0 : double.parse('0.$fraction'));
  }

  static MusicLoopRange? of(Object? mop, Object? med) {
    final start = _parseSeconds(mop);
    final end = _parseSeconds(med);
    if (start == null && end == null) return null;
    return MusicLoopRange(start, end);
  }
}

/// 活动数据统一来自云数据库（Supabase 111_shop_activities + 221_library_schedules）。
///
/// 规则（用户最终口径，优先于历史实现）：
///  1. 一级筛选：display == 1 才显示，display 为 0 / 11 / 其他值一律不显示。
///  2. 二级筛选：取最新的 9 个活动作为库存页底栏。新旧顺序按发行日期
///     （重制活动用重制后的发行日期，不再被首日程日期拖成旧活动）；
///     发行日期不可解析的「已公告」预告视为最新（含即将重制），
///     同类内沿用数据库 sort_order 大者更新——多个即将推出靠它排序。
///  3. 默认选中刻意与访客不同：访客取"最新已发行"，登录态取 9 格底栏内
///     "最近未发行"（发行日期晚于当前业务日中最早者，即最近一个档期）。
///     整栏没有未发行项时登录态取"最新已发行"；两者都取不到时保持空，
///     不使用任何本地兜底活动。
abstract final class ActivityStore {
  /// 活动队列只来自云数据库：网络失败时保持空，不使用任何本地兜底列表，
  /// 避免云队列晚到时旧下标错位落到 JFES115。
  static const int dockSize = 9;

  static List<String> ids = const <String>[];
  static String defaultId = '';
  static bool loadedFromCloud = false;

  /// 云端目录就绪（成功或彻底失败）后完成，供界面强制按数据库结果重选。
  static final Completer<void> ready = Completer<void>();

  /// 全部可见活动 id，按底栏同一条固定规则由旧到新排列。
  /// 详情区「所有活动」网格用它排序，保证与默认合集 9 格顺序一致。
  static List<String> orderedIds = const <String>[];

  /// 活动 id → 人工无缝循环区间（111 表的 mop / med）。
  static Map<String, MusicLoopRange> musicLoopRanges =
      const <String, MusicLoopRange>{};

  /// 已公告（发行日期无法解析）即"未推出/预告"的活动 id 集合。
  static final Set<String> _announcedIds = <String>{};

  /// 可解析发行日期的活动 id → 发行日期（UTC 业务日）。
  /// 与仅表示"预告"的 [_announcedIds] 分开保存，用于判定是否已经发行。
  static final Map<String, DateTime> _releaseDates = <String, DateTime>{};

  /// 活动是否未推出（预告）。未加载/云端失败时返回 false，按已推出处理。
  static bool isAnnounced(String activityId) =>
      _announcedIds.contains(activityId);

  /// 最新已发行活动 id：发行日期已到（不晚于当前业务日）的活动中，
  /// 发行日期最新的那个。
  ///
  /// 注意与"最新活动"区分：发行日期已确定但仍在未来的档期活动
  /// （如 2026-12-25 的 JFES200）不算已发行，不能作为默认选中项。
  static String get latestReleasedId {
    final today = AppTime.businessDay();
    for (var i = orderedIds.length - 1; i >= 0; i--) {
      final id = orderedIds[i];
      final release = _releaseDates[id];
      if (release != null && !release.isAfter(today)) return id;
    }
    // 云端未加载或全部为未来档期时，退回现有默认活动。
    return defaultId;
  }

  /// 云数据库返回后自增，供已用它兜底数据构建的界面刷新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<void> load() async {
    try {
      StaticCache.listen('activity', load);
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return;
      final bases = spec?.$2 ?? const <String>[];
      for (final base in bases) {
        // 111_shop_activities：一次取全量字段，严格按 display==1 在客户端筛选。
        final rows = await _fetchAll(
          base,
          key,
          '111_shop_activities',
          'id,display,release_date,sort_order,mop,med',
          null,
        );
        if (rows == null || rows.isEmpty) continue;

        // 日程必须成功获取。失败时放弃本次更新：不能把失败当作"所有活动无日程"，
        // 否则全部活动都会被误判为未截止的预告并发布错误排序。
        final schedules = await _fetchAll(
          base,
          key,
          '221_library_schedules',
          'activity_id,date,sort_order',
          'activity_id.asc,sort_order.asc',
        );
        if (schedules == null) continue;

        final infos = _buildInfos(rows, schedules);
        final dock = _selectDock(infos);
        if (dock.isEmpty) continue;

        // 全部可见活动按同一固定规则由旧到新，供详情区「所有活动」排序。
        final orderedAll = [...infos]..sort(_compareOldToNew);
        orderedIds = List<String>.unmodifiable(
          orderedAll.map((info) => info.id).toList(),
        );
        ids = [for (final info in dock) info.id];
        defaultId = _pickDefault(dock);
        final ranges = <String, MusicLoopRange>{};
        for (final row in rows) {
          final range = MusicLoopRange.of(row['mop'], row['med']);
          if (range != null) ranges['${row['id']}'] = range;
        }
        musicLoopRanges = Map<String, MusicLoopRange>.unmodifiable(ranges);
        _announcedIds
          ..clear()
          ..addAll(
            infos.where((info) => info.announced).map((info) => info.id),
          );
        _releaseDates
          ..clear()
          ..addEntries(
            infos
                .where((info) => info.releaseDate != null)
                .map((info) => MapEntry(info.id, info.releaseDate!)),
          );
        loadedFromCloud = true;
        revision.value++;
        if (!ready.isCompleted) ready.complete();

        // logo 只读本地缓存目录，由底栏显示时按需解码；在线下载后期接入。
        return;
      }
    } catch (_) {
      // 云端不可用时保持空队列，不发 revision、不伪造活动。
    }
    if (!ready.isCompleted) ready.complete();
  }

  /// 一级筛选：只有 display 严格等于 1 才显示。
  static bool isVisible(Map<String, dynamic> row) {
    final value = row['display'];
    if (value is num) return value == 1;
    return int.tryParse('$value') == 1;
  }

  /// 组装活动信息：日程按 sort_order 排序后取首条与末条。
  static List<_ActivityInfo> _buildInfos(
    List<Map<String, dynamic>> rows,
    List<Map<String, dynamic>> schedules,
  ) {
    final byActivity = <String, List<Map<String, dynamic>>>{};
    for (final row in schedules) {
      final id = '${row['activity_id'] ?? ''}';
      final date = _parseScheduleDate('${row['date'] ?? ''}');
      if (id.isEmpty || date == null) continue;
      byActivity.putIfAbsent(id, () => []).add({
        'sort': _intOf(row['sort_order']),
        'date': date,
      });
    }

    final infos = <_ActivityInfo>[];
    for (final row in rows) {
      if (!isVisible(row)) continue;
      final id = '${row['id'] ?? ''}';
      if (id.isEmpty) continue;

      final scheduled = byActivity[id];
      DateTime? lastDate;
      if (scheduled != null && scheduled.isNotEmpty) {
        scheduled.sort(
          (a, b) => (a['sort'] as int).compareTo(b['sort'] as int),
        );
        lastDate = scheduled.last['date'] as DateTime;
      }

      final releaseRaw = '${row['release_date'] ?? ''}';
      final releaseDate = _parseReleaseDate(releaseRaw);
      // 预告判定只看发行日期能否解析成日期，与有无日程无关：
      // 有日程但发行日期为"已公告"= 即将重制，同样未出，算最新未出的预告。
      final announced = releaseDate == null;
      infos.add(
        _ActivityInfo(
          id: id,
          sortOrder: _intOf(row['sort_order']),
          lastDate: lastDate,
          releaseDate: releaseDate,
          announced: announced,
        ),
      );
    }
    return infos;
  }

  /// 由旧到新排序：按发行日期（重制活动用新发行日期），
  /// 预告（无发行日期）排最后；同类内 sort_order 大者更新（多个即将推出靠它排序）。
  static int _compareOldToNew(_ActivityInfo a, _ActivityInfo b) {
    final ad = a.recencyDate;
    final bd = b.recencyDate;
    if (ad == null && bd != null) return 1;
    if (ad != null && bd == null) return -1;
    if (ad != null && bd != null) {
      final byDate = ad.compareTo(bd);
      if (byDate != 0) return byDate;
    }
    return a.sortOrder.compareTo(b.sortOrder);
  }

  /// 二级筛选：取最新的 9 个活动。
  static List<_ActivityInfo> _selectDock(List<_ActivityInfo> infos) {
    final ordered = [...infos]..sort(_compareOldToNew);
    if (ordered.length <= dockSize) return ordered;
    return ordered.sublist(ordered.length - dockSize);
  }

  /// 活动是否完全截止：最后日程所属业务日在 UTC+0 20:00 结束后即截止，
  /// 切换时刻换算为 Windows 本地时区参与比较。
  /// 预告（已公告，含即将重制）一律未出、未截止，不参与日程判断。
  // 保留日程截止判定供后续活动状态扩展；默认选中已不再使用它做兜底。
  // ignore: unused_element
  static bool _isClosed(_ActivityInfo info, DateTime now) {
    if (info.announced) return false;
    final last = info.lastDate;
    if (last == null) return false;
    final deadline = AppTime.localStart(last.add(const Duration(days: 1)))
        .subtract(const Duration(milliseconds: 1));
    return now.isAfter(deadline);
  }

  /// 登录态默认选中：9 格底栏内发行日期晚于当前业务日、且日期最近的活动
  /// （与访客的"最新已发行"刻意相反，避免两个身份落在同一个活动上）。
  /// 整栏没有未发行项时只取"最新已发行"；两者都取不到返回空，不伪造选中。
  static String _pickDefault(List<_ActivityInfo> dock) {
    if (dock.isEmpty) return '';
    final today = AppTime.businessDay();
    final upcoming = <_ActivityInfo>[];
    final released = <_ActivityInfo>[];
    for (final info in dock) {
      final date = info.releaseDate;
      if (date == null) continue;
      if (date.isAfter(today)) {
        upcoming.add(info);
      } else {
        released.add(info);
      }
    }
    if (upcoming.isNotEmpty) {
      upcoming.sort((a, b) {
        final byDate = a.releaseDate!.compareTo(b.releaseDate!);
        return byDate != 0
            ? byDate
            : a.sortOrder.compareTo(b.sortOrder);
      });
      return upcoming.first.id;
    }
    if (released.isNotEmpty) {
      released.sort(_compareOldToNew);
      return released.last.id;
    }
    return '';
  }

  /// 日程日期为 ISO 格式：2026-05-29，按业务日解析。
  static DateTime? _parseScheduleDate(String raw) {
    return AppTime.parseBusinessDate(raw);
  }

  /// 发行日期可能是中文（2026 年 5 月 29 日）或 ISO，也可能为"已公告"。
  static DateTime? _parseReleaseDate(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;

    final chinese = RegExp(r'^(\d{4})\s*年\s*(\d{1,2})\s*月\s*(\d{1,2})\s*日?$')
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

  static int _intOf(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse('$value') ?? 0;
  }

  /// 分页拉取单张表。返回 null 表示网络/解析失败，空列表表示确实无数据。
  static Future<List<Map<String, dynamic>>?> _fetchAll(
    String base,
    String key,
    String table,
    String columns,
    String? order,
  ) async {
    const pageSize = 1000;
    final all = <Map<String, dynamic>>[];
    var offset = 0;
    while (offset <= 20000) {
      var uri =
          '$base/rest/v1/$table?select=$columns&limit=$pageSize&offset=$offset';
      if (order != null) uri += '&order=$order';
      final page = await _fetchPage(uri, key);
      if (page == null) return null;
      all.addAll(page);
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    return all;
  }

  static Future<List<Map<String, dynamic>>?> _fetchPage(
    String uri,
    String key,
  ) async => StaticCache.rows(uri, key);
}
