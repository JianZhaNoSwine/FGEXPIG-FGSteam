import 'dart:convert';

import 'package:flutter/services.dart';

import 'auth_store.dart';
import '../net/api_client.dart';

/// 收款二维码：图片只存云端 362_commu_payment，经 payment_qr_get 令牌 RPC 读取。
/// 仅在内存里缓存解码后的字节，不写文件、不进安装包；切号后旧缓存自动失效。
abstract final class PaymentQrStore {
  static final Map<String, _QrEntry> _cache = <String, _QrEntry>{};

  /// 当前账号已缓存的二维码；未登录或换号返回 null。
  static Uint8List? cached(String method) {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return null;
    final entry = _cache[method];
    if (entry == null || entry.token != token) return null;
    return entry.bytes;
  }

  /// 首次打开或缓存失效时从云端取。返回 null 表示未登录 / 无权限 / 网络失败。
  static Future<Uint8List?> load(String method) async {
    final token = AuthStore.token;
    final userId = AuthStore.currentUserId;
    if (token == null ||
        token.isEmpty ||
        userId == null ||
        userId.isEmpty) {
      return null;
    }
    final cachedBytes = cached(method);
    if (cachedBytes != null) return cachedBytes;

    final result = await _rpc(
      'payment_qr_get',
      <String, Object?>{'p_token': token, 'p_method': method},
    );
    if (result == null || result['ok'] != true) return null;
    final base64Text = '${result['image'] ?? ''}';
    if (base64Text.isEmpty) return null;
    try {
      final bytes = base64Decode(base64Text);
      if (bytes.isEmpty) return null;
      _cache[method] = _QrEntry(
        token: token,
        bytes: Uint8List.fromList(bytes),
      );
      return _cache[method]!.bytes;
    } catch (_) {
      return null;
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
    } catch (_) {
      // 统一交给调用方提示。
    }
    return null;
  }

  static Future<Map<String, dynamic>?> _post(
    String url,
    String key,
    Map<String, Object?> payload,
  ) async => ApiClient.postJson(url, payload, key: key);
}

class _QrEntry {
  const _QrEntry({required this.token, required this.bytes});

  final String token;
  final Uint8List bytes;
}
