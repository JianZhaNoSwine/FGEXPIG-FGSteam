import 'dart:io';

import '../theme/fg_ui.dart';

import 'package:window_manager/legacy.dart';

import '../account/account_menu.dart';
import '../account/message_store.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';

const double kTopBarHeight = 56;

/// FGSteam / Element / Message 三个顶栏标签格共用的固定宽度。
/// 三者都固定英文、不参与翻译；更新日志入口独立为 Element 标签。
const double kTopLabelWidth = 76;

/// 顶部标题栏：遮罩 + 可拖动区域 + 扁平标题栏按钮（返回 / FGSteam /
/// Element / Message）+ 原生窗口按钮。账户、显示语言、每日运势、音乐媒体
/// 与开发者选项收进 FGSteam 下拉；更新日志改由顶栏 Element 标签进入。
/// 导航空胶囊与搜索按钮是浮动层，不在此处。
class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.largeWindow,
    required this.onToggleWindowSize,
    required this.canBack,
    required this.onBack,
    required this.onOpenChangelog,
    required this.onOpenMessage,
    required this.onOpenLogin,
  });

  final bool largeWindow;
  final VoidCallback onToggleWindowSize;
  final bool canBack;
  final VoidCallback onBack;
  final VoidCallback onOpenChangelog;
  final VoidCallback onOpenMessage;
  final VoidCallback onOpenLogin;

  static const double _captionHeight = 32;

  @override
  Widget build(BuildContext context) {
    final isWindows = Platform.isWindows;
    return SizedBox(
      height: kTopBarHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 遮罩层：黑到透明渐变，位于所有控件下一层。
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Palette.bg, Palette.bg.withValues(alpha: 0.0)],
                ),
              ),
            ),
          ),
          // 顶栏内未被液态玻璃组件遮住的任意区域都可拖动窗口。
          Positioned.fill(child: _DragArea(onDoubleTap: onToggleWindowSize)),
          // 左上：返回 / FGSteam / Element / Message，与窗口按钮同款扁平样式。
          Positioned(
            left: 0,
            top: 0,
            height: _captionHeight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _CaptionAction(
                  width: 46,
                  semanticLabel: '返回',
                  glyph: 0xE72B,
                  muted: !canBack,
                  onPressed: canBack ? onBack : null,
                ),
                // FGSteam：下拉菜单，含账户、显示语言、每日运势、音乐媒体；
                // 开发者选项仅 fgexpig007 可见（二级网格线开关）。
                AccountMenu(
                  width: kTopLabelWidth,
                  onOpenLogin: onOpenLogin,
                ),
                // 更新日志：顶栏独立标签，固定英文不翻译。
                _ElementAction(onTap: onOpenChangelog),
                // 个人邮箱入口：顶栏文字固定英文，不参与多语言翻译。
                _MessageAction(onTap: onOpenMessage),
              ],
            ),
          ),
          if (isWindows)
            Positioned(
              top: 0,
              right: 0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  WindowCaptionButton.minimize(
                    brightness: Brightness.dark,
                    onPressed: () => windowManager.minimize(),
                  ),
                  // 大窗口显示“窗口化”图标并回到小窗口；小窗口显示方形
                  // 图标并进入大窗口。不是系统最大化。
                  if (largeWindow)
                    WindowCaptionButton.unmaximize(
                      brightness: Brightness.dark,
                      onPressed: onToggleWindowSize,
                    )
                  else
                    WindowCaptionButton.maximize(
                      brightness: Brightness.dark,
                      onPressed: onToggleWindowSize,
                    ),
                  WindowCaptionButton.close(
                    brightness: Brightness.dark,
                    onPressed: () => windowManager.close(),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 顶栏文字按钮「Element」：点击进入更新日志页，固定英文、不参与翻译；
/// 与 FGSteam / Message 共用 [kTopLabelWidth]，三格严格等宽。
class _ElementAction extends StatefulWidget {
  const _ElementAction({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_ElementAction> createState() => _ElementActionState();
}

class _ElementActionState extends State<_ElementAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          width: kTopLabelWidth,
          height: 32,
          alignment: Alignment.center,
          color: _hover ? Palette.chatWhiteGlass : Colors.transparent,
          child: Text(
            'Element',
            translate: false,
            style: FgText.regular(
              fontSize: FgType.small,
              color: _hover ? Palette.accent : const Color(0xE6FFFFFF),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏文字按钮「Message」：不参与翻译，样式与相邻扁平按钮一致。
class _MessageAction extends StatefulWidget {
  const _MessageAction({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_MessageAction> createState() => _MessageActionState();
}

class _MessageActionState extends State<_MessageAction> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<MailItem>>(
      valueListenable: MessageStore.items,
      builder: (context, items, _) {
        // 未读时整格叠加半透明粉色，视觉效果等同常亮的粉色 hover。
        final attention = items.any((item) => !item.isRead);
        // 粉色底上保持白字，避免 hover 的粉色文字与高亮底同色。
        final color = attention || !_hover
            ? const Color(0xE6FFFFFF)
            : Palette.accent;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: Container(
              width: kTopLabelWidth,
              height: 32,
              alignment: Alignment.center,
              color: attention
                  ? Palette.chatPinkGlass
                  : (_hover ? Palette.chatWhiteGlass : Colors.transparent),
              child: Text(
                'Message',
                translate: false,
                style: FgText.regular(
                  fontSize: FgType.small,
                  color: color,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 与右上角窗口按钮一致的扁平标题栏按钮：悬停浅色底、带 Win11 图标。
class _CaptionAction extends StatefulWidget {
  const _CaptionAction({
    required this.width,
    required this.semanticLabel,
    this.glyph,
    this.muted = false,
    this.onPressed,
  });

  final double width;
  final String semanticLabel;
  final int? glyph;
  final bool muted;
  final VoidCallback? onPressed;

  @override
  State<_CaptionAction> createState() => _CaptionActionState();
}

class _CaptionActionState extends State<_CaptionAction> {
  static const double _height = 32;

  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.muted
        ? const Color(0x66FFFFFF)
        : (_hover ? Palette.accent : const Color(0xE6FFFFFF));
    return MouseRegion(
      cursor: widget.onPressed == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Semantics(
        label: widget.semanticLabel,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Container(
            width: widget.width,
            height: _height,
            alignment: Alignment.center,
            color: (!widget.muted && _hover)
                ? Palette.chatWhiteGlass
                : Colors.transparent,
            child: widget.glyph != null
                ? _FluentIcon(widget.glyph!, color: color)
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// Win11 风格图标（Segoe Fluent Icons 字形）。
class _FluentIcon extends StatelessWidget {
  const _FluentIcon(this.code, {this.color = const Color(0xE6FFFFFF)});

  final int code;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Text(
      String.fromCharCode(code),
      style: TextStyle(
        fontFamily: 'Segoe Fluent Icons',
        fontFamilyFallback: const ['Segoe MDL2 Assets'],
        fontSize: 15,
        height: 1.0,
        color: color,
        decoration: TextDecoration.none,
      ),
    );
  }
}

class _DragArea extends StatelessWidget {
  const _DragArea({required this.onDoubleTap});

  final VoidCallback onDoubleTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: onDoubleTap,
    );
  }
}
