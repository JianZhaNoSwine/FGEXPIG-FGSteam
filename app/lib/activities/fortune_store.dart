import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../account/auth_store.dart';
import '../help/app_time.dart';
import '../local_settings.dart';
import '../shell/app_toast.dart';

/// 每日运势：开屏阶段为已登录账号读取/抽取今日签并计入云端，
/// 多端同一账号同一天共用一签。图片、光效与音效只读 `%APPDATA%\FGSteam\ui`（ui 内不设子文件夹）。
abstract final class FortuneStore {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static const MethodChannel _channel = MethodChannel('fgsteam/audio');
  static final Random _random = Random.secure();

  static int? _level;
  static DateTime? _drawnAt;
  static String? _imagePath;
  static String? _glowPath;
  static bool _prepared = false;
  static String? _preparedToken;
  static bool _toastPending = false;
  static bool _toastShown = false;
  static String _configKey = '';
  static List<String> _bases = const <String>[];

  static int? get level => _level;
  static DateTime? get drawnAt => _drawnAt;
  static String? get imagePath => _imagePath;
  static String? get glowPath => _glowPath;

  /// 通知说明行：不带括号，中文与 Lv 之间用窄空格。
  static String get label =>
      _level == null ? '' : '${fortuneName(_level!)}\u2009Lv$_level';

  /// 与旧客户端 11 级吉凶完全一致的命名。
  static String fortuneName(int level) => switch (level) {
    6 => '大吉',
    5 => '上吉',
    4 => '中吉',
    3 => '小吉',
    2 => '吉',
    1 => '末吉',
    0 => '平',
    -1 => '末凶',
    -2 => '小凶',
    -3 => '凶',
    _ => '大凶',
  };

  /// 开屏阶段调用：未登录直接跳过；已登录则读签或抽签并计入云端。
  /// 音效不在这里播放，等通知真正弹出时才播放。
  static Future<void> prepare() async {
    if (_prepared) return;
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return;
    if (_prepared && _preparedToken == token) return;
    _prepared = true;
    _preparedToken = token;
    _toastShown = false;
    await _ensureConfig();

    final got = await _rpc('daily_fortune_get', <String, Object?>{'p_token': token});
    int? level;
    if (got != null && got['ok'] == true && got['exists'] == true) {
      level = _int(got['level']);
      _readDrawnAt(got['drawn_at']);
    }
    if (level == null || level < -4 || level > 6) {
      // 今天还没签：按旧客户端概率表抽一签，由服务端裁决最终值（多端并发一致）。
      final picked = _roll();
      final drawn = await _rpc('daily_fortune_draw', <String, Object?>{
        'p_token': token,
        'p_level': picked,
      });
      if (drawn != null && drawn['ok'] == true) {
        level = _int(drawn['level']);
        _readDrawnAt(drawn['drawn_at']);
      } else {
        // 网络失败时本次仍按本地签展示，下次启动会重新向服务端对齐。
        level = picked;
      }
    }
    if (level == null || level < -4 || level > 6) return;

    _level = level;
    _resolveAssets(level);
    revision.value++;
    // 抽签阶段不播音效：只有通知条真正弹出时才发声。
    if (_toastPending) showToast();
  }

  /// 开屏主菜单全部擦除后调用一次：弹出「今日运势」通知条并播放音效。
  /// 若开屏抽签尚未完成则挂起，等抽签结束后补弹（音效随补弹一起播）。
  static void showToast() {
    if (_toastShown) return;
    final dayKey = AppTime.dayKey();
    // 「减少通知出现频率」：同一业务日只弹首次打开的那一次。
    if (LocalSettings.fortuneOncePerDay.value &&
        LocalSettings.fortuneLastToastDay == dayKey) {
      return;
    }
    if (_level == null) {
      _toastPending = true;
      return;
    }
    _toastShown = true;
    LocalSettings.noteFortuneToastShown(dayKey);
    if (!LocalSettings.fortuneSilent.value) unawaited(_playEffect());
    AppToasts.show(
      '今日运势',
      label,
      imagePath: _imagePath,
      glowPath: _glowPath,
      duration: const Duration(seconds: 8),
      key: 'daily-fortune-$dayKey',
    );
  }

  /// 旧客户端概率表：大吉 5%、上吉 10%、中吉 15%、小吉 15%、吉 10%、
  /// 末吉 5%、平 20%、末凶/小凶/凶各 6%、大凶 2%。
  static int _roll() {
    final percent = _random.nextInt(100);
    if (percent <= 4) return 6;
    if (percent <= 14) return 5;
    if (percent <= 29) return 4;
    if (percent <= 44) return 3;
    if (percent <= 54) return 2;
    if (percent <= 59) return 1;
    if (percent <= 79) return 0;
    if (percent <= 85) return -1;
    if (percent <= 91) return -2;
    if (percent <= 97) return -3;
    return -4;
  }

  static void _readDrawnAt(dynamic raw) {
    if (raw is String) _drawnAt = AppTime.parseCloudTime(raw);
  }

  static Directory? _superstar() {
    final appdata = Platform.environment['APPDATA'];
    if (appdata == null || appdata.isEmpty) return null;
    final dir = Directory('$appdata\\FGSteam\\ui');
    return dir.existsSync() ? dir : null;
  }

  static File? _existing(Directory dir, String name) {
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    return file.existsSync() ? file : null;
  }

  /// 新命名优先：正数 ss11~ss16、负数 ss01~ss04、平 ss00；
  /// 光效 ssb。旧客户端的 `{level}.webp` / `glow.webp` 作为兜底。
  static void _resolveAssets(int level) {
    final dir = _superstar();
    if (dir == null) return;
    final name = level > 0
        ? 'ss1$level.webp'
        : level < 0
            ? 'ss0${-level}.webp'
            : 'ss00.webp';
    _imagePath = (_existing(dir, name) ??
            _existing(dir, '$level.webp') ??
            _existing(dir, 'ss.webp'))
        ?.path;
    _glowPath =
        (_existing(dir, 'ssb.webp') ?? _existing(dir, 'glow.webp'))?.path;
  }

  /// 音效 c1~c11（c0 是升级专用，不给运势；兼容旧大写 C1~C11）。
  static Future<void> _playEffect() async {
    if (!Platform.isWindows) return;
    final dir = _superstar();
    if (dir == null) return;
    final index = _random.nextInt(11) + 1;
    final file = _existing(dir, 'c$index.mp3') ?? _existing(dir, 'C$index.mp3');
    if (file == null) return;
    try {
      await _channel.invokeMethod<void>('playEffect', file.path);
    } catch (_) {}
  }

  static int _int(dynamic value) =>
      value is num ? value.round() : int.tryParse('$value') ?? -99;

  static Future<void> _ensureConfig() async {
    if (_configKey.isNotEmpty) return;
    final config = jsonDecode(
      await rootBundle.loadString('assets/supabase.json'),
    ) as Map<String, dynamic>;
    _configKey = '${config['anon_key'] ?? ''}';
    _bases = <String>[
      '${config['url'] ?? ''}',
      '${config['fallback_url'] ?? ''}',
    ].map((base) => base.trim().replaceAll(RegExp(r'/+$'), '')).where((base) => base.isNotEmpty).toList();
  }

  static Future<Map<String, dynamic>?> _rpc(
    String function,
    Map<String, Object?> payload,
  ) async {
    for (final base in _bases) {
      try {
        final client = HttpClient()
          ..userAgent = 'FGSteam/1.0'
          ..connectionTimeout = const Duration(seconds: 8);
        final request = await client.postUrl(
          Uri.parse('$base/rest/v1/rpc/$function'),
        );
        request.headers.set('apikey', _configKey);
        request.headers.set('Authorization', 'Bearer $_configKey');
        request.headers.set(
          'Content-Type',
          'application/json; charset=utf-8',
        );
        request.add(utf8.encode(jsonEncode(payload)));
        final response = await request.close().timeout(const Duration(seconds: 15));
        final text = await response.transform(utf8.decoder).join();
        client.close(force: true);
        if (response.statusCode != HttpStatus.ok) continue;
        final decoded = jsonDecode(text);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {}
    }
    return null;
  }
}
