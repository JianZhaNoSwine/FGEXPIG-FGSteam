import 'dart:io';

import '../theme/fg_ui.dart';

import '../currency/currency.dart';
import '../currency/currency_store.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/rolling_number.dart';
import '../theme/typography.dart';
import 'glass_button.dart';

/// 顶栏右侧的货币指示：猪币、猪元各一枚。
///
/// 网格规范（用户设定）：
/// - 每枚是 3.5×0.75 格的圆角胶囊（112×24），液态玻璃（带模糊）；
/// - 图标 1×1 格（32×32），中心点落在圆角矩形左边框的中点；
/// - 数量文本右对齐，距右边界 0.5 格，小字号，带千分位；
/// - 间距 0.5 格，指的是「前一枚的右边界」到「后一枚图标的左边界」；
/// - 整组距所在胶囊行右边界 0.5 格；垂直方向与顶部导航胶囊对齐。
class CurrencyBar extends StatelessWidget {
  const CurrencyBar({super.key});

  /// 单枚圆角胶囊：3.5 格 × 0.75 格。
  static const double chipWidth = FgGrid.cell * 3.5;
  static const double chipHeight = FgGrid.cell * 0.75;

  /// 货币图标：1 格见方。
  static const double iconSize = FgGrid.cell;

  /// 胶囊圆角半径：高 24 的一半，标准胶囊。
  static const double radius = chipHeight / 2;

  /// 两枚之间的净空：前一枚右边界 → 后一枚图标左边界。
  static const double iconGap = FgGrid.half;

  /// 距窗口右边界的边距：0.5 格。
  static const double edgeInset = FgGrid.half;

  /// Row 里两枚的实际间隔：净空 + 图标压在左边界外的半个宽度。
  static const double chipsGap = iconGap + iconSize / 2;

  /// 与顶部导航胶囊对齐用的高度带：胶囊顶在 1 格处、高 1.5 格。
  static const double bandTop = FgGrid.cell;
  static const double bandHeight = FgGrid.cell * 1.5;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<Currency, int>>(
      valueListenable: CurrencyStore.balances,
      builder: (context, values, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < Currency.all.length; i++) ...[
              if (i > 0) const SizedBox(width: chipsGap),
              _CurrencyChip(
                currency: Currency.all[i],
                amount: values[Currency.all[i]] ?? 0,
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 单枚货币：底板 + 右对齐数量 + 压左边框的图标。
class _CurrencyChip extends StatelessWidget {
  const _CurrencyChip({required this.currency, required this.amount});

  final Currency currency;
  final int amount;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: CurrencyBar.chipWidth,
      height: CurrencyBar.chipHeight,
      child: Stack(
        // 图标要越过边框一半，不能裁切。
        clipBehavior: Clip.none,
        children: [
          // 底板：半胶囊玻璃，左侧直角、右侧圆角（与经验条内侧对称）。
          Positioned.fill(
            child: FgHalfCapsuleGlass(
              roundLeft: false,
              radius: CurrencyBar.radius,
              child: const SizedBox.expand(),
            ),
          ),
          // 数量：左边让开图标压在框内的半个宽度，右边距 0.5 格。
          Positioned(
            left: CurrencyBar.iconSize / 2,
            right: CurrencyBar.edgeInset,
            top: 0,
            bottom: 0,
            child: Align(
              alignment: Alignment.centerRight,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: FgRollingNumber(
                  text: formatAmount(amount),
                  style: FgText.regular(
                    fontSize: FgType.small,
                    height: 1.0,
                    color: Palette.text,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
          // 图标：水平中心落在左边框上，垂直居中。
          Positioned(
            left: -CurrencyBar.iconSize / 2,
            top: (CurrencyBar.chipHeight - CurrencyBar.iconSize) / 2,
            width: CurrencyBar.iconSize,
            height: CurrencyBar.iconSize,
            child: CurrencyIcon(currency: currency, size: CurrencyBar.iconSize),
          ),
        ],
      ),
    );
  }
}

/// 货币图标：从 `%APPDATA%\FGSteam\ui` 读取（缓存 → 官网 → 根目录），
/// 文件缺失时用绘制占位，保证布局不受影响。
class CurrencyIcon extends StatefulWidget {
  const CurrencyIcon({super.key, required this.currency, required this.size});

  final Currency currency;
  final double size;

  @override
  State<CurrencyIcon> createState() => _CurrencyIconState();
}

class _CurrencyIconState extends State<CurrencyIcon> {
  String? _path;

  @override
  void initState() {
    super.initState();
    // 只做几次 existsSync，启动时一次性解析即可。
    _path = CurrencyAssets.resolve(widget.currency);
  }

  @override
  void didUpdateWidget(covariant CurrencyIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 同一位置的组件可能被复用并换成另一种货币（如邮箱切换邮件），
    // 必须跟着重新解析，否则会沿用上一封邮件的图标。
    if (oldWidget.currency != widget.currency) {
      _path = CurrencyAssets.resolve(widget.currency);
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    if (path == null) return _placeholder();
    return Image.file(
      File(path),
      width: widget.size,
      height: widget.size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => _placeholder(),
    );
  }

  Widget _placeholder() {
    final size = widget.size;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [
            widget.currency.tint,
            widget.currency.tint.withValues(alpha: 0.55),
          ],
        ),
        border: Border.all(color: const Color(0x66FFFFFF)),
      ),
      alignment: Alignment.center,
      child: Text(
        widget.currency.glyph,
        style: FgText.regular(
          fontSize: size * 0.42,
          height: 1.0,
          color: Color(0xCC1A1207),
        ),
      ),
    );
  }
}
