import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, instantiateImageCodec, Image;

import 'package:flutter/foundation.dart' show ValueNotifier;

import 'activity_cache.dart';

/// 活动中心的本地资源：按活动名读取 `events/<活动名>.js`（数据）与
/// `events/<活动名>.webp`（背景图）。读取顺序固定为：
/// 1. `%APPDATA%\FGSteam\events`（低级缓存下载目录，生产环境优先）；
/// 2. `C:\Users\Hachi\Documents\fgexpig\events`（本地源码回退，便于开发）。
///
/// 资源在首次访问时解码一次并常驻缓存，启动阶段由 AppShell 批量预热，
/// 切换活动时不再出现图片加载过程。缓存文件被下载器更新时会调用
/// [invalidate]，下一帧重新解码，不需要重启 App。
///
/// 数据文件保留 `.js` 后缀只是沿用历史约定，内容主体是严格 JSON 对象：
/// `window.FG_EVENT_CONFIG = { ... };` —— 这里只取首个 `{` 到末个 `}` 解析，
/// 不执行任何 JS。所有样式与内容都写在这个文件里，原生渲染器不写死主题色。
abstract final class ActivityAssetStore {
  /// 本地源码回退目录。
  static const String root = r'C:\Users\Hachi\Documents\fgexpig\events';

  /// 仅用于代码级测试的源码目录覆盖；生产保持 null。
  static String? sourceRootOverride;

  static String get sourceRoot => sourceRootOverride ?? root;

  /// 低级缓存中的活动目录；与 CacheDownloader 的落盘路径一致。
  static String? get cacheRoot {
    final base = ActivityCache.root;
    return base == null ? null : '$base\\events';
  }

  static final Map<String, Future<ActivityAsset?>> _pending =
      <String, Future<ActivityAsset?>>{};
  static final Map<String, ActivityAsset> _cache = <String, ActivityAsset>{};
  static final Map<String, int> _generation = <String, int>{};

  /// 缓存失效版本号：每次 [invalidate] 自增，供活动页监听并在当前活动资源
  /// 被下载器更新后重新解码。此前失效只清内存，页面无感知，导致同一活动
  /// 一直显示旧配置/旧背景图，须重启或切活动才刷新。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 启动后台预热：活动列表就绪后一次解码全部活动背景图。
  static Future<void> preload(Iterable<String> names) async {
    final unique = names.where((n) => n.trim().isNotEmpty).toSet();
    if (unique.isEmpty) return;
    await Future.wait<void>(
      unique.map((name) async {
        await load(name);
      }),
    );
  }

  /// 缓存文件更新后丢弃旧解码结果；正在读取的旧请求也不会回写缓存。
  static void invalidate(String name) {
    if (name.trim().isEmpty) return;
    _cache.remove(name);
    _pending.remove(name);
    _generation[name] = (_generation[name] ?? 0) + 1;
    // 通知活动页重解当前活动资源，无需重启或切活动。
    revision.value++;
  }

  static Future<ActivityAsset?> load(String name) {
    final cached = _cache[name];
    if (cached != null) return Future<ActivityAsset>.value(cached);
    final running = _pending[name];
    if (running != null) return running;
    final generation = _generation[name] ?? 0;
    final future = _read(name, generation);
    _pending[name] = future;
    return future;
  }

  /// 缓存优先：缓存目录命中非零文件即返回，否则回退本地源码目录。
  static Future<File?> _resolve(String name, String extension) async {
    final cache = cacheRoot;
    if (cache != null) {
      final cached = File('$cache\\$name.$extension');
      try {
        if (await cached.exists() && await cached.length() > 0) return cached;
      } catch (_) {}
    }
    final local = File('$sourceRoot\\$name.$extension');
    try {
      if (await local.exists() && await local.length() > 0) return local;
    } catch (_) {}
    return null;
  }

  static Future<ActivityAsset?> _read(String name, int generation) async {
    try {
      final configFile = await _resolve(name, 'js');
      if (configFile == null) return null;
      final config = ActivityConfig.parse(await configFile.readAsString());

      Image? background;
      final imageFile = await _resolve(name, 'webp');
      if (imageFile != null) {
        final bytes = await imageFile.readAsBytes();
        final codec = await instantiateImageCodec(bytes);
        background = (await codec.getNextFrame()).image;
      }
      // 读取期间缓存被刷新：丢弃本次旧结果，交给下一轮 load 重新解码。
      // 注意首次加载时 _generation[name] 尚未写入（null），必须按 0 比较，
      // 否则 0 != null 会让首次加载永远失败（活动页一直显示暂无）。
      if (generation != (_generation[name] ?? 0)) return null;
      final asset = ActivityAsset(config: config, background: background);
      _cache[name] = asset;
      return asset;
    } catch (_) {
      return null;
    } finally {
      _pending.remove(name);
    }
  }
}

class ActivityAsset {
  const ActivityAsset({required this.config, required this.background});

  final ActivityConfig config;

  /// 已解码的背景帧；为 null 时用主题的 page-bg 纯色兜底。
  final Image? background;
}

/// 活动主题：严格只使用六类语义色（加上卡片半透明底/描边与遮罩）。
class ActivityTheme {
  const ActivityTheme({
    required this.pageBg,
    required this.shade,
    required this.theme,
    required this.textLight,
    required this.textDark,
    required this.black,
    required this.white,
    required this.secondary,
    required this.cardBg,
    required this.cardBorder,
  });

  final Color pageBg;
  final Color shade;
  final Color theme;
  final Color textLight;
  final Color textDark;
  final Color black;
  final Color white;
  final Color secondary;
  final Color cardBg;
  final Color cardBorder;

  factory ActivityTheme.fromJson(Map<String, Object?> json) {
    Color pick(String key, Color fallback) {
      final value = json[key];
      if (value is! String) return fallback;
      return parseColor(value) ?? fallback;
    }

    return ActivityTheme(
      pageBg: pick('page-bg', const Color(0xFF000000)),
      shade: pick('shade', const Color(0x3D000000)),
      theme: pick('theme', const Color(0xFFFF9EC7)),
      textLight: pick('text-light', const Color(0xFFFFD2E6)),
      textDark: pick('text-dark', const Color(0xFF9C2E5C)),
      black: pick('black', const Color(0xFF000000)),
      white: pick('white', const Color(0xFFFFFFFF)),
      secondary: pick('secondary', const Color(0x6BFFFFFF)),
      cardBg: pick('card-bg', const Color(0xB6FF9EC7)),
      cardBorder: pick('card-border', const Color(0xE6FF9EC7)),
    );
  }
}

/// `#RRGGBB` / `#AARRGGBB` / `rgb(...)` / `rgba(...)` 统一解析。
Color? parseColor(String raw) {
  final text = raw.trim();
  if (text.startsWith('#')) {
    final hex = text.substring(1);
    if (hex.length == 6) {
      final value = int.tryParse(hex, radix: 16);
      if (value != null) return Color(0xFF000000 | value);
    } else if (hex.length == 8) {
      final value = int.tryParse(hex, radix: 16);
      if (value != null) return Color(value);
    }
    return null;
  }
  final match = RegExp(
    r'^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*(?:,\s*([\d.]+)\s*)?\)$',
  ).firstMatch(text);
  if (match == null) return null;
  final r = int.tryParse(match.group(1) ?? '');
  final g = int.tryParse(match.group(2) ?? '');
  final b = int.tryParse(match.group(3) ?? '');
  if (r == null || g == null || b == null) return null;
  final a = double.tryParse(match.group(4) ?? '1') ?? 1.0;
  return Color.fromRGBO(
    r.clamp(0, 255).toInt(),
    g.clamp(0, 255).toInt(),
    b.clamp(0, 255).toInt(),
    a.clamp(0.0, 1.0).toDouble(),
  );
}

class ActivityStage {
  const ActivityStage({
    required this.label,
    required this.start,
    required this.end,
    required this.link,
  });

  final String label;
  final String start;
  final String end;
  final String link;

  static List<ActivityStage> fromJson(Object? raw) {
    if (raw is! List) return const <ActivityStage>[];
    return raw.whereType<Map>().map((row) {
      return ActivityStage(
        label: '${row['label'] ?? ''}',
        start: '${row['start'] ?? ''}',
        end: '${row['end'] ?? row['start'] ?? ''}',
        link: '${row['link'] ?? ''}',
      );
    }).toList(growable: false);
  }
}

class ActivityConfig {
  const ActivityConfig({
    required this.name,
    required this.template,
    required this.theme,
    required this.timeline,
    required this.tasks,
    required this.rewards,
  });

  final String name;
  final String template;
  final ActivityTheme theme;

  /// 时间轴节点；link 非空者同时作为左半区可点击投票卡。
  final List<ActivityStage> timeline;

  /// task 型左半区任务卡：[第 1 行, 第 2 行]（第 1 行为「任务N」）。
  final List<List<String>> tasks;

  /// 右半区奖励卡：[第 1 行, 第 2 行]。
  final List<List<String>> rewards;

  static ActivityConfig parse(String source) {
    final begin = source.indexOf('{');
    final end = source.lastIndexOf('}');
    if (begin < 0 || end <= begin) {
      throw const FormatException('activity config has no JSON object');
    }
    final decoded = jsonDecode(source.substring(begin, end + 1));
    if (decoded is! Map) {
      throw const FormatException('activity config is not an object');
    }
    final json = Map<String, Object?>.from(decoded);

    final template = '${json['template'] ?? ''}';
    final tasks = <List<String>>[];
    final rawTasks = json['tasks'];
    if (rawTasks is List) {
      for (var i = 0; i < rawTasks.length && i < 4; i++) {
        final text = '${rawTasks[i]}';
        if (text.isNotEmpty) tasks.add(<String>['任务${i + 1}', text]);
      }
    }

    final rawTheme = json['theme'];
    final themeJson = rawTheme is Map
        ? Map<String, Object?>.from(rawTheme)
        : const <String, Object>{};

    return ActivityConfig(
      name: '${json['name'] ?? ''}',
      template: template,
      theme: ActivityTheme.fromJson(themeJson),
      timeline: ActivityStage.fromJson(json['timeline']),
      tasks: tasks,
      rewards: _rewardPairs(json['rewards']),
    );
  }

  /// 奖励卡内容：数组型直接读 [标题, 内容]；对象型兼容旧的
  /// titles/coin/stone 结构（link/task 两类历史配置）。
  static List<List<String>> _rewardPairs(Object? raw) {
    final result = <List<String>>[];
    if (raw is List) {
      for (final entry in raw) {
        if (entry is! List || entry.isEmpty) continue;
        final first = '${entry[0] ?? ''}';
        final second = entry.length > 1 ? '${entry[1] ?? ''}' : '';
        if (second.isNotEmpty) result.add(<String>[first, second]);
      }
      return result;
    }
    if (raw is Map) {
      final titles = raw['titles'];
      if (titles is List) {
        for (final title in titles) {
          final text = '$title';
          if (text.isNotEmpty) result.add(<String>['称号奖励', text]);
        }
      }
      final coin = _amount(raw['coin']);
      if (coin > 0) result.add(<String>['猪币奖励', '$coin']);
      final stone = _amount(raw['stone']);
      if (stone > 0) result.add(<String>['猪石奖励', '$stone']);
    }
    return result;
  }

  static int _amount(Object? value) {
    if (value is num) return value.round();
    return int.tryParse('$value') ?? 0;
  }
}
