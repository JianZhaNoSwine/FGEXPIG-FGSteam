import 'dart:ui' show ImageFilter;

import '../account/auth_store.dart';
import '../account/message_store.dart';
import '../activities/event_store.dart';
import '../theme/fg_ui.dart';
import '../theme/grid.dart';
import '../theme/palette.dart';
import '../theme/typography.dart';
import 'breath_pulse.dart';
import 'glass_button.dart';

/// 顶栏圆角胶囊左侧的 3 枚快捷胶囊：邮箱 / 活动 / 宠物。
///
/// 每枚 2.5 格宽 × 1 格高（80×32），全圆角；整组左对齐于胶囊行左边界，
/// 与中央导航胶囊共享同一高度带，因此垂直天然居中。宠物暂以 … 占位且禁用点击。
class QuickNavCapsules extends StatelessWidget {
  const QuickNavCapsules({
    super.key,
    required this.onOpenMail,
    required this.onOpenActivity,
    required this.onOpenPet,
  });

  final VoidCallback onOpenMail;
  final VoidCallback onOpenActivity;
  final VoidCallback onOpenPet;

  /// 单枚：2.5 格 × 1 格。
  static const double capsuleWidth = FgGrid.cell * 2.5; // 80
  static const double capsuleHeight = FgGrid.cell; // 32
  static const double capsuleRadius = capsuleHeight / 2; // 16

  /// 相邻两枚之间的间距：全局默认 0.5 格。
  static const double gap = FgGrid.half; // 16

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 邮箱：有未读时呼吸闪烁（替代原先常驻 hover）。
        ValueListenableBuilder<List<MailItem>>(
          valueListenable: MessageStore.items,
          builder: (context, items, _) => _Capsule(
            label: '邮箱',
            attention: items.any((item) => !item.isRead),
            onTap: onOpenMail,
          ),
        ),
        const SizedBox(width: gap),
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
                  attention: attention,
                  onTap: onOpenActivity,
                );
              },
            ),
          ),
        ),
        const SizedBox(width: gap),
        _Capsule(label: '···', onTap: onOpenPet, enabled: false),
      ],
    );
  }
}

class _Capsule extends StatefulWidget {
  const _Capsule({
    required this.label,
    required this.onTap,
    this.attention = false,
    this.enabled = true,
  });

  final String label;
  final VoidCallback onTap;
  final bool attention;
  final bool enabled;

  @override
  State<_Capsule> createState() => _CapsuleState();
}

class _CapsuleState extends State<_Capsule> {
  bool _hover = false;

  @override
  void initState() {
    super.initState();
    // 挂载即订阅全 app 共享呼吸时钟，卸载时在 dispose 中退订。
    BreathPulse.attach();
  }

  @override
  void dispose() {
    BreathPulse.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: BreathPulse.value,
      builder: (context, pulse, _) {
        final disabled = !widget.enabled;
        final breath = widget.attention && widget.enabled
            ? Curves.easeInOutSine.transform(pulse)
            : 0.0;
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
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  QuickNavCapsules.capsuleRadius,
                ),
                child: BackdropFilter(
                  filter: ImageFilter.blur(
                    sigmaX: kChipGlassSettings.blur,
                    sigmaY: kChipGlassSettings.blur,
                  ),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: disabled
                          ? background
                          : (widget.attention
                              ? background
                              : (_hover
                                  ? Palette.chatWhiteGlass
                                  : kChipGlassSettings.glassColor)),
                    ),
                    child: Center(
                      child: Text(
                        widget.label,
                        style: FgText.regular(
                          fontSize: FgType.small,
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
              ),
            ),
          ),
        );
      },
    );
  }
}
