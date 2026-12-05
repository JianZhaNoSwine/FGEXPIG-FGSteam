import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../help/app_time.dart';
import '../i18n/i18n.dart';

/// 地图统计行：三项原始值与点赞率/赞踩比由客户端按统一接口结果计算回传；
/// 地图流行榜跑分改由客户端按四项新口径计算，不再使用服务端 score。
class MapStat {
  const MapStat({
    required this.code,
    required this.activityId,
    required this.label,
    required this.plays,
    required this.likes,
    required this.dislikes,
    required this.published,
    required this.likeRate,
    required this.likeRatio,
    required this.score,
    required this.refreshedDay,
    required this.fetchedAt,
  });

  final String code;
  final String activityId;
  final String label;
  final int plays;
  final int likes;
  final int dislikes;
  final DateTime? published;
  final double likeRate;
  /// -1 表示无穷大（赞踩比为 ∞，服务端用 -1 存）。
  final double likeRatio;
  final double score;
  final String? refreshedDay;
  final DateTime fetchedAt;

  /// 地图流行榜四项分数：游玩数/10、(点赞-点踩)/10、点赞率×1000、
  /// 赞踩比×100（最高计 1000）。赞踩比 -1 表示无穷大（无点踩），
  /// 按满分 1000 计，蓝色分块满格显示。
  double get playsScore => plays / 10;
  double get netLikesScore => (likes - dislikes) / 10;
  double get likeRateScore => likeRate * 1000;
  double get likeRatioScore => likeRatio < 0
      ? 1000.0
      : (likeRatio * 100).clamp(0.0, 1000.0).toDouble();
  double get popularityScore => playsScore +
      netLikesScore +
      likeRateScore +
      likeRatioScore;

  /// 游玩数不足 100 不计分，沿用旧规则排在有分地图之后。
  bool get scored => plays >= 100 && popularityScore > 0;
}

/// 地图流行榜一行：原始数据完全相同的地图合并为一行，按分数连续排名。
/// 行内保留全部地图名，界面只去掉旧的「等 N 张」合并后缀。
class MapLeaderRow {
  const MapLeaderRow({
    required this.rank,
    required this.name,
    required this.value,
    required this.unscored,
    required this.stale,
    required this.count,
    required this.items,
  });

  final int rank;
  final String name;
  final double value;
  final bool unscored;
  final bool stale;
  final int count;
  final List<MapStat> items;

  MapStat get first => items.first;
}

/// 地图统计数据：客户端只读云端 321_commu_maps；采集任务由本类在后台接力完成。
abstract final class MapStatsStore {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static final List<MapStat> _stats = <MapStat>[];

  /// 服务端确认「本轮全部地图已刷新」时落库的真实完成时间，只读。
  static DateTime? _lastRoundCompletedAt;
  static String? _token;
  static DateTime? _pausedUntil;
  static bool _started = false;
  static bool _working = false;
  static Timer? _retryTimer;
  static String _configKey = '';
  static List<String> _bases = const <String>[];

  static List<MapStat> get stats => List<MapStat>.unmodifiable(_stats);

  /// 服务端确认本轮全部地图刷新完成后写入的真实时刻。
  /// 不再由客户端根据最早抓取时间推断，表缺失或尚未产生首轮记录时返回 null。
  static DateTime? get lastFetchedAt => _lastRoundCompletedAt;

  /// 当前业务日（UTC+0 20:00 切换），格式与服务端 refreshed_day 一致。
  static String get todayUtc {
    final day = AppTime.businessDay();
    return '${day.year}-${day.month}-${day.day}';
  }

  /// 按新的四项跑分降序；游玩数不足 100 的无分地图排在有分地图之后，
  /// 按游玩数 / 点赞数 / 点踩数三级降序。原始数据完全相同的地图合并成一行，
  /// 行内列出全部地图名，不再显示旧的「等 N 张」后缀。
  static List<MapLeaderRow> leaderboard() {
    final scored = _stats.where((item) => item.scored).toList()
      ..sort((a, b) {
        final byScore = b.popularityScore.compareTo(a.popularityScore);
        return byScore != 0 ? byScore : b.plays.compareTo(a.plays);
      });
    final unscored = _stats.where((item) => !item.scored).toList()
      ..sort((a, b) {
        final byPlays = b.plays.compareTo(a.plays);
        if (byPlays != 0) return byPlays;
        final byLikes = b.likes.compareTo(a.likes);
        return byLikes != 0 ? byLikes : a.dislikes.compareTo(b.dislikes);
      });

    final groups = <List<MapStat>>[];
    void collect(List<MapStat> items) {
      for (final item in items) {
        final signature = _signature(item);
        if (groups.isNotEmpty &&
            _signature(groups.last.first) == signature) {
          groups.last.add(item);
        } else {
          groups.add(<MapStat>[item]);
        }
      }
    }

    collect(scored);
    collect(unscored);

    final rows = <MapLeaderRow>[];
    for (var index = 0; index < groups.length; index++) {
      final items = groups[index];
      final first = items.first;
      rows.add(MapLeaderRow(
        rank: index + 1,
        name: items.map((item) => I18n.tr(item.label)).join('、'),
        value: first.popularityScore,
        unscored: !first.scored,
        stale: first.refreshedDay != todayUtc,
        count: items.length,
        items: items,
      ));
    }
    return rows;
  }

  /// 同数据判定：悬停明细里的五项原始值全部一致才合并。
  static String _signature(MapStat item) => <String>[
        '${item.plays}',
        '${item.likes}',
        '${item.dislikes}',
        item.likeRate.toString(),
        item.likeRatio.toString(),
      ].join('|');

  /// 拉取云端统计数据；失败时保留已有数据。
  static Future<void> load() async {
    try {
      await _ensureConfig();
      for (final base in _bases) {
        final rows = await _fetchAll(base, '321_commu_maps', 'code,activity_id,label,plays,likes,dislikes,published,like_rate,like_ratio,score,refreshed_day,fetched_at');
        if (rows == null) continue;
        _stats
          ..clear()
          ..addAll(rows.map(_fromRow));
        await _loadRound(base);
        revision.value++;
        return;
      }
    } catch (_) {}
  }

  /// 读取服务端落库的真实一轮完成时间；请求失败时保留已有值。
  static Future<void> _loadRound(String base) async {
    final page = await _fetchPage(
      '$base/rest/v1/325_commu_log?select=last_completed_at&id=eq.true',
    );
    if (page == null || page.isEmpty) return;
    final raw = page.first['last_completed_at'];
    if (raw == null) return;
    final parsed = AppTime.parseCloudTime('$raw');
    if (parsed != null) _lastRoundCompletedAt = parsed.toUtc();
  }

  /// 启动后台接力采集；重复调用只会生效一次。
  static void start() {
    if (_started) return;
    _started = true;
    unawaited(_begin());
  }

  static Future<void> _begin() async {
    await _ensureConfig();
    if (_bases.isEmpty) return;
    await load();
    await _work();
  }

  static MapStat _fromRow(Map<String, dynamic> row) {
    final published = AppTime.parseCloudTime('${row['published'] ?? ''}');
    final fetched = AppTime.parseCloudTime('${row['fetched_at'] ?? ''}') ??
        DateTime.fromMillisecondsSinceEpoch(0);
    return MapStat(
      code: '${row['code'] ?? ''}',
      activityId: '${row['activity_id'] ?? ''}',
      label: '${row['label'] ?? ''}',
      plays: _int(row['plays']),
      likes: _int(row['likes']),
      dislikes: _int(row['dislikes']),
      published: published,
      likeRate: _double(row['like_rate']),
      likeRatio: _double(row['like_ratio']),
      score: _double(row['score']),
      refreshedDay: row['refreshed_day'] == null ? null : '${row['refreshed_day']}',
      fetchedAt: fetched,
    );
  }

  static int _int(dynamic value) => value is num ? value.round() : int.tryParse('$value') ?? 0;
  static double _double(dynamic value) => value is num ? value.toDouble() : double.tryParse('$value') ?? 0;

  static Future<void> _ensureConfig() async {
    if (_configKey.isNotEmpty) return;
    final config = jsonDecode(await rootBundle.loadString('assets/supabase.json')) as Map<String, dynamic>;
    _configKey = '${config['anon_key'] ?? ''}';
    _bases = <String>[
      '${config['url'] ?? ''}',
      '${config['fallback_url'] ?? ''}',
    ].map((base) => base.trim().replaceAll(RegExp(r'/+$'), '')).where((base) => base.isNotEmpty).toList();
  }

  static Map<String, String> get _headers => <String, String>{
    'apikey': _configKey,
    'Authorization': 'Bearer $_configKey',
    'Content-Type': 'application/json; charset=utf-8',
  };

  static Future<void> _work() async {
    if (_working || _bases.isEmpty || _configKey.isEmpty) return;
    _working = true;
    // 本轮结束后多久再领下一块：默认失败退避 30 秒，成功跑完一块则归零立即续跑。
    var nextDelay = const Duration(seconds: 30);
    var paused = false;
    try {
      final pause = _pausedUntil?.difference(DateTime.now()) ?? Duration.zero;
      if (pause > Duration.zero) {
        nextDelay = pause > const Duration(minutes: 5) ? const Duration(minutes: 5) : pause;
        return;
      }
      if (_token == null || _token!.isEmpty) {
        final token = await _callFunction('map_token', <String, dynamic>{});
        final value = token?['token'];
        if (value == null) return;
        _token = '$value';
      }
      final claimed = await _callFunction('map_claim', <String, dynamic>{'token': _token});
      if (claimed == null) return;
      final pausedUntil = claimed['pausedUntil'];
      if (pausedUntil != null) {
        _pausedUntil = AppTime.parseCloudTime('$pausedUntil');
      }
      final rawCodes = claimed['codes'];
      if (rawCodes is! List || rawCodes.isEmpty) {
        nextDelay = const Duration(minutes: 1);
        return;
      }
      final blockId = '${claimed['blockId'] ?? ''}';
      final codes = rawCodes.whereType<Map<String, dynamic>>().toList();
      for (var index = 0; index < codes.length; index++) {
        if (index > 0) {
          await Future<void>.delayed(Duration(seconds: 8 + DateTime.now().microsecond % 4000 ~/ 1000));
        }
        final code = '${codes[index]['code'] ?? ''}';
        final result = await _fetchCode(code);
        final response = await _callFunction('map_submit', <String, dynamic>{
          'token': _token,
          'blockId': blockId,
          'results': <Map<String, dynamic>>[result],
        });
        final nextPause = response?['pausedUntil'];
        if (nextPause != null) {
          _pausedUntil = AppTime.parseCloudTime('$nextPause');
          paused = true;
          break;
        }
      }
      await load();
      if (!paused) nextDelay = Duration.zero;
    } finally {
      _scheduleNext(nextDelay);
    }
  }

  /// 一轮结束后调度下一轮：跑完一块立刻续跑，空块/失败/风控退避后再试，
  /// 避免没有任务时空转刷接口。续跑用 Timer.run 而非直接递归，防止栈累积。
  static void _scheduleNext(Duration delay) {
    _working = false;
    _retryTimer?.cancel();
    if (delay <= Duration.zero) {
      Timer.run(() => unawaited(_work()));
    } else {
      _retryTimer = Timer(delay, () {
        _retryTimer = null;
        unawaited(_work());
      });
    }
  }

  static Future<Map<String, dynamic>> _fetchCode(String code) async {
    const api = 'https://api2.fallguysdb.info/api/creative/';
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse('$api$code.json'));
      request.headers.set('Cache-Control', 'no-store');
      final response = await request.close().timeout(const Duration(seconds: 15));
      final retryAfter = response.headers.value('retry-after');
      if (response.statusCode == 404) {
        return <String, dynamic>{'code': code, 'status': 'notfound'};
      }
      if (response.statusCode != 200) {
        final seconds = int.tryParse(retryAfter ?? '') ?? 0;
        return <String, dynamic>{
          'code': code,
          'status': 'error',
          'retryAfterMs': seconds * 1000,
        };
      }
      final decoded = jsonDecode(await response.transform(utf8.decoder).join());
      final data = decoded is Map<String, dynamic> && decoded['data'] is Map<String, dynamic>
          ? decoded['data'] as Map<String, dynamic>
          : <String, dynamic>{};
      final level = data['level'] is Map<String, dynamic> ? data['level'] as Map<String, dynamic> : <String, dynamic>{};
      final snapshot = data['snapshot'] is Map<String, dynamic> ? data['snapshot'] as Map<String, dynamic> : <String, dynamic>{};
      final stats = snapshot['stats'] is Map<String, dynamic> ? snapshot['stats'] as Map<String, dynamic> : <String, dynamic>{};
      final metadata = snapshot['version_metadata'] is Map<String, dynamic> ? snapshot['version_metadata'] as Map<String, dynamic> : <String, dynamic>{};
      final plays = _int(level['play_count']);
      final likes = _int(stats['likes']);
      final dislikes = _int(stats['dislikes']);
      final likeRate = plays > 0 ? likes / plays : 0.0;
      final likeRatio = dislikes > 0 ? likes / dislikes : likes > 0 ? -1.0 : 0.0;
      return <String, dynamic>{
        'code': code,
        'status': 'ok',
        'plays': plays,
        'likes': likes,
        'dislikes': dislikes,
        'published': '${metadata['last_modified_date'] ?? ''}',
        'likeRate': likeRate,
        'likeRatio': likeRatio,
      };
    } catch (_) {
      return <String, dynamic>{'code': code, 'status': 'network'};
    } finally {
      client.close(force: true);
    }
  }

  static Future<Map<String, dynamic>?> _callFunction(String name, Map<String, dynamic> body) async {
    for (final base in _bases) {
      try {
        final client = HttpClient()
          ..userAgent = 'FGSteam/1.0'
          ..connectionTimeout = const Duration(seconds: 8);
        final request = await client.postUrl(Uri.parse('$base/functions/v1/$name'));
        _headers.forEach(request.headers.set);
        request.add(utf8.encode(jsonEncode(body)));
        final response = await request.close().timeout(const Duration(seconds: 20));
        final text = await response.transform(utf8.decoder).join();
        client.close(force: true);
        if (response.statusCode != HttpStatus.ok) continue;
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
    }
    return null;
  }

  static Future<List<Map<String, dynamic>>?> _fetchAll(String base, String table, String columns) async {
    const pageSize = 1000;
    final all = <Map<String, dynamic>>[];
    var offset = 0;
    while (offset <= 20000) {
      final uri = '$base/rest/v1/$table?select=$columns&limit=$pageSize&offset=$offset&order=score.desc';
      final page = await _fetchPage(uri);
      if (page == null) return null;
      all.addAll(page);
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    return all;
  }

  static Future<List<Map<String, dynamic>>?> _fetchPage(String uri) async {
    final client = HttpClient()
      ..userAgent = 'FGSteam/1.0'
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.getUrl(Uri.parse(uri));
      request.headers.set('apikey', _configKey);
      request.headers.set('Authorization', 'Bearer $_configKey');
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(await response.transform(utf8.decoder).join());
      if (decoded is! List) return null;
      return decoded.whereType<Map<String, dynamic>>().toList();
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
