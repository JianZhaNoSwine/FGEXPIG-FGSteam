import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../shell/app_toast.dart';
import 'auth_store.dart';

/// 工单类型：与服务端 ticket_submit 的五个固定值一一对应。
const List<String> ticketTypes = <String>[
  '游戏评测',
  'BUG报告',
  '建议功能',
  '问题咨询',
  '其他',
];

/// 工单提交结果：成功 / 服务端错误码（用于区分提示）。
class TicketSubmitResult {
  const TicketSubmitResult({
    required this.ok,
    required this.error,
    required this.id,
  });

  final bool ok;
  final String error;
  final int id;

  static const TicketSubmitResult failure = TicketSubmitResult(
    ok: false,
    error: '',
    id: 0,
  );
}

/// 工单：登录令牌调用令牌 RPC `ticket_submit` 落库到 341_commu_support，
/// 服务端按 sessions 解析用户，不给 anon 直接读写表。
abstract final class TicketStore {
  /// 提交一张工单。未登录直接提示并返回失败；网络失败返回 failure，
  /// 服务端明确拒绝（类型非法/内容空）时带 error 码交给页面区分提示。
  static Future<TicketSubmitResult> submit({
    required String type,
    required String title,
    required String content,
  }) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) {
      AppToasts.show('请先登录', '登录后才能提交工单');
      return TicketSubmitResult.failure;
    }
    final result = await _rpc('ticket_submit', <String, Object?>{
      'p_token': token,
      'p_type': type,
      'p_title': title,
      'p_content': content,
    });
    if (result == null) {
      AppToasts.showError('提交失败', '请检查你的网络连接');
      return TicketSubmitResult.failure;
    }
    if (result['ok'] != true) {
      return TicketSubmitResult(
        ok: false,
        error: '${result['error'] ?? ''}',
        id: 0,
      );
    }
    final id = result['id'];
    return TicketSubmitResult(
      ok: true,
      error: '',
      id: id is num ? id.toInt() : int.tryParse('$id') ?? 0,
    );
  }

  static Future<Map<String, dynamic>?> _rpc(
    String function,
    Map<String, Object?> payload,
  ) async {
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
      for (final base in bases) {
        final result = await _post('$base/rest/v1/rpc/$function', key, payload);
        if (result != null) return result;
      }
    } catch (_) {
      // 失败交给调用方给统一提示。
    }
    return null;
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
      // 工单类型/标题/内容含中文：必须在 Content-Type 里带 charset，
      // 并显式写 UTF-8 字节。单独设 charset 头无效，Dart HttpClient 仍按
      // Latin-1 处理 request.write()，会因编码异常导致提交失败。
      request.headers.set('Content-Type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      if (response.statusCode != HttpStatus.ok) return null;
      final decoded = jsonDecode(await utf8.decoder.bind(response).join());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
