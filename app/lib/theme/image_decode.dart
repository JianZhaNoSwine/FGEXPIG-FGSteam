import 'dart:io';

import 'package:flutter/painting.dart';

/// 全局图片解码上限：按 1920×1080 解码，小于该尺寸的图保持原始分辨率（不放大）。
///
/// 4K 壁纸单张解码成 RGBA 要 31.6MB，18 张约 570MB；按 1920×1080 解码后
/// 单张约 8.3MB，18 张约 149MB，内存与解码耗时都降约 80%。
/// cache key 包含 ResizeImage 的尺寸参数，因此**预热与显示必须用同一个封装**，
/// 否则预热结果无法命中，仍会首次加载。
abstract final class FgImageDecode {
  static const int maxWidth = 1920;
  static const int maxHeight = 1080;

  /// 按上限解码：大图缩到 1920×1080 内，小图保持原始尺寸。
  static ImageProvider cap(ImageProvider provider) => ResizeImage(
    provider,
    width: maxWidth,
    height: maxHeight,
    policy: ResizeImagePolicy.fit,
    allowUpscaling: false,
  );

  static ImageProvider file(File file) => cap(FileImage(file));

  /// 原始分辨率解码：不套 1920×1080 上限。用于放大查看大图，确保按图片
  /// 原始像素显示（网格缩略图仍用 [file] 走上限以省内存）。
  static ImageProvider original(File file) => FileImage(file);
}
