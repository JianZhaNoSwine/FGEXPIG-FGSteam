import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';

/// app 窗口最底部 1 格高的信息条（库存合集名 / 排行榜悬停明细 / 更新日志
/// 信息三者共用）：文本已由调用方按当前语言组装好，这里只负责统一样式与位置——
/// 小字号、主要色、整条 1 格高垂直居中、距窗口左边界 1 间距左对齐；有右段
/// 文本时距窗口右边界 1 间距右对齐。单行省略不换行，超宽按 FittedBox 缩小。
///
/// 必须放在 Stack 的直接子级（返回 [Positioned]）。
class WindowInfoBar extends StatelessWidget {
  const WindowInfoBar({
    super.key,
    this.left = '',
    this.right = '',
    this.leftWidth,
    this.rightWidth,
  });

  /// 左段文本（已翻译）；为空则不渲染。
  final String left;

  /// 右段文本（已翻译）；为空则不渲染。
  final String right;

  /// 左右段各自可用宽度；为空则单边时占满、双边时各占一半。
  final double? leftWidth;
  final double? rightWidth;

  @override
  Widget build(BuildContext context) => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: FgGrid.cell,
        child: IgnorePointer(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final available =
                  (constraints.maxWidth - FgSpacing.gap * 2).clamp(0.0, double.infinity);
              final both = left.isNotEmpty && right.isNotEmpty;
              final side = both ? available / 2 : available;
              return Stack(
                children: [
                  if (left.isNotEmpty)
                    Positioned(
                      left: FgSpacing.gap,
                      top: 0,
                      bottom: 0,
                      width: leftWidth ?? side,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: _text(left),
                        ),
                      ),
                    ),
                  if (right.isNotEmpty)
                    Positioned(
                      right: FgSpacing.gap,
                      top: 0,
                      bottom: 0,
                      width: rightWidth ?? side,
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: _text(right),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      );

  Widget _text(String value) => Text(
        value,
        translate: false,
        marquee: false,
        maxLines: 1,
        style: FgText.regular(fontSize: FgType.small, color: Palette.text),
      );
}
