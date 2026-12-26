import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'mobile/mobile_paths.dart';

/// 纯本地 UI 偏好（不进数据库、不随账号走）。
///
/// 存储：`%APPDATA%\FGSteam\settings.json`
/// ```json
/// {"friendCollapsed": false, "displayLocale": "en",
///  "fortuneOncePerDay": false, "fortuneSilent": false,
///  "musicGlobal": false, "wallpaperVideo": false, "stealth": false,
///  "topBarLyrics": false, "fortuneLastToastDay": ""}
/// ```
/// 只在启动时读一次，用户改变好友卡展开/收起、显示语言、运势通知、
/// 音乐作用域或隐身状态时同步写回。最大化是临时态，不记录；退出最大化时
/// 按这里保存的偏好还原。
abstract final class LocalSettings {
  static bool friendCollapsed = false;

  /// 显示语言代码（默认英文）。合法值见 i18n/kI18nLocales。
  static String displayLocale = 'en';

  /// 每日运势：勾选后同一业务日只在首次开屏弹出通知（默认每次开屏都弹）。
  static final ValueNotifier<bool> fortuneOncePerDay = ValueNotifier<bool>(false);

  /// 每日运势：勾选后通知静音，不播放 c1~c11 音效。
  static final ValueNotifier<bool> fortuneSilent = ValueNotifier<bool>(false);

  /// 音乐作用域：false 只在库存页播放（默认），true 任意页面播放。
  static final ValueNotifier<bool> musicGlobal = ValueNotifier<bool>(false);

  /// 壁纸模式：false 使用静态图片壁纸（默认），true 使用同名视频壁纸。
  /// 没有对应 mp4 的活动仍显示静态壁纸。
  static final ValueNotifier<bool> wallpaperVideo = ValueNotifier<bool>(false);

  /// 隐身模式：false 默认（对他人显示在线/离开），true 对他人显示离线。
  /// 自己在好友卡上显示「隐身」，颜色与离线一致。
  static final ValueNotifier<bool> stealth = ValueNotifier<bool>(false);

  /// 顶栏歌词显示：默认关闭（不显示歌词），开启后在顶栏中间显示 MP3 内嵌歌词。
  static final ValueNotifier<bool> topBarLyrics = ValueNotifier<bool>(false);

  /// 最近一次真正弹出运势通知的业务日，用于「每天只弹一次」判定。
  static String fortuneLastToastDay = '';

  /// 最近一次成功抓取 Fandom 新闻的 UTC 时间戳（ISO8601）。
  /// 用于客户端每 12 小时一次的采集节流，随设置持久化。
  static String newsLastFetchAt = '';

  /// 最近一次执行过「升级后缓存无效文件清理」的内部版号。
  /// 与当前 AppVersion.code 不同时，升级后自动检查清理一次。
  static String cacheCleanedVersion = '';

  static File? get _file {
    final mobile = MobilePaths.file('settings.json');
    if (mobile != null) return mobile;
    final dir = Platform.environment['APPDATA'];
    if (dir == null || dir.isEmpty) return null;
    return File('$dir\\FGSteam\\settings.json');
  }

  /// 启动同步读取：首帧之前调用，保证好友卡初始形态就是用户上次的选择。
  static void load() {
    try {
      final file = _file;
      if (file == null || !file.existsSync()) return;
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is Map<String, dynamic>) {
        friendCollapsed = decoded['friendCollapsed'] == true;
        final loc = decoded['displayLocale'];
        if (loc is String && loc.isNotEmpty) displayLocale = loc;
        fortuneOncePerDay.value = decoded['fortuneOncePerDay'] == true;
        fortuneSilent.value = decoded['fortuneSilent'] == true;
        musicGlobal.value = decoded['musicGlobal'] == true;
        wallpaperVideo.value = decoded['wallpaperVideo'] == true;
        stealth.value = decoded['stealth'] == true;
        topBarLyrics.value = decoded['topBarLyrics'] == true;
        final day = decoded['fortuneLastToastDay'];
        if (day is String) fortuneLastToastDay = day;
        final newsAt = decoded['newsLastFetchAt'];
        if (newsAt is String) newsLastFetchAt = newsAt;
        final cleaned = decoded['cacheCleanedVersion'];
        if (cleaned is String) cacheCleanedVersion = cleaned;
      }
    } catch (_) {
      // 文件损坏时保持默认展开，不影响启动。
    }
  }

  static void saveFriendCollapsed(bool value) {
    friendCollapsed = value;
    _write();
  }

  /// 保存显示语言；非法/空值忽略。
  static void saveDisplayLocale(String value) {
    if (value.isEmpty) return;
    displayLocale = value;
    _write();
  }

  static void setFortuneOncePerDay(bool value) {
    fortuneOncePerDay.value = value;
    _write();
  }

  static void setFortuneSilent(bool value) {
    fortuneSilent.value = value;
    _write();
  }

  static void setMusicGlobal(bool value) {
    musicGlobal.value = value;
    _write();
  }

  static void setWallpaperVideo(bool value) {
    wallpaperVideo.value = value;
    _write();
  }

  static void setStealth(bool value) {
    stealth.value = value;
    _write();
  }

  static void setTopBarLyrics(bool value) {
    topBarLyrics.value = value;
    _write();
  }

  /// 运势通知真正弹出后记录业务日；同一天不重复写盘。
  static void noteFortuneToastShown(String dayKey) {
    if (dayKey.isEmpty || fortuneLastToastDay == dayKey) return;
    fortuneLastToastDay = dayKey;
    _write();
  }

  /// 新闻采集成功后记录时间戳；仅在实际变化时写盘。
  static void noteNewsFetched(String stamp) {
    if (stamp.isEmpty || newsLastFetchAt == stamp) return;
    newsLastFetchAt = stamp;
    _write();
  }

  static void setCacheCleanedVersion(String version) {
    if (version.isEmpty || cacheCleanedVersion == version) return;
    cacheCleanedVersion = version;
    _write();
  }

  /// 一次性写回全部偏好，避免多个 setter 互相覆盖丢字段。
  static void _write() {
    try {
      final file = _file;
      if (file == null) return;
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'friendCollapsed': friendCollapsed,
          'displayLocale': displayLocale,
          'fortuneOncePerDay': fortuneOncePerDay.value,
          'fortuneSilent': fortuneSilent.value,
          'musicGlobal': musicGlobal.value,
          'wallpaperVideo': wallpaperVideo.value,
          'stealth': stealth.value,
          'topBarLyrics': topBarLyrics.value,
          'fortuneLastToastDay': fortuneLastToastDay,
          'newsLastFetchAt': newsLastFetchAt,
          'cacheCleanedVersion': cacheCleanedVersion,
        }),
      );
    } catch (_) {
      // 写失败只影响下次启动的还原，当前会话状态不变。
    }
  }
}
