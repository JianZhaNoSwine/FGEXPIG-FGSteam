import 'package:flutter/foundation.dart';

/// 断网状态源。
///
/// 只接受登录后 `PresenceStore` 好友在线心跳的回报；未登录时没有该心跳，
/// 也不会另行探测，因此不会有断网遮罩。登出立即撤销遮罩，并忽略在途心跳的迟到回报。
abstract final class ServerHeartbeat {
  /// true 表示当前连不上 Supabase，UI 应展示断网遮罩。
  static final ValueNotifier<bool> disconnected = ValueNotifier<bool>(false);

  static bool _presenceSource = false;

  /// 切换可达性来源：只有登录态才接收心跳回报。
  static void setPresenceSource(bool active) {
    if (_presenceSource == active) return;
    _presenceSource = active;
    if (!active) _setDisconnected(false);
  }

  /// 好友在线心跳每次结束后回报一次。
  static void reportPresence(bool reachable) {
    if (!_presenceSource) return;
    _setDisconnected(!reachable);
  }

  static void _setDisconnected(bool value) {
    if (disconnected.value != value) disconnected.value = value;
  }
}
