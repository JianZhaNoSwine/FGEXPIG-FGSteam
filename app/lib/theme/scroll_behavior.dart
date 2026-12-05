import 'fg_ui.dart';

/// 全局滚动物理：继承 ClampingScrollPhysics，拖拽按增量平滑推进。
/// 注意：桌面滚轮不走 physics，而走 [FgScrollController] 重写的 pointerScroll。
class FgScrollPhysics extends ClampingScrollPhysics {
  const FgScrollPhysics({super.parent});

  @override
  FgScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return FgScrollPhysics(parent: buildParent(ancestor));
  }
}

/// 平滑滚动控制器（用户规则 2026-11-21：滚动永远平滑，不直接跳转位置）。
///
/// Flutter 桌面滚轮事件由 Scrollable 调用 [ScrollPosition.pointerScroll]，
/// 默认实现直接 jumpTo（瞬间跳变、无动画），物理层无法干预。这里重写
/// createScrollPosition，用 [_FgScrollPosition] 把 pointerScroll 改为 animateTo，
/// 使滚轮推进也走补间动画。所有滚动视图统一使用它。
class FgScrollController extends ScrollController {
  FgScrollController({
    super.initialScrollOffset,
    super.keepScrollOffset,
    super.debugLabel,
    this.restoreOffsetProvider,
  });

  /// 内容尺寸首次就绪时要静默恢复到的像素偏移。用于 Scrollable 被卸载重建、
  /// position 从 0 开始的场景（如动态卡收起/展开切换）。
  ///
  /// 必须是「函数」而不是构造时捕获的数值：控制器实例可能在列表卸载期间一直
  /// 存活（如动态卡收起态的 controller 在展开期间不销毁），若用构造时的旧值，
  /// 重新挂载后会恢复到过时的进度。每次新建 position 时重新求值才能拿到最新值。
  /// 恢复用 correctPixels，不依赖 controller 的 listener 通知时机。
  final double? Function()? restoreOffsetProvider;

  /// 当前 position 是否已完成布局恢复。供子类在恢复完成前避免写回进度。
  bool get didRestoreOnLayout =>
      hasClients &&
      position is _FgScrollPosition &&
      (position as _FgScrollPosition).didRestoreOnLayout;

  /// 当前应显示的滚动像素。position 已 attach 时取实际值；尚未 attach
  /// （如列表刚重建、首帧 build 早于 ScrollPosition 挂载）时取注入的初始进度，
  /// 供虚化等组件在首帧就算出正确状态，不必等滚动触发刷新。
  double get currentOffset => hasClients
      ? position.pixels
      : (restoreOffsetProvider?.call() ?? initialScrollOffset);

  static const Duration wheelDuration = Duration(milliseconds: 260);
  static const Curve wheelCurve = Curves.easeOutCubic;

  /// 主动把当前列表重置到 [offset]，同时让「布局恢复」失效。
  /// 换活动等场景必须用它而不是裸 jumpTo：否则 position 里缓存的恢复目标会在
  /// 之后内容尺寸变化时又把旧进度恢复回来。
  void resetToOffset(double offset) {
    if (!hasClients) return;
    final position = this.position;
    if (position is _FgScrollPosition) {
      position.skipRestoreAndJumpTo(offset);
    } else {
      jumpTo(offset);
    }
  }

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    // 每次新建 position 都重新求值，确保重新挂载时拿到最新进度。
    final restore = restoreOffsetProvider?.call();
    return _FgScrollPosition(
      physics: physics,
      context: context,
      // 首选：position 从创建起就带目标进度，首帧渲染与虚化计算都基于真实位置，
      // 不再依赖 layout 期间的静默纠正。
      initialPixels: restore ?? initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
      // 兜底：首帧内容为空时 initialPixels 会被 clamp 到 0，等尺寸就绪再恢复。
      restoreOnLayout: restore,
    );
  }
}

class _FgScrollPosition extends ScrollPositionWithSingleContext {
  _FgScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    this.restoreOnLayout,
  });

  final double? restoreOnLayout;
  bool _didRestoreOnLayout = false;
  bool get didRestoreOnLayout => _didRestoreOnLayout;

  /// 让布局恢复失效并跳到 [offset]：换活动重置进度时用，
  /// 避免旧的恢复目标在之后内容尺寸变化时把进度带回。
  void skipRestoreAndJumpTo(double offset) {
    _didRestoreOnLayout = true;
    final target = offset.clamp(minScrollExtent, maxScrollExtent).toDouble();
    if ((pixels - target).abs() > 0.5) jumpTo(target);
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    final changed = super.applyContentDimensions(
      minScrollExtent,
      maxScrollExtent,
    );
    if (!_didRestoreOnLayout &&
        restoreOnLayout != null &&
        maxScrollExtent > 0) {
      _didRestoreOnLayout = true;
      final target = restoreOnLayout!
          .clamp(minScrollExtent, maxScrollExtent)
          .toDouble();
      if ((pixels - target).abs() > 0.5) {
        correctPixels(target);
        // correctPixels 不 notify，虚化组件监听不到就会停在旧状态，
        // 要等用户下一次滚动才刷新。这里补一次通知让虚化立即跟上。
        notifyListeners();
      }
    }
    return changed;
  }

  @override
  void pointerScroll(double delta) {
    // 每格滚轮的 delta 由平台给出；用 animateTo 走补间，clamp 到合法范围。
    final target = (pixels + delta).clamp(minScrollExtent, maxScrollExtent);
    animateTo(
      target.toDouble(),
      duration: FgScrollController.wheelDuration,
      curve: FgScrollController.wheelCurve,
    );
  }
}

/// 全局滚动行为：隐藏滚动条 + 使用 [FgScrollPhysics]。
///
/// 用户规则（2026-11-19）：滚动条一律隐藏，滚动永远平滑。
class FgScrollBehavior extends MaterialScrollBehavior {
  const FgScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // 隐藏滚动条：直接返回子组件，不包装 Scrollbar。
    return child;
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const FgScrollPhysics();
  }
}
