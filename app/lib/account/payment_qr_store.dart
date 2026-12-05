import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'auth_store.dart';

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
      final config = jsonDecode(
        await rootBundle.loadString('assets/supabase.json'),
      ) as Map<String, dynamic>;
      final key = config['anon_key'] as String? ?? '';
      if (key.isEmpty) return null;
      final bases = <String>[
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
      // 统一交给调用方提示。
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
      request.headers.set('Content-Type', 'application/json; charset=utf-8');
      request.add(utf8.encode(jsonEncode(payload)));
      final response = await request.close().timeout(const Duration(seconds: 20));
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

class _QrEntry {
  const _QrEntry({required this.token, required this.bytes});

  final String token;
  final Uint8List bytes;
}
