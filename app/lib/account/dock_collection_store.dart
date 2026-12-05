import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../theme/palette.dart';
import '../activities/activity_catalog.dart';
import '../activities/activity_store.dart';
import 'auth_store.dart';

/// 底栏合集：第一项「默认」不入库，展示当前底栏 9 个活动；
/// 其余为账号自定义合集，走云端 RPC `dock_collections_get/save`。
abstract final class DockCollectionLimit {
  /// 自定义合集上限（不含默认项）；满额后 UI 与逻辑都不再允许新建。
  static const int max = 30;
}

class DockCollection {
  const DockCollection({
    this.id,
    required this.name,
    required this.color,
    required this.activities,
  });

  /// null 表示尚未落库的新合集（保存时由数据库生成 id）。
  final int? id;
  final String name;
  final String color;
  final List<String> activities;

  DockCollection copyWith({
    int? id,
    String? name,
    String? color,
    List<String>? activities,
  }) {
    return DockCollection(
      id: id ?? this.id,
      name: name ?? this.name,
      color: color ?? this.color,
      activities: activities ?? List<String>.from(this.activities),
    );
  }

  Map<String, Object?> toJson(int order) => <String, Object?>{
    'id': id,
    'collection_order': order,
    'name': name,
    'color': color,
    'activities': activities,
  };
}

/// 底栏合集数据层（不落本地缓存；所有数据实时走 Supabase RPC）。
abstract final class DockCollectionStore {
  /// 9 色板：圆点、右键颜色菜单与刻度线着色共用。
  static const List<String> colorKeys = <String>[
    'pink',
    'red',
    'orange',
    'yellow',
    'green',
    'cyan',
    'blue',
    'purple',
    'white',
  ];

  static const List<String> colorLabels = <String>[
    '粉',
    '红',
    '橙',
    '黄',
    '绿',
    '青',
    '蓝',
    '紫',
    '白',
  ];

  static const List<int> _colorValues = <int>[
    0xFFFF72B6,
    0xFFFF5566,
    0xFFFF9A3C,
    0xFFFFDE59,
    0xFF3BE86E,
    0xFF38D9D0,
    0xFF4D9BFF,
    0xFFB07BFF,
    0xFFE8EDF5,
  ];

  static int colorValue(String key) {
    final index = colorKeys.indexOf(key);
    return _colorValues[index < 0 ? 0 : index];
  }

  /// 云端已保存的自定义合集（不含默认项）。
  static final ValueNotifier<List<DockCollection>> saved =
      ValueNotifier<List<DockCollection>>(const <DockCollection>[]);

  /// 详情编辑区的草稿：取消丢弃、保存写库。
  static final ValueNotifier<List<DockCollection>> draft =
      ValueNotifier<List<DockCollection>>(const <DockCollection>[]);

  /// 云端全部可见活动 id（详情区下方网格）。
  static final ValueNotifier<List<String>> allActivities =
      ValueNotifier<List<String>>(const <String>[]);

  /// 当前选中的合集下标：0=默认粉色，1..n=自定义合集。
  static final ValueNotifier<int> activeIndex = ValueNotifier<int>(0);

  /// 数据变化 revision（新建/改名/改色/删除/排序/活动变更后触发重建）。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 是否正在详情区编辑：草稿态下底栏/详情槽位读 draft，否则读 saved。
  static bool editing = false;

  /// 合集数量（含默认项）。
  static int get count => saved.value.length + 1;

  /// 当前合集显示名：0=默认，其余取草稿/云端对应项。
  static String get currentName {
    final index = activeIndex.value;
    if (index <= 0) return '默认';
    final items = editing ? draft.value : saved.value;
    if (index > items.length) return '';
    return items[index - 1].name;
  }

  /// 刻度线颜色序列（含默认粉色）。
  static List<int> get rulerColors => <int>[
    Palette.accent.toARGB32(),
    for (final item in saved.value) colorValue(item.color),
  ];

  /// 当前合集占用的 9 个格子；不足补空串，多则截断。
  static List<String> get currentSlots {
    final index = activeIndex.value;
    final List<String> source;
    if (index <= 0) {
      source = ActivityCatalog.ids.take(9).toList();
    } else {
      final items = editing ? draft.value : saved.value;
      if (index > items.length) return List<String>.filled(9, '');
      source = items[index - 1].activities;
    }
    return <String>[
      for (var i = 0; i < 9; i++) i < source.length ? source[i] : '',
    ];
  }

  /// 进入详情时从云端快照复制一份草稿；取消直接丢弃。
  static void beginEdit() {
    // 新的一轮编辑开始后，之前那次后台保存失败也不能再回滚本地结果。
    _saveGeneration++;
    draft.value = _clone(saved.value);
    editing = true;
    revision.value++;
  }

  static void cancelEdit() {
    _saveGeneration++;
    draft.value = _clone(saved.value);
    editing = false;
    revision.value++;
  }

  static List<DockCollection> _clone(List<DockCollection> items) =>
      items.map((item) => item.copyWith()).toList(growable: true);

  static int _saveGeneration = 0;

  /// 保存草稿：本地立即提交，网络写入放到后台。
  /// 调用方点保存后可以先关闭详情、马上回到库存页，不等待 RPC。
  /// 网络失败时若用户尚未开始下一轮编辑，则回滚到保存前的快照。
  static Future<bool> saveEdit() async {
    final previous = _clone(saved.value);
    final snapshot = _clone(draft.value);
    final generation = ++_saveGeneration;
    // 本地提交先做完：库存页的合集/刻度立刻显示保存后的结果。
    saved.value = _clone(snapshot);
    editing = false;
    if (activeIndex.value >= count) activeIndex.value = count - 1;
    revision.value++;

    final token = AuthStore.token;
    if (token == null || token.isEmpty) return false;
    final spec = await _config();
    if (spec == null) {
      _rollbackSave(previous, generation);
      return false;
    }
    final (key, bases) = spec;
    final payload = <String, Object?>{
      'p_token': token,
      'p_collections': <Map<String, Object?>>[
        for (var i = 0; i < snapshot.length; i++) snapshot[i].toJson(i + 1),
      ],
    };
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/dock_collections_save',
        key,
        payload,
      );
      if (raw == null) continue;
      if (raw['ok'] != true) break;
      return true;
    }
    _rollbackSave(previous, generation);
    return false;
  }

  static void _rollbackSave(List<DockCollection> previous, int generation) {
    if (generation != _saveGeneration || editing) return;
    saved.value = previous;
    if (activeIndex.value >= count) activeIndex.value = count - 1;
    revision.value++;
  }

  /// 登录/切号后拉取云端合集与全部可见活动；未登录则清空。
  static Future<void> load() async {
    _saveGeneration++;
    editing = false;
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      saved.value = const <DockCollection>[];
      draft.value = const <DockCollection>[];
      allActivities.value = const <String>[];
      activeIndex.value = 0;
      revision.value++;
      return;
    }
    final spec = await _config();
    if (spec == null) return;
    final (key, bases) = spec;
    await Future.wait<void>(<Future<void>>[
      _loadCollections(bases, key, token),
      _loadActivities(bases, key, token),
    ]);
  }

  static Future<void> _loadCollections(
    List<String> bases,
    String key,
    String token,
  ) async {
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/dock_collections_get',
        key,
        <String, Object?>{'p_token': token},
      );
      if (raw == null || raw['ok'] != true) continue;
      final rows = raw['collections'];
      if (rows is! List) continue;
      final list = <DockCollection>[];
      for (final item in rows) {
        if (item is! Map) continue;
        final activities = item['activities'];
        list.add(
          DockCollection(
            id: (item['id'] as num?)?.toInt(),
            name: '${item['name'] ?? '新合集'}',
            color: '${item['color'] ?? 'pink'}',
            activities: activities is List
                ? activities.map((e) => '$e').toList()
                : <String>[],
          ),
        );
      }
      saved.value = List<DockCollection>.unmodifiable(list);
      draft.value = _clone(saved.value);
      if (activeIndex.value >= count) activeIndex.value = count - 1;
      revision.value++;
      return;
    }
  }

  static Future<void> _loadActivities(
    List<String> bases,
    String key,
    String token,
  ) async {
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/dock_activities_all',
        key,
        <String, Object?>{'p_token': token},
      );
      if (raw == null || raw['ok'] != true) continue;
      final rows = raw['activities'];
      if (rows is! List) continue;
      final fetched = rows
          .map((item) => '${item is Map ? item['id'] ?? '' : item}')
          .where((id) => id.isNotEmpty)
          .toList();
      // 按底栏固定规则（首日程 > 发行日期 > 已公告，sort_order）排序：
      // RPC 只返回 sort_order，顺序与库存页 9 格不一致，这里以云端
      // ActivityStore 的同一条规则重排，保证「所有活动」顺序稳定。
      final rank = <String, int>{
        for (var i = 0; i < ActivityStore.orderedIds.length; i++)
          ActivityStore.orderedIds[i]: i,
      };
      fetched.sort((a, b) {
        final ra = rank[a] ?? 1 << 30;
        final rb = rank[b] ?? 1 << 30;
        return ra.compareTo(rb);
      });
      allActivities.value = List<String>.unmodifiable(fetched);
      revision.value++;
      return;
    }
  }

  static Future<(String, List<String>)?> _config() async {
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
      return (key, bases);
    } catch (_) {
      return null;
    }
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
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) return decoded;
      // PostgREST 对部分 jsonb 返回值会包一层数组。
      if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
        return decoded.first as Map<String, dynamic>;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
