import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'activity_cache.dart';
import 'activity_catalog.dart';
import 'activity_store.dart';
import 'music_lyrics.dart';
import 'store_banner_store.dart';
import '../shell/app_toast.dart';

/// 活动 / 广告音乐：本地缓存优先，未下载完成时回退官网云端地址。
abstract final class ActivityMusic {
  static const MethodChannel _channel = MethodChannel('fgsteam/audio');
  static String? _playingId;

  /// 当前播放进度对应的内嵌歌词行（无歌词或未播放时为 null）。
  static final ValueNotifier<MusicLyricLine?> currentLyric =
      ValueNotifier<MusicLyricLine?>(null);

  /// 当前播放进度 0..1，供歌词区滚轮调节进度时作为基准。
  static final ValueNotifier<double> progress = ValueNotifier<double>(0);

  static double _durationSeconds = -1;
  static MusicLyrics? _lyrics;
  static MusicLyricLine? _lastLyric;
  static Timer? _lyricTimer;
  static DateTime? _startedAt;
  static double? _lastSeconds;
  static Duration? _loopPeriod;
  static bool _positionBusy = false;
  static bool _handlerRegistered = false;
  static bool _seekPending = false;
  static DateTime? _seekPendingUntil;

  /// 循环播放重置时钟：原生每次 Replay 时上报 lyricRestart，
  /// 保证下一轮从首句重新开始，不会停在上一轮末句。
  static void _ensureHandler() {
    if (_handlerRegistered) return;
    _handlerRegistered = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'lyricRestart' || _lyrics == null) return;
      _seekPending = false;
      _seekPendingUntil = null;
      final seconds = call.arguments is num
          ? (call.arguments as num).toDouble()
          : 0.0;
      _restartClock(seconds: seconds);
      final line = _lyrics!.lineAt(
            Duration(milliseconds: (seconds * 1000).round()),
          ) ??
          _lyrics!.lines.first;
      if (currentLyric.value != line) {
        _lastLyric = line;
        currentLyric.value = line;
      }
    });
  }

  /// 活动音乐优先读 `%APPDATA%\FGSteam\resources\.core\<id>.mp3`。
  static Future<void> play(String id) {
    final local = ActivityCache.existing(ActivityCatalog.music(id));
    final source = local != null
        ? Uri.file(local.path).toString()
        : ActivityCache.source(ActivityCatalog.music(id));
    if (source == null) return Future.value();
    return _playTracked(
      id,
      source,
      '活动音乐',
      localPath: local?.path,
    );
  }

  /// 广告投放期劫持活动音乐：默认仅库存页；开启「音乐媒体 - 全局」后
  /// 任意页面都跟随当前广告。优先读本地 `%APPDATA%\FGSteam\news\<code>\music.mp3`，
  /// 兼容旧客户端的 `resources\ADS\<code>` 本地目录；都未缓存时回退官网。
  static Future<void> playAd(String code) {
    final local = ActivityCache.existing(StoreAdCatalog.music(code)) ??
        ActivityCache.existing(StoreAdCatalog.musicLegacy(code));
    final source = local != null
        ? Uri.file(local.path).toString()
        : ActivityCache.source(StoreAdCatalog.music(code));
    if (source == null) return Future.value();
    return _playTracked(
      'ad:$code',
      source,
      '广告音乐',
      localPath: local?.path,
    );
  }

  static Future<void> _playTracked(
    String key,
    String source,
    String label, {
    String? localPath,
  }) async {
    if (!Platform.isWindows) return;
    // 同一首继续播放，不打断进度（页面/导航交互不会重放）。
    if (_playingId == key) return;
    _playingId = key;
    _ensureHandler();
    try {
      await _channel.invokeMethod<void>('play', source);
    } catch (_) {
      _clearLyrics();
      // 解码失败不影响界面，但用统一的数据获取失败文案告知用户。
      AppToasts.showDataFailure(label);
      return;
    }
    final range = ActivityStore.musicLoopRanges[key];
    try {
      await _channel.invokeMethod<void>('loopRange', <double>[
        range?.mop ?? -1.0,
        range?.med ?? -1.0,
      ]);
      _durationSeconds = await _channel.invokeMethod<double>('duration') ?? -1;
    } catch (_) {}
    _startLyrics(localPath ?? _localPathOf(source));
  }

  static String? _localPathOf(String source) {
    if (source.startsWith('file:')) {
      try {
        return Uri.parse(source).toFilePath();
      } catch (_) {
        return null;
      }
    }
    return source.startsWith('http') ? null : source;
  }

  static void _clearLyrics() {
    _lyricTimer?.cancel();
    _lyricTimer = null;
    _lyrics = null;
    _lastLyric = null;
    _startedAt = null;
    _lastSeconds = null;
    _loopPeriod = null;
    _durationSeconds = -1;
    _positionBusy = false;
    _seekPending = false;
    _seekPendingUntil = null;
    if (currentLyric.value != null) currentLyric.value = null;
    if (progress.value != 0) progress.value = 0;
  }

  static Future<double> get duration async {
    if (_durationSeconds > 0) return _durationSeconds;
    try {
      _durationSeconds = await _channel.invokeMethod<double>('duration') ?? -1;
    } catch (_) {}
    return _durationSeconds;
  }

  /// 按当前区间百分比调节播放进度：第一轮映射整首，第二轮起映射无缝循环区间。
  /// 实际秒数与歌词同步由原生定位校验成功后上报 lyricRestart 完成。
  static Future<void> seekPercent(double percent) async {
    final clamped = percent.clamp(0.0, 1.0);
    try {
      await _channel.invokeMethod<void>('seekPercent', clamped);
    } catch (_) {}
    progress.value = clamped;
  }

  /// 预览滚轮 ±秒后的进度百分比；-1 表示滚出当前区间（将进入下一轮）。
  static Future<double> previewSeekDelta(double seconds) async {
    try {
      return await _channel.invokeMethod<double>('previewSeekDelta', seconds) ??
          -1;
    } catch (_) {
      return -1;
    }
  }

  /// 提交滚轮 ±秒；超出当前区间则滚过并进入下一轮。
  /// 先乐观同步目标进度并暂缓轮询覆盖，避免进度条先回弹到旧进度再涨回。
  static Future<void> seekDelta(double seconds) async {
    final preview = await previewSeekDelta(seconds);
    progress.value = preview < 0 ? 0.0 : preview;
    _seekPending = true;
    _seekPendingUntil = DateTime.now().add(const Duration(seconds: 3));
    try {
      await _channel.invokeMethod<void>('seekDelta', seconds);
    } catch (_) {}
  }

  static void _restartClock({double seconds = 0}) {
    _startedAt = DateTime.now().subtract(
      Duration(milliseconds: (seconds * 1000).round()),
    );
    _lastSeconds = null;
  }

  /// 原生位置不可用时按「末句时间 + 8 秒器乐尾奏」估算循环周期（至少 30 秒）。
  static Duration _estimateLoopPeriod(MusicLyrics lyrics) {
    final ms = lyrics.lines.last.position.inMilliseconds + 8000;
    return Duration(milliseconds: ms < 30000 ? 30000 : ms);
  }

  static void _startLyrics(String? path) {
    _clearLyrics();
    if (path == null || path.isEmpty) return;
    final parsed = MusicLyrics.parseFile(File(path));
    if (parsed == null || parsed.lines.isEmpty) return;
    _lyrics = parsed;
    _loopPeriod = _estimateLoopPeriod(parsed);
    _restartClock();
    // 立即显示首句，避免前奏期间（原生位置尚未就绪）看起来像没有歌词。
    _lastLyric = parsed.lines.first;
    currentLyric.value = _lastLyric;
    _lyricTimer = Timer.periodic(const Duration(milliseconds: 400), (_) async {
      if (_lyrics == null || _positionBusy) return;
      _positionBusy = true;
      try {
        double? seconds;
        try {
          seconds = await _channel.invokeMethod<double>('position');
        } catch (_) {}
        final started = _startedAt;
        final lyrics = _lyrics;
        if (started == null || lyrics == null) return;
        if (seconds != null && seconds >= 0) {
          // 位置明显回退视为新一轮循环开始。
          final last = _lastSeconds;
          if (last != null && seconds < last - 2.0) {
            _restartClock(seconds: seconds);
          }
          _lastSeconds = seconds;
        } else {
          // 原生位置不可用：本地计时按估算周期回绕，避免一轮播完后停在末句。
          final period = _loopPeriod ?? _estimateLoopPeriod(lyrics);
          var elapsedMs = DateTime.now().difference(started).inMilliseconds;
          if (elapsedMs >= period.inMilliseconds) {
            elapsedMs %= period.inMilliseconds;
            _startedAt = DateTime.now().subtract(
              Duration(milliseconds: elapsedMs),
            );
          }
          seconds = elapsedMs / 1000.0;
        }
        final line = lyrics.lineAt(
          Duration(milliseconds: (seconds * 1000).round()),
        ) ?? lyrics.lines.first;
        if (line != _lastLyric) {
          _lastLyric = line;
          currentLyric.value = line;
        }
        double? nativePercent;
        try {
          final info = await _channel.invokeMethod<Map<dynamic, dynamic>>(
            'progress',
          );
          final raw = info?['percent'];
          if (raw is num && raw >= 0) nativePercent = raw.toDouble();
        } catch (_) {}
        final p = nativePercent ??
            (_durationSeconds > 0
                ? (seconds / _durationSeconds).clamp(0.0, 1.0)
                : null);
        if (_seekPending &&
            (_seekPendingUntil == null ||
                DateTime.now().isAfter(_seekPendingUntil!))) {
          _seekPending = false;
          _seekPendingUntil = null;
        }
        if (!_seekPending && p != null && (progress.value - p).abs() > 0.001) {
          progress.value = p;
        }
      } catch (_) {
        // 位置不可用时保持当前状态，不影响播放。
      } finally {
        _positionBusy = false;
      }
    });
  }

  static Future<void> stop() async {
    if (!Platform.isWindows) return;
    _playingId = null;
    _clearLyrics();
    try {
      await _channel.invokeMethod<void>('stop');
    } catch (_) {}
  }
}
