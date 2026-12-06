

import '../shell/app_toast.dart';
import 'auth_store.dart';
import '../net/api_client.dart';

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
      final spec = await ApiClient.config();
      final key = spec?.$1 ?? '';
      if (key.isEmpty) return null;
      final bases = spec?.$2 ?? const <String>[];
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
  ) async => ApiClient.postJson(url, payload, key: key);
}
