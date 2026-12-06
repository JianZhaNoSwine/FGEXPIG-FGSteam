import 'dart:async';
import 'dart:convert';


import 'auth_store.dart';
import '../net/api_client.dart';
import '../net/server_heartbeat.dart';

/// 在线状态：与云端 friend_list 返回的 presence 字符串一致。
/// - online：app 处于最前台（窗口有焦点）
/// - away：app 在后台（失焦/最小化），进程仍在
/// - offline：app 已关闭 / 心跳超时（服务端 90 秒兜底）
/// - banned：账户被封禁（status=disabled，服务端判定，客户端不会上报）
enum Presence {
  online,
  away,
  offline,
  banned;

  static Presence fromCode(String? code) => switch (code) {
    'online' => Presence.online,
    'away' => Presence.away,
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
/// 进程被强杀/崩溃来不及上报时，由服务端 last_seen 超时（90 秒）兜底为 offline。
///
/// 心跳间隔 20 秒（远小于 90 秒超时），失焦/聚焦/关闭时额外立即上报一次，
/// 保证状态切换尽可能实时。所有数据走云端 RPC，不落本地。
abstract final class PresenceStore {
  static const Duration heartbeatInterval = Duration(seconds: 20);

  static Timer? _timer;
  static String _state = 'offline';
  static int _beatGeneration = 0;

  /// 当前本机上报的状态（'online'/'away'/'offline'）。
  static String get state => _state;

  /// app 进入前台：切 online 并立即上报，随后维持定时心跳。
  /// 返回的 Future 在上报完成后结束，便于登录/切号时先确认在线再刷新好友列表。
  static Future<void> setForeground() => _set('online');

  /// app 进入后台：切 away 并立即上报，定时器继续保持（每 20 秒刷新 last_seen）。
  static Future<void> setBackground() => _set('away');

  /// app 关闭：切 offline、立即尽力上报，并停止定时器。
  static void shutdown() {
    unawaited(_set('offline'));
    stop();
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
    try {
      final first = await _rpc('presence_heartbeat', <String, Object?>{
        'p_token': token,
        'p_presence': _state,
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
      for (final base in bases) {
        final result = await _post('$base/rest/v1/rpc/$function', key, payload);
        if (result != null) return result;
      }
    } catch (_) {}
    return null;
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async {
    // 状态切换（尤其 away/offline）必须可靠送达：同一地址重试一次，
    // 避免单次 SSL/网络抖动让状态停在旧值。
    final body = utf8.encode(jsonEncode(payload));
    for (var attempt = 0; attempt < 2; attempt++) {
      final client = ApiClient.http;
      try {
        final request = await client.postUrl(Uri.parse(url));
        request.headers.set('apikey', key);
        request.headers.set('Authorization', 'Bearer $key');
        // 中文名 token 需要显式 charset，否则 HttpClient 按 Latin-1 处理会抛异常。
        request.headers.set('Content-Type', 'application/json; charset=utf-8');
        request.add(body);
        final response = await request.close().timeout(
          const Duration(seconds: 20),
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
