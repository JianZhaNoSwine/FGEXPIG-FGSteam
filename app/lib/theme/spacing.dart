/// 全局间距规范（用户设定，2026-11-20 改为 0.5 格）。
///
/// 默认间距 = 底栏卡片之间的间距 = 0.5 格 = 16px。
/// 作为全局默认值，以后涉及"默认间距"一律取此值，无需重复说明。
abstract final class FgSpacing {
  /// 默认间距：0.5 格。
  static const double gap = 16;
}

/// 统一小圆角（用户设定 2026-12-15）：价签、顶栏 6 胶囊内侧、
/// 社区首页 4 按钮、任务条、插件按钮等一律 5px。
abstract final class FgRadius {
  static const double small = 5;
}
