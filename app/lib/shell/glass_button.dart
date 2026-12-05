import 'dart:ui' show ImageFilter;

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/fg_ui.dart';
import '../theme/motion.dart';
import '../theme/palette.dart';

/// 顶栏胶囊与圆钮共用的液态玻璃参数。
const LiquidGlassSettings kCapsuleGlassSettings = LiquidGlassSettings(
  glassColor: Color(0x33FFFFFF),
  thickness: 16,
  blur: 5,
  refractiveIndex: 1.18,
  lightIntensity: 0.5,
  saturation: 1.3,
  glowIntensity: 0.5,
  rimLight: 0.35,
  rimShade: 0.1,
);

/// 与胶囊选中指示器一致的玻璃参数（供胶囊指示器复用）。
/// 选中胶囊：边缘要有折射/高光，但不能强到把胶囊看成"挖空的坑"。
/// thickness 超过胶囊高度的一半时，镜片会整体向内翻，读成凹陷，
/// 所以厚度控制在 22 左右，靠 rimLight + 轻微色散给出边缘质感。
const LiquidGlassSettings kCapsuleIndicatorSettings = LiquidGlassSettings(
  thickness: 22,
  blur: 2.5,
  lightIntensity: 0.9,
  specularSharpness: GlassSpecularSharpness.soft,
  refractiveIndex: 1.38,
  chromaticAberration: 0.02,
  saturation: 1.5,
  glowIntensity: 0.9,
  rimLight: 0.5,
  rimShade: 0.12,
);

/// 标准玻璃面：与库存页底栏卡片（ActivityDock）**完全一致**的参数。
/// 全局规则：凡是液态玻璃，模糊必须与底栏卡片对齐，不各写各的。
/// 小圆角矩形、账号项、按钮、输入框统一用这一套。
const LiquidGlassSettings kSurfaceGlassSettings = LiquidGlassSettings(
  glassColor: Color(0x33FFFFFF),
  thickness: 10,
  blur: 2.5,
  refractiveIndex: 1.12,
  lightIntensity: 0.4,
  saturation: 1.2,
  glowIntensity: 0.2,
  rimLight: 0.25,
  rimShade: 0.08,
);

/// 货币胶囊等小片沿用标准玻璃面。
const LiquidGlassSettings kChipGlassSettings = kSurfaceGlassSettings;

/// 聊天卡片同款粉色玻璃（发送方气泡色 + 标准玻璃参数）：
/// 顶栏选中胶囊、经验条进度、分页指示器等统一使用。
const LiquidGlassSettings kPinkGlassSettings = LiquidGlassSettings(
  glassColor: Palette.chatPinkGlass,
  thickness: 10,
  blur: 2.5,
  refractiveIndex: 1.12,
  lightIntensity: 0.4,
  saturation: 1.2,
  glowIntensity: 0.2,
  rimLight: 0.25,
  rimShade: 0.08,
);

/// 聊天卡片同款淡白玻璃（接收方气泡色 + 标准玻璃参数）：
/// 登录用户项、取消按钮、输入框等统一使用。
const LiquidGlassSettings kWhiteGlassSettings = LiquidGlassSettings(
  glassColor: Palette.chatWhiteGlass,
  thickness: 10,
  blur: 2.5,
  refractiveIndex: 1.12,
  lightIntensity: 0.4,
  saturation: 1.2,
  glowIntensity: 0.2,
  rimLight: 0.25,
  rimShade: 0.08,
);

/// 半胶囊玻璃：一侧半圆角（胶囊端）、另一侧直角。
///
/// 包内 LiquidShape 是 sealed 且只有「上下独立圆角」，无法表达左右独立圆角，
/// 因此用 BackdropFilter 自绘玻璃：模糊 + 玻璃色 + 白色高光描边，模糊参数沿用
/// kChipGlassSettings，保证与全局玻璃一致。roundLeft=true 表示左侧圆角、右侧直角。
class FgHalfCapsuleGlass extends StatelessWidget {
  const FgHalfCapsuleGlass({
    super.key,
    required this.roundLeft,
    this.radius = 12,
    required this.child,
  });

  /// true=左圆右直；false=左直右圆。
  final bool roundLeft;

  /// 胶囊端圆角半径。
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final r = Radius.circular(radius);
    return ClipRRect(
      borderRadius: BorderRadius.horizontal(
        left: roundLeft ? r : Radius.zero,
        right: roundLeft ? Radius.zero : r,
      ),
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: kChipGlassSettings.blur,
          sigmaY: kChipGlassSettings.blur,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(color: kChipGlassSettings.glassColor),
          child: child,
        ),
      ),
    );
  }
}

/// 液态玻璃按钮的小幅度按压/拖动形变参数。
const AnchorStretchSettings kSmallStretch = AnchorStretchSettings(
  intensity: 0.15,
  squashFactor: 0.15,
  translationDamping: 0.05,
  bounciness: 0.08,
);

/// 搜索圆钮的玻璃参数：采用与胶囊指示器相同的厚度/光照/饱和度，
/// 白色固定 20%，只通过 blur 微调，保持单一玻璃表面（不产生第二圈）。
const LiquidGlassSettings kSearchGlassSettings = LiquidGlassSettings(
  glassColor: Color(0x33FFFFFF),
  thickness: 26,
  blur: 2.5,
  lightIntensity: 0.75,
  specularSharpness: GlassSpecularSharpness.soft,
  refractiveIndex: 1.35,
  chromaticAberration: 0.02,
  saturation: 1.6,
  glowIntensity: 0.9,
  rimLight: 0.3,
  rimShade: 0.12,
);

/// 顶栏圆钮：单一的液态玻璃按钮（GlassIconButton），无任何额外元素。
class GlassRoundButton extends StatefulWidget {
  const GlassRoundButton({
    super.key,
    required this.size,
    required this.iconBuilder,
    required this.onPressed,
    this.active = false,
    this.badge = false,
    this.semanticLabel,
  });

  final double size;

  /// highlight = 悬停或所在页面激活。
  final Widget Function(BuildContext context, bool highlight) iconBuilder;
  final VoidCallback? onPressed;
  final bool active;
  final bool badge;
  final String? semanticLabel;

  @override
  State<GlassRoundButton> createState() => _GlassRoundButtonState();
}

class _GlassRoundButtonState extends State<GlassRoundButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GlassIconButton(
        size: widget.size,
        quality: GlassQuality.standard,
        settings: kSearchGlassSettings,
        useOwnLayer: true,
        interactionScale: 0.97,
        anchorStretch: true,
        anchorStretchSettings: kSmallStretch,
        persistPressOnDrag: true,
        semanticLabel: widget.semanticLabel,
        icon: widget.iconBuilder(context, _hover || widget.active),
        onPressed: widget.onPressed,
      ),
    );
  }
}

/// 全部粉色圆角胶囊按钮共用的点击反馈：hover 提亮、按下轻微缩放、手型光标。
/// 只负责交互，外观由 [builder] 提供（把 hovered / pressed 传进去自行着色）。
class FgPinkCapsuleFeedback extends StatefulWidget {
  const FgPinkCapsuleFeedback({
    super.key,
    required this.enabled,
    required this.onPressed,
    required this.builder,
  });

  final bool enabled;
  final VoidCallback? onPressed;
  final Widget Function(bool hovered, bool pressed) builder;

  @override
  State<FgPinkCapsuleFeedback> createState() => _FgPinkCapsuleFeedbackState();
}

class _FgPinkCapsuleFeedbackState extends State<FgPinkCapsuleFeedback> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: widget.enabled ? (_) => setState(() => _hovered = true) : null,
      onExit: (_) {
        if (!mounted) return;
        setState(() {
          _hovered = false;
          _pressed = false;
        });
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onPressed : null,
        onTapDown: widget.enabled
            ? (_) => setState(() => _pressed = true)
            : null,
        onTapUp: (_) {
          if (!mounted) return;
          setState(() => _pressed = false);
        },
        onTapCancel: () {
          if (!mounted) return;
          setState(() => _pressed = false);
        },
        child: AnimatedScale(
          scale: _pressed ? 0.97 : 1.0,
          duration: FgMotion.of(120),
          curve: Curves.easeOut,
          child: widget.builder(_hovered, _pressed),
        ),
      ),
    );
  }
}

/// 实心粉底圆角胶囊的统一 hover 提亮色。
const Color kPinkCapsuleHover = Color(0xFFFF9CCB);
