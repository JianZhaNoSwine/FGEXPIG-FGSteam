import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'help/memory_info.dart';
import 'i18n/i18n.dart';
import 'local_settings.dart';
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
  // 好友卡展开/收起偏好 + 显示语言：纯本地，首帧前同步读取。
  LocalSettings.load();
  I18n.boot();
  // ui 随安装包分发，首帧前登记包内资产（不释放到缓存目录）。
  await UiAssets.boot();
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
