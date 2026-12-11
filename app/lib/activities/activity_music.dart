import 'dart:io';

import 'package:flutter/services.dart';

import 'activity_cache.dart';
import 'activity_catalog.dart';
import 'store_banner_store.dart';
import '../shell/app_toast.dart';

/// 活动 / 广告音乐：本地缓存优先，未下载完成时回退官网云端地址。
abstract final class ActivityMusic {
  static const MethodChannel _channel = MethodChannel('fgsteam/audio');
  static String? _playingId;

  /// 活动音乐优先读 `%APPDATA%\FGSteam\music\<id>.mp3`。
  static Future<void> play(String id) {
    final source = ActivityCache.source(ActivityCatalog.music(id));
    if (source == null) return Future.value();
    return _playTracked(id, source, '活动音乐');
  }

  /// 广告投放期劫持活动音乐：默认仅库存页；开启「音乐媒体 - 全局」后
  /// 任意页面都跟随当前广告。优先读本地 `%APPDATA%\FGSteam\ads\<code>\music.mp3`，
  /// 兼容旧客户端的 `resources\ADS\<code>` 本地目录；都未缓存时回退官网。
  static Future<void> playAd(String code) {
    final local = ActivityCache.existing(StoreAdCatalog.music(code)) ??
        ActivityCache.existing(StoreAdCatalog.musicLegacy(code));
    final source = local != null
        ? Uri.file(local.path).toString()
        : ActivityCache.source(StoreAdCatalog.music(code));
    if (source == null) return Future.value();
    return _playTracked('ad:$code', source, '广告音乐');
  }

  static Future<void> _playTracked(
    String key,
    String source,
    String label,
  ) async {
    if (!Platform.isWindows) return;
    // 同一首继续播放，不打断进度（页面/导航交互不会重放）。
    if (_playingId == key) return;
    _playingId = key;
    try {
      await _channel.invokeMethod<void>('play', source);
    } catch (_) {
      // 解码失败不影响界面，但用统一的数据获取失败文案告知用户。
      AppToasts.showDataFailure(label);
    }
  }

  static Future<void> stop() async {
    if (!Platform.isWindows) return;
    _playingId = null;
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}
