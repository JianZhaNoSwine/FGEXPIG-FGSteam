import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'auth_store.dart';

/// 聊天禁言状态（账号级，来自云端 RPC）。
///
/// 违规判定由客户端词库完成，但连续次数与禁言截止时间存在服务端，
/// 通过令牌解析身份，所有设备同步，服务端 chat_send 也会强制校验。
abstract final class ChatModerationStore {
  /// 禁言状态变化时自增，供 UI 刷新倒计时/禁用态。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static DateTime? _bannedUntil;
  static int _banStage = 0;
  static int _consecutiveBlocks = 0;

  static int get banStage => _banStage;
  static int get consecutiveBlocks => _consecutiveBlocks;

  static bool get banned {
    final until = _bannedUntil;
    return until != null && until.isAfter(DateTime.now());
  }

  static int get remainingSeconds {
    final until = _bannedUntil;
    if (until == null) return 0;
    final seconds = until.difference(DateTime.now()).inSeconds;
    return seconds > 0 ? seconds : 0;
  }

  /// 剩余时间文案：跨天显示「x天 xx:xx:xx」，否则「xx:xx:xx」。
  static String get remainingLabel {
    var seconds = remainingSeconds;
    final days = seconds ~/ 86400;
    seconds -= days * 86400;
    final hours = seconds ~/ 3600;
    seconds -= hours * 3600;
    final minutes = seconds ~/ 60;
    final secs = seconds - minutes * 60;
    final clock = [
      hours,
      minutes,
      secs,
    ].map((v) => v.toString().padLeft(2, '0')).join(':');
    return days > 0 ? '$days天 $clock' : clock;
  }

  /// 登录/进入会话时拉取云端状态。
  static Future<void> load() async {
    final raw = await _call('chat_moderation_state');
    if (raw == null) return;
    _apply(raw);
  }

  /// 客户端检测到屏蔽词：上报一次违规（服务端累计并决定是否禁言）。
  static Future<void> report() async {
    final raw = await _call('chat_moderation_report');
    if (raw == null) return;
    _apply(raw);
  }

  /// 成功发出一条消息：连续违规计数清零，禁言阶段保留。
  static void noteSuccess() {
    if (_consecutiveBlocks == 0) return;
    _consecutiveBlocks = 0;
    revision.value++;
  }

  /// 服务端 chat_send 返回 muted 时用其剩余秒数同步本地倒计时。
  static void applyMuted(Map<String, dynamic> raw) {
    final seconds = (raw['remaining_seconds'] as num?)?.toInt() ?? 0;
    _bannedUntil = DateTime.now().add(Duration(seconds: seconds));
    revision.value++;
  }

  static void _apply(Map<String, dynamic> raw) {
    if (raw['ok'] == false) return;
    final seconds = (raw['remaining_seconds'] as num?)?.toInt() ?? 0;
    _bannedUntil = seconds > 0
        ? DateTime.now().add(Duration(seconds: seconds))
        : null;
    final stage = (raw['ban_stage'] as num?)?.toInt();
    if (stage != null) _banStage = stage;
    final blocks = (raw['consecutive_blocks'] as num?)?.toInt();
    if (blocks != null) _consecutiveBlocks = blocks;
    revision.value++;
  }

  static Future<Map<String, dynamic>?> _call(String function) async {
    final token = AuthStore.token;
    if (token == null || token.isEmpty) return null;
    final spec = await _config();
    if (spec == null) return null;
    final (key, bases) = spec;
    for (final base in bases) {
      final raw = await _post(
        '$base/rest/v1/rpc/$function',
        key,
        <String, Object?>{'p_token': token},
      );
      if (raw != null) return raw;
    }
    return null;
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
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
