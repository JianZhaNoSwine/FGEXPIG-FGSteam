import 'package:flutter/widgets.dart';

import 'motion.dart';

/// 单向淡入切换动画。
///
/// 切换时旧内容**立即移除**（不做淡出），新内容从透明淡入到不透明。
/// 这样旧页面里的图片不会在过渡期被透明度化而「消失一瞬间」；
/// 同时不使用 AnimatedSwitcher 的默认居中 Stack，内容按父级约束正常布局
/// （插件网格不会被错误垂直居中）。
///
/// [switchKey] 是内容身份：值变化才触发切换；同一页面内的状态刷新（展开、
/// 滚动、数据加载）不会重播动画。窗口尺寸切换期间（[FgMotion.instant]）
/// 时长归零，避免揭幕之后又补一段淡入。
class FgFadeSwitch extends StatelessWidget {
  const FgFadeSwitch({
    super.key,
    required this.switchKey,
    required this.child,
    this.duration = 220,
    this.curve = Curves.easeOutCubic,
  });

  /// 内容身份标识。变化时只淡入新内容，旧内容立即移除。
  final Object switchKey;
  final Widget child;
  final int duration;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      // key 变化即重建 State，tween 从 begin 重新播放 → 新内容淡入。
      key: ValueKey<Object>(switchKey),
      tween: Tween<double>(begin: 0, end: 1),
      duration: FgMotion.of(duration),
      curve: curve,
      builder: (context, value, child) =>
          Opacity(opacity: value, child: child),
      child: child,
    );
  }
}
