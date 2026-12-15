import 'dart:io';
import 'dart:ui' show ImageFilter;

import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';

import '../currency/currency.dart';
import '../currency/currency_store.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/rolling_number.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'glass_button.dart';

/// 顶栏右侧三枚货币胶囊：猪币、猪片、猪石。
///
/// 与左侧 3 枚快捷胶囊镜像：3.5 格 × 1 格，内侧（左）5px 小圆角、外侧全圆角，左图标右文本。
/// 网格规范（用户设定）：
/// - 图标占位框固定 1×1 格、从左边界往内贴满，实际图标居中渲染：
///   猪片 0.7 格，猪币/猪石 0.8 格；
/// - 小字号数量在图标右侧剩余空间内水平居中，垂直居中，带千分位；
/// - 胶囊内左右间距 0.2 格；内侧（左）5px 小圆角；
/// - 胶囊之间 0.5 格间距；整组距所在胶囊行右边界 0.5 格。
class CurrencyBar extends StatelessWidget {
  const CurrencyBar({super.key});

  /// 单枚胶囊：3.5 格宽 × 1 格高，与左侧快捷胶囊一致。
  static const double chipWidth = FgGrid.cell * 3.5;
  static const double chipHeight = FgGrid.cell;

  /// 全圆角胶囊半径：高 32 的一半。
  static const double radius = chipHeight / 2;

  /// 图标尺寸（视觉微调）：猪片 0.7 格，猪币/猪石 0.8 格。
  static const double coinIconSize = FgGrid.cell * 0.8;
  static const double zhupianIconSize = FgGrid.cell * 0.7;
  static const double stoneIconSize = FgGrid.cell * 0.8;

  /// 图标占位框：固定 1×1 格，从内侧边界往内贴满，实际图标按各自尺寸居中渲染。
  static const double iconSlot = FgGrid.cell;

  /// 胶囊内左右间距：0.2 格。
  static const double innerPad = FgGrid.cell * 0.2;

  /// 内侧小圆角：全局统一 5px。
  static const double innerRadius = FgRadius.small;

  /// 按货币取图标尺寸。
  static double iconSizeOf(Currency currency) => switch (currency) {
    Currency.zhupian => zhupianIconSize,
    Currency.coin => coinIconSize,
    Currency.stone => stoneIconSize,
    _ => coinIconSize,
  };

  /// 胶囊之间的间距：0.5 格。
  static const double chipGap = FgGrid.half;

  /// 距窗口右边界的边距：0.5 格。
  static const double edgeInset = FgGrid.half;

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
              if (i > 0) const SizedBox(width: CurrencyBar.chipGap),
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

/// 单枚货币胶囊：全圆角玻璃底板 + 左侧居中数量 + 贴右图标。
class _CurrencyChip extends StatelessWidget {
  const _CurrencyChip({required this.currency, required this.amount});

  final Currency currency;
  final int amount;

  @override
  Widget build(BuildContext context) {
    final iconSize = CurrencyBar.iconSizeOf(currency);
    return SizedBox(
      width: CurrencyBar.chipWidth,
      height: CurrencyBar.chipHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 胶囊底板：左侧直角、右侧圆角（与左侧按钮镜像）。
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(CurrencyBar.innerRadius),
                bottomLeft: Radius.circular(CurrencyBar.innerRadius),
                topRight: Radius.circular(CurrencyBar.radius),
                bottomRight: Radius.circular(CurrencyBar.radius),
              ),
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: kChipGlassSettings.blur,
                  sigmaY: kChipGlassSettings.blur,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    // 右侧货币胶囊镜像：右全圆角 → 左小圆角，最后 1 格虚化。
                    gradient: fgCapsuleFadeGradient(
                      color: kChipGlassSettings.glassColor,
                      fadeAtEnd: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 图标：1×1 格占位框从左边界往内贴满，实际图标按各自尺寸居中。
          Positioned(
            left: 0,
            top: (CurrencyBar.chipHeight - CurrencyBar.iconSlot) / 2,
            width: CurrencyBar.iconSlot,
            height: CurrencyBar.iconSlot,
            child: Center(
              child: CurrencyIcon(currency: currency, size: iconSize),
            ),
          ),
          // 数量：图标占位框右侧剩余空间内水平居中，垂直居中，小字号。
          Positioned(
            left: CurrencyBar.innerPad + CurrencyBar.iconSlot,
            right: CurrencyBar.innerPad,
            top: 0,
            bottom: 0,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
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
