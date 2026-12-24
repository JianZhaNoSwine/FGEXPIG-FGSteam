import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'server_heartbeat.dart';

/// 固化表本地缓存：启动时立即给出上一版数据，后台按 revision 只拉变化的表。
///
/// 这里只处理公开只读、全量读取的固化表。日志类与实时类仍走 ApiClient 直连；
/// 016_core_installers 因更新检查必须取最新值，172/362/231 因权限或用途特殊，
/// 均不在缓存清单内。
abstract final class StaticCache {
  static const String revisionTable = '018_core_revisions';

  /// 允许进入本地缓存的表。与 tools/cloud_import/schema.sql 的快照函数保持一致。
  static const Set<String> tables = <String>{
    '111_shop_activities',
    '112_shop_price',
    '113_shop_content',
    '114_shop_ads',
    '115_shop_awards',
    '116_shop_reviews',
    '017_core_versions',
    '211_library_achievements',
    '221_library_schedules',
    '241_library_codes',
    '311_commu_resources',
  };

  /// 缓存落盘后自增。Store 可通过 [listen] 在后台刷新完成后重新读取。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static const Set<String> _reservedParams = <String>{
    'select',
    'order',
    'limit',
    'offset',
  };

  static final Map<String, List<Map<String, dynamic>>> _memory =
      <String, List<Map<String, dynamic>>>{};
  static final Map<String, Future<void> Function()> _listeners =
      <String, Future<void> Function()>{};
  static Map<String, dynamic>? _manifest;
  static Future<void>? _refreshing;
  static bool _prewarmStarted = false;
  static Timer? _pollTimer;

  /// 与好友轮询 / 在线心跳回报同步的刷新间隔。
  static const Duration pollInterval = Duration(seconds: 20);

  static Directory get _directory {
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      return Directory('$appData${Platform.pathSeparator}FGSteam${Platform.pathSeparator}data');
    }
    return Directory('${Directory.systemTemp.path}${Platform.pathSeparator}FGSteam-data');
  }

  static File _tableFile(String table) =>
      File('${_directory.path}${Platform.pathSeparator}$table.json');

  static File get _manifestFile =>
      File('${_directory.path}${Platform.pathSeparator}manifest.json');

  /// 注册一个缓存刷新回调；同名回调只注册一次。
  static void listen(String name, Future<void> Function() callback) {
    if (_listeners.containsKey(name)) return;
    _listeners[name] = callback;
    revision.addListener(() {
      final registered = _listeners[name];
      if (registered != null) unawaited(registered());
    });
  }

  /// 在开屏阶段启动后台 revision 检查，不阻塞首屏。
  static void prewarm() {
    if (_prewarmStarted) return;
    _prewarmStarted = true;
    scheduleRefresh();
    // 与好友轮询（20 秒）和心跳回报同步：在线时按 revision 增量刷新固化表，
    // 无变化时仅一次轻量查询，不写盘、不触发监听。
    _pollTimer ??= Timer.periodic(pollInterval, (_) {
      if (!ServerHeartbeat.disconnected.value) scheduleRefresh();
    });
  }

  static void scheduleRefresh() {
    if (_refreshing != null) return;
    final future = _refresh().whenComplete(() {
      _refreshing = null;
    });
    _refreshing = future;
  }

  static Future<void> refresh() {
    scheduleRefresh();
    return _refreshing ?? Future<void>.value();
  }

  /// 读取一张固化表。命中本地缓存时立即返回；未命中才等待快照或网络。
  /// 非固化表（含 251_library_entries 等实时/个人数据）原样透传给 ApiClient。
  static Future<List<Map<String, dynamic>>?> rows(
    String url,
    String key,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return ApiClient.getRows(url, key);
    final table = _tableOf(uri);
    if (table == null) return ApiClient.getRows(url, key);

    final cached = await _read(table);
    if (cached != null) {
      prewarm();
      return _query(cached, uri.queryParameters);
    }

    await refresh();
    final fresh = await _read(table);
    if (fresh != null) return _query(fresh, uri.queryParameters);

    // 首装快照和 revision 都不可用时退回原请求，保持旧版行为。
    return ApiClient.getRows(url, key);
  }

  static String? _tableOf(Uri uri) {
    final segments = uri.pathSegments;
    final index = segments.indexOf('v1');
    if (index < 0 || index + 1 >= segments.length) return null;
    final table = segments[index + 1];
    return tables.contains(table) ? table : null;
  }

  static Future<List<Map<String, dynamic>>?> _read(String table) async {
    final memory = _memory[table];
    if (memory != null) return memory;
    try {
      final file = _tableFile(table);
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return null;
      final rows = decoded.whereType<Map<String, dynamic>>().toList(
            growable: false,
          );
      _memory[table] = rows;
      return rows;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _write(
    String table,
    List<Map<String, dynamic>> rows,
  ) async {
    final file = _tableFile(table);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(rows));
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
    _memory[table] = List<Map<String, dynamic>>.unmodifiable(rows);
  }

  static Future<Map<String, dynamic>> _loadManifest() async {
    final existing = _manifest;
    if (existing != null) return existing;
    try {
      final decoded = jsonDecode(await _manifestFile.readAsString());
      if (decoded is Map<String, dynamic>) {
        final revisions = decoded['revisions'];
        final dates = decoded['dates'];
        return _manifest = <String, dynamic>{
          'revisions': revisions is Map
              ? Map<String, dynamic>.from(revisions)
              : <String, dynamic>{},
          'dates': dates is Map
              ? Map<String, dynamic>.from(dates)
              : <String, dynamic>{},
        };
      }
    } catch (_) {
      // 清单缺失或损坏时按首次安装处理。
    }
    return _manifest = <String, dynamic>{
      'revisions': <String, dynamic>{},
      'dates': <String, dynamic>{},
    };
  }

  static Future<void> _saveManifest(Map<String, dynamic> manifest) async {
    final file = _manifestFile;
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(manifest));
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
    _manifest = manifest;
  }

  static Future<void> _refresh() async {
    try {
      await _directory.create(recursive: true);
      final spec = await ApiClient.config();
      if (spec == null) return;
      final key = spec.$1;
      final bases = spec.$2;
      if (key.isEmpty || bases.isEmpty) return;

      final manifest = await _loadManifest();
      final revisions = manifest['revisions'] as Map<String, dynamic>;
      final dates = manifest['dates'] as Map<String, dynamic>;

      Map<String, String> remote = const <String, String>{};
      for (final base in bases) {
        final rows = await ApiClient.getRows(
          '$base/rest/v1/$revisionTable?select=table_name,revision',
          key,
        );
        if (rows == null) continue;
        remote = <String, String>{
          for (final row in rows)
            '${row['table_name']}': '${row['revision']}',
        };
        break;
      }
      if (remote.isEmpty) return;

      var changed = false;
      if (revisions.isEmpty) {
        // 首装：一次 RPC 取回全部固化表，避免 N 次冷启动请求。
        for (final base in bases) {
          final snapshot = await ApiClient.postJson(
            '$base/rest/v1/rpc/static_snapshot',
            const <String, Object?>{},
            key: key,
          );
          if (snapshot == null) continue;
          for (final table in tables) {
            final value = snapshot[table];
            if (value is! List) continue;
            final rows = value.whereType<Map<String, dynamic>>().toList();
            await _write(table, rows);
            revisions[table] = remote[table] ?? '0';
            dates[table] = _today();
            changed = true;
          }
          break;
        }
      }

      if (!changed) {
        for (final table in tables) {
          final revision = remote[table];
          if (revision == null) continue;
          final expired =
              table == '114_shop_ads' && dates[table] != _today();
          if (revisions[table] == revision && !expired) continue;
          for (final base in bases) {
            final rows = await _fetchAll(base, key, table);
            if (rows == null) continue;
            await _write(table, rows);
            revisions[table] = revision;
            dates[table] = _today();
            changed = true;
            break;
          }
        }
      }

      if (!changed) return;
      await _saveManifest(manifest);
      revision.value++;
    } catch (_) {
      // 后台刷新失败时保留上一版缓存，下一次进入页面会再尝试。
    }
  }

  static String _today() => DateTime.now().toIso8601String().substring(0, 10);

  static Future<List<Map<String, dynamic>>?> _fetchAll(
    String base,
    String key,
    String table,
  ) async {
    const pageSize = 1000;
    final all = <Map<String, dynamic>>[];
    var offset = 0;
    while (offset <= 50000) {
      final page = await ApiClient.getRows(
        '$base/rest/v1/$table?select=*&limit=$pageSize&offset=$offset',
        key,
      );
      if (page == null) return null;
      all.addAll(page);
      if (page.length < pageSize) break;
      offset += pageSize;
    }
    return all;
  }

  /// 在缓存行上复刻 PostgREST 的 eq/in、排序、分页与字段投影。
  /// 当前固化表只使用这些查询形态；其他运算符留给 ApiClient 直连处理。
  static List<Map<String, dynamic>> _query(
    List<Map<String, dynamic>> rows,
    Map<String, String> parameters,
  ) {
    Iterable<Map<String, dynamic>> result = rows;
    for (final entry in parameters.entries) {
      if (_reservedParams.contains(entry.key)) continue;
      final expression = entry.value;
      if (expression.startsWith('eq.')) {
        final expected = expression.substring(3);
        result = result.where(
          (row) => _equals(row[entry.key], expected),
        );
      } else if (expression.startsWith('in.(') &&
          expression.endsWith(')')) {
        final expected = expression
            .substring(4, expression.length - 1)
            .split(',')
            .where((value) => value.isNotEmpty)
            .toList();
        result = result.where(
          (row) => expected.any((value) => _equals(row[entry.key], value)),
        );
      }
    }

    final order = parameters['order'];
    if (order != null && order.isNotEmpty) {
      final specifications = order.split(',').map(_orderSpec).where(
            (specification) => specification != null,
          ).toList();
      final sorted = result.toList();
      sorted.sort((a, b) {
        for (final specification in specifications) {
          final comparison = _compare(
            a[specification!.field],
            b[specification.field],
          );
          if (comparison != 0) {
            return specification.descending ? -comparison : comparison;
          }
        }
        return 0;
      });
      result = sorted;
    }

    final offset = int.tryParse(parameters['offset'] ?? '') ?? 0;
    final limit = int.tryParse(parameters['limit'] ?? '');
    var selected = result.skip(offset).toList();
    if (limit != null) selected = selected.take(limit).toList();

    final fields = parameters['select'];
    if (fields != null && fields.isNotEmpty) {
      final names = fields
          .split(',')
          .map((name) => name.trim())
          .where((name) => name.isNotEmpty && name != '*')
          .toList();
      if (names.isEmpty) {
        return List<Map<String, dynamic>>.unmodifiable(selected);
      }
      return selected
          .map(
            (row) => <String, dynamic>{
              for (final name in names)
                if (row.containsKey(name)) name: row[name],
            },
          )
          .toList(growable: false);
    }
    return List<Map<String, dynamic>>.unmodifiable(selected);
  }

  static _OrderSpec? _orderSpec(String raw) {
    final parts = raw.trim().split('.');
    if (parts.isEmpty || parts.first.isEmpty) return null;
    return _OrderSpec(
      parts.first,
      parts.length > 1 && parts.last == 'desc',
    );
  }

  static bool _equals(Object? value, String expected) {
    if (value == null) return false;
    if (value is num) return num.tryParse(expected) == value;
    if (value is bool) return expected == value.toString();
    return '$value' == expected;
  }

  static int _compare(Object? a, Object? b) {
    if (a == null && b == null) return 0;
    if (a == null) return -1;
    if (b == null) return 1;
    if (a is num && b is num) return a.compareTo(b);
    final left = num.tryParse('$a');
    final right = num.tryParse('$b');
    if (left != null && right != null) return left.compareTo(right);
    return '$a'.compareTo('$b');
  }
}

class _OrderSpec {
  const _OrderSpec(this.field, this.descending);

  final String field;
  final bool descending;
}
