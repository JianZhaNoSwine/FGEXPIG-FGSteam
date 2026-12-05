import 'dart:io';

/// 应用版本信息。
///
/// 面向用户的版本号为 FGSteam V4.yy.ddd，例如 V4.261.205。
/// 内部版号使用 14 位构建时间戳，保证单调递增并供自动更新比较。
/// 元素序号只保留在更新日志与周期表视图，不再进入对外版本号。
abstract final class AppVersion {
  /// 界面显示的完整版本名。
  static const String displayName = 'FGSteam V4.261.205';

  /// 当前内部版号（构建时间戳）。
  static const String code = '20261205121541';

  /// 当前版本对应的元素原子序数（砹 = 85）。
  static const int elementNumber = 85;

  /// 发布时间。当前版本尚未正式发布，先占位，正式发布时填入。
  static const String publishDate = '未发布（开发构建）';

  /// 更新日志页左下角展示的版本摘要：当前版本与线上最新版本。
  static const String displayNameLatest = 'FGSteam V4.261.205';

  /// 最近一次版本更新时间。
  static const String updateDate = '2026-12-05';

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
