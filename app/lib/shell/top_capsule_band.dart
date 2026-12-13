import '../theme/fg_ui.dart';

import '../theme/grid.dart';
import 'currency_bar.dart';

/// 顶栏圆角胶囊行：左侧快捷胶囊（邮箱/活动/宠物）、中央导航/页标题、右侧货币。
/// 左右两组 extras 均由 showExtras 控制，只在主要导航页出现。
///
/// 整行与页面内容、底栏共用 42 格宽度上限；窗口更宽时只居中，不再向两侧铺开。
/// 满高度用户卡（badge）不属于本行，由 AppShell 单独定位。
class TopCapsuleBand extends StatelessWidget {
  const TopCapsuleBand({
    super.key,
    required this.center,
    this.showExtras = true,
    this.left,
  });

  /// 行中央：导航页显示胶囊，其他页显示大字号页标题。
  final Widget center;

  /// 是否显示左右两组附属胶囊（左侧快捷入口 + 右侧货币）。
  /// 次要页（更新日志、邮箱等）只保留中央标题。
  final bool showExtras;

  /// 行左侧快捷胶囊组：与右侧货币对称，贴左边界、垂直居中于胶囊带。
  final Widget? left;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < FgGrid.maxContentWidth
            ? constraints.maxWidth
            : FgGrid.maxContentWidth;
        return Center(
          child: SizedBox(
            width: width,
            height: CurrencyBar.bandHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Center(child: center),
                // 三个 2.5×1 格圆角胶囊贴左边界，相对中央胶囊垂直居中。
                // 与右侧货币共用 showExtras，次要页整组隐藏。
                if (showExtras && left != null)
                  Positioned(
                    left: CurrencyBar.edgeInset,
                    top: 0,
                    bottom: 0,
                    child: Center(child: left),
                  ),
                if (showExtras)
                  Positioned(
                    right: CurrencyBar.edgeInset,
                    top: 0,
                    bottom: 0,
                    child: const Center(child: CurrencyBar()),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
