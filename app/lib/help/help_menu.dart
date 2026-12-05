import 'package:flutter/widgets.dart' hide Text;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/fg_ui.dart';

import '../theme/palette.dart';
import '../theme/typography.dart';
import 'menu_animation.dart';

const List<String> _fontFallback = ['NotoEmoji', 'Segoe UI Emoji'];

/// 两项菜单文本，供宽度自适应测量与面板渲染共用。
/// 更新日志已移入 fgsteam 下拉，此处只保留检查更新与版本信息。
const List<String> _labels = ['检查 FGSteam 更新', '版本信息'];
double get _menuWidth => FgMenuSpec.widthFor(_labels);
double get _menuHeight => FgMenuSpec.heightFor(_labels.length);

/// 下拉菜单的液态玻璃参数：圆角矩形面板。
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

/// 顶栏 Update 下拉菜单：点击展开两项，分别是检查更新 / 版本信息。
class HelpMenu extends StatefulWidget {
  const HelpMenu({
    super.key,
    required this.onCheckUpdate,
    required this.onOpenVersionInfo,
  });

  final VoidCallback onCheckUpdate;
  final VoidCallback onOpenVersionInfo;

  @override
  State<HelpMenu> createState() => _HelpMenuState();
}

class _HelpMenuState extends State<HelpMenu> {
  OverlayEntry? _entry;
  bool _hover = false;
  bool _menuOpen = false;

  @override
  void dispose() {
    _remove();
    super.dispose();
  }

  void _remove() {
    _entry?.remove();
    _entry = null;
    if (_menuOpen && mounted) setState(() => _menuOpen = false);
  }

  void _show() {
    _remove();
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    final origin = box.localToGlobal(Offset.zero);
    final screen = MediaQuery.of(context).size;
    final menuWidth = _menuWidth;
    final menuHeight = _menuHeight;
    // 菜单与按钮左对齐。
    var left = origin.dx;
    if (left + menuWidth > screen.width - 8) {
      left = screen.width - menuWidth - 8;
    }
    if (left < 8) left = 8;
    // 菜单上边缘紧贴标题栏项下边缘：正好距 app 顶部 1 格（32px），无额外间距。
    var top = origin.dy + box.size.height;
    if (top + menuHeight > screen.height - 8) {
      top = origin.dy - menuHeight;
    }

    final entry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          // 点击菜单外关闭。
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _remove(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            child: MenuPopAnimation(
              direction: MenuPopDirection.topDown,
              child: _HelpDropdown(
                onCheckUpdate: () {
                  _remove();
                  widget.onCheckUpdate();
                },
                onOpenVersionInfo: () {
                  _remove();
                  widget.onOpenVersionInfo();
                },
              ),
            ),
          ),
        ],
      ),
    );
    _entry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
    setState(() => _menuOpen = true);
  }

  @override
  Widget build(BuildContext context) {
    // 选中矩形：鼠标悬停时显示；下拉菜单打开后隐藏（避免与玻璃菜单双重高亮）。
    final highlight = _hover && !_menuOpen;
    return Semantics(
      label: '更新',
      button: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _show,
          child: Container(
            width: 70,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: highlight ? Palette.chatWhiteGlass : null,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '更新',
                textAlign: TextAlign.center,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: highlight ? Palette.accent : const Color(0xE6FFFFFF),
                  height: 1.0,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HelpDropdown extends StatelessWidget {
  const _HelpDropdown({
    required this.onCheckUpdate,
    required this.onOpenVersionInfo,
  });

  final VoidCallback onCheckUpdate;
  final VoidCallback onOpenVersionInfo;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: _menuGlass,
      shape: const LiquidRoundedSuperellipse(borderRadius: 12),
      child: SizedBox(
        width: _menuWidth,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: FgMenuSpec.verticalGap),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _HelpMenuItem(label: '检查 FGSteam 更新', onTap: onCheckUpdate),
              _HelpMenuItem(label: '版本信息', onTap: onOpenVersionInfo),
            ],
          ),
        ),
      ),
    );
  }
}

class _HelpMenuItem extends StatefulWidget {
  const _HelpMenuItem({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_HelpMenuItem> createState() => _HelpMenuItemState();
}

class _HelpMenuItemState extends State<_HelpMenuItem> {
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
          child: Text(
            widget.label,
            style: FgText.regular(fontSize: FgType.small, color: Palette.text),
          ),
        ),
      ),
    );
  }
}
