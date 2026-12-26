import 'dart:io';
import 'dart:ui' show ImageFilter;

import '../account/auth_store.dart';
import '../account/message_store.dart';
import '../activities/event_store.dart';
import '../currency/currency.dart';
import '../theme/fade_edge.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/spacing.dart';
import '../theme/typography.dart';
import 'breath_pulse.dart';
import 'glass_button.dart';

/// 顶栏圆角胶囊左侧的 3 枚快捷胶囊：邮箱 / 活动 / 宠物。
///
/// 与右侧货币胶囊镜像对称：3.5 格宽 × 1 格高，外侧全圆角、内侧 5px 小圆角；
/// 图标占位固定 1×1 格、从右边界往内贴满且垂直居中，实际图标按各自尺寸居中渲染
/// （邮箱 0.8 / 活动 0.84 / 宠物 0.75 格）；小字号文本在剩余空间内水平居中。
/// 宠物暂未开放，文本 `···` 且禁用点击。
class QuickNavCapsules extends StatelessWidget {
  const QuickNavCapsules({
    super.key,
    required this.onOpenMail,
    required this.onOpenActivity,
    required this.onOpenPet,
    this.onlyActivity = false,
  });

  final VoidCallback onOpenMail;
  final VoidCallback onOpenActivity;
  final VoidCallback onOpenPet;

  /// Android 单列：邮箱已归入好友导航，顶栏只保留活动快捷胶囊（社区页入口）。
  final bool onlyActivity;

  /// 单枚：3.5 格 × 1 格，与右侧货币胶囊一致。
  static const double capsuleWidth = FgGrid.cell * 3.5; // 112
  static const double capsuleHeight = FgGrid.cell; // 32
  static const double capsuleRadius = capsuleHeight / 2; // 16

  /// 各按钮图标尺寸：邮箱 0.8 格、活动 0.84 格、宠物 0.75 格。
  static const double mailIconSize = FgGrid.cell * 0.8;
  static const double activityIconSize = FgGrid.cell * 0.84;
  static const double petIconSize = FgGrid.cell * 0.75;

  /// 图标占位框：固定 1×1 格，从内侧边界往内贴满，实际图标按各自尺寸居中渲染。
  static const double iconSlot = FgGrid.cell;

  /// 胶囊内左右间距：0.2 格。
  static const double innerPad = FgGrid.cell * 0.2;

  /// 内侧小圆角：全局统一 5px。
  static const double innerRadius = FgRadius.small;

  /// 相邻两枚之间的间距：0.5 格。
  static const double gap = FgGrid.half; // 16

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!onlyActivity) ...[
          // 邮箱：有未读时呼吸闪烁（替代原先常驻 hover）。
          ValueListenableBuilder<List<MailItem>>(
            valueListenable: MessageStore.items,
            builder: (context, items, _) => _Capsule(
              label: '邮箱',
              iconStem: 'm1',
              iconSize: QuickNavCapsules.mailIconSize,
              fallbackIcon: Icons.mail_outline,
              attention: items.any((item) => !item.isRead),
              onTap: onOpenMail,
            ),
          ),
          const SizedBox(width: gap),
        ],
        // 活动：当前时间窗内的活动未读时同样呼吸闪烁。
        ValueListenableBuilder<List<EventItem>>(
          valueListenable: EventStore.items,
          builder: (context, events, _) => ValueListenableBuilder<AuthState>(
            valueListenable: AuthStore.state,
            builder: (context, _, _) => ValueListenableBuilder<int>(
              valueListenable: EventStore.clock,
              builder: (context, _, _) {
                final uid = AuthStore.currentUserId;
                final attention =
                    uid != null &&
                    uid.isNotEmpty &&
                    events.any(
                      (event) =>
                          event.isActiveAt(DateTime.now()) &&
                          !event.isReadBy(uid),
                    );
                return _Capsule(
                  label: '活动',
                  iconStem: 'm2',
                  iconSize: QuickNavCapsules.activityIconSize,
                  fallbackIcon: Icons.celebration_outlined,
                  attention: attention,
                  onTap: onOpenActivity,
                );
              },
            ),
          ),
        ),
        if (!onlyActivity) ...[
          const SizedBox(width: gap),
          _Capsule(
            label: '···',
            iconStem: 'm3',
            iconSize: QuickNavCapsules.petIconSize,
            fallbackIcon: Icons.pets_outlined,
            onTap: onOpenPet,
            enabled: false,
          ),
        ],
      ],
    );
  }
}

class _Capsule extends StatefulWidget {
  const _Capsule({
    required this.label,
    required this.iconStem,
    required this.iconSize,
    required this.fallbackIcon,
    required this.onTap,
    this.attention = false,
    this.enabled = true,
  });

  final String label;
  final String iconStem;
  final double iconSize;
  final IconData fallbackIcon;
  final VoidCallback onTap;
  final bool attention;
  final bool enabled;

  @override
  State<_Capsule> createState() => _CapsuleState();
}

class _CapsuleState extends State<_Capsule> {
  bool _hover = false;
  bool _pulseSubscribed = false;

  @override
  void initState() {
    super.initState();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant _Capsule oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPulse();
  }

  /// 只有真正需要呼吸的胶囊才订阅全局时钟。
  /// 原先三枚胶囊挂载即订阅，导致共享 ticker 即使在空闲状态也以 60fps
  /// 通知，三枚带 BackdropFilter 的胶囊每帧全部重建。
  void _syncPulse() {
    final need = widget.attention && widget.enabled;
    if (need == _pulseSubscribed) return;
    if (need) {
      BreathPulse.attach();
    } else {
      BreathPulse.detach();
    }
    _pulseSubscribed = need;
  }

  @override
  void dispose() {
    if (_pulseSubscribed) BreathPulse.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 非呼吸态完全不监听：即使其它胶囊正在呼吸，本胶囊也不会被带着重建。
    if (!widget.attention || !widget.enabled) return _build(0);
    return ValueListenableBuilder<double>(
      valueListenable: BreathPulse.value,
      builder: (context, pulse, _) => _build(pulse),
    );
  }

  Widget _build(double pulse) {
    {
      final disabled = !widget.enabled;
      final breath = Curves.easeInOutSine.transform(pulse);
        final background = disabled
            ? kChipGlassSettings.glassColor
            : Color.lerp(
                kChipGlassSettings.glassColor,
                Palette.chatPinkGlass,
                breath,
              )!;
        // 呼吸只作用于背景；文本始终保持白色，不随呼吸变粉。
        final foreground =
            disabled ? Palette.muted : const Color(0xE6FFFFFF);

        return MouseRegion(
          cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
          onEnter: disabled ? null : (_) => setState(() => _hover = true),
          onExit: disabled ? null : (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: disabled ? null : widget.onTap,
            child: SizedBox(
              width: QuickNavCapsules.capsuleWidth,
              height: QuickNavCapsules.capsuleHeight,
              child: Stack(
                // 图标已从右边界往内贴满，完全落在胶囊内；保留 none 不影响几何。
                clipBehavior: Clip.none,
                children: [
                  // 胶囊底板：左侧全圆角、内侧（右）5px 小圆角。
                  Positioned.fill(
                    child: ClipRRect(
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(
                          QuickNavCapsules.capsuleRadius,
                        ),
                        bottomLeft: Radius.circular(
                          QuickNavCapsules.capsuleRadius,
                        ),
                        topRight: Radius.circular(
                          QuickNavCapsules.innerRadius,
                        ),
                        bottomRight: Radius.circular(
                          QuickNavCapsules.innerRadius,
                        ),
                      ),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(
                          sigmaX: kChipGlassSettings.blur,
                          sigmaY: kChipGlassSettings.blur,
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            // 左侧按钮：左全圆角 → 右小圆角，最后 1 格虚化。
                            gradient: fgCapsuleFadeGradient(
                              color: disabled
                                  ? background
                                  : (widget.attention
                                      ? background
                                      : (_hover
                                          ? Palette.chatWhiteGlass
                                          : kChipGlassSettings.glassColor)),
                              fadeAtEnd: true,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 图标：1×1 格占位框从右边界往内贴满，实际图标按各自尺寸居中。
                  Positioned(
                    right: 0,
                    top:
                        (QuickNavCapsules.capsuleHeight -
                            QuickNavCapsules.iconSlot) /
                        2,
                    width: QuickNavCapsules.iconSlot,
                    height: QuickNavCapsules.iconSlot,
                    child: Center(
                      child: _NavIcon(
                        stem: widget.iconStem,
                        size: widget.iconSize,
                        fallbackIcon: widget.fallbackIcon,
                        color: foreground,
                      ),
                    ),
                  ),
                  // 文本：图标占位框左侧剩余空间内水平居中，垂直居中，小字号。
                  Positioned(
                    left: QuickNavCapsules.innerPad,
                    right:
                        QuickNavCapsules.iconSlot +
                        QuickNavCapsules.innerPad,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          style: FgText.regular(
                            fontSize: FgType.small,
                            height: 1.0,
                            color: disabled
                                ? foreground
                                : (widget.attention
                                    ? foreground
                                    : (_hover
                                        ? Palette.accent
                                        : const Color(0xE6FFFFFF))),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
    }
  }
}

/// 快捷胶囊图标：从安装包内 `assets/ui` 读取 m1/m2/m3，
/// 缺失时用线性图标占位，保证布局与右侧货币胶囊一致。
class _NavIcon extends StatefulWidget {
  const _NavIcon({
    required this.stem,
    required this.size,
    required this.fallbackIcon,
    required this.color,
  });

  final String stem;
  final double size;
  final IconData fallbackIcon;
  final Color color;

  @override
  State<_NavIcon> createState() => _NavIconState();
}

class _NavIconState extends State<_NavIcon> {
  String? _path;

  @override
  void initState() {
    super.initState();
    _path = CurrencyAssets.resolveStem(widget.stem);
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    if (path == null) {
      return Icon(widget.fallbackIcon, size: widget.size, color: widget.color);
    }
    return Image.asset(
      path,
      width: widget.size,
      height: widget.size,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) =>
          Icon(widget.fallbackIcon, size: widget.size, color: widget.color),
    );
  }
}
