import 'dart:async';

import 'app_updater.dart';
import 'cache_downloader.dart';

/// 启动期线性更新流程：从开屏阶段即可触发，一次启动严格串行完成两阶段。
///
/// 顺序固定且不可并行：
///   1) 检查 App 更新 → 若有新版：下载 → 静默安装 → 自动重启。
///      进程在 `_downloadAndInstall` 末尾 exit(0)，重启后由新一轮开屏重新
///      走完整流程；因此发现新版时本轮绝不进入资源阶段。
///   2) App 无更新 / 更新失败 → 检查资源更新 → 仅下载新增或变化文件 →
///      收尾即时失效图片 provider 与壁纸视频源，自动刷新界面（无需重启）。
///
/// 幂等：[start] 在整个进程生命周期内只会真正执行一次，开屏与 AppShell 若
/// 都调用也不会重复检查或重复下载。
abstract final class UpdateFlow {
  static bool _started = false;

  /// 启动线性更新流程；重复调用无副作用。
  static void start() {
    if (_started) return;
    _started = true;
    unawaited(_run());
  }

  static Future<void> _run() async {
    // 阶段一：App 更新。内部已实现「检查→（有新版）下载→静默安装→exit 重启」。
    // 若确认进入更新（进度条接管进程），本轮到此为止，资源留到重启后的新一轮。
    await AppUpdater.checkAndUpdate();
    if (AppUpdater.isUpdating) return;

    // 阶段一已结束（无新版 / 更新失败）：放行资源阶段，使登录后的
    // requestFullSync 与本流程的 sync 都在此后才可能启动，保证线性。
    CacheDownloader.openLinearGate();

    // 阶段二：资源更新。sync() 内部已实现「检查清单+sha256 比对→仅下载
    // 变化文件→逐文件即时失效壁纸/图片/插件→自动刷新」，无需再单独触发检查。
    await CacheDownloader.sync();
  }
}
