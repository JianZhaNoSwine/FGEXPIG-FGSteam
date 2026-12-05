import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'i18n/i18n.dart';
import 'local_settings.dart';
import 'splash/splash_app.dart';

/// Decoded once before runApp so the very first Flutter frame already contains
/// the opening image. The native window only appears after that frame, which
/// removes the transparent/black gap at startup.
ui.Image? splashImage;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 壁纸使用高分辨率解码（最高 4K，单张约 33MB），默认 imageCache 上限
  // 100MB 会在多张壁纸/logo 间反复驱逐并重新解码，表现为整屏变黑再恢复的
  // "重载式闪烁"。提高上限以容纳全部壁纸，避免解码抖动。
  imageCache.maximumSize = 2000;
  imageCache.maximumSizeBytes = 512 << 20; // 512 MiB
  // 好友卡展开/收起偏好 + 显示语言：纯本地，首帧前同步读取。
  LocalSettings.load();
  I18n.boot();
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
