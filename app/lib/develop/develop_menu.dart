import 'package:flutter/widgets.dart' hide Text;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../help/menu_animation.dart';
import '../i18n/i18n.dart';
import '../theme/fg_ui.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';

/// 开发者选项开关（全局）。打开时界面叠加 32px 网格，便于对齐。
final ValueNotifier<bool> showGridLines = ValueNotifier<bool>(false);

const LiquidGlassSettings _menuGlass = LiquidGlassSettings(
  glassColor: Color(0x33FFFFFF),
  thickness: 16,
  blur: 6,
  refractiveIndex: 1.18,
  lightIntensity: 0.5,
  saturation: 1.3,
  glowIntensity: 0.4,
  rimLight: 0.3,
  rimShade: 0.1,
);

/// 二级面板尺寸按当前译文实测，保证最长译文完整显示、不省略。
double get gridSubmenuWidth =>
    FgMenuSpec.widthFor([I18n.tr('显示网格线')], trailingWidth: 24);
double get gridSubmenuHeight => FgMenuSpec.heightFor(1);

/// FGSteam 下拉「开发者选项」的二级面板：目前只有网格线开关。
/// 顶栏不再为开发者菜单单独建项。
class GridToggleSubmenu extends StatelessWidget {
  const GridToggleSubmenu({super.key});

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: _menuGlass,
      shape: const LiquidRoundedSuperellipse(borderRadius: 12),
      child: SizedBox(
        width: gridSubmenuWidth,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: FgMenuSpec.verticalGap),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_GridToggleItem()],
          ),
        ),
      ),
    );
  }
}

class _GridToggleItem extends StatefulWidget {
  const _GridToggleItem();

  @override
  State<_GridToggleItem> createState() => _GridToggleItemState();
}

class _GridToggleItemState extends State<_GridToggleItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, _, __) => ValueListenableBuilder<bool>(
        valueListenable: showGridLines,
        builder: (context, value, _) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => showGridLines.value = !value,
            child: MouseRegion(
              onEnter: (_) => setState(() => _hover = true),
              onExit: (_) => setState(() => _hover = false),
              child: Container(
                height: FgMenuSpec.itemHeight,
                padding: const EdgeInsets.symmetric(
                  horizontal: FgMenuSpec.horizontalPad,
                ),
                alignment: Alignment.centerLeft,
                color: _hover ? Palette.chatWhiteGlass : null,
                child: Row(
                  children: [
                    Text(
                      I18n.tr('显示网格线'),
                      translate: false, // 已经是译文，避免二次翻译
                      marquee: false,
                      style: FgText.regular(
                        fontSize: FgType.small,
                        color: Palette.text,
                        height: 1.0,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      width: 16,
                      height: 16,
                      decoration: BoxDecoration(
                        color: value ? Palette.accent : null,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: value ? Palette.accent : Palette.muted,
                          width: 1.2,
                        ),
                      ),
                      child: value
                          ? Center(
                              child: Text(
                                '✓',
                                translate: false,
                                marquee: false,
                                style: FgText.regular(
                                  fontSize: 11,
                                  height: 1.0,
                                  color: const Color(0xFF0B0B0D),
                                ),
                              ),
                            )
                          : null,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 全屏 32px 网格叠加层（开发辅助），受 [showGridLines] 控制。
class GridOverlay extends StatelessWidget {
  const GridOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ValueListenableBuilder<bool>(
        valueListenable: showGridLines,
        builder: (context, on, _) {
          if (!on) {
            return const SizedBox.shrink();
          }
          return const CustomPaint(
            painter: _GridPainter(),
            child: SizedBox.expand(),
          );
        },
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  const _GridPainter();

  static const double _cell = 32;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x33FFFFFF)
      ..strokeWidth = 1.0;
    for (double x = _cell; x < size.width; x += _cell) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = _cell; y < size.height; y += _cell) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => false;
}
