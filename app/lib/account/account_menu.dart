import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../help/menu_animation.dart';
import '../i18n/i18n.dart';
import '../shell/language_menu.dart';
import '../shell/settings_menus.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';
import 'auth_store.dart';

/// FGSteam 下拉菜单文案：账户入口 + 显示语言 + 个性设置。
/// 「个性设置」二级面板承载运势通知、壁纸模式与音乐作用域。
/// 网格提示线开关已移入顶栏隐身开关左侧（仅 fgexpig007 可见）；
/// 更新日志在顶栏 Element 标签；修改密码在账户页卡片。
String _accountLabel(bool signedIn) =>
    I18n.tr(signedIn ? '切换 FGSteam 账户' : '链接 FGSteam 账户');
String get _languageLabel => I18n.tr('显示语言');
String get _settingsLabel => I18n.tr('个性设置');

/// 宽度按当前译文实测：账户项按文字自适应，二级入口另计右侧箭头 24px。
/// 取各项较大值，保证任何语言下都不省略、不换行。
double _menuWidthFor(bool signedIn) {
  final submenuLabels = <String>{
    _languageLabel,
    if (signedIn) _settingsLabel,
  };
  final labels = <String>[
    _accountLabel(signedIn),
    _languageLabel,
    if (signedIn) _settingsLabel,
  ];
  var width = 0.0;
  for (final label in labels) {
    final w = FgMenuSpec.widthFor([
      label,
    ], trailingWidth: submenuLabels.contains(label) ? 24 : 0);
    if (w > width) width = w;
  }
  return width;
}

/// 登录态 3 项（账户、显示语言、个性设置）；访客仅 2 项（链接账户、显示语言）。
double menuHeightFor(bool signedIn) => FgMenuSpec.heightFor(signedIn ? 3 : 2);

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

/// 顶栏 FGSteam 下拉菜单：账户入口 + 显示语言 / 个性设置子菜单。
/// 宽度由顶栏统一传入，与 Element / Message 标签格严格等宽。
class AccountMenu extends StatefulWidget {
  const AccountMenu({
    super.key,
    required this.width,
    required this.onOpenLogin,
  });

  final double width;
  final VoidCallback onOpenLogin;

  @override
  State<AccountMenu> createState() => _AccountMenuState();
}

class _AccountMenuState extends State<AccountMenu> {
  OverlayEntry? _entry;
  OverlayEntry? _subEntry;
  bool _hover = false;
  bool _menuOpen = false;

  @override
  void dispose() {
    _removeAll();
    super.dispose();
  }

  void _removeSub() {
    _subEntry?.remove();
    _subEntry = null;
  }

  void _removeAll() {
    _removeSub();
    _entry?.remove();
    _entry = null;
    if (_menuOpen && mounted) setState(() => _menuOpen = false);
  }

  void _show() {
    _removeAll();
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return;
    final origin = box.localToGlobal(Offset.zero);
    final screen = MediaQuery.of(context).size;
    final signedIn = AuthStore.signedIn;
    final menuWidth = _menuWidthFor(signedIn);
    final menuHeight = menuHeightFor(signedIn);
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
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (_) => _removeAll(),
            ),
          ),
          Positioned(
            left: left,
            top: top,
            child: MenuPopAnimation(
              direction: MenuPopDirection.topDown,
              child: _AccountDropdown(
                width: menuWidth,
                signedIn: signedIn,
                label: _accountLabel(signedIn),
                languageLabel: _languageLabel,
                settingsLabel: _settingsLabel,
                onOpenLogin: () {
                  _removeAll();
                  widget.onOpenLogin();
                },
                // 以一级面板左上角为锚点，与右键菜单的二级面板定位一致。
                onShowLanguage: () =>
                    _showLanguage(Offset(left, top), menuWidth),
                onShowSettings: () =>
                    _showSettings(Offset(left, top), menuWidth),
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

  /// 二级面板统一规则：在 fgsteam 面板右侧弹出，空间不足时翻到左侧；
  /// 垂直起点按一级项序号锚定到对应行的顶部，而非整个下拉的最顶端。
  /// [itemIndex] 从 0 起算：账户 0 / 显示语言 1 / 个性设置 2。
  void _showSubmenu({
    required Offset parentOrigin,
    required double parentWidth,
    required double width,
    required double height,
    required int itemIndex,
    required Widget child,
  }) {
    _removeSub();
    final screen = MediaQuery.of(context).size;
    final levelGap = FgGrid.cell * 0.2;
    final anchorX = parentOrigin.dx + parentWidth + levelGap;
    final direction = submenuDirection(
      anchorX: anchorX,
      menuWidth: width,
      screenWidth: screen.width,
    );
    var left = direction == MenuPopDirection.leftToRight
        ? anchorX
        : parentOrigin.dx - width - levelGap;
    var top = parentOrigin.dy +
        FgMenuSpec.verticalGap +
        FgMenuSpec.itemHeight * itemIndex;
    left = left.clamp(8.0, screen.width - width - 8.0);
    top = top.clamp(8.0, screen.height - height - 8.0);

    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: left,
        top: top,
        child: MenuPopAnimation(direction: direction, child: child),
      ),
    );
    _subEntry = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  void _showLanguage(Offset origin, double width) => _showSubmenu(
        parentOrigin: origin,
        parentWidth: width,
        width: languageSubmenuWidth,
        height: languageSubmenuHeight,
        itemIndex: 1,
        child: LanguageSubmenu(onClose: _removeAll),
      );

  void _showSettings(Offset origin, double width) => _showSubmenu(
        parentOrigin: origin,
        parentWidth: width,
        width: personalizationSubmenuWidth,
        height: settingsSubmenuHeight,
        itemIndex: 2,
        child: const PersonalizationSubmenu(),
      );

  @override
  Widget build(BuildContext context) {
    final highlight = _hover && !_menuOpen;
    return Semantics(
      label: 'FGSteam',
      button: true,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _show,
          child: Container(
            width: widget.width,
            height: 32,
            alignment: Alignment.center,
            color: highlight ? Palette.chatWhiteGlass : null,
            child: Text(
              'FGSteam',
              translate: false, // 品牌名，不翻译
              marquee: false,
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
    );
  }
}

class _AccountDropdown extends StatelessWidget {
  const _AccountDropdown({
    required this.width,
    required this.signedIn,
    required this.label,
    required this.languageLabel,
    required this.settingsLabel,
    required this.onOpenLogin,
    required this.onShowLanguage,
    required this.onShowSettings,
  });

  final double width;
  final bool signedIn;
  final String label;
  final String languageLabel;
  final String settingsLabel;
  final VoidCallback onOpenLogin;
  final VoidCallback onShowLanguage;
  final VoidCallback onShowSettings;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      useOwnLayer: true,
      quality: GlassQuality.standard,
      settings: _menuGlass,
      shape: const LiquidRoundedSuperellipse(borderRadius: 12),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: FgMenuSpec.verticalGap),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _MenuItem(label: label, onTap: onOpenLogin),
              LanguageSubmenuEntry(label: languageLabel, onTap: onShowLanguage),
              if (signedIn)
                LanguageSubmenuEntry(
                  label: settingsLabel,
                  onTap: onShowSettings,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 账户入口项：文字已是译文，直接显示，不省略、不跑马灯。
class _MenuItem extends StatefulWidget {
  const _MenuItem({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_MenuItem> createState() => _MenuItemState();
}

class _MenuItemState extends State<_MenuItem> {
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
            translate: false,
            marquee: false,
            style: FgText.regular(
              fontSize: FgType.small,
              height: 1.0,
              color: Palette.text,
            ),
          ),
        ),
      ),
    );
  }
}
