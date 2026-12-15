import 'package:flutter/widgets.dart';

import '../theme/grid.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// 下拉菜单统一规格（用户设定，2026-11-20）。
///
/// - 宽度最短 7 格；内容更长时取「最长文本 + 1 格」自适应。
/// - 每个项高 1 格；所有项作为整体，上下各留 1 个默认间距。
abstract final class FgMenuSpec {
  /// 最短宽度：7 格。
  static const double minWidth = FgGrid.cell * 7;

  /// 每项高度：1 格。
  static const double itemHeight = FgGrid.cell;

  /// 项列表整体上下留白：0.5 个间距（1/4 格）。
  static const double verticalGap = FgSpacing.gap / 2;

  /// 项内水平留白：半格（左右合计 1 格，即自适应公式里的「+1 格」）。
  static const double horizontalPad = FgGrid.half;

  /// 菜单总高 = 上下留白 + 项高 × 项数。
  static double heightFor(int itemCount) =>
      verticalGap * 2 + itemHeight * itemCount;

  /// 按文本测量菜单宽度，返回符合自适应规则的结果。
  /// [trailingWidth] 为项尾固定占用（如勾选框），计入自适应测量。
  static double widthFor(List<String> labels, {double trailingWidth = 0}) {
    var maxText = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(
          text: FgText.spaced(label),
          style: FgText.regular(fontSize: FgType.small),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      if (painter.width > maxText) maxText = painter.width;
    }
    final adaptive = maxText + FgGrid.cell + trailingWidth;
    return adaptive > minWidth ? adaptive : minWidth;
  }
}

/// 菜单弹出方向。
///
/// 一级菜单：从上往下。
/// 二级及以上：从左往右；右侧空间不足时从右往左。
/// 底部选择框：从下往上（社区首页胶囊）。
enum MenuPopDirection { topDown, leftToRight, rightToLeft, bottomUp }

/// 根据子菜单锚点与可用宽度，决定二级及以上的弹出方向。
/// 右侧空间足够时从左往右，不足时从右往左。
MenuPopDirection submenuDirection({
  required double anchorX,
  required double menuWidth,
  required double screenWidth,
}) {
  final spaceRight = screenWidth - anchorX;
  return spaceRight >= menuWidth
      ? MenuPopDirection.leftToRight
      : MenuPopDirection.rightToLeft;
}

/// 可复用的菜单弹出动画：按方向做位移 + 淡入。
///
/// 当前一级下拉只用 [MenuPopDirection.topDown]；
/// 二级及以上接入 [submenuDirection] 的结果即可，无需再写动画。
class MenuPopAnimation extends StatefulWidget {
  const MenuPopAnimation({
    super.key,
    required this.direction,
    required this.child,
    this.duration = const Duration(milliseconds: 180),
  });

  final MenuPopDirection direction;
  final Widget child;
  final Duration duration;

  @override
  State<MenuPopAnimation> createState() => _MenuPopAnimationState();
}

class _MenuPopAnimationState extends State<MenuPopAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  )..forward();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Offset _beginOffset() {
    switch (widget.direction) {
      case MenuPopDirection.topDown:
        return const Offset(0, -0.35);
      case MenuPopDirection.leftToRight:
        return const Offset(-0.25, 0);
      case MenuPopDirection.rightToLeft:
        return const Offset(0.25, 0);
      case MenuPopDirection.bottomUp:
        return const Offset(0, 0.35);
    }
  }

  @override
  Widget build(BuildContext context) {
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    return FadeTransition(
      opacity: curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: _beginOffset(),
          end: Offset.zero,
        ).animate(curve),
        child: widget.child,
      ),
    );
  }
}
