
import 'package:flutter/foundation.dart';
import '../net/api_client.dart';

/// 热销榜一行：来自云端 121_shop_hot 的最新一期快照（只取前 9 名）。
///
/// 快照每行代表一个活动：该活动下所有地图的游玩数已由服务端相加。
/// 排名由服务端在每月 1/8/16/24 统一计算：本期新增游玩数降序，相同则按总游玩数降序。
/// [prevRank] 为 null 表示上一期不在榜上；[streakDays] 为连续在榜期数。
class MapHotEntry {
  const MapHotEntry({
    required this.activityId,
    required this.label,
    required this.rank,
    required this.prevRank,
    required this.streakDays,
  });

  final String activityId;
  final String label;
  final int rank;
  final int? prevRank;
  final int streakDays;
}

/// 热销榜只读数据层：Supabase 实时拉取最新一期快照，不落本地缓存。
abstract final class MapHotStore {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static final List<MapHotEntry> _entries = <MapHotEntry>[];

  static String? _key;
  static List<String> _bases = const <String>[];

  static List<MapHotEntry> get entries => List<MapHotEntry>.unmodifiable(_entries);

  /// 只读取云端最新一期热销榜快照，不做任何本地聚合兜底。
  /// 拉取失败时保留已有数据，不清空界面。
  static Future<void> load() async {
    try {
      await _ensureConfig();
      if (_key == null || _key!.isEmpty || _bases.isEmpty) return;
      final day = await _fetchLatestDay();
      if (day == null || day.isEmpty) return;
      final rows = await _fetchRows(day);
      if (rows == null) return;
      _entries
        ..clear()
        ..addAll(rows.map(_fromRow));
      revision.value++;
    } catch (_) {}
  }

  static MapHotEntry _fromRow(Map<String, dynamic> row) => MapHotEntry(
        activityId: row['activity_id'] == null ? '' : '${row['activity_id']}',
        label: '${row['label'] ?? ''}',
        rank: _int(row['rank']),
        prevRank: row['prev_rank'] == null ? null : _int(row['prev_rank']),
        streakDays: _int(row['streak_days']),
      );

  static int _int(dynamic value) =>
      value is num ? value.round() : int.tryParse('$value') ?? 0;

  static Future<void> _ensureConfig() async {
    if (_key != null && _key!.isNotEmpty) return;
    final spec = await ApiClient.config();
    if (spec == null) return;
    _key = spec.$1;
    _bases = spec.$2;
  }

  static Future<String?> _fetchLatestDay() async {
    final decoded = await _getJson(
      '121_shop_hot?select=snapshot_day&order=snapshot_day.desc&limit=1',
    );
    if (decoded is! List || decoded.isEmpty) return null;
    final row = decoded.first;
    if (row is! Map<String, dynamic>) return null;
    final day = row['snapshot_day'];
    return day == null ? null : '$day';
  }

  static Future<List<Map<String, dynamic>>?> _fetchRows(String day) async {
    const columns = 'activity_id,label,rank,prev_rank,streak_days';
    final decoded = await _getJson(
      '121_shop_hot?select=$columns'
      '&snapshot_day=eq.$day'
      '&rank=not.is.null'
      '&order=rank.asc'
      '&limit=9',
    );
    if (decoded is! List) return null;
    return decoded.whereType<Map<String, dynamic>>().toList();
  }

  static Future<dynamic> _getJson(String path) async {
    for (final base in _bases) {
      final decoded = await ApiClient.getDynamic('$base/rest/v1/$path', _key);
      if (decoded != null) return decoded;
    }
    return null;
  }}
