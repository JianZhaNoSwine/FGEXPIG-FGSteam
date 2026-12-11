import 'dart:io';

import '../theme/fg_ui.dart';

import 'package:flutter/services.dart';
import 'package:window_manager/legacy.dart';

import '../account/account_menu.dart';
import '../account/auth_store.dart';
import '../account/message_store.dart';
import '../develop/develop_menu.dart';
import '../local_settings.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';

const double kTopBarHeight = 56;

/// 顶栏里真正属于「标签栏」的高度：返回 / FGSteam / Element / Message
/// 与窗口按钮所在的那一行。最大化时只有这一行贴顶，下面不再保留空白。
const double kTopBarCaptionHeight = 32;

/// 顶栏关闭按钮：Windows 下走原生 quit（内部 PostMessage WM_CLOSE），
/// 确保窗口销毁前能同步上报 offline；其他平台回退到 windowManager.close()。
void _closeAppWindow() {
  if (Platform.isWindows) {
    const MethodChannel('fgsteam/audio').invokeMethod<void>('quit');
  } else {
    windowManager.close();
  }
}


/// FGSteam / Element / Message 三个顶栏标签格共用的固定宽度。
/// 三者都固定英文、不参与翻译；更新日志入口独立为 Element 标签。
const double kTopLabelWidth = 76;

/// 顶部标题栏：可拖动区域 + 扁平标题栏按钮（返回 / FGSteam /
/// Element / Message）+ 原生窗口按钮。顶部黑色渐变遮罩由外层画布铺在所有
/// 控件下方，不在本组件内。账户、显示语言、每日运势、音乐媒体与开发者
/// 选项收进 FGSteam 下拉；更新日志改由顶栏 Element 标签进入。
/// 导航空胶囊与搜索按钮是浮动层，不在此处。
class TopBar extends StatelessWidget {
  const TopBar({
    super.key,
    required this.maximized,
    required this.onToggleMaximize,
    required this.canBack,
    required this.onBack,
    required this.onOpenChangelog,
    required this.onOpenMessage,
    required this.onOpenLogin,
    required this.onToggleStealth,
  });

  final bool maximized;
  final VoidCallback onToggleMaximize;
  final bool canBack;
  final VoidCallback onBack;
  final VoidCallback onOpenChangelog;
  final VoidCallback onOpenMessage;
  final VoidCallback onOpenLogin;
  final VoidCallback onToggleStealth;

  static const double _captionHeight = kTopBarCaptionHeight;

  @override
  Widget build(BuildContext context) {
    final isWindows = Platform.isWindows;
    return SizedBox(
      // 最大化时顶栏只保留标签栏这一行；普通窗口维持 56px（标签行 + 下方
      // 空白），让画布内的胶囊带仍按原基准坐标排布。
      height: maximized ? kTopBarCaptionHeight : kTopBarHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 只有最上方标签栏行（返回/FGSteam/Element/Message 与窗口按钮
          // 所在的 32px）可拖动窗口；下方空白与圆角胶囊区域不参与拖动。
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            height: _captionHeight,
            child: _DragArea(onDoubleTap: onToggleMaximize),
          ),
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
                  // 网格提示线按钮：仅 fgexpig007 可见，位于隐身开关左侧。
                  if (AuthStore.isDeveloper) const _GridToggleButton(),
                  // 隐身开关位于最小化左侧：隐身态眼睛带斜线，默认态无斜线。
                  _StealthButton(onPressed: onToggleStealth),
                  WindowCaptionButton.minimize(
                    brightness: Brightness.dark,
                    onPressed: () => windowManager.minimize(),
                  ),
                  // 原生系统最大化：最大化时恢复按钮出现，其余时间显示
                  // 最大化按钮。窗口拖动改大小始终锁定基准宽高比。
                  if (maximized)
                    WindowCaptionButton.unmaximize(
                      brightness: Brightness.dark,
                      onPressed: onToggleMaximize,
                    )
                  else
                    WindowCaptionButton.maximize(
                      brightness: Brightness.dark,
                      onPressed: onToggleMaximize,
                    ),
                  WindowCaptionButton.close(
                    brightness: Brightness.dark,
                    onPressed: _closeAppWindow,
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

/// 顶栏网格提示线开关（仅 fgexpig007 可见）：井字网格图标，开启时高亮。
/// 位置在隐身开关左侧，沿用原生标题栏按钮的悬停反馈。
/// 直接切换全局 showGridLines，取代原 FGSteam 下拉的开发者选项。
class _GridToggleButton extends StatefulWidget {
  const _GridToggleButton();

  @override
  State<_GridToggleButton> createState() => _GridToggleButtonState();
}

class _GridToggleButtonState extends State<_GridToggleButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: showGridLines,
      builder: (context, gridOn, _) {
        final color = gridOn
            ? Palette.accent
            : (_hover ? Colors.white : const Color(0xE6FFFFFF));
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Semantics(
            label: gridOn ? '关闭网格提示线' : '开启网格提示线',
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => showGridLines.value = !gridOn,
              child: Container(
                // 与全局返回按钮、隐身开关严格等宽。
                width: 46,
                height: kTopBarCaptionHeight,
                alignment: Alignment.center,
                color: _hover ? Palette.chatWhiteGlass : Colors.transparent,
                child: CustomPaint(
                  size: const Size(16, 16),
                  painter: _GridGlyphPainter(color: color),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// ＃ 图标：2 条竖线 + 2 条横线，无外框，细线风格与眼睛一致。
class _GridGlyphPainter extends CustomPainter {
  const _GridGlyphPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    const inset = 1.5;
    final rect = Rect.fromLTWH(
      inset,
      inset,
      size.width - inset * 2,
      size.height - inset * 2,
    );
    for (var i = 1; i < 3; i++) {
      final x = rect.left + rect.width * i / 3;
      canvas.drawLine(Offset(x, rect.top), Offset(x, rect.bottom), p);
      final y = rect.top + rect.height * i / 3;
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), p);
    }
  }

  @override
  bool shouldRepaint(_GridGlyphPainter oldDelegate) => oldDelegate.color != color;
}

/// 顶栏隐身开关：隐身态眼睛带斜线，默认态无斜线。
/// 位置在最小化左侧，沿用原生标题栏按钮的悬停反馈。
class _StealthButton extends StatefulWidget {
  const _StealthButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  State<_StealthButton> createState() => _StealthButtonState();
}

class _StealthButtonState extends State<_StealthButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: LocalSettings.stealth,
      builder: (context, stealth, _) {
        final color = _hover ? Palette.accent : const Color(0xE6FFFFFF);
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: Semantics(
            label: stealth ? '退出隐身' : '开启隐身',
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: Container(
                // 与左上角全局返回按钮（_CaptionAction width: 46）严格等宽，
                // hover 背景块大小一致。
                width: 46,
                height: kTopBarCaptionHeight,
                alignment: Alignment.center,
                color: _hover ? Palette.chatWhiteGlass : Colors.transparent,
                child: CustomPaint(
                  size: const Size(16, 16),
                  painter: _EyePainter(color: color, slash: stealth),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 线性眼睛图标：杏仁轮廓 + 瞳孔；隐身态叠一条带挖空的斜线。
class _EyePainter extends CustomPainter {
  const _EyePainter({required this.color, required this.slash});

  final Color color;
  final bool slash;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final cx = size.width / 2;
    final cy = size.height / 2;
    final halfWidth = size.width * 0.44;
    final rise = size.height * 0.29;

    // 杏仁形上下两条弧线，左右端点汇合。
    final eye = Path()
      ..moveTo(cx - halfWidth, cy)
      ..quadraticBezierTo(cx, cy - rise * 2, cx + halfWidth, cy)
      ..quadraticBezierTo(cx, cy + rise * 2, cx - halfWidth, cy)
      ..close();

    final start = Offset(size.width * 0.1, size.height * 0.92);
    final end = Offset(size.width * 0.9, size.height * 0.08);

    if (!slash) {
      canvas.drawPath(eye, paint);
      canvas.drawCircle(Offset(cx, cy), size.width * 0.15, paint);
      return;
    }

    // 斜线穿过时擦除周围的眼睛线条，再叠回斜线本身——图标常用的
    // 「挖空」画法，避免线条在交点处糊成一团。
    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawPath(eye, paint);
    canvas.drawCircle(Offset(cx, cy), size.width * 0.15, paint);
    canvas.drawLine(
      start,
      end,
      Paint()
        ..color = color
        ..strokeWidth = 4.6
        ..strokeCap = StrokeCap.butt
        ..blendMode = BlendMode.clear,
    );
    canvas.restore();
    canvas.drawLine(start, end, paint);
  }

  @override
  bool shouldRepaint(covariant _EyePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.slash != slash;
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
