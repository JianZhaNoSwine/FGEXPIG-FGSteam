/// 全局网格规范（用户设定，2026-11-20）。
///
/// 界面尺寸以 32 逻辑像素为 1 格，尽量取整数格；`a` 为自适应单位（全局规则），
/// 默认等于 1 格，具体元素可按内容自适应。
abstract final class FgGrid {
  /// 1 格（逻辑像素）。
  static const double cell = 32;

  /// 0.5 格：全局默认间距。
  static const double half = cell / 2;

  /// 圆形按钮图标统一尺寸：商店 / 社区 / 插件页所有圆钮共用同一口径。
  static const double circleButtonIcon = cell * 0.6;

  /// a：自适应单位（全局规则）。不取整网格，由具体内容决定；
  /// 此处仅给出默认参考值（1 格），实现时应按内容测量。
  static const double a = cell;

  /// 便捷换算：n 格。
  static double cells(double n) => cell * n;

  /// 内容区最大宽度：42 格。
  /// 窗口比它更宽时，页面内容、顶栏胶囊行与底栏都固定在 42 格内居中。
  /// 其中底栏有效宽度 41 格 + 左右各 0.5 格间距 = 42 格。
  static const double maxContentWidth = cell * 42;
}
