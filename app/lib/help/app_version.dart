import 'dart:io';

import 'element_names.dart';

/// 应用版本信息。
///
/// 用户可见版本名为 FGSteam V4 <元素名>，例如 FGSteam V4 Astatine。
/// 数字版号 FGSteam V4.261.205 仅用于安装包，不进入应用界面。
/// 内部版号使用 14 位构建时间戳，保证单调递增并供自动更新比较。
abstract final class AppVersion {
  /// 当前内部版号（构建时间戳）。
  static const String code = '20261212021139';

  /// 当前版本对应的元素原子序数（锝 = 43，大语言模型）。
  static const int elementNumber = 43;

  /// 当前版本对应的元素英文名（锝 = Technetium）。
  static String get elementName => elementNameOf(elementNumber);

  /// 用户可见的版本名：FGSteam V4 <元素名>。
  static String get brandName => 'FGSteam V4 $elementName';

  /// 发布时间。当前版本尚未正式发布，先占位，正式发布时填入。
  static const String publishDate = '未发布（开发构建）';

  /// 最近一次版本更新时间。
  static const String updateDate = '2026-1212-0211';

  /// 更新检查接口。
  static const String updateUrl = 'https://fgexpig.cc/app-update.json';

  /// 操作系统版本描述。
  static String get osVersion {
    if (Platform.isWindows) return 'Windows ${Platform.operatingSystemVersion}';
    return Platform.operatingSystemVersion;
  }

  /// 把内部版号（时间戳）或旧式版本号解析为可比较的三段整数。
  static List<int> parse(String text) {
    final cleaned = text.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final parts = cleaned.split('.');
    int numAt(int index) {
      if (index >= parts.length) return 0;
      return int.tryParse(parts[index].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    }

    // 时间戳无分隔符，整体作为第一段；旧式 1.0.18 仍按三段比较。
    return [numAt(0), numAt(1), numAt(2)];
  }

  /// remote 是否比 local 新。
  static bool isNewer(String remote, String local) {
    final r = parse(remote);
    final l = parse(local);
    for (var i = 0; i < 3; i++) {
      if (r[i] > l[i]) return true;
      if (r[i] < l[i]) return false;
    }
    return false;
  }
}
