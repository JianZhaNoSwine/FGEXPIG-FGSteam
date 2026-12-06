import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// 全应用共用的 HTTP 传输层。
///
/// 只负责连接与请求本身：单个常驻 HttpClient 复用 keep-alive 连接、
/// 配置只解析一次、并发限流、相同在途请求去重、统一 UTF-8 JSON 编码与超时。
/// 各 Store 的业务规则、主备地址循环与空值语义保持不变。
abstract final class ApiClient {
  /// 数据请求并发上限。资源下载另有独立客户端，两者互不占用配额。
  static const int maxConcurrency = 8;

  /// 唯一的 HttpClient。永不 force close，由进程退出时统一回收。
  static final HttpClient http = HttpClient()
    ..userAgent = 'FGSteam/2.0'
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 30)
    ..maxConnectionsPerHost = 16
    ..autoUncompress = true;

  static Future<(String, List<String>)?>? _configFuture;

  /// Supabase 配置：anon key 与主备地址。进程内只解析一次。
  /// 读取失败时不缓存失败结果，下一次调用会重试。
  static Future<(String, List<String>)?> config() {
    final cached = _configFuture;
    if (cached != null) return cached;
    final future = _loadConfig().then((value) {
      if (value == null) _configFuture = null;
      return value;
    });
    _configFuture = future;
    return future;
  }

  static Future<(String, List<String>)?> _loadConfig() async {
    try {
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = '${config['anon_key'] ?? ''}';
      final bases =
          <String>[
                '${config['url'] ?? ''}',
                '${config['fallback_url'] ?? ''}',
              ]
              .map((base) => base.trim().replaceAll(RegExp(r'/+$'), ''))
              .where((base) => base.isNotEmpty)
              .toList();
      if (key.isEmpty || bases.isEmpty) return null;
      return (key, bases);
    } catch (_) {
      return null;
    }
  }

  // ---- 并发限流 ----

  static int _active = 0;
  static final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

  static Future<void> _acquire() {
    if (_active < maxConcurrency) {
      _active++;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiting.add(completer);
    return completer.future;
  }

  static void _release() {
    if (_waiting.isNotEmpty) {
      _waiting.removeFirst().complete();
      return;
    }
    if (_active > 0) _active--;
  }

  // ---- 在途请求去重 ----

  static final Map<String, Future<dynamic>> _inFlight =
      <String, Future<dynamic>>{};

  static Future<dynamic> _send(
    String method,
    String url,
    String? key,
    List<int>? body, {
    Duration timeout = const Duration(seconds: 20),
    bool dedup = true,
  }) {
    final identity = '$method $url ${body == null ? '' : base64.encode(body)}';
    // 聊天正文拉取要求「每次都拿最新快照」：若复用早于新消息入库发出的在途
    // 请求，Realtime 事件触发的刷新会拿到旧列表，消息只能等下一轮轮询才出现。
    // 需要实时性的调用显式传 dedup:false；写操作仍默认去重以防重复提交。
    if (dedup) {
      final pending = _inFlight[identity];
      if (pending != null) return pending;
    }
    final future = _sendUncached(method, url, key, body, timeout: timeout);
    if (dedup) {
      _inFlight[identity] = future;
      future.whenComplete(() => _inFlight.remove(identity));
    }
    return future;
  }

  static Future<dynamic> _sendUncached(
    String method,
    String url,
    String? key,
    List<int>? body, {
    required Duration timeout,
  }) async {
    await _acquire();
    try {
      final uri = Uri.parse(url);
      final request = method == 'POST'
          ? await http.postUrl(uri)
          : await http.getUrl(uri);
      if (key != null && key.isNotEmpty) {
        request.headers.set('apikey', key);
        request.headers.set('Authorization', 'Bearer $key');
      }
      if (body != null) {
        // 显式 UTF-8 字节：Dart HttpClient 在 charset 缺失时按 Latin-1 处理
        // request.write()，中文正文会抛 "Contains invalid characters"。
        request.headers.set(
          'Content-Type',
          'application/json; charset=utf-8',
        );
        request.add(body);
      }
      final response = await request.close().timeout(timeout);
      final text = await utf8.decoder.bind(response).join();
      if (response.statusCode != HttpStatus.ok) return null;
      if (text.isEmpty) return null;
      return jsonDecode(text);
    } catch (_) {
      return null;
    } finally {
      _release();
    }
  }

  // ---- 供各 Store 复用的请求入口 ----

  /// GET 一张表，返回 Map 行；失败返回 null，空表返回空列表。
  static Future<List<Map<String, dynamic>>?> getRows(
    String url, [
    String? key,
  ]) async {
    final decoded = await _send('GET', url, key, null);
    if (decoded is! List) return null;
    return decoded.whereType<Map<String, dynamic>>().toList(growable: false);
  }

  /// GET 一张表，保留原始动态类型（评论聚合等场景使用）。
  static Future<List<dynamic>?> getList(
    String url, [
    String? key,
  ]) async {
    final decoded = await _send('GET', url, key, null);
    return decoded is List ? List<dynamic>.unmodifiable(decoded) : null;
  }

  /// GET 任意 JSON 对象。
  static Future<Map<String, dynamic>?> getJson(
    String url, [
    String? key,
  ]) async {
    final decoded = await _send('GET', url, key, null);
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  /// GET 原始 JSON 值（列表或对象），供需要自行判断类型的调用方使用。
  static Future<dynamic> getDynamic(String url, [String? key]) =>
      _send('GET', url, key, null);

  /// POST JSON 并返回对象。RPC 返回数组时可设置 [wrapList] 包成 `{'data': [...]}`。
  static Future<Map<String, dynamic>?> postJson(
    String url,
    Map<String, Object?> payload, {
    String? key,
    bool wrapList = false,
    bool dedup = true,
  }) async {
    final decoded = await _send(
      'POST',
      url,
      key,
      utf8.encode(jsonEncode(payload)),
      dedup: dedup,
    );
    if (decoded is List && wrapList) {
      return <String, dynamic>{'data': decoded};
    }
    return decoded is Map<String, dynamic> ? decoded : null;
  }

  /// POST JSON 并返回原始 JSON 值。
  static Future<dynamic> postDynamic(
    String url,
    Map<String, Object?> payload, {
    String? key,
  }) => _send('POST', url, key, utf8.encode(jsonEncode(payload)));

  /// POST 已编码的请求体；用于需要自行重试的调用方。
  static Future<Map<String, dynamic>?> postBody(
    String url,
    String key,
    List<int> body, {
    bool wrapList = false,
  }) async {
    final decoded = await _send('POST', url, key, body);
    if (decoded is List && wrapList) {
      return <String, dynamic>{'data': decoded};
    }
    return decoded is Map<String, dynamic> ? decoded : null;
  }
}
