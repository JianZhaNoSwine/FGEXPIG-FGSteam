import 'dart:io';

import 'package:flutter/services.dart';

/// 随安装包分发的 `assets/ui` 资源（不释放到缓存目录，直接包内读取）。
/// 与 opening / rail 一致，由 AssetManifest 在首帧前一次性登记。
abstract final class UiAssets {
  static const String prefix = 'assets/ui/';
  static const List<String> extensions = <String>['webp', 'png'];

  static final Set<String> _assets = <String>{};

  /// 包内 ui 资产 key 列表，供开屏预热使用。
  static List<String> get assetKeys => _assets.toList();

  static Future<void> boot() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    _assets
      ..clear()
      ..addAll(manifest.listAssets().where((name) => name.startsWith(prefix)));
  }

  /// 按主干解析包内 asset key（优先 webp，其次 png）；缺失返回 null。
  static String? resolveStem(String stem) {
    for (final ext in extensions) {
      final key = '$prefix$stem.$ext';
      if (_assets.contains(key)) return key;
    }
    return null;
  }

  /// 安装包内资源的绝对文件路径，供原生播放器使用（如运势音效）。
  static String assetFilePath(String assetKey) {
    final exe = Platform.resolvedExecutable;
    final sep = Platform.pathSeparator;
    final dir = exe.substring(0, exe.lastIndexOf(sep));
    return '$dir${sep}data${sep}flutter_assets$sep${assetKey.replaceAll('/', sep)}';
  }
}
