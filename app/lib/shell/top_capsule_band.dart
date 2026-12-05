import '../theme/fg_ui.dart';

import '../theme/grid.dart';
import 'currency_bar.dart';

/// 顶栏圆角胶囊行：中央导航/页标题、右侧货币。
///
/// 整行与页面内容、底栏共用 42 格宽度上限；窗口更宽时只居中，不再向两侧铺开。
/// 满高度用户卡（badge）不属于本行，由 AppShell 单独定位。
class TopCapsuleBand extends StatelessWidget {
  const TopCapsuleBand({
    super.key,
    required this.center,
    this.showExtras = true,
  });

  /// 行中央：导航页显示胶囊，其他页显示大字号页标题。
  final Widget center;

  /// 是否显示右侧货币。次要页（更新日志等）只保留中央标题。
  final bool showExtras;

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
