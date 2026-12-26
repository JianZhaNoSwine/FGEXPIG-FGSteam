import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../account/plugin_store.dart';
import '../activities/activity_cache.dart';
import '../theme/image_decode.dart';
import '../theme/ui_assets.dart';

/// 静态图片预热：把本地已缓存的核心资源（壁纸 / logo）/ 包内 UI 图标 / 插件预览图
/// 一次性解码进 imageCache，使进入任意页面时不再出现「先空后加载」。
///
/// 关键：[precacheImage] 需要一个活着/build 中的 context 来取 [ImageConfiguration]。
/// 开屏预热是长序列（18 张 4K 壁纸 ≈ 570MB + logo + ui + 插件预览），开屏动画结束后
/// context 会被销毁，后续 precache 会静默失败——这正是「轮播中间大图 / 插件首图
/// 首次仍加载」的根因。这里在同步开头一次性捕获配置，之后全程只用配置、不跨 await
/// 持有 context；页面级定向预热也复用同一份配置。
abstract final class ImagePreloader {
  static bool _warmed = false;
  static ImageConfiguration? _config;

  /// 在 context 仍然有效时同步取得配置。进程内只取一次，之后各处复用。
  static ImageConfiguration configOf(BuildContext context) =>
      _config ??= createLocalImageConfiguration(context);

  /// 当前配置（预热尚未启动时为空，调用方据此决定是否跳过）。
  static ImageConfiguration? get config => _config;

  /// [context] 只在同步开头使用一次，提取出配置后不再跨 async 使用。
  static Future<void> warmAll(BuildContext context) async {
    if (_warmed) return;
    _warmed = true;
    final config = configOf(context);
    final root = ActivityCache.root;
    if (root == null) return;
    // 核心资源（壁纸 + logo）已平铺在 resources/.core；ui 已改为包内直读。
    await _warmDirectory(ActivityCache.dir('resources/.core'), config);
    await _warmBundleUi(config);
    // 插件预览图：每个插件目录下的 previews 子目录。
    try {
      final plugins = PluginStore.root;
      if (plugins.existsSync()) {
        for (final entity in plugins.listSync()) {
          if (entity is! Directory) continue;
          await _warmDirectory(
            Directory('${entity.path}\\previews'),
            config,
          );
        }
      }
    } catch (_) {}
  }

  /// 定向预热轮播/插件首图：数据回包后调用，晚于批量预热，避免被后续解码驱逐。
  static Future<void> precacheUrls(
    Iterable<String> urls, [
    ImageConfiguration? configuration,
  ]) async {
    final config = configuration ?? _config;
    if (config == null) return;
    for (final url in urls) {
      final file = ActivityCache.existing(url);
      final provider = file != null
          ? FgImageDecode.file(file)
          : ActivityCache.provider(url);
      await _precache(provider, config);
    }
  }

  static Future<void> precacheFiles(
    Iterable<File> files, [
    ImageConfiguration? configuration,
  ]) async {
    final config = configuration ?? _config;
    if (config == null) return;
    for (final file in files) {
      await _precache(FgImageDecode.file(file), config);
    }
  }

  static const Set<String> _imageExts = <String>{
    '.webp',
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.bmp',
  };

  static Future<void> _warmDirectory(
    Directory dir,
    ImageConfiguration config,
  ) async {
    try {
      if (!dir.existsSync()) return;
      final files = dir
          .listSync()
          .whereType<File>()
          .where(
            (file) => _imageExts.any(
              (ext) => file.path.toLowerCase().endsWith(ext),
            ),
          )
          .toList();
      for (final file in files) {
        await _precache(FgImageDecode.file(file), config);
      }
    } catch (_) {}
  }

  /// 预热包内 assets/ui 图片（ui 不释放到缓存目录，直接由 AssetImage 读取）。
  static Future<void> _warmBundleUi(ImageConfiguration config) async {
    const imageExts = <String>{'.webp', '.png', '.jpg', '.jpeg', '.gif', '.bmp'};
    for (final key in UiAssets.assetKeys) {
      final lower = key.toLowerCase();
      if (!imageExts.any(lower.endsWith)) continue;
      await _precache(FgImageDecode.cap(AssetImage(key)), config);
    }
  }

  /// 与 [precacheImage] 等价，但直接用已捕获的配置，不依赖 context。
  static Future<void> _precache(
    ImageProvider provider,
    ImageConfiguration config,
  ) async {
    try {
      final stream = provider.resolve(config);
      final completer = Completer<void>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (_, _) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.complete();
        },
        onError: (_, _) {
          stream.removeListener(listener);
          if (!completer.isCompleted) completer.complete();
        },
      );
      stream.addListener(listener);
      await completer.future;
    } catch (_) {}
  }
}
