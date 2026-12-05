import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../i18n/i18n.dart';
import '../help/menu_animation.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';

/// fgsteam 下拉菜单中的「显示语言」子菜单。
///
/// 顶栏不再为语言单独建项：入口是 [LanguageSubmenuEntry]，嵌在 FGSteam
/// 下拉面板内；点开后由宿主菜单在右侧（空间不足时左侧）弹出 [LanguageSubmenu]。
/// 语言名用各自语言书写，不参与二次翻译。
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

const double _checkWidth = 16;

final List<String> _languageLabels = <String>[
  for (final loc in kI18nLocales) kI18nLocaleNames[loc] ?? loc,
];

/// 子菜单尺寸按译文实测，保证最长语言名（含勾选框）完整显示、不省略。
double get languageSubmenuWidth =>
    FgMenuSpec.widthFor(_languageLabels, trailingWidth: _checkWidth);
double get languageSubmenuHeight => FgMenuSpec.heightFor(_languageLabels.length);

/// 宿主下拉面板中的「显示语言」入口：文字 + 右侧箭头。
class LanguageSubmenuEntry extends StatefulWidget {
  const LanguageSubmenuEntry({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<LanguageSubmenuEntry> createState() => _LanguageSubmenuEntryState();
}

class _LanguageSubmenuEntryState extends State<LanguageSubmenuEntry> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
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
                widget.label,
                translate: false, // 已经是译文，避免二次翻译
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: Palette.text,
                  height: 1.0,
                ),
              ),
              const Spacer(),
              CustomPaint(
                size: const Size(10, 10),
                painter: _ChevronPainter(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChevronPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Palette.muted
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width * 0.25, size.height * 0.15),
      Offset(size.width * 0.75, size.height * 0.5),
      paint,
    );
    canvas.drawLine(
      Offset(size.width * 0.75, size.height * 0.5),
      Offset(size.width * 0.25, size.height * 0.85),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 二级语言面板：12 种语言本地名称 + 当前语言勾选框。
class LanguageSubmenu extends StatelessWidget {
  const LanguageSubmenu({super.key, required this.onClose});

  /// 选择语言后关闭整个下拉（宿主负责移除一级与二级 OverlayEntry）。
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: _menuGlass,
      shape: const LiquidRoundedSuperellipse(borderRadius: 12),
      child: SizedBox(
        width: languageSubmenuWidth,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: FgMenuSpec.verticalGap,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < kI18nLocales.length; i++)
                _LanguageItem(
                  code: kI18nLocales[i],
                  label: _languageLabels[i],
                  onTap: () {
                    I18n.setLocale(kI18nLocales[i]);
                    onClose();
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 语言项：本地名称 + 当前语言勾选框。文字不省略、不跑马灯。
class _LanguageItem extends StatefulWidget {
  const _LanguageItem({
    required this.code,
    required this.label,
    required this.onTap,
  });

  final String code;
  final String label;
  final VoidCallback onTap;

  @override
  State<_LanguageItem> createState() => _LanguageItemState();
}

class _LanguageItemState extends State<_LanguageItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: I18n.locale,
      builder: (context, current, _) {
        final selected = current == widget.code;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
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
                    widget.label,
                    translate: false, // 语言名用各自语言书写，不翻译
                    marquee: false,
                    style: FgText.regular(
                      fontSize: FgType.small,
                      color: selected ? Palette.accent : Palette.text,
                      height: 1.0,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    width: _checkWidth,
                    height: _checkWidth,
                    decoration: BoxDecoration(
                      color: selected ? Palette.accent : null,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: selected ? Palette.accent : Palette.muted,
                        width: 1.2,
                      ),
                    ),
                    child: selected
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
    );
  }
}
