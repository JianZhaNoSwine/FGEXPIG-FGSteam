import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'auth_store.dart';
import '../local_settings.dart';
import '../net/api_client.dart';
import '../net/server_heartbeat.dart';

/// 在线状态：与云端 friend_list 返回的 presence 字符串一致。
/// - online：app 处于最前台（窗口有焦点）
/// - away：app 在后台（失焦/最小化），进程仍在
/// - offline：app 已关闭 / 心跳超时（服务端 30 秒兜底）
/// - invisible：隐身，013 表记录的新状态；他人读取时被云端映射为 offline
/// - banned：账户被封禁（status=disabled，服务端判定，客户端不会上报）
enum Presence {
  online,
  away,
  offline,
  invisible,
  banned;

  static Presence fromCode(String? code) => switch (code) {
    'online' => Presence.online,
    'away' => Presence.away,
    'invisible' => Presence.invisible,
    'banned' => Presence.banned,
    _ => Presence.offline,
  };
}

/// 本机在线心跳。
///
/// 语义按 app 生命周期而非「多久没操作」：
/// - 前台（窗口获得焦点）→ 上报 online；
/// - 后台（失焦/最小化）→ 上报 away；
/// - 关闭 → 立即上报 offline，并保证定时器停止；
/// 进程被强杀/崩溃来不及上报时，由服务端 last_seen 超时（30 秒）兜底为 offline。
///
/// 心跳间隔 10 秒（远小于 30 秒超时），失焦/聚焦/关闭时额外立即上报一次；
/// 关闭使用单次 2 秒快速请求，避免进程退出前来不及完成 2 次 ×20 秒重试。
/// 隐身模式开启时，无论前台/后台都上报新状态 invisible，云端对他人映射为
/// offline；本地 _state 仍保留真实前后台状态，关闭隐身后立即恢复原本口径。
/// 所有数据走云端 RPC，不落本地。
abstract final class PresenceStore {
  static const Duration heartbeatInterval = Duration(seconds: 10);

  static const MethodChannel _windowChannel = MethodChannel('fgsteam/window');

  static Timer? _timer;
  static String _state = 'offline';
  static int _beatGeneration = 0;

  /// 当前窗口焦点对应的真实状态（'online'/'away'/'offline'）。
  /// 隐身模式下心跳实际只上报 offline，这里仍反映真实前后台状态。
  static String get state => _state;

  /// app 进入前台：切 online 并立即上报，随后维持定时心跳。
  /// 返回的 Future 在上报完成后结束，便于登录/切号时先确认在线再刷新好友列表。
  static Future<void> setForeground() => _set('online');

  /// app 进入后台：切 away 并立即上报，定时器继续保持（每 10 秒刷新 last_seen）。
  static Future<void> setBackground() => _set('away');

  /// 隐身开关变化后按当前真实状态立即重报一次，不等下一个 10 秒周期。
  static Future<void> refresh() => _set(_state);

  /// app 关闭：先停定时器，再用单次快速请求上报 offline。
  /// 不再走 _set/_beat 的双次重试（最坏 40 秒），以免进程退出前请求未完成。
  static void shutdown() {
    stop();
    _state = 'offline';
    unawaited(_offlineBeat());
  }

  static Future<void> _offlineBeat() async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return;
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return;
      final payload = <String, Object?>{'p_token': token, 'p_presence': 'offline'};
      for (final base in spec?.$2 ?? const <String>[]) {
        await _configureNativeExit(base, key, token);
        final result = await _post(
          '$base/rest/v1/rpc/presence_heartbeat',
          key,
          payload,
          quick: true,
        );
        if (result != null) break;
      }
    } catch (_) {}
  }

  /// 停止心跳（登出 / app 关闭）。
  static void stop() {
    _timer?.cancel();
    _timer = null;
  }

  static Future<void> _set(String next) async {
    _state = next;
    _timer ??= Timer.periodic(heartbeatInterval, (_) => unawaited(_beat()));
    await _beat(); // 状态切换立即上报一次，不等下一个 20 秒周期。
  }

  static Future<void> _beat() async {
    final generation = ++_beatGeneration;
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return;
    var reachable = false;
    // 隐身只影响对外上报值，不改变本地记录的前后台状态。
    final reported = LocalSettings.stealth.value ? 'invisible' : _state;
    try {
      final first = await _rpc('presence_heartbeat', <String, Object?>{
        'p_token': token,
        'p_presence': reported,
      });
      if (first != null) reachable = true;
      // 上报在途期间若切了号/登出，补一次旧令牌 offline，
      // 避免迟到的心跳把已经切走的账号重新点亮。
      final current = AuthStore.token;
      if (current != null && current.isNotEmpty && current != token) {
        final second = await _rpc('presence_heartbeat', <String, Object?>{
          'p_token': token,
          'p_presence': 'offline',
        });
        if (second != null) reachable = true;
      }
    } finally {
      // 登录态的断网遮罩直接复用这次心跳结果；过期心跳不覆盖新结果。
      if (generation == _beatGeneration) {
        ServerHeartbeat.reportPresence(reachable);
      }
    }
  }

  static Future<Map<String, dynamic>?> _rpc(
    String function,
    Map<String, Object?> payload,
  ) async {
    try {
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return null;
      final bases = spec?.$2 ?? const <String>[];
      if (function == 'presence_heartbeat' && bases.isNotEmpty) {
        final token = AuthStore.token ?? '';
        if (token.isNotEmpty) {
          await _configureNativeExit(bases.first, key, token);
        }
      }
      for (final base in bases) {
        final result = await _post('$base/rest/v1/rpc/$function', key, payload);
        if (result != null) return result;
      }
    } catch (_) {}
    return null;
  }

  /// 把当前凭据交给原生窗口：WM_CLOSE 时用同步 HTTP 上报 offline，
  /// 避免 Dart 的异步请求在进程退出前来不及完成。
  static Future<void> _configureNativeExit(
    String base,
    String key,
    String token,
  ) async {
    if (!Platform.isWindows) return;
    try {
      await _windowChannel.invokeMethod('configurePresenceExit', <String, Object?>{
        'url': '$base/rest/v1/rpc/presence_heartbeat',
        'key': key,
        'token': token,
      });
    } catch (_) {
      // 原生通道不可用时回退到 Dart 的异步上报与服务端 30 秒超时兜底。
    }
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload, {
    bool quick = false,
  }) async {
    // 常规状态切换同一地址重试一次；关闭上报只发一次，2 秒内结束。
    final body = utf8.encode(jsonEncode(payload));
    final attempts = quick ? 1 : 2;
    for (var attempt = 0; attempt < attempts; attempt++) {
      final client = ApiClient.http;
      try {
        final request = await client.postUrl(Uri.parse(url));
        request.headers.set('apikey', key);
        request.headers.set('Authorization', 'Bearer $key');
        // 中文名 token 需要显式 charset，否则 HttpClient 按 Latin-1 处理会抛异常。
        request.headers.set('Content-Type', 'application/json; charset=utf-8');
        request.add(body);
        final response = await request.close().timeout(
          Duration(seconds: quick ? 2 : 20),
        );
        await response.transform(utf8.decoder).join();
        // 4xx 说明服务端可达（可能是令牌/权限问题），只是断网判定应视为在线；
        // 5xx 与连接异常才继续尝试备用地址。
        if (response.statusCode >= 500) continue;
        return <String, dynamic>{'ok': true};
      } catch (_) {
        // 重试一次。
      } finally {
        
      }
    }
    return null;
  }
}
