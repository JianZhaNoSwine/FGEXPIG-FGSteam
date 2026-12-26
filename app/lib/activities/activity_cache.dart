import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';

import '../mobile/mobile_paths.dart';
import '../theme/image_decode.dart';

/// 非数据类媒体（壁纸、logo、音乐、头像、表情、广告素材）的唯一读取入口。
///
/// 本地缓存 `%APPDATA%\FGSteam` 命中时优先读文件；缓存尚未下载完成时临时
/// 回退官网云端地址，避免整屏空白。启动后由 CacheDownloader 静默补齐缓存。
abstract final class ActivityCache {
  /// 仅用于代码级测试的缓存根目录覆盖；生产保持 null。
  static String? overrideRoot;

  /// 本地媒体根目录。
  static String? get root {
    final override = overrideRoot;
    if (override != null && override.isNotEmpty) return override;
    final appData = MobilePaths.appData;
    if (appData == null || appData.isEmpty) return null;
    return MobilePaths.join(appData, 'FGSteam');
  }

  /// 按当前平台分隔符解析缓存根目录下的相对路径。
  static String path(String relative) {
    final r = root;
    if (r == null || r.isEmpty) return relative;
    return MobilePaths.join(r, relative);
  }

  static File file(String relative) => File(path(relative));

  static Directory dir(String relative) => Directory(path(relative));

  /// URL 片段解码：官网 URL 里的中文昵称是 percent-encoded（`%E4%BC%81...`），
  /// 而本地缓存文件按原昵称命名（`企鹅.webp`），必须先解码才能命中。
  static String _decodePart(String part) {
    try {
      return Uri.decodeComponent(part);
    } catch (_) {
      return part;
    }
  }

  /// URL → 本地相对路径候选。官网壁纸按尺寸分层（`wallpaper/5/...`），
  /// 本地缓存是平铺的 `wallpaper\...`，所以额外给出去掉尺寸层的候选。
  static List<String> _relativeCandidates(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    if (parts.isEmpty) return const <String>[];
    final decoded = [for (final part in parts) _decodePart(part)];
    final candidates = <String>[decoded.join('\\')];
    // 保留编码形式，兼容以编码名落盘的旧缓存。
    if (decoded.join('\\') != parts.join('\\')) {
      candidates.add(parts.join('\\'));
    }
    if (decoded.length >= 3 &&
        decoded[0] == 'wallpaper' &&
        int.tryParse(decoded[1]) != null) {
      candidates.add(<String>[decoded[0], ...decoded.skip(2)].join('\\'));
    }
    return candidates;
  }

  /// 云数据库常写 .png，本地缓存实际是 .webp（例如 115_shop_awards）。
  /// 与旧客户端 resolve_picture 一致：精确文件不存在时，按同 stem 的常见
  /// 图片扩展名回退，避免图片因扩展名不一致变成透明占位。
  static const List<String> _imageExtensions = <String>[
    '.webp',
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.bmp',
  ];

  static List<String> _withImageFallbacks(List<String> relatives) {
    final result = <String>[...relatives];
    for (final relative in relatives) {
      final lower = relative.toLowerCase();
      if (!_imageExtensions.any(lower.endsWith)) continue;
      final stem = relative.replaceFirst(RegExp(r'\.[^.\\]+$'), '');
      for (final ext in _imageExtensions) {
        final candidate = '$stem$ext';
        if (!result.contains(candidate)) result.add(candidate);
      }
    }
    return result;
  }

  /// 解析出本地缓存文件；不存在或为空时返回 null。
  static File? existing(String url) {
    final root = ActivityCache.root;
    if (root == null) return null;
    for (final relative in _withImageFallbacks(_relativeCandidates(url))) {
      final file = ActivityCache.file(relative);
      try {
        if (file.existsSync() && file.lengthSync() > 0) return file;
      } catch (_) {}
    }
    return null;
  }

  /// 兼容旧调用的命名：返回已缓存的本地文件，缺失返回 null。
  static File? fileFor(String url) => existing(url);

  /// URL → 官网回退地址。壁纸旧地址带尺寸层（`wallpaper/5/...`），
  /// 官网实际是平铺目录，因此平铺地址优先。
  static List<String> _remoteCandidates(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return const <String>[];
    final parts = uri.pathSegments;
    if (parts.length >= 3 &&
        parts.first == 'wallpaper' &&
        int.tryParse(parts[1]) != null) {
      return <String>[
        uri.replace(pathSegments: <String>[parts.first, ...parts.skip(2)]).toString(),
        uri.toString(),
      ];
    }
    return <String>[uri.toString()];
  }

  /// 给原生播放器使用：本地缓存优先，未缓存时返回官网地址。
  static String? source(String url) {
    final file = existing(url);
    if (file != null) return Uri.file(file.path).toString();
    final remote = _remoteCandidates(url);
    return remote.isEmpty ? null : remote.first;
  }

  /// 本地缓存优先；未下载完成时临时读云端，完全无法解析时留透明占位。
  static ImageProvider provider(String url) {
    final file = existing(url);
    if (file != null) return FgImageDecode.file(file);
    final remote = _remoteCandidates(url);
    if (remote.isEmpty) return _transparent;
    return FgImageDecode.cap(NetworkImage(remote.first));
  }

  /// 同一 URL 反复构建时复用 provider，避免每次 rebuild 都同步探测磁盘。
  /// 本地缓存一旦就绪始终优先切回 FileImage，缺失时才复用官网备用 provider；
  /// 缓存补齐后也可调用 [clearProviderCache] 主动清空映射。
  static ImageProvider providerCached(String url) {
    final file = existing(url);
    if (file != null) return FgImageDecode.file(file);
    return _providers.putIfAbsent(url, () => provider(url));
  }

  static final Map<String, ImageProvider> _providers =
      <String, ImageProvider>{};

  static void clearProviderCache() => _providers.clear();

  static final ImageProvider _transparent = MemoryImage(
    base64.decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYGBgAAAABQABpfZFQAAAAABJRU5ErkJggg==',
    ),
  );

  /// 兼容旧调用的空实现；实际补缓存由 CacheDownloader 统一处理。
  static Future<void> prefetch(String url) async {
    existing(url);
  }
}
