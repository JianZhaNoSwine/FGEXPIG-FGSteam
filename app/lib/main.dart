import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'help/memory_info.dart';
import 'i18n/i18n.dart';
import 'local_settings.dart';
import 'mobile/android_app.dart';
import 'mobile/mobile_paths.dart';
import 'splash/splash_app.dart';
import 'theme/ui_assets.dart';

/// Decoded once before runApp so the very first Flutter frame already contains
/// the opening image. The native window only appears after that frame, which
/// removes the transparent/black gap at startup.
ui.Image? splashImage;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 图片统一按 1920×1080 上限解码（见 theme/image_decode.dart），4K 壁纸单张
  // 由 31.6MB 降到约 8.3MB。缓存上限按当前机器物理内存的 1/8 动态计算，
  // 下限 1 GiB，保证小内存机器也有足够缓存、大内存机器自动获得更大上限。
  final totalMemory = MemoryInfo.totalPhysicalBytes();
  final ceiling = totalMemory > 0 ? totalMemory ~/ 8 : 2 << 30;
  final cacheBytes = ceiling < (1 << 30) ? (1 << 30) : ceiling;
  imageCache.maximumSizeBytes = cacheBytes;
  imageCache.maximumSize = (cacheBytes ~/ (8 * 1024 * 1024)).clamp(2000, 20000);
  // 移动端解析应用私有数据目录，必须先于本地偏好与登录令牌读取。
  await MobilePaths.init();
  // 好友卡展开/收起偏好 + 显示语言：纯本地，首帧前同步读取。
  LocalSettings.load();
  I18n.boot();
  // ui 随安装包分发，首帧前登记包内资产（不释放到缓存目录）。
  await UiAssets.boot();
  // Android 使用原生习惯壳层（共用同一套功能 Store/缓存链路），
  // 跳过 Windows 开屏图/视频；启动遮罩由 Android 原生 LaunchTheme/SplashScreen
  // 提供，不叠加 Flutter 自写遮罩。
  if (Platform.isAndroid || Platform.isIOS) {
    // Android 15+ 强制 edge-to-edge，主动开启并让系统栏透明，
    // 由 Scaffold 的 appBg 铺满状态栏/导航栏区域，实现真正沉浸。
    if (Platform.isAndroid) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    runApp(const AndroidApp());
    return;
  }
  try {
    final data = await rootBundle.load('assets/opening/open.webp');
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
    final frame = await codec.getNextFrame();
    splashImage = frame.image;
  } catch (_) {
    // Image.asset in StartupRoot is the fallback when decoding fails.
  }
  runApp(StartupRoot(splashImage: splashImage));
}
